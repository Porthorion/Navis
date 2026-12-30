import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/providers/provider_retry.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_detail_screen.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import 'adaptive_test_harness.dart';
import 'test_database.dart';
import 'test_theme.dart';

/// Pumps [PlaylistDetailScreen] for [playlist] (stored rows [songs]) as seen
/// by [viewer] (null [actions]: the real ones), on a phone viewport or, with [desktop], a [desktopWidth]x800
/// desktop.
/// [overrides] are added last (a provider may not be overridden twice);
/// [textScale] scales the text; [playlistMissing] makes the lookup find none.
/// [songStream] replaces [songs] for rows that change while the screen is open.
@visibleForTesting
Future<AppNoticeController> pumpPlaylistDetail(
  WidgetTester tester,
  PlaylistsTableData playlist,
  List<SongsTableData> songs, {
  String? viewer,
  required PlaylistActions? actions,
  NavisDatabase? stored,
  bool desktop = false,
  double textScale = 1,
  double phoneWidth = 390,
  double desktopWidth = 1280,
  bool playlistMissing = false,
  Stream<List<SongsTableData>>? songStream,
  List<Override> overrides = const <Override>[],
}) async {
  final size = desktop ? Size(desktopWidth, 800) : Size(phoneWidth, 844);
  setAdaptiveTestViewport(tester, size);
  final database = stored ?? createTestDatabase();
  if (stored == null) addTearDown(database.close);
  final notices = AppNoticeController();
  addTearDown(notices.dispose);
  await tester.pumpWidget(
    ProviderScope(
      retry: navisProviderRetry,
      overrides: withTestDatabase(
        database,
        overrides: [
          playlistViewerProvider.overrideWithValue(viewer),
          if (actions != null)
            playlistActionsProvider.overrideWithValue(actions),
          playlistByIdProvider(playlist.id).overrideWith(
            (ref) => Stream<PlaylistsTableData?>.value(
              playlistMissing ? null : playlist,
            ),
          ),
          playlistSongsProvider(playlist.id)
              .overrideWith((ref) => songStream ?? Stream.value(songs)),
          playlistDetailSyncProvider(playlist.id).overrideWith((ref) async {
            if (playlistMissing) throw const PlaylistGoneException();
          }),
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          songDownloadStateProvider.overrideWith(
            (ref, songId) => SongDownloadState.none,
          ),
          ...overrides,
        ],
      ),
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: AppNoticeScope(notifier: notices, child: child!),
        ),
        home: AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: desktop,
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
          child: PlaylistDetailScreen(playlistId: playlist.id),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return notices;
}
