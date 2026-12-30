import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/presentation/detail_load_states.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_detail_screen.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class _MockPlaylistActions extends Mock implements PlaylistActions;

const _mine = PlaylistsTableData(
  isLocal: false,
  id: 'more-menu-mine',
  name: 'My mix',
  owner: 'Navis',
);

const _theirs = PlaylistsTableData(
  isLocal: false,
  id: 'more-menu-theirs',
  name: 'Their mix',
  owner: 'Someone Else',
);

late GoRouter _router;
AppNoticeController? _notices;

Future<_MockPlaylistActions> _pump(
  WidgetTester tester,
  PlaylistsTableData playlist, {
  Future<void> Function()? onDelete,
  bool missing = false,
  Stream<PlaylistsTableData?>? rows,
  Future<void> Function()? sync,
  Size size = const Size(390, 844),
  bool desktop = false,
}) async {
  setAdaptiveTestViewport(tester, size);
  final database = createTestDatabase();
  addTearDown(database.close);
  final actions = _MockPlaylistActions();
  when(() => actions.delete(playlist))
      .thenAnswer((_) => (onDelete ?? () async {})());
  final router = GoRouter(
    initialLocation: AppRoutes.library,
    routes: [
      GoRoute(
        path: AppRoutes.library,
        builder: (_, _) => const Scaffold(body: Text('Library page')),
        routes: [
          GoRoute(
            path: 'other',
            builder: (_, _) => const Scaffold(body: Text('Other page')),
          ),
          GoRoute(
            path: 'playlists/:id',
            builder: (_, state) => AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: desktop,
                viewportSize: size,
                safePadding: EdgeInsets.zero,
              ),
              child: PlaylistDetailScreen(
                playlistId: state.pathParameters['id']!,
              ),
            ),
          ),
        ],
      ),
    ],
  );
  _router = router;
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(
        database,
        overrides: [
          playlistViewerProvider.overrideWithValue('Navis'),
          playlistActionsProvider.overrideWithValue(actions),
          playlistByIdProvider(playlist.id).overrideWith(
            (ref) =>
                rows ??
                (missing
                    ? Stream<PlaylistsTableData?>.fromIterable([playlist, null])
                    : Stream<PlaylistsTableData?>.value(playlist)),
          ),
          playlistSongsProvider(playlist.id)
              .overrideWith((ref) => Stream.value(const <SongsTableData>[])),
          playlistDetailSyncProvider(playlist.id)
              .overrideWith((ref) => sync?.call() ?? Future<void>.value()),
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          songDownloadStateProvider.overrideWith(
            (ref, songId) => SongDownloadState.none,
          ),
        ],
      ),
      child: MaterialApp.router(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => _notices == null
            ? child!
            : AppNoticeScope(notifier: _notices, child: child!),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  unawaited(router.push(AppRoutes.playlist(playlist.id)));
  await tester.pumpAndSettle();
  return actions;
}

final _more = find.byIcon(Icons.more_horiz);

void main() {
  testWidgets('owned playlist: "…" opens the sheet, Edit opens the dialog', (
    tester,
  ) async {
    await _pump(tester, _mine);
    await tester.tap(_more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit Playlist'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.widgetWithText(TextField, 'My mix'), findsOneWidget);
  });

  testWidgets('"…" Delete confirms, deletes and goes back to the Library', (
    tester,
  ) async {
    final actions = await _pump(tester, _mine);
    await tester.tap(_more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete Playlist?'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete Playlist?'));
    await tester.pumpAndSettle();
    verify(() => actions.delete(_mine)).called(1);
    expect(find.text('Library page'), findsOneWidget);
    expect(find.byType(PlaylistDetailScreen), findsNothing);
  });

  testWidgets('a playlist the viewer cannot edit shows no "…"', (tester) async {
    await _pump(tester, _theirs);
    expect(find.byType(PlaylistDetailScreen), findsOneWidget);
    expect(_more, findsNothing);
  });

  Future<void> confirmDelete(WidgetTester tester) async {
    await tester.tap(_more);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete Playlist?'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete Playlist?'));
    await tester.pump();
  }

  testWidgets('leaving while the delete runs does not pop the next page', (
    tester,
  ) async {
    final gate = Completer<void>();
    await _pump(tester, _mine, onDelete: () => gate.future);
    await confirmDelete(tester);
    _router.pop();
    await tester.pumpAndSettle();
    unawaited(_router.push('${AppRoutes.library}/other'));
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Other page'), findsOneWidget);
  });

  // The stored row goes before the delete returns, while the page is still up.
  testWidgets('a row vanishing while its request is pending shows no error', (
    tester,
  ) async {
    final rows = StreamController<PlaylistsTableData?>();
    addTearDown(rows.close);
    rows.add(_mine);
    var deleted = false;
    await _pump(
      tester,
      _mine,
      rows: rows.stream,
      sync: () async {
        if (deleted) await Completer<void>().future;
      },
      onDelete: () async {
        deleted = true;
        rows.add(null);
        await Future<void>.delayed(Duration.zero);
      },
    );
    await confirmDelete(tester);
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byType(DetailLoadFailedView), findsNothing);
      expect(find.text('Playlist Not Found'), findsNothing);
    }
    expect(tester.takeException(), isNull);
    expect(find.text('Library page'), findsOneWidget);
    expect(find.byType(PlaylistDetailScreen), findsNothing);
  });

  testWidgets('a failed delete shows the error and stays on the page', (
    tester,
  ) async {
    final notices = _notices = AppNoticeController();
    addTearDown(() {
      _notices = null;
      notices.dispose();
    });
    await _pump(tester, _mine, onDelete: () async => throw StateError('no'));
    await confirmDelete(tester);
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistDetailScreen), findsOneWidget);
    expect(find.text('Library page'), findsNothing);
    expect(notices.notice?.message, 'Failed to delete playlist');
    expect(notices.notice?.level, AppNoticeLevel.error);
  });

  testWidgets('the not-found state shows no "…"', (tester) async {
    await _pump(tester, _mine, missing: true);
    expect(find.byType(PlaylistDetailScreen), findsOneWidget);
    expect(_more, findsNothing);
  });

  testWidgets('desktop: "…" opens the desktop menu', (tester) async {
    await _pump(tester, _mine, size: const Size(1400, 900), desktop: true);
    await tester.tap(_more);
    await tester.pumpAndSettle();
    expect(find.text('Edit Playlist'), findsOneWidget);
    expect(find.text('Delete Playlist?'), findsOneWidget);
  });
}
