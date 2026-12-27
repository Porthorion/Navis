import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/detail_load_states.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_detail_screen.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/providers/provider_retry.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/profile_keys.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class _MockApi extends Mock with ProfileKeys implements SubsonicApiClient;

/// Answers every playlist request with the current [answer]; the page's first
/// open may ask twice.
class _Sync extends LibrarySyncController {
  new(this.answer);

  Future<LibrarySyncState> answer;
  int requests = 0;

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> requestTarget(
    LibrarySyncTarget target, {
    bool requireFresh = false,
  }) {
    requests++;
    return answer;
  }
}

const _ok = LibrarySyncState(
  status: LibrarySyncStatus.succeeded,
  stage: LibrarySyncStage.completed,
);
const _bad = LibrarySyncState(
  status: LibrarySyncStatus.failed,
  stage: LibrarySyncStage.completed,
  errorMessage: 'Metadata sync failed.',
);

// No songs, so a successful hydration shows "No Tracks".
const _row = PlaylistsTableData(
  id: 'pl',
  name: 'Road Trip',
  isLocal: false,
  songCount: 0,
);

const _song = SongsTableData(
  id: 's1',
  title: 'Song',
  isProvisional: false,
  isExternal: false,
);

void main() {
  late _MockApi api;
  late StreamController<PlaylistsTableData?> rows;

  setUp(() {
    api = _MockApi();
    rows = StreamController<PlaylistsTableData?>();
  });
  tearDown(() => rows.close());

  Future<Playlist> probe() =>
      api.getPlaylist('pl', maxResponseBytes: any(named: 'maxResponseBytes'));

  void serverAnswers(Object error) =>
      when(probe).thenAnswer((_) => Future.error(error));

  Future<_Sync> pump(
    WidgetTester tester,
    Future<LibrarySyncState> answer, {
    PlaylistsTableData? row,
    String id = 'pl',
    bool signedOut = false,
    List<SongsTableData> songs = const <SongsTableData>[],
  }) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final database = createTestDatabase();
    addTearDown(database.close);
    final sync = _Sync(answer);
    rows.add(row);
    await tester.pumpWidget(
      ProviderScope(
        retry: navisProviderRetry,
        overrides: withTestDatabase(
          database,
          overrides: [
            playlistByIdProvider(id).overrideWith((ref) => rows.stream),
            playlistSongsProvider(id)
                .overrideWith((ref) => Stream.value(songs)),
            librarySyncControllerProvider.overrideWith(() => sync),
            subsonicApiProvider.overrideWithValue(signedOut ? null : api),
            playlistViewerProvider.overrideWithValue(null),
            appSettingsProvider.overrideWithValue(
              const AsyncData(AppSettingsModel.defaults()),
            ),
            songDownloadStateProvider.overrideWith(
              (ref, songId) => SongDownloadState.none,
            ),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: false,
              viewportSize: const Size(390, 844),
              safePadding: EdgeInsets.zero,
            ),
            child: PlaylistDetailScreen(playlistId: id),
          ),
        ),
      ),
    );
    await settle(tester);
    return sync;
  }

  final notFound = find.text('Playlist Not Found');
  final failed = find.byKey(DetailLoadFailedView.failedKey);
  final loading = find.byType(ShimmerListPage);
  final title = find.text('Road Trip');

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('loading while the request runs, never Not Found', (
    tester,
  ) async {
    await pump(tester, Completer<LibrarySyncState>().future);
    expect(loading, findsOneWidget);
    expect(notFound, findsNothing);
    expect(failed, findsNothing);

    await tester.pump(kDetailHydrationTimeout);
    expect(failed, findsOneWidget);
    expect(notFound, findsNothing);
    await leave(tester);
  });

  for (final (name, error) in <(String, Object)>[
    ('offline', const SubsonicConnectionException('offline')),
    ('timeout', TimeoutException('slow')),
    ('server error', const SubsonicGenericException(message: 'no', code: 0)),
    ('proxy 404, server away', const SubsonicEndpointNotFoundException()),
  ]) {
    testWidgets('$name: Could Not Load with Retry', (tester) async {
      serverAnswers(error);
      final sync = await pump(tester, Future.value(_bad));
      expect(failed, findsOneWidget);
      expect(find.byKey(DetailLoadFailedView.retryKey), findsOneWidget);
      expect(notFound, findsNothing);
      // No automatic retry behind the button.
      final asked = sync.requests;
      await tester.pump(const Duration(seconds: 10));
      await settle(tester);
      expect(sync.requests, asked);
      await leave(tester);
    });
  }

  for (final status in [
    LibrarySyncStatus.partial,
    LibrarySyncStatus.deferred,
  ]) {
    testWidgets('${status.name}: Retry without asking again', (tester) async {
      await pump(
        tester,
        Future.value(
          LibrarySyncState(status: status, stage: LibrarySyncStage.completed),
        ),
      );
      expect(failed, findsOneWidget);
      expect(notFound, findsNothing);
      verifyNever(probe);
      await leave(tester);
    });
  }

  testWidgets('the server has no such playlist: Not Found', (tester) async {
    serverAnswers(const SubsonicNotFoundException(message: 'gone'));
    await pump(tester, Future.value(_bad));
    expect(notFound, findsOneWidget);
    expect(failed, findsNothing);
    // The probe never downloads a whole list: a "not found" answer is tiny.
    verify(() => api.getPlaylist('pl', maxResponseBytes: 64 * 1024))
        .called(greaterThan(0));
    await leave(tester);
  });

  testWidgets('Retry loads and the row appears', (tester) async {
    serverAnswers(const SubsonicConnectionException('offline'));
    final answer = Completer<LibrarySyncState>();
    final sync = await pump(tester, Future.value(_bad));
    final asked = sync.requests;
    sync.answer = answer.future;
    await tester.tap(find.byKey(DetailLoadFailedView.retryKey));
    await settle(tester);
    expect(sync.requests, asked + 1);
    expect(loading, findsOneWidget);

    answer.complete(_ok);
    await settle(tester);
    // Success before the row stream emits is not Not Found.
    expect(notFound, findsNothing);
    rows.add(_row);
    await settle(tester);
    expect(title, findsWidgets);
    await leave(tester);
  });

  testWidgets('a row that appears later shows without Retry', (tester) async {
    serverAnswers(const SubsonicConnectionException('offline'));
    await pump(tester, Future.value(_bad), songs: const [_song]);
    rows.add(_row);
    await settle(tester);
    expect(title, findsWidgets);
    expect(failed, findsNothing);
    await leave(tester);
  });

  for (final gone in [true, false]) {
    testWidgets('deleted while open, ${gone ? 'confirmed' : 'offline'}', (
      tester,
    ) async {
      serverAnswers(
        gone
            ? const SubsonicNotFoundException(message: 'gone')
            : const SubsonicConnectionException('offline'),
      );
      final answer = Completer<LibrarySyncState>();
      final sync = await pump(tester, Future.value(_ok), row: _row);
      final asked = sync.requests;
      sync.answer = answer.future;
      await tester.pump(kDetailHydrationTimeout);

      rows.add(null);
      await settle(tester);
      // The earlier successful load confirms nothing about the deletion.
      expect(sync.requests, asked + 1);
      expect(loading, findsOneWidget);
      expect(notFound, findsNothing);
      expect(failed, findsNothing);

      answer.complete(_bad);
      await settle(tester);
      expect(notFound, gone ? findsOneWidget : findsNothing);
      expect(failed, gone ? findsNothing : findsOneWidget);
      await leave(tester);
    });
  }

  testWidgets('a deleted device playlist is Not Found without a request', (
    tester,
  ) async {
    final sync = await pump(tester, Future.value(_bad), id: 'local:1');
    expect(notFound, findsOneWidget);
    expect(sync.requests, 0);
    await leave(tester);
  });

  testWidgets('a stored device playlist shows without a request', (
    tester,
  ) async {
    final sync = await pump(
      tester,
      Future.value(_bad),
      id: 'local:1',
      row: const PlaylistsTableData(
        id: 'local:1',
        name: 'Road Trip',
        isLocal: true,
      ),
      songs: const [_song],
    );
    expect(title, findsWidgets);
    expect(failed, findsNothing);
    expect(notFound, findsNothing);
    verifyNever(
      () => api.getPlaylist(
        any(),
        maxResponseBytes: any(named: 'maxResponseBytes'),
      ),
    );
    expect(sync.requests, 0);
    await leave(tester);
  });

  testWidgets('signed out: Could Not Load, not Not Found', (tester) async {
    await pump(
      tester,
      Future.value(const LibrarySyncState.idle()),
      signedOut: true,
    );
    expect(failed, findsOneWidget);
    expect(notFound, findsNothing);
    await leave(tester);
  });

  testWidgets('a stored row shows even when the server says gone', (
    tester,
  ) async {
    serverAnswers(const SubsonicNotFoundException(message: 'gone'));
    await pump(tester, Future.value(_bad), row: _row, songs: const [_song]);
    expect(title, findsWidgets);
    expect(notFound, findsNothing);
    await leave(tester);
  });
}

/// The hydration provider reads the database, which needs real time between
/// the fake-async steps that continue it.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}
