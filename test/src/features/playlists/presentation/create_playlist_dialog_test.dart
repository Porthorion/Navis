import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/playlist.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/create_playlist_dialog.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/profile_keys.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class _MockApi extends Mock with ProfileKeys implements SubsonicApiClient;

class _MockActions extends Mock implements PlaylistActions;

class _FailingSettingsRepository extends SettingsRepository {
  new(AppSettingsDao dao) : super(dao);

  @override
  Future<void> setPlaylistCreateOnServer({required bool enabled}) =>
      Future<void>.error(StateError('settings boom'));
}

class _OnlineReachability extends ServerReachabilityController {
  @override
  ServerReachabilityState build() =>
      const ServerReachabilityState(status: ServerReachabilityStatus.online);
}

class _Launcher extends ConsumerWidget {
  const new({this.songIds = const ['a']});

  final List<String> songIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FilledButton(
    onPressed: () => showCreatePlaylistDialog(context, ref, songIds: songIds),
    child: const Text('Open create'),
  );
}

Future<void> _pump(
  WidgetTester tester,
  NavisDatabase database,
  SubsonicApiClient api,
  AppNoticeController notices, {
  NetworkType network = NetworkType.wifi,
  List<Override> extraOverrides = const <Override>[],
  List<String> songIds = const ['a'],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(
        database,
        overrides: [
          subsonicApiProvider.overrideWithValue(api),
          networkTypeProvider.overrideWithValue(network),
          serverReachabilityControllerProvider.overrideWith(
            _OnlineReachability.new,
          ),
          ...extraOverrides,
        ],
      ),
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) =>
            AppNoticeScope(notifier: notices, child: child!),
        home: Scaffold(
          body: Center(child: _Launcher(songIds: songIds)),
        ),
      ),
    ),
  );
}

Future<void> _create(WidgetTester tester, String name) async {
  await tester.tap(find.text('Open create'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), name);
}

/// Lets real database I/O finish, then rebuilds with its results.
Future<void> _flush(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

Switch _switch(WidgetTester tester) =>
    tester.widget<Switch>(find.byType(Switch));

Future<void> _submit(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'New Playlist'));
  await tester.pumpAndSettle();
  await _flush(tester);
}

void main() {
  late NavisDatabase database;
  late _MockApi api;
  late AppNoticeController notices;

  setUp(() async {
    database = createTestDatabase();
    api = _MockApi();
    notices = AppNoticeController();
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 'a', title: 'A'),
    ]);
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async => const Playlist(id: 'server-1', name: 'One'));
  });

  tearDown(() async {
    notices.dispose();
    await database.close();
  });

  Future<List<PlaylistsTableData>> playlists(WidgetTester tester) async =>
      (await tester.runAsync(
        () => database.playlistDao.watchPlaylists().first,
      ))!;

  testWidgets(
    'the Save to server switch defaults on and a choice of off is remembered',
    (tester) async {
      await _pump(tester, database, api, notices);

      await _create(tester, 'One');
      expect(find.text('Save to Server'), findsOneWidget);
      expect(_switch(tester).value, isTrue);
      await _submit(tester);
      verify(() => api.createPlaylist('One', songIds: const ['a'])).called(1);
      expect(notices.notice?.message, 'Playlist created');
      expect(await playlists(tester), isEmpty);

      await _create(tester, 'Two');
      await tester.tap(find.byType(Switch));
      await _flush(tester);
      expect(_switch(tester).value, isFalse);
      await _submit(tester);
      verifyNever(
        () => api.createPlaylist('Two', songIds: any(named: 'songIds')),
      );
      final created = await playlists(tester);
      expect(created.single.name, 'Two');
      expect(created.single.isLocal, isTrue);
      expect(created.single.songCount, 1);

      // The next dialog starts off, until it is turned back on.
      await tester.tap(find.text('Open create'));
      await tester.pumpAndSettle();
      expect(_switch(tester).value, isFalse);
      await tester.tap(find.byType(Switch));
      await _flush(tester);
      expect(_switch(tester).value, isTrue);
      expect(
        (await tester.runAsync(database.appSettingsDao.getSettings))!
            .playlistCreateOnServer,
        isTrue,
      );
      notices.dismiss();
    },
    skip: !sqliteAvailable,
  );

  testWidgets('a partly saved playlist is told after the page is gone', (
    tester,
  ) async {
    final gate = Completer<String>();
    final actions = _MockActions();
    when(() => actions.create(any(), any(), onServer: any(named: 'onServer')))
        .thenAnswer((_) => gate.future);
    await _pump(
      tester,
      database,
      api,
      notices,
      extraOverrides: [playlistActionsProvider.overrideWithValue(actions)],
    );
    await _create(tester, 'One');
    await _submit(tester);
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushReplacement(
            MaterialPageRoute<void>(builder: (_) => const SizedBox()),
          ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Open create'), findsNothing);
    gate.completeError(const PlaylistPartlySavedException(120, 300));
    await tester.pumpAndSettle();
    expect(notices.notice?.message, contains('120 of 300'));
  }, skip: !sqliteAvailable);

  testWidgets('offline forces the switch off and disabled without saving it', (
    tester,
  ) async {
    await _pump(tester, database, api, notices, network: NetworkType.offline);

    await _create(tester, 'Offline');
    expect(_switch(tester).value, isFalse);
    expect(_switch(tester).onChanged, isNull);
    await _submit(tester);

    verifyNever(
      () => api.createPlaylist(any(), songIds: any(named: 'songIds')),
    );
    expect((await playlists(tester)).single.isLocal, isTrue);
    expect(
      (await tester.runAsync(database.appSettingsDao.getSettings))
              ?.playlistCreateOnServer ??
          true,
      isTrue,
    );
    notices.dismiss();
  }, skip: !sqliteAvailable);

  testWidgets('an empty new playlist shows no success notice', (tester) async {
    await _pump(tester, database, api, notices, songIds: const <String>[]);

    await _create(tester, 'Empty');
    await _submit(tester);
    await tester.pump(const Duration(seconds: 7));

    expect(notices.notice, isNull);
  }, skip: !sqliteAvailable);

  testWidgets('a playlist saved without all songs says how many are there', (
    tester,
  ) async {
    var creates = 0;
    const partial = Playlist(id: 'srv', name: 'Long');
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenAnswer((_) async {
          if (creates++ == 0) throw const SubsonicRequestTooLongException();
          return partial;
        });
    when(() => api.getPlaylists()).thenAnswer((_) async => []);
    when(() => api.getPlaylist('srv')).thenAnswer((_) async => partial);
    when(() => api.updatePlaylist(id: 'srv', songIdsToAdd: ['a']))
        .thenAnswer((_) async => partial);
    await _pump(tester, database, api, notices);

    await _create(tester, 'Long');
    await _submit(tester);

    expect(notices.notice?.message, 'Saved on server: 0 of 1 songs');
    notices.dismiss();
  }, skip: !sqliteAvailable);

  testWidgets('a failed creation shows a notice', (tester) async {
    when(() => api.createPlaylist(any(), songIds: any(named: 'songIds')))
        .thenThrow(StateError('boom'));
    await _pump(tester, database, api, notices);

    await _create(tester, 'One');
    await _submit(tester);

    expect(notices.notice?.message, 'Failed to create playlist');
    expect(notices.notice?.level, AppNoticeLevel.error);
  }, skip: !sqliteAvailable);

  testWidgets('a failing settings write does not escape the switch tap', (
    tester,
  ) async {
    await _pump(
      tester,
      database,
      api,
      notices,
      extraOverrides: [
        settingsRepositoryProvider.overrideWith(
          (ref) => _FailingSettingsRepository(database.appSettingsDao),
        ),
      ],
    );

    await _create(tester, 'One');
    await tester.tap(find.byType(Switch));
    await _flush(tester);

    expect(tester.takeException(), isNull);
    // The dialog keeps the tapped state and still creates the playlist.
    expect(_switch(tester).value, isFalse);
    await _submit(tester);
    expect(notices.notice?.message, 'Playlist created');
    notices.dismiss();
  }, skip: !sqliteAvailable);
}
