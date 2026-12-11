import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/navis_database.dart';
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

Future<_MockPlaylistActions> _pump(
  WidgetTester tester,
  PlaylistsTableData playlist,
) async {
  setAdaptiveTestViewport(tester, const Size(390, 844));
  final database = createTestDatabase();
  addTearDown(database.close);
  final actions = _MockPlaylistActions();
  when(() => actions.delete(playlist)).thenAnswer((_) async {});
  final router = GoRouter(
    initialLocation: AppRoutes.library,
    routes: [
      GoRoute(
        path: AppRoutes.library,
        builder: (_, _) => const Scaffold(body: Text('Library page')),
        routes: [
          GoRoute(
            path: 'playlists/:id',
            builder: (_, state) => AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: false,
                viewportSize: const Size(390, 844),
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
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(
        database,
        overrides: [
          playlistViewerProvider.overrideWithValue('Navis'),
          playlistActionsProvider.overrideWithValue(actions),
          playlistByIdProvider(
            playlist.id,
          ).overrideWith((ref) => Stream<PlaylistsTableData?>.value(playlist)),
          playlistSongsProvider(playlist.id)
              .overrideWith((ref) => Stream.value(const <SongsTableData>[])),
          playlistDetailSyncProvider(playlist.id).overrideWith((ref) async {}),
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
}
