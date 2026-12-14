/// @docImport 'package:navis/src/common_widgets/expandable_player_sheet.dart';
library;

export 'now_playing_artwork_background.dart'
    show nowPlayingShowsArtworkLayer, nowPlayingSurfaceDecoration;

import 'package:navis/src/common_widgets/expandable_player_sheet.dart'
    show PlayerSheetInnerDrag;
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_next_track_hint.dart';
import 'package:navis/src/features/casting/presentation/cast_playing_pill.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_entry.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_scope.dart';
import 'package:navis/src/features/player/presentation/now_playing_backdrop.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover_first_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_entrance.dart';
import 'package:navis/src/features/player/presentation/now_playing_phone_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_actions.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_pages.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/features/player/presentation/now_playing_title_block.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';
import 'package:navis/src/features/player/presentation/now_playing_wide_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/common_widgets/desktop_playback_progress.dart';
import 'package:navis/src/common_widgets/lyrics_display_widget.dart';
import 'package:navis/src/features/player/presentation/playback_lyrics_content.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_panel.dart';
import 'package:navis/src/features/player/presentation/playback_quick_actions.dart';
import 'package:navis/src/features/player/presentation/playback_surface_presentation.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:navis/l10n/app_localizations.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/common_widgets/external_artwork_image.dart';
import 'package:navis/src/features/integrations/domain/integration_artwork.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/features/casting/presentation/cast_aware_volume_slider.dart';
import 'package:navis/src/features/player/presentation/desktop_volume_slider.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/presentation/normal_playback_metadata_navigation.dart';
import 'package:navis/src/features/player/presentation/now_playing_queue_sheet.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_shuffle_controls.dart';
import 'package:navis/src/common_widgets/rating_widget.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart';
import 'package:navis/src/features/library/domain/set_rating.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/playlists/presentation/add_to_playlist_sheet.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/song_id_utils.dart';
import 'package:navis/src/utils/sync_diagnostics_overrides.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

part 'now_playing_metadata_panel.dart';
part 'now_playing_cover_first.dart';
part 'now_playing_live_parts.dart';
part 'now_playing_lyrics.dart';
part 'now_playing_phone_body.dart';
part 'now_playing_wide_panels.dart';
part 'now_playing_desktop_stage.dart';
part 'now_playing_settings_items.dart';
part 'now_playing_quick_toggles.dart';

/// The Now Playing layouts that are built; any other stored value is Cover First.
enum _NpLayout {
  classic,
  coverFirst,
  upNext,
  justTheMusic;

  /// Cover with What's Next is retired on phones (QU1): a stored `upNext`
  /// (a Look, a preset, diagnostics) renders Cover First there. Tablets and
  /// desktop keep it.
  static _NpLayout parse(String value, {required bool phone}) =>
      switch (value) {
        'coverFirst' => coverFirst,
        'upNext' => phone ? coverFirst : upNext,
        'justTheMusic' => justTheMusic,
        'classic' => classic,
        _ => coverFirst,
      };
}

enum _TrackNavigationFeedback {
  restartCurrent,
  unavailableNext,
  unavailablePrevious,
}

/// Skip-clock builders (`MotionPolicy.track`). AnimatedSwitcher builds a
/// child's transition once, while it is still the incoming one, and only
/// rebuilds it when the builder changes. So each builder re-reads the status
/// every frame: the outgoing child's animation runs 1 -> 0 and its interval is
/// applied to elapsed time (1 - value); the incoming one runs 0 -> 1.
Widget _skipSwap(
  Widget child,
  Animation<double> animation, {
  required bool reduced,
  required double outgoingEnd,
  required double incomingStart,
  Curve incomingCurve = Easing.standard,
  Widget Function(Widget child, double progress, bool outgoing)? decorate,
}) {
  return AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) {
      final outgoing =
          animation.status == AnimationStatus.reverse ||
          animation.status == AnimationStatus.dismissed;
      final elapsed = outgoing ? 1 - animation.value : animation.value;
      final progress = outgoing
          ? Interval(
              0,
              outgoingEnd,
              curve: reduced ? Curves.linear : Easing.standard,
            ).transform(elapsed)
          : Interval(
              incomingStart,
              1,
              curve: reduced ? Curves.linear : incomingCurve,
            ).transform(elapsed);
      final faded = Opacity(
        opacity: outgoing ? 1 - progress : progress,
        child: child,
      );
      return decorate == null || outgoing || reduced
          ? faded
          : decorate(faded, progress, outgoing);
    },
  );
}

/// Cover art: the old cover fades out over the first 90 ms, the new one fades
/// in and settles from 0.98 over the whole clock. Reduced: opacity only.
Widget _skipArtTransitionBuilder(
  Widget child,
  Animation<double> animation, {
  required bool reduced,
}) => _skipSwap(
  child,
  animation,
  reduced: reduced,
  outgoingEnd: 0.375,
  incomingStart: 0,
  incomingCurve: Easing.emphasizedDecelerate,
  decorate: (faded, progress, _) =>
      Transform.scale(scale: 0.98 + 0.02 * progress, child: faded),
);

/// Title block: the old text fades first, the new one follows and rises 8 px.
Widget _skipTitleTransitionBuilder(
  Widget child,
  Animation<double> animation, {
  required bool reduced,
}) => _skipSwap(
  child,
  animation,
  reduced: reduced,
  outgoingEnd: 0.4,
  incomingStart: 0.3,
  decorate: (faded, progress, _) =>
      Transform.translate(offset: Offset(0, 8 * (1 - progress)), child: faded),
);

/// Art <-> lyrics toggle: a crossfade in place on the same clock, no travel.
Widget _skipToggleTransitionBuilder(
  Widget child,
  Animation<double> animation, {
  required bool reduced,
}) => _skipSwap(
  child,
  animation,
  reduced: reduced,
  outgoingEnd: 0.4,
  incomingStart: 0.3,
);

Widget _coverArtSwitcherLayoutBuilder(
  Widget? currentChild,
  List<Widget> previousChildren,
) {
  return ClipRect(
    child: Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.hardEdge,
      children: <Widget>[
        ...previousChildren,
        ...?switch (currentChild) {
          null => null,
          final child => <Widget>[child],
        },
      ],
    ),
  );
}

final Map<String, Color> _nowPlayingTintColorCache = <String, Color>{};
final Map<String, Future<void>> _nowPlayingVisualPrewarmInflight =
    <String, Future<void>>{};

String? nowPlayingVisualCacheKeyFor({
  required Brightness brightness,
  String? coverArtId,
  String? artUrl,
}) {
  final trimmedCoverArtId = coverArtId?.trim() ?? '';
  if (trimmedCoverArtId.isNotEmpty) {
    return 'id:$trimmedCoverArtId|b:${brightness.name}';
  }
  final trimmedArtUrl = artUrl?.trim() ?? '';
  if (trimmedArtUrl.isNotEmpty) {
    return 'url:$trimmedArtUrl|b:${brightness.name}';
  }
  return null;
}

Color? nowPlayingCachedTintColor({
  required Brightness brightness,
  String? coverArtId,
  String? artUrl,
}) {
  final key = nowPlayingVisualCacheKeyFor(
    brightness: brightness,
    coverArtId: coverArtId,
    artUrl: artUrl,
  );
  if (key == null) {
    return null;
  }
  return _nowPlayingTintColorCache[key];
}

/// Seeds the tint cache so tests can show a tint without extracting one.
@visibleForTesting
void debugSeedNowPlayingTint({
  required Brightness brightness,
  required String coverArtId,
  required Color tint,
}) {
  final key = nowPlayingVisualCacheKeyFor(
    brightness: brightness,
    coverArtId: coverArtId,
  );
  if (key != null) _nowPlayingTintColorCache[key] = tint;
}

/// Empties the tint cache, so a test that seeded it leaves no tint behind.
@visibleForTesting
void debugClearNowPlayingTint() => _nowPlayingTintColorCache.clear();

ImageProvider<Object>? resolveNowPlayingImageProvider({
  required WidgetRef ref,
  String? coverArtId,
  String? artUrl,
  int size = 768,
}) {
  final cacheManager = ref.read(coverArtCacheManagerProvider);
  final trimmedCoverArtId = coverArtId?.trim() ?? '';
  if (trimmedCoverArtId.isNotEmpty) {
    final provider = coverArtImageProviderFor(
      coverArtId: trimmedCoverArtId,
      size: size,
      api: ref.read(subsonicApiProvider),
      cacheManager: cacheManager,
      permanentFile: ref
          .read(permanentArtworkStoreProvider)
          .loadedFileFor(trimmedCoverArtId),
    );
    return provider == null ? null : boundedDecode(provider);
  }

  final trimmedArtUrl = artUrl?.trim() ?? '';
  if (trimmedArtUrl.isEmpty) {
    return null;
  }
  // A plain art URL is radio now-playing art; the policy decides whether it
  // may load, and a refused one falls back to no image.
  final artUri = Uri.tryParse(trimmedArtUrl);
  if (artUri == null ||
      !integrationAllowsArtworkUri(
        ref.read(integrationPolicyProvider),
        artUri,
        serverHosts: ref.read(serverHostsProvider),
        feature: IntegrationFeature.radioNowPlaying,
      )) {
    return null;
  }
  return externalArtworkImageProvider(
    url: trimmedArtUrl,
    cacheManager: cacheManager,
    feature: IntegrationFeature.radioNowPlaying,
  );
}

Future<void> prewarmNowPlayingVisuals({
  required BuildContext context,
  required WidgetRef ref,
  required Brightness brightness,
  String? coverArtId,
  String? artUrl,
}) async {
  final cacheKey = nowPlayingVisualCacheKeyFor(
    brightness: brightness,
    coverArtId: coverArtId,
    artUrl: artUrl,
  );
  if (cacheKey == null) {
    return;
  }
  if (_nowPlayingTintColorCache.containsKey(cacheKey)) {
    return;
  }
  final inflight = _nowPlayingVisualPrewarmInflight[cacheKey];
  if (inflight != null) {
    await inflight;
    return;
  }

  Future<void> warmTask() async {
    final imageProvider = resolveNowPlayingImageProvider(
      ref: ref,
      coverArtId: coverArtId,
      artUrl: artUrl,
    );
    if (imageProvider == null) {
      return;
    }
    final trimmedCoverArtId = coverArtId?.trim() ?? '';
    final coverArtInterest = trimmedCoverArtId.isEmpty
        ? null
        : ref
              .read(coverArtLoadCoordinatorProvider)
              .trackInterest(
                coverArtImageCacheKey(trimmedCoverArtId, 768),
                CoverArtLoadPriority.background,
              );
    try {
      await precacheImage(imageProvider, context, onError: (_, _) {});
      final scheme = await artworkColorScheme(
        provider: imageProvider,
        brightness: brightness,
      );
      if (scheme != null) {
        _nowPlayingTintColorCache[cacheKey] = scheme.primary;
      }
    } on Object {
      // Best-effort warm path: ignore extraction failures.
    } finally {
      coverArtInterest?.dispose();
    }
  }

  final future = warmTask();

  _nowPlayingVisualPrewarmInflight[cacheKey] = future;
  try {
    await future;
  } finally {
    final pending = _nowPlayingVisualPrewarmInflight[cacheKey];
    if (identical(pending, future)) {
      final removed = _nowPlayingVisualPrewarmInflight.remove(cacheKey);
      if (removed != null) {
        // The task has already been awaited above.
      }
    }
  }
}

/// Sets Now Playing's Back handler. With [release], the handler is cleared
/// only while it is still [release]: a replaced instance disposes after the
/// new one registered its own.
typedef BackInterceptorSetter = void Function(
  bool Function()? handler, {
  bool Function()? release,
});

class NowPlayingScreen extends ConsumerStatefulWidget {
  const new({
    super.key,
    this.onCollapse,
    this.onShowQueue,
    this.wideEmbeddedMode = false,
    this.compactWideLandscapeMode = false,
    this.sheetProgress,
    this.artworkFailedKey,
    this.miniPlayerWindow = false,
    this.onBackInterceptorChanged,
    this.onCompactWideOverlayActiveChanged,
    this.onCompactWideQueueRequestChanged,
    this.onHostsQueueChanged,
    this.onHideQueue,
    this.innerDrag,
    this.desktopStage = false,
    this.initialShowLyrics = false,
    this.topBarTrailing = const <Widget>[],
    this.upNextHidden = false,
  });

  final VoidCallback? onCollapse;
  final VoidCallback? onShowQueue;
  final bool wideEmbeddedMode;

  /// The desktop Now Playing stage (N5a/N5b): renders the stored layout as
  /// Side by side, Backdrop, three columns or minimal (`desktopStageForm`), the
  /// chevron at the start, cast and [topBarTrailing] at the end, the volume in
  /// the action row and no drag-to-collapse.
  final bool desktopStage;

  /// Opens with the lyrics showing in the cover square (read once).
  final bool initialShowLyrics;

  /// Buttons after the cast entry at the end of the top bar.
  final List<Widget> topBarTrailing;

  /// Desktop stage: the Queue panel is shown, so the Up Next list hides.
  final bool upNextHidden;
  final bool compactWideLandscapeMode;

  /// The sheet's open progress (the shell's notifier). In compact wide the
  /// pane paints its own backdrop until this reaches 1, then hands over to the
  /// shell's full-screen layer; null keeps the pane's own backdrop.
  final ValueNotifier<double>? sheetProgress;

  /// Shared with the shell's backdrop (see [NowPlayingBackdrop]), so the pane
  /// learns of a cover that failed to load while the shell draws the backdrop.
  final ValueNotifier<String?>? artworkFailedKey;

  /// The desktop Mini Player window (only `_DesktopMiniPlayerSurface` sets it):
  /// the compact-wide page lays its transport on the seek bar's slot grid, ends
  /// the action row with the volume (a radio, with no action row, keeps the
  /// volume on its own row) and keeps its title clear of the window controls.
  final bool miniPlayerWindow;
  final BackInterceptorSetter? onBackInterceptorChanged;
  final ValueChanged<bool>? onCompactWideOverlayActiveChanged;
  final ValueChanged<VoidCallback?>? onCompactWideQueueRequestChanged;

  /// Told (after the frame) whether the phone body hosts the queue in its
  /// What's Next sheet. While true and Now Playing is open the shell leaves the
  /// queue to the sheet instead of mounting its 95% overlay.
  final ValueChanged<bool>? onHostsQueueChanged;

  /// Closes the queue the way the shell's Back does (haptic, focus restore),
  /// for the sheet's own gestures. Null falls back to hiding the route.
  final VoidCallback? onHideQueue;

  /// The expanded player's drag relay: the What's Next sheet takes an upward
  /// drag that starts on the controls (null: only the sheet's own peek drags).
  final PlayerSheetInnerDrag? innerDrag;

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  bool _shellDrawsBackdrop = false;

  /// The body's Back handler, kept so Escape follows the Back order (lyrics,
  /// the Up Next peek, then collapse) before it closes the player.
  bool Function()? _bodyBackInterceptor;

  void _trackBackInterceptor(
    bool Function()? interceptor, {
    bool Function()? release,
  }) {
    if (interceptor != null ||
        release == null ||
        _bodyBackInterceptor == release) {
      _bodyBackInterceptor = interceptor;
    }
    widget.onBackInterceptorChanged?.call(interceptor, release: release);
  }

  /// The stage is in lyrics mode (reported by the body after the frame).
  bool _stageLyricsOn = false;

  /// QU1 P2: how far the queue sheet has risen over the floating top bar, 0
  /// (clear of it) to 1 (the sheet reaches the screen's top). The sheet sets
  /// it; the bar fades out and leaves hit testing, semantics and focus.
  final _topBarFade = ValueNotifier<double>(0);

  /// The bar gives way to the sheet that covers it (any overlap at all: the
  /// bar paints above the sheet, so it must not keep taking its touches).
  Widget _fadingBar(Widget bar) => ValueListenableBuilder<double>(
    valueListenable: _topBarFade,
    child: bar,
    builder: (_, t, child) => IgnorePointer(
      ignoring: t > 0,
      child: ExcludeSemantics(
        excluding: t > 0,
        child: ExcludeFocus(
          excluding: t > 0,
          child: Opacity(opacity: 1 - t, child: child),
        ),
      ),
    ),
  );

  void _syncShellBackdrop() {
    final handedOff =
        widget.compactWideLandscapeMode &&
        (widget.sheetProgress?.value ?? 0) >= 1;
    if (handedOff != _shellDrawsBackdrop) {
      setState(() => _shellDrawsBackdrop = handedOff);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.sheetProgress?.addListener(_syncShellBackdrop);
    _shellDrawsBackdrop =
        widget.compactWideLandscapeMode &&
        (widget.sheetProgress?.value ?? 0) >= 1;
  }

  @override
  void didUpdateWidget(NowPlayingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sheetProgress != widget.sheetProgress) {
      oldWidget.sheetProgress?.removeListener(_syncShellBackdrop);
      widget.sheetProgress?.addListener(_syncShellBackdrop);
    }
    _shellDrawsBackdrop =
        widget.compactWideLandscapeMode &&
        (widget.sheetProgress?.value ?? 0) >= 1;
  }

  @override
  void dispose() {
    widget.sheetProgress?.removeListener(_syncShellBackdrop);
    _topBarFade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final effectiveWideMode =
        widget.wideEmbeddedMode || adaptiveContext.useDesktopShell;
    final transportPresentationFixture = ref.watch(
      transportMotionPresentationFixtureProvider,
    );
    final playback =
        transportPresentationFixture?.playback ??
        ref.watch<PlaybackSnapshot>(playerStateProvider);
    final currentSongId = playback.currentSongId;
    final songAsync = currentSongId == null
        ? const AsyncValue<SongsTableData?>.data(null)
        : ref.watch(songByIdProvider(currentSongId));
    final song = songAsync.asData?.value;
    final currentMediaItem = ref.watch(currentMediaItemProvider).asData?.value;
    final activeArtUrl = nowPlayingArtUrl(
      playback: playback,
      mediaItem: currentMediaItem,
    );
    final showCast = ref.watch(castingEnabledProvider);
    final castDeviceName = ref.watch(castActiveDeviceNameProvider);
    // "Playing on" only for a live session, not while connecting, reconnecting
    // or handing back.
    final castLive =
        castDeviceName != null &&
        ref.watch(
          castSessionProvider.select((s) => s.status == CastStatus.casting),
        );
    final layoutSetting = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.nowPlayingLayout ?? 'coverFirst',
      ),
    );
    // The Mini Player window and compact-wide landscape always render
    // Classic; the desktop stage renders the stored layout.
    final layout =
        widget.compactWideLandscapeMode ||
            (adaptiveContext.desktopRuntime && !widget.desktopStage)
        ? _NpLayout.classic
        : _NpLayout.parse(
            layoutSetting,
            phone: adaptiveContext.isPhoneFormFactor,
          );
    final mediaQuery = MediaQuery.of(context);
    final flutterView = View.maybeOf(context);
    final rawViewPaddingBottom = flutterView == null
        ? 0.0
        : flutterView.viewPadding.bottom / flutterView.devicePixelRatio;
    final androidBottomInsetFloor =
        Theme.of(context).platform == TargetPlatform.android ? 24.0 : 0.0;
    final inheritedBottomInset = math.max(
      mediaQuery.viewPadding.bottom,
      mediaQuery.padding.bottom,
    );
    // N0: the wide page is window-level (over the rail), so it takes the
    // bottom inset the shell pane's SafeArea used to supply (0 on desktop).
    final bottomSafeInset = effectiveWideMode
        ? mediaQuery.viewPadding.bottom
        : math.max(androidBottomInsetFloor, inheritedBottomInset);
    final resolvedBottomSafeInset = effectiveWideMode
        ? mediaQuery.viewPadding.bottom
        : math.max(
            bottomSafeInset,
            math.max(
              mediaQuery.systemGestureInsets.bottom,
              rawViewPaddingBottom,
            ),
          );

    // The portrait phone body (NowPlayingPhoneLayout): no wide host, below
    // the tablet width of `_resolveLayoutMode`.
    final phoneBody =
        !effectiveWideMode &&
        !widget.compactWideLandscapeMode &&
        !adaptiveContext.desktopRuntime &&
        // The body gets the width inside the SafeArea's side insets.
        MediaQuery.sizeOf(context).width -
                MediaQuery.paddingOf(context).horizontal <
            760;

    final lyricsStyle = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.lyricsModeStyle ?? 'coverStays',
      ),
    );
    // N4: lyrics mode on the touch tablet host where the side panel fits (the
    // window decides, so opening the panel keeps the mode).
    final touchLyricsMode =
        !adaptiveContext.desktopRuntime &&
        widget.wideEmbeddedMode &&
        !widget.compactWideLandscapeMode &&
        touchSidePanelFits(MediaQuery.sizeOf(context));
    final nowPlayingSurface = NowPlayingBackdrop(
      // Immersive lyrics mode shows the artwork, whatever the stored
      // Background says (which stays untouched).
      forceArtwork: _stageLyricsOn && lyricsStyle == 'immersive',
      // Fully expanded in compact wide, the shell's full-screen backdrop sits
      // behind the rail and pane, so the pane adds none (no seam at the rail
      // edge). While the sheet moves the pane stays opaque.
      drawsSurface: !_shellDrawsBackdrop,
      artworkFailedKey: widget.artworkFailedKey,
      hasActivePlayback: playback.hasActivePlayback,
      coverArtId: playback.isRadioMode ? null : song?.coverArt,
      coverArtRevision: song?.coverArtRevision ?? 0,
      artUrl: activeArtUrl,
      // In compact-wide mode the overlay panels must cover the full
      // Material area including any safe-area insets, so we skip the
      // outer SafeArea here.  The body's compactPlayerPage applies the
      // insets itself via MediaQuery.paddingOf so content stays clear of
      // camera cutouts and the status bar.
      child: Builder(
        builder: (context) {
          Widget buildBody({
            NowPlayingCoverFirstGeometry? coverFirst,
            double topBarExtent = 0,
          }) => _NowPlayingBody(
            layout: layout,
            bottomInset: resolvedBottomSafeInset,
            topBarExtent: topBarExtent,
            topBarFade: topBarExtent > 0 ? _topBarFade : null,
            coverFirstGeometry: coverFirst,
            playback: playback,
            song: playback.isRadioMode ? null : song,
            diagnosticsTransportCue: transportPresentationFixture?.cue,
            wideEmbeddedMode:
                widget.compactWideLandscapeMode || effectiveWideMode,
            compactWideLandscapeMode: widget.compactWideLandscapeMode,
            miniPlayerWindow: widget.miniPlayerWindow,
            onCollapse: widget.onCollapse,
            onShowQueue: widget.onShowQueue,
            onBackInterceptorChanged: _trackBackInterceptor,
            onCompactWideOverlayActiveChanged:
                widget.onCompactWideOverlayActiveChanged,
            onCompactWideQueueRequestChanged:
                widget.onCompactWideQueueRequestChanged,
            onHostsQueueChanged: widget.onHostsQueueChanged,
            innerDrag: widget.innerDrag,
            onHideQueue: widget.onHideQueue,
            desktopStage: widget.desktopStage,
            touchLyricsMode: touchLyricsMode,
            initialShowLyrics: widget.initialShowLyrics,
            upNextHidden: widget.upNextHidden,
            lyricsStyle: lyricsStyle,
            onStageLyricsChanged: (on) {
              if (mounted && on != _stageLyricsOn) {
                setState(() => _stageLyricsOn = on);
              }
            },
          );

          final platform = Theme.of(context).platform;
          // Touch platforms normally close via the sheet's drag handle, but an
          // embedded pane (rail shell) has no sheet, so it needs the button.
          final embeddedWithoutSheet =
              widget.wideEmbeddedMode && !widget.compactWideLandscapeMode;
          // N2a: on the rail host the chevron moves to the start (music-app
          // convention), the cast entry sits at the end of the top bar.
          final chevronAtStart =
              embeddedWithoutSheet &&
              (!adaptiveContext.desktopRuntime || widget.desktopStage);

          // QU1 P2: a portrait phone body hosts the queue sheet, which at full
          // owns the screen's top edge: the body runs full-bleed (a hit test
          // stops at its parent's bounds, so a sheet bled upward by paint
          // alone would lose touches there) and the top bar floats over it.
          final hostsSheet =
              phoneBody &&
              !playback.isRadioMode &&
              !widget.desktopStage &&
              !widget.miniPlayerWindow;
          final safeTop = MediaQuery.paddingOf(context).top;
          // Songs have cast in the action row; lyrics mode has none in its
          // strip, and no art under the bar.
          final coverFirstCast =
              showCast && (playback.isRadioMode || _stageLyricsOn);
          final coverFirstPill =
              phoneBody && !playback.isRadioMode && !_stageLyricsOn && castLive;
          // Just the Music keeps cast in the bottom row, except in lyrics mode
          // (its strip has no cast) and on the desktop stage, where it leads
          // the top-right buttons. Phone songs have cast in the action row.
          final classicCast =
              showCast &&
              (layout != _NpLayout.justTheMusic ||
                  _stageLyricsOn ||
                  widget.desktopStage) &&
              !(phoneBody && !playback.isRadioMode);
          final classicPill = phoneBody && !playback.isRadioMode && castLive;
          final classicBarHeight = _NowPlayingTopBar.heightFor(
            showCast: classicCast,
            showPill: classicPill,
            chevronAtStart: chevronAtStart,
            hasTrailing: widget.topBarTrailing.isNotEmpty,
          );
          // A sheet that left while the bar was hidden does not strand it.
          if (!hostsSheet && _topBarFade.value != 0) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _topBarFade.value = 0;
            });
          }

          final surface = widget.compactWideLandscapeMode
              ? buildBody()
              : layout == _NpLayout.coverFirst && !widget.desktopStage
              // Cover First: the body draws under the status bar and the top
              // bar floats over the art. The geometry is computed once, from
              // the body's size, and shared with the body.
              ? LayoutBuilder(
                  builder: (context, c) {
                    final g = nowPlayingCoverFirstGeometry(
                      Size(
                        c.maxWidth,
                        math.max(c.maxHeight - resolvedBottomSafeInset, 0),
                      ),
                    );
                    return Stack(
                      children: <Widget>[
                        Positioned.fill(
                          child: Padding(
                            padding: EdgeInsets.only(
                              bottom: resolvedBottomSafeInset,
                            ),
                            child: buildBody(
                              coverFirst: g,
                              topBarExtent: hostsSheet
                                  ? safeTop +
                                        _NowPlayingTopBar.heightFor(
                                          showCast: coverFirstCast,
                                          showPill: coverFirstPill,
                                          chevronAtStart: chevronAtStart,
                                          hasTrailing: false,
                                        )
                                  : 0,
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: _fadingBar(
                            SafeArea(
                              bottom: false,
                              child: _NowPlayingTopBar(
                                showCast: coverFirstCast,
                                showPill: coverFirstPill,
                                chevronAtStart: chevronAtStart,
                                onArt: !_stageLyricsOn,
                                castOnArt: !g.side && !_stageLyricsOn,
                                handleOverStartHalf: g.side,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                )
              : hostsSheet
              // Classic, Just the Music and Up Next take the same structure:
              // the column keeps its constraints (the body shifts it down by
              // the bar's extent), the sheet spans the full-bleed body.
              ? Stack(
                  children: <Widget>[
                    Positioned.fill(
                      // The side insets the old SafeArea took (the body's mode
                      // follows the width inside them, as `phoneBody` does).
                      child: SafeArea(
                        top: false,
                        bottom: false,
                        child: Padding(
                          padding: EdgeInsets.only(
                            bottom: resolvedBottomSafeInset,
                          ),
                          child: buildBody(
                            topBarExtent: safeTop + classicBarHeight,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: _fadingBar(
                        SafeArea(
                          bottom: false,
                          child: _NowPlayingTopBar(
                            showCast: classicCast,
                            showPill: classicPill,
                            chevronAtStart: chevronAtStart,
                            showHandle: !widget.desktopStage,
                            trailing: widget.topBarTrailing,
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: resolvedBottomSafeInset),
                    child: Column(
                      children: <Widget>[
                        if (!adaptiveContext.desktopRuntime ||
                            widget.desktopStage)
                          _NowPlayingTopBar(
                            showCast: classicCast,
                            showPill: classicPill,
                            chevronAtStart: chevronAtStart,
                            showHandle: !widget.desktopStage,
                            trailing: widget.topBarTrailing,
                          ),
                        Expanded(child: buildBody()),
                      ],
                    ),
                  ),
                );

          final showCollapseButton =
              widget.onCollapse != null &&
              (embeddedWithoutSheet ||
                  (platform != TargetPlatform.android &&
                      platform != TargetPlatform.iOS));

          if (!showCollapseButton) {
            return surface;
          }

          return Stack(
            children: <Widget>[
              Positioned.fill(child: surface),
              PositionedDirectional(
                top: 6,
                start: chevronAtStart ? 8 : null,
                end: chevronAtStart ? null : 8,
                child: SafeArea(
                  bottom: false,
                  child: _NowPlayingCollapseButton(
                    onPressed: widget.onCollapse!,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );

    if (widget.onCollapse == null) {
      return nowPlayingSurface;
    }

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (intent) {
              AppLogger.debug(
                '[ACP_INPUT] nowPlaying escape dismissed via local shortcut',
              );
              // Back's order: the queue, then lyrics / the peek, then collapse.
              if (ref.read(queueOverlayVisibleProvider)) {
                (widget.onHideQueue ??
                    ref.read(playerOverlayStackProvider.notifier).hideQueue)();
                return null;
              }
              if (_bodyBackInterceptor?.call() ?? false) return null;
              widget.onCollapse!.call();
              return null;
            },
          ),
        },
        child: nowPlayingSurface,
      ),
    );
  }
}

/// LY1: the room between the lyrics band and the title block below it.
const double _lyricsBandGap = 12;

/// The strip above the Now Playing body: the drag handle, the cast entry at
/// the end and (on the rail host) room for the chevron at the start. It is
/// only as tall as the handle unless one of them needs the room.
class _NowPlayingTopBar extends StatelessWidget {
  const new({
    required this.showCast,
    required this.chevronAtStart,
    this.showPill = false,
    this.onArt = false,
    this.castOnArt = false,
    this.handleOverStartHalf = false,
    this.showHandle = true,
    this.trailing = const <Widget>[],
  });

  final bool showCast;
  final bool chevronAtStart;

  /// The phone's "Playing on {device}" pill under the handle.
  final bool showPill;

  /// Cover First: the bar floats over the art, so the handle is white.
  final bool onArt;

  /// The cast glyph sits over the art (not over the controls half).
  final bool castOnArt;

  /// Tablet side form: the handle is centred over the cover (start) half.
  final bool handleOverStartHalf;

  /// False on the desktop stage (no sheet to drag).
  final bool showHandle;

  /// Buttons after the cast entry (the stage's panel and Mini Player).
  final List<Widget> trailing;

  /// The bar's height: only as tall as the handle unless an entry needs room.
  static double heightFor({
    required bool showCast,
    required bool showPill,
    required bool chevronAtStart,
    required bool hasTrailing,
  }) => showCast || showPill || chevronAtStart || hasTrailing ? 56 : 18;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: heightFor(
      showCast: showCast,
      showPill: showPill,
      chevronAtStart: chevronAtStart,
      hasTrailing: trailing.isNotEmpty,
    ),
    child: LayoutBuilder(
      builder: (context, box) => Stack(
        children: <Widget>[
          if (showHandle)
            Align(
              alignment: handleOverStartHalf
                  ? AlignmentDirectional.topStart
                  : Alignment.topCenter,
              child: handleOverStartHalf
                  ? SizedBox(
                      width: box.maxWidth / 2,
                      child: _NowPlayingHandle(onArt: onArt, hug: showPill),
                    )
                  : _NowPlayingHandle(onArt: onArt, hug: showPill),
            ),
          if (showPill)
            const Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: CastPlayingPill(),
              ),
            ),
          if (trailing.isNotEmpty)
            PositionedDirectional(
              top: 4,
              end: 8,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (showCast) NowPlayingCastAction(onArt: castOnArt),
                  ...trailing,
                ],
              ),
            )
          else if (showCast)
            PositionedDirectional(
              top: 4,
              end: 8,
              // Never crosses the drag handle: half the width, less the end
              // inset, the handle's half (18) and an 8 dp gap.
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(0, box.maxWidth / 2 - 8 - 18 - 8),
                ),
                child: NowPlayingCastAction(onArt: castOnArt),
              ),
            ),
        ],
      ),
    ),
  );
}

class _NowPlayingHandle extends StatelessWidget {
  const new({this.onArt = false, this.hug = false});

  final bool onArt;

  /// The handle hugs the top (a pill sits below it) instead of centring.
  final bool hug;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Above the pill the handle sits higher: a 1.3x pill grows to its top.
      padding: EdgeInsets.only(top: hug ? 4 : 8, bottom: 6),
      // Over the art the handle hugs the top; Classic keeps its centring.
      child: Center(
        heightFactor: onArt || hug ? 1 : null,
        child: Container(
          key: const ValueKey('nowPlayingHandle'),
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: onArt
                ? Colors.white.withValues(alpha: 0.88)
                : Theme.of(context).colorScheme.onSurfaceVariant
                      .withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

class _NowPlayingCollapseButton extends StatelessWidget {
  const new({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      key: const Key('nowPlayingCloseButton'),
      style: NavisColorStyleData.tonalStyleOf(context, circular: true),
      tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
      onPressed: onPressed,
      icon: const Icon(Icons.keyboard_arrow_down_rounded),
    );
  }
}

void _showNowPlayingSettingsSheet(
  BuildContext context,
  WidgetRef ref,
  SongsTableData? song, {
  required BuildContext anchorContext,
  required ValueNotifier<bool> transportQuickActionsShown,
  bool quickToggles = false,
  String? fullscreenLyricsSongId,
  String? fullscreenLyricsTitle,
}) {
  // Phones have system volume, buttons and per-app volume; only desktop keeps
  // an in-app volume control.
  final showVolume = resolveAdaptiveContextFor(context).desktopRuntime;
  final l10n = AppLocalizations.of(context)!;
  final action = showNavisModalSheet<_SettingsSheetAction>(
    context: context,
    // Wide touch and desktop: a popover on the Settings button, 320 wide on
    // desktop and 480 on touch. Phones keep the sheet below.
    anchorContext: anchorContext,
    popoverWidth: showVolume ? 320 : 480,
    // The bottom sheet names its own route; the popover needs the label.
    popoverSemanticsLabel: l10n.settingsTitle,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    // Sized to its content, capped at 92% of the screen height; longer content
    // scrolls inside the cap.
    // Keeps the theme's width cap (M3 default 640) on wide windows.
    constraints:
        (Theme.of(context).bottomSheetTheme.constraints ??
                const BoxConstraints(maxWidth: 640))
            .copyWith(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
    builder: (sheetContext) => Consumer(
      builder: (hostContext, sheetRef, _) {
        // A phone has system volume, but while casting that moves the phone's
        // own level, not the receiver's: the sheet carries the receiver's
        // slider then.
        final castDevice = sheetRef.watch(castActiveDeviceNameProvider);
        final showVolumeRow = showVolume || castDevice != null;
        final sheetVolume = showVolumeRow
            ? sheetRef.watch(playbackVolumeProvider)
            : 1.0;
        return ValueListenableBuilder<bool>(
          valueListenable: transportQuickActionsShown,
          builder: (_, quickActionsShown, _) => SafeArea(
            top: false,
            child: ListView(
              key: const ValueKey<String>('nowPlayingSettingsSheet'),
              shrinkWrap: true,
              // Content that fits has no scroll extent, so the default physics
              // refuse the drag and a body drag dismisses the sheet. Physics that
              // always scroll (AlwaysScrollableScrollPhysics) would break that.
              primary: false,
              padding: const EdgeInsets.only(bottom: 12),
              children: <Widget>[
                if (showVolumeRow) ...<Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: CastVolumeBuilder(
                      volume: sheetVolume,
                      onChanged: (v) => unawaited(
                        sheetRef
                            .read(playbackVolumeProvider.notifier)
                            .setVolume(v),
                      ),
                      onChangeEnd: (v) => unawaited(
                        sheetRef
                            .read(playbackVolumeProvider.notifier)
                            .setVolume(v, persistImmediately: true),
                      ),
                      // The sheet has no mute button.
                      onMuteToggle: () {},
                      builder: (context, volume) {
                        final slider = NavisSlider(
                          value: volume.volume,
                          min: 0,
                          max: 1,
                          onChanged: volume.enabled ? volume.onChanged : null,
                          onChangeEnd: volume.enabled
                              ? volume.onChangeEnd
                              : null,
                        );
                        final reason = volume.disabledReason;
                        // While casting the header carries the %, so the slider
                        // row stays bare.
                        final castHeader = !showVolume && castDevice != null;
                        final row = Row(
                          children: <Widget>[
                            Icon(
                              volume.volume <= 0.01
                                  ? Icons.volume_off_rounded
                                  : volume.volume < 0.5
                                  ? Icons.volume_down_rounded
                                  : Icons.volume_up_rounded,
                              size: 22,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: slider),
                            if (!castHeader)
                              _VolumePercentLabel(volume: volume.volume),
                          ],
                        );
                        if (reason == null && !castHeader) return row;
                        // Touch users have no tooltip: say why it is fixed.
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            if (castHeader)
                              // One label: cast icon + device name, % trailing.
                              Row(
                                key: const ValueKey<String>(
                                  'nowPlayingSheetCastVolume',
                                ),
                                children: <Widget>[
                                  Icon(
                                    Icons.cast_connected,
                                    size: 24,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      castDevice,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurface,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  _VolumePercentLabel(volume: volume.volume),
                                ],
                              ),
                            row,
                            if (reason != null)
                              Padding(
                                // Under the slider: 24 dp icon + 8 dp gap.
                                padding: const EdgeInsetsDirectional.only(
                                  start: 32,
                                ),
                                child: Text(
                                  reason,
                                  key: const ValueKey<String>(
                                    'nowPlayingSheetVolumeReason',
                                  ),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                  const Divider(height: 1, indent: 16, endIndent: 16),
                ],
                if (quickToggles)
                  _NowPlayingQuickToggles(
                    actionRef: ref,
                    onOpenEqualizer: () =>
                        Navigator.of(sheetContext)
                            .pop(_SettingsSheetAction.equalizerQuick),
                    onOpenSpeedPitch: () =>
                        Navigator.of(sheetContext)
                            .pop(_SettingsSheetAction.speedPitch),
                  ),
                ..._nowPlayingSettingsItems(
                  context,
                  sheetRef,
                  buildContext: hostContext,
                  actionRef: ref,
                  showSound: !quickActionsShown && !quickToggles,
                  song: song,
                  // The Speed & Pitch sheet opens once this one has closed,
                  // so two sheets never animate at the same time.
                  onOpenSpeedPitch: (_) =>
                      Navigator.of(sheetContext)
                          .pop(_SettingsSheetAction.speedPitch),
                  onOpenEqualizerFullPage: () =>
                      Navigator.of(sheetContext)
                          .pop(_SettingsSheetAction.openEqualizer),
                  equalizerCardPadding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  dimRemoteRatingTile: false,
                  onOpenFullscreenLyrics:
                      fullscreenLyricsSongId != null &&
                          fullscreenLyricsTitle != null
                      ? () {
                          Navigator.of(sheetContext).pop();
                          unawaited(
                            _openFullscreenLyricsRoute(
                              context,
                              fullscreenLyricsSongId,
                              fullscreenLyricsTitle,
                            ),
                          );
                        }
                      : null,
                  beforeNavigate: () => Navigator.of(sheetContext).pop(),
                  beforeAction: () => Navigator.of(sheetContext).pop(),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  unawaited(
    action.then((value) {
      if (!context.mounted) return;
      // Follow-up panels anchor to the Settings button while it is still there.
      final panelAnchor = anchorContext.mounted ? anchorContext : context;
      switch (value) {
        case _SettingsSheetAction.speedPitch:
          unawaited(showPlaybackAdjustmentQuickPanel(panelAnchor));
        case _SettingsSheetAction.openEqualizer:
          NavService.openEqualizer(context, ref);
        case _SettingsSheetAction.equalizerQuick:
          unawaited(showEqualizerQuickPanel(panelAnchor));
        case null:
          break;
      }
    }),
  );
}

/// Follow-up actions the settings sheet hands back once it has closed.
enum _SettingsSheetAction { speedPitch, openEqualizer, equalizerQuick }

/// The settings sheet's volume level. Its slot is as wide as the widest
/// value ("100%") at the current text size, so the level stays on one line
/// and the slider beside it does not move as the volume changes.
class _VolumePercentLabel extends StatelessWidget {
  const new({required this.volume});

  final double volume;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final format = NumberFormat.percentPattern(
      Localizations.localeOf(context).toString(),
    );
    final widest = TextPainter(
      text: TextSpan(text: format.format(1), style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = math.max(40, widest.width.ceilToDouble()).toDouble();
    widest.dispose();
    return SizedBox(
      width: width,
      child: Text(
        format.format(volume),
        style: style,
        textAlign: TextAlign.end,
        maxLines: 1,
        softWrap: false,
      ),
    );
  }
}

class _NowPlayingSoundSectionLabel extends StatelessWidget {
  const new({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

Future<void> _openFullscreenLyricsRoute(
  BuildContext context,
  String songId,
  String title,
) {
  return Navigator.of(context, rootNavigator: true).push(
    _ReducedMotionPageRoute<void>(
      reduceMotion: MotionPolicy.of(context).reduceMotion,
      builder: (_) => _FullscreenLyricsPage(songId: songId, title: title),
    ),
  );
}

/// [MaterialPageRoute] that opens and closes at once under Reduce Motion,
/// which Flutter's platform page transitions ignore. Read at push time, like
/// `_IosRoute` in `app_router.dart` (whose durations it copies).
class _ReducedMotionPageRoute<T> extends MaterialPageRoute<T> {
  new({required super.builder, required this.reduceMotion});

  final bool reduceMotion;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : super.reverseTransitionDuration;
}

class _NowPlayingEmbeddedVolumeControl extends ConsumerWidget {
  const new({this.iconOnly = false});

  /// Just the mute button (a 40 px target), for the narrow lyrics strip.
  final bool iconOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final volume = ref.watch(playbackVolumeProvider);
    final notifier = ref.read(playbackVolumeProvider.notifier);
    void onMuteToggle() => unawaited(notifier.toggleMute());
    void onChanged(double value) => unawaited(notifier.setVolume(value));
    void onChangeEnd(double value) =>
        unawaited(notifier.setVolume(value, persistImmediately: true));
    if (iconOnly) {
      return CastVolumeBuilder(
        volume: volume,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
        onMuteToggle: onMuteToggle,
        builder: (context, view) => IconButton(
          key: const ValueKey<String>('desktopMiniPlayerVolumeSlider'),
          tooltip: !view.enabled && view.disabledReason != null
              ? view.disabledReason
              : view.volume <= 0.001
              ? l10n.playbackUnmuteTooltip
              : l10n.playbackMuteTooltip,
          onPressed: view.enabled ? view.onMuteToggle : null,
          icon: Icon(
            DesktopVolumeSlider.iconFor(view.volume),
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return SizedBox(
      key: const ValueKey<String>('desktopMiniPlayerVolumeSlider'),
      height: 44,
      child: CastAwareVolumeSlider(
        volume: volume,
        compact: true,
        expanded: true,
        semanticLabel: l10n.playbackVolumeSemanticLabel,
        muteTooltip: l10n.playbackMuteTooltip,
        unmuteTooltip: l10n.playbackUnmuteTooltip,
        onMuteToggle: onMuteToggle,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    );
  }
}

class _NowPlayingBody extends ConsumerStatefulWidget {
  const new({
    required this.layout,
    this.bottomInset = 0,
    this.topBarExtent = 0,
    this.topBarFade,
    this.coverFirstGeometry,
    required this.playback,
    this.song,
    this.diagnosticsTransportCue,
    this.wideEmbeddedMode = false,
    this.compactWideLandscapeMode = false,
    this.miniPlayerWindow = false,
    this.onCollapse,
    this.onShowQueue,
    this.onBackInterceptorChanged,
    this.onCompactWideOverlayActiveChanged,
    this.onCompactWideQueueRequestChanged,
    this.onHostsQueueChanged,
    this.onHideQueue,
    this.innerDrag,
    this.desktopStage = false,
    this.touchLyricsMode = false,
    this.initialShowLyrics = false,
    this.upNextHidden = false,
    this.lyricsStyle = 'coverStays',
    this.onStageLyricsChanged,
  });

  final _NpLayout layout;
  final bool desktopStage;

  /// N4: the touch tablet window can show lyrics mode (the screen decides from
  /// the window, so the Queue panel narrowing the body does not turn it off).
  final bool touchLyricsMode;

  /// The stored Lyrics Style (`coverStays` or `immersive`); the stage reads it.
  final String lyricsStyle;

  /// Told after the frame when the stage enters or leaves lyrics mode.
  final ValueChanged<bool>? onStageLyricsChanged;
  final bool upNextHidden;
  final bool initialShowLyrics;

  /// The bottom safe inset the surface pads the body with; the Up Next panel
  /// paints under it.
  final double bottomInset;

  /// QU1 P2: the status bar plus the floating top bar, when this body hosts the
  /// queue sheet full-bleed (0 otherwise). Classic, Just the Music and Up Next
  /// start their column below it (their constraints stay what the SafeArea and
  /// bar gave them); Cover First already draws under it. The sheet fades the
  /// bar through [topBarFade] as it covers it.
  final double topBarExtent;
  final ValueNotifier<double>? topBarFade;

  /// Set with [_NpLayout.coverFirst]: the geometry the screen computed once
  /// from this body's size.
  final NowPlayingCoverFirstGeometry? coverFirstGeometry;
  final PlaybackSnapshot playback;
  final SongsTableData? song;
  final TransportVisualCue? diagnosticsTransportCue;
  final bool wideEmbeddedMode;
  final bool compactWideLandscapeMode;
  final bool miniPlayerWindow;
  final VoidCallback? onCollapse;

  /// The host's queue opener (the shell's touch Queue panel, which also picks
  /// its Queue tab). Classic's Queue button and swipe-up use it; null opens the
  /// shell's queue overlay directly.
  final VoidCallback? onShowQueue;
  final BackInterceptorSetter? onBackInterceptorChanged;
  final ValueChanged<bool>? onCompactWideOverlayActiveChanged;
  final ValueChanged<VoidCallback?>? onCompactWideQueueRequestChanged;
  final ValueChanged<bool>? onHostsQueueChanged;
  final PlayerSheetInnerDrag? innerDrag;
  final VoidCallback? onHideQueue;

  @override
  ConsumerState<_NowPlayingBody> createState() => _NowPlayingBodyState();
}

class _NowPlayingBodyState extends ConsumerState<_NowPlayingBody>
    with TickerProviderStateMixin {
  /// The focus that opened the queue sheet when no shell hosts it (previews).
  FocusNode? _fallbackQueueReturnFocus;

  _WideNowPlayingPanel _widePanel = _WideNowPlayingPanel.none;
  bool _isCompactWidePanelDismissing = false;
  bool _showLyrics = false;
  bool _stageLyricsReported = false;

  /// Whether the transport row shows its EQ and Speed buttons. The settings
  /// sheet and panel list those controls only while it does not; unknown
  /// counts as not shown.
  final _transportQuickActionsShown = ValueNotifier<bool>(false);

  /// The transport's outer buttons' distance from the centre axis, for the
  /// phone action row's grid.
  final _transportOuterHalfSpan = ValueNotifier<double?>(null);
  bool? _lastReportedCompactWideOverlayActive;
  String? _lastPrefetchedNextSongId;
  final ScrollController _embeddedQueueScrollController = ScrollController();
  static const double _wideSwipeDismissDistance = 72;
  static const double _wideSwipeQueueDistance = 96;
  double _wideSwipeDistance = 0;
  bool _handledWideSwipe = false;
  int _lastHandledTransportVisualCueToken = 0;
  Timer? _trackNavigationFeedbackResetTimer;
  late final AnimationController _artSwipeController;
  late final AnimationController _trackNavigationFeedbackController;
  _TrackNavigationFeedback? _trackNavigationFeedback;

  /// NPW1 P3a: the What's Next sheet (Back from its half stop asks it) and
  /// how far the rest block has given way to the half header (0..1).
  final _upNextSheetKey = GlobalKey<NowPlayingQueueSheetState>();

  /// The transport and the action row: their bounding box is where a pull-up
  /// starts the Up Next sheet.
  final _transportKey = GlobalKey(debugLabel: 'nowPlayingTransport');
  final _actionsKey = GlobalKey(debugLabel: 'nowPlayingActions');
  final _seekKey = GlobalKey(debugLabel: 'nowPlayingSeek');
  // The block a pull raises the Up Next sheet from (Cover First, Just the Music).
  final _controlsKey = GlobalKey(debugLabel: 'nowPlayingControls');
  final _titleKey = GlobalKey(debugLabel: 'nowPlayingTitle');
  final _halfFade = ValueNotifier<double>(0);

  bool _dismissInternalOverlaysIfVisible() {
    if (_widePanel != _WideNowPlayingPanel.none) {
      _dismissCompactWidePanel();
      return true;
    }
    // Stage lyrics mode only counts while it is on screen (not after the
    // playback ended or for a radio).
    if (_showLyrics && (!widget.desktopStage || _stageLyricsReported)) {
      // Inline lyrics replace the artwork; back returns to it before the
      // player collapses.
      setState(() => _showLyrics = false);
      return true;
    }
    // Back from the half stop returns to the peek before the player closes.
    if (_upNextSheetKey.currentState?.collapseHalf() ?? false) return true;
    return false;
  }

  void _publishBackInterceptor() {
    widget.onBackInterceptorChanged?.call(_dismissInternalOverlaysIfVisible);
  }

  bool get _compactWideOverlayActive {
    return widget.compactWideLandscapeMode &&
        _widePanel != _WideNowPlayingPanel.none;
  }

  void _publishCompactWideOverlayActiveState({bool defer = false}) {
    final active = _compactWideOverlayActive;
    if (_lastReportedCompactWideOverlayActive == active) {
      return;
    }
    _lastReportedCompactWideOverlayActive = active;
    if (defer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        widget.onCompactWideOverlayActiveChanged?.call(active);
      });
      return;
    }
    widget.onCompactWideOverlayActiveChanged?.call(active);
  }

  void _publishCompactWideQueueRequest() {
    widget.onCompactWideQueueRequestChanged?.call(
      widget.compactWideLandscapeMode ? _showQueuePanel : null,
    );
  }

  void _updateWideOverlayState(VoidCallback update) {
    setState(update);
    _publishCompactWideOverlayActiveState();
  }

  @override
  void initState() {
    super.initState();
    // Radio never shows lyrics mode, so it does not queue one for later.
    _showLyrics = widget.initialShowLyrics && !widget.playback.isRadioMode;
    _artSwipeController = AnimationController(
      vsync: this,
      lowerBound: -1,
      upperBound: 1,
      value: 0,
      duration: const Duration(milliseconds: 170),
    );
    _trackNavigationFeedbackController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );
    _publishBackInterceptor();
    _publishCompactWideOverlayActiveState(defer: true);
    _publishCompactWideQueueRequest();
  }

  @override
  void didUpdateWidget(covariant _NowPlayingBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onBackInterceptorChanged != widget.onBackInterceptorChanged) {
      _publishBackInterceptor();
    }
    if (oldWidget.compactWideLandscapeMode != widget.compactWideLandscapeMode ||
        oldWidget.onCompactWideOverlayActiveChanged !=
            widget.onCompactWideOverlayActiveChanged) {
      _publishCompactWideOverlayActiveState(defer: true);
    }
    if (oldWidget.compactWideLandscapeMode != widget.compactWideLandscapeMode ||
        oldWidget.onCompactWideQueueRequestChanged !=
            widget.onCompactWideQueueRequestChanged) {
      _publishCompactWideQueueRequest();
    }
    // Lyrics mode does not come back when songs resume after a station.
    if (widget.playback.isRadioMode && !oldWidget.playback.isRadioMode) {
      _showLyrics = false;
    }
    // Nor after the playback ends: the next song starts at rest.
    if (widget.playback.currentSongId == null &&
        oldWidget.playback.currentSongId != null) {
      _showLyrics = false;
    }
    final cue = widget.diagnosticsTransportCue;
    if (cue != null && cue.token != oldWidget.diagnosticsTransportCue?.token) {
      _handleTransportVisualCue(cue);
    }
  }

  @override
  void dispose() {
    final onStageLyricsChanged = widget.onStageLyricsChanged;
    if (_stageLyricsReported && onStageLyricsChanged != null) {
      // The owner's flag must not outlive the body that set it.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => onStageLyricsChanged(false),
      );
    }
    _trackNavigationFeedbackResetTimer?.cancel();
    _artSwipeController.dispose();
    _trackNavigationFeedbackController.dispose();
    widget.onBackInterceptorChanged?.call(
      null,
      release: _dismissInternalOverlaysIfVisible,
    );
    widget.onCompactWideOverlayActiveChanged?.call(false);
    widget.onCompactWideQueueRequestChanged?.call(null);
    _embeddedQueueScrollController.dispose();
    _halfFade.dispose();
    _transportQuickActionsShown.dispose();
    _transportOuterHalfSpan.dispose();
    super.dispose();
  }

  void _handleTransportVisualCue(TransportVisualCue cue) {
    if (cue.token <= _lastHandledTransportVisualCueToken) {
      return;
    }
    _lastHandledTransportVisualCueToken = cue.token;
    switch (cue.intent) {
      case TransportVisualIntent.next || TransportVisualIntent.previous:
        // Skips ride the track clock on the song change itself; no cue state.
        break;
      case TransportVisualIntent.restartCurrent:
        _showTrackNavigationFeedback(_TrackNavigationFeedback.restartCurrent);
      case TransportVisualIntent.unavailableNext:
        _showTrackNavigationFeedback(_TrackNavigationFeedback.unavailableNext);
      case TransportVisualIntent.unavailablePrevious:
        _showTrackNavigationFeedback(
          _TrackNavigationFeedback.unavailablePrevious,
        );
    }
  }

  _NowPlayingLayoutMode _resolveLayoutMode(
    BoxConstraints constraints,
    TextScaler textScaler,
  ) {
    final width = constraints.maxWidth;
    // The split column scrolls its transport below the fold on a short window.
    // Measured (constraint height, any inset): Pause fits from ~641 px at
    // 1.0x, ~659 at 1.05x and ~675 at 1.1x; the scaled 600 px plus 45 covers
    // them and keeps the 951x669 unfolded Duo (648 px under a 21 px inset)
    // split.
    final splitFitsHeight = constraints.maxHeight >= textScaler.scale(600) + 45;
    if (width >= 920 && splitFitsHeight) {
      return _NowPlayingLayoutMode.split;
    }
    if (width >= 760) {
      return _NowPlayingLayoutMode.standard;
    }
    return _NowPlayingLayoutMode.compact;
  }

  _NowPlayingSplitMetrics? _resolveSplitMetrics(BoxConstraints constraints) {
    final sidePadding = widget.wideEmbeddedMode ? 14.0 : 16.0;
    final contentWidth = constraints.maxWidth - (sidePadding * 2);
    final contentHeight = constraints.maxHeight;
    if (contentWidth < 790) {
      return null;
    }

    final gap = (contentWidth * 0.014).clamp(14.0, 20.0);
    const paneInnerPadding = 18.0;
    final usableArtHeight =
        contentHeight - (widget.wideEmbeddedMode ? 40.0 : 52.0);

    var leftPaneWidth = (contentWidth * (widget.wideEmbeddedMode ? 0.54 : 0.56))
        .clamp(400.0, contentWidth * 0.66);
    var rightPaneWidth = contentWidth - leftPaneWidth - gap;

    if (rightPaneWidth < 360) {
      rightPaneWidth = 360;
      leftPaneWidth = contentWidth - rightPaneWidth - gap;
    }
    if (rightPaneWidth > 560) {
      rightPaneWidth = 560;
      leftPaneWidth = contentWidth - rightPaneWidth - gap;
    }
    if (leftPaneWidth < 360 || rightPaneWidth < 320) {
      return null;
    }

    final artWidthBound = leftPaneWidth - (paneInnerPadding * 2);
    final artSize = math
        .min(artWidthBound, usableArtHeight)
        .clamp(260.0, 760.0);

    return _NowPlayingSplitMetrics(
      outerPadding: sidePadding,
      gap: gap,
      leftPaneWidth: leftPaneWidth,
      rightPaneWidth: rightPaneWidth,
      artSize: artSize,
    );
  }

  String? _resolveNextSongIdForPrefetch(PlaybackSnapshot playback) {
    if (playback.isRadioMode) {
      return null;
    }
    final ids = playback.queueSongIds;
    final currentIndex = playback.currentIndex;
    if (ids.isEmpty ||
        currentIndex == null ||
        currentIndex < 0 ||
        currentIndex >= ids.length) {
      return null;
    }
    final nextIndex = currentIndex + 1;
    if (nextIndex >= ids.length) {
      return null;
    }
    return ids[nextIndex];
  }

  bool _canManualSkipDirection(
    PlaybackSnapshot playback,
    ManualTrackChangeDirection direction,
  ) {
    if (playback.isRadioMode) {
      return false;
    }
    return switch (direction) {
      ManualTrackChangeDirection.next =>
        _resolveNextSongIdForPrefetch(playback) != null,
      ManualTrackChangeDirection.previous =>
        navisResolvePreviousTrackAction(
              queueLength: playback.queueSongIds.length,
              currentIndex: playback.currentIndex,
              position: _livePlaybackPosition(playback),
            ) ==
            NavisPreviousTrackAction.skipToPrevious,
    };
  }

  Duration _livePlaybackPosition(PlaybackSnapshot playback) {
    return ref.read(audioHandlerProvider)?.snapshot.position ??
        playback.position;
  }

  void _scheduleNextSongCoverArtPrefetch({
    required String? nextSongId,
    required String? coverArtId,
  }) {
    if (nextSongId == null || nextSongId == _lastPrefetchedNextSongId) {
      return;
    }
    _lastPrefetchedNextSongId = nextSongId;
    final trimmedCoverArt = coverArtId?.trim() ?? '';
    if (trimmedCoverArt.isEmpty) {
      return;
    }
    final api = ref.read(subsonicApiProvider);
    if (api == null) {
      return;
    }
    final artUrl = api
        .getCoverArtUrl(id: trimmedCoverArt, size: 768)
        .toString();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lastPrefetchedNextSongId != nextSongId) {
        return;
      }
      final cacheManager = ref.read(coverArtCacheManagerProvider);
      final imageProvider = boundedDecode(
        CachedNetworkImageProvider(
          artUrl,
          cacheManager: cacheManager,
          cacheKey: coverArtImageCacheKey(trimmedCoverArt, 768),
        ),
      );
      unawaited(precacheImage(imageProvider, context, onError: (_, _) {}));
    });
  }

  void _handleArtHorizontalDragStart(DragStartDetails details) {
    _artSwipeController.stop();
  }

  void _handleArtHorizontalDragUpdate(
    DragUpdateDetails details,
    double viewportWidth,
  ) {
    final delta = details.primaryDelta;
    if (delta == null) {
      return;
    }
    final safeWidth = viewportWidth <= 0 ? 1.0 : viewportWidth;
    final normalizedDelta = delta / safeWidth;
    var nextValue = _artSwipeController.value + normalizedDelta;
    final swipingTowardNext = nextValue < 0;
    final blockedDirection = swipingTowardNext
        ? !_canManualSkipDirection(
            widget.playback,
            ManualTrackChangeDirection.next,
          )
        : !_canManualSkipDirection(
            widget.playback,
            ManualTrackChangeDirection.previous,
          );
    if (blockedDirection) {
      // Edge resistance to avoid hard snapping when no track exists in
      // the swiped direction.
      nextValue = _artSwipeController.value + (normalizedDelta * 0.28);
      nextValue = nextValue.clamp(-0.08, 0.08);
    } else {
      // Dragging gives only a gentle press response. The new cover is never
      // exposed under the finger, so the completed handoff remains clean.
      nextValue = nextValue.clamp(-0.28, 0.28);
    }
    _artSwipeController.value = nextValue;
  }

  Future<void> _animateArtSwipeTo(
    double target, {
    Duration duration = const Duration(milliseconds: 170),
    Curve curve = Curves.easeOutCubic,
  }) {
    // Reduce Motion: snap instead of animating; the swipe still works.
    _artSwipeController.duration = MotionPolicy.of(context).reduceMotion
        ? Duration.zero
        : duration;
    return _artSwipeController.animateTo(target, curve: curve);
  }

  void _showTrackNavigationFeedback(_TrackNavigationFeedback feedback) {
    _trackNavigationFeedbackResetTimer?.cancel();
    setState(() => _trackNavigationFeedback = feedback);
    _trackNavigationFeedbackController.duration =
        MotionPolicy.of(context).reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 150);
    _trackNavigationFeedbackController.forward(from: 0);
    _trackNavigationFeedbackResetTimer = Timer(
      const Duration(milliseconds: 170),
      () {
        if (mounted) {
          setState(() => _trackNavigationFeedback = null);
        }
      },
    );
  }

  void _requestManualTransport(
    ManualTrackChangeDirection direction,
    HapticCategory haptic,
  ) {
    final handler = ref.read(audioHandlerProvider);
    if (handler == null) return;
    // Playback starts immediately. The handler publishes the resulting visual
    // intent (skip, restart, or boundary resistance) for every control source.
    NavisHaptics.firm(haptic);
    unawaited(
      _animateArtSwipeTo(0, duration: const Duration(milliseconds: 120)),
    );
    switch (direction) {
      case ManualTrackChangeDirection.next:
        unawaited(handler.skipToNext());
      case ManualTrackChangeDirection.previous:
        unawaited(handler.skipToPrevious());
    }
  }

  Future<void> _handleArtHorizontalDragEnd(DragEndDetails details) async {
    final swipe = _artSwipeController.value;
    final velocity = details.primaryVelocity ?? 0;
    final shouldCommit = swipe.abs() > 0.24 || velocity.abs() > 980;
    if (!shouldCommit) {
      await _animateArtSwipeTo(0, duration: const Duration(milliseconds: 220));
      return;
    }

    final direction = (swipe < -0.02 || (swipe.abs() <= 0.02 && velocity < 0))
        ? ManualTrackChangeDirection.next
        : ManualTrackChangeDirection.previous;
    _requestManualTransport(direction, HapticCategory.playerGestures);
  }

  void _handleArtHorizontalDragCancel() {
    unawaited(
      _animateArtSwipeTo(0, duration: const Duration(milliseconds: 220)),
    );
  }

  void _handleManualPreviousButton() {
    _requestManualTransport(
      ManualTrackChangeDirection.previous,
      HapticCategory.playbackButtons,
    );
  }

  void _handleManualNextButton() {
    _requestManualTransport(
      ManualTrackChangeDirection.next,
      HapticCategory.playbackButtons,
    );
  }

  Widget _buildInteractiveSwipeableArt({
    required Key key,
    required Widget currentArt,
    required bool swipeEnabled,
  }) {
    final enabled = swipeEnabled;

    // A key on the root makes the cover AnimatedSwitcher see a new child (and
    // crossfade) when the song changes. It differs from [key], which stays on
    // the GestureDetector for finders.
    return LayoutBuilder(
      key: ValueKey<Key>(key),
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        return GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: () => unawaited(
            togglePlayPause(ref, isPlaying: widget.playback.playing),
          ),
          onHorizontalDragStart: enabled ? _handleArtHorizontalDragStart : null,
          onHorizontalDragUpdate: enabled
              ? (details) => _handleArtHorizontalDragUpdate(details, width)
              : null,
          onHorizontalDragEnd: enabled ? _handleArtHorizontalDragEnd : null,
          onHorizontalDragCancel: enabled
              ? _handleArtHorizontalDragCancel
              : null,
          child: AnimatedBuilder(
            animation: Listenable.merge(<Listenable>[
              _artSwipeController,
              _trackNavigationFeedbackController,
            ]),
            builder: (context, _) {
              final swipe = _artSwipeController.value.clamp(-0.28, 0.28);
              final absSwipe = (swipe.abs() / 0.28).clamp(0.0, 1.0);
              final feedback = _trackNavigationFeedback;
              final feedbackProgress = math.sin(
                math.pi * _trackNavigationFeedbackController.value,
              );
              final feedbackDirection = switch (feedback) {
                _TrackNavigationFeedback.restartCurrent ||
                _TrackNavigationFeedback.unavailablePrevious => 1.0,
                _TrackNavigationFeedback.unavailableNext => -1.0,
                null => 0.0,
              };
              final reducedMotion = MotionPolicy.of(context).reduceMotion;
              final feedbackPulse = reducedMotion
                  ? 0.0
                  : 0.02 * feedbackProgress;
              final l10n = AppLocalizations.of(context)!;
              final colorScheme = Theme.of(context).colorScheme;
              return ClipRect(
                child: Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.hardEdge,
                  children: <Widget>[
                    Transform.scale(
                      scale: (1 - (0.015 * absSwipe)) * (1 - feedbackPulse),
                      child: currentArt,
                    ),
                    if (feedback != null)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Semantics(
                            liveRegion: true,
                            label:
                                feedback ==
                                    _TrackNavigationFeedback.restartCurrent
                                ? l10n.nowPlayingRestartCurrent
                                : feedback ==
                                      _TrackNavigationFeedback
                                          .unavailablePrevious
                                ? l10n.nowPlayingRestartCurrent
                                : l10n.nowPlayingNoNextTrack,
                            child: Align(
                              alignment: feedbackDirection > 0
                                  ? Alignment.centerLeft
                                  : Alignment.centerRight,
                              child: ExcludeSemantics(
                                child: Container(
                                  key: ValueKey<String>(
                                    'track-navigation-feedback-${feedback.name}',
                                  ),
                                  width: 34,
                                  height: double.infinity,
                                  decoration: BoxDecoration(
                                    // Flat: the glow becomes a solid edge
                                    // bar that still fades with progress.
                                    color:
                                        NavisColorStyleData.of(context)
                                            .flatNowPlaying
                                        ? colorScheme.primary.withValues(
                                            alpha:
                                                (reducedMotion
                                                        ? 0.36
                                                        : 0.36 *
                                                              feedbackProgress)
                                                    .clamp(0.0, 1.0),
                                          )
                                        : null,
                                    gradient:
                                        NavisColorStyleData.of(context)
                                            .flatNowPlaying
                                        ? null
                                        : LinearGradient(
                                            begin: feedbackDirection > 0
                                                ? Alignment.centerLeft
                                                : Alignment.centerRight,
                                            end: feedbackDirection > 0
                                                ? Alignment.centerRight
                                                : Alignment.centerLeft,
                                            colors: <Color>[
                                              colorScheme.primary.withValues(
                                                alpha:
                                                    (reducedMotion
                                                            ? 0.36
                                                            : 0.36 *
                                                                  feedbackProgress)
                                                        .clamp(0.0, 1.0),
                                              ),
                                              colorScheme.primary.withValues(
                                                alpha: 0,
                                              ),
                                            ],
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  void _handleWideVerticalSwipe(
    DragEndDetails details, {
    required VoidCallback? onSwipeUp,
  }) {
    if (!widget.wideEmbeddedMode) {
      return;
    }
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -320 && onSwipeUp != null) {
      onSwipeUp();
      return;
    }
    if (velocity > 320) {
      _dismissWideOverlayOrNowPlaying();
    }
  }

  void _showQueuePanel() {
    _updateWideOverlayState(() {
      _isCompactWidePanelDismissing = false;
      _widePanel = _WideNowPlayingPanel.queue;
    });
  }

  /// Let the compact sheet finish its reverse transition before removing it
  /// from the tree. Queue's close button used to clear [_widePanel] directly,
  /// which skipped that transition and made dismissal visibly abrupt.
  void _dismissCompactWidePanel() {
    if (_widePanel == _WideNowPlayingPanel.none) {
      return;
    }
    if (widget.compactWideLandscapeMode) {
      if (_isCompactWidePanelDismissing) {
        return;
      }
      _updateWideOverlayState(() {
        _isCompactWidePanelDismissing = true;
      });
      return;
    }
    _updateWideOverlayState(() {
      _widePanel = _WideNowPlayingPanel.none;
    });
  }

  void _dismissWideOverlayOrNowPlaying() {
    if (_widePanel != _WideNowPlayingPanel.none) {
      _dismissCompactWidePanel();
      return;
    }
    widget.onCollapse?.call();
  }

  void _handleWideVerticalDragStart(DragStartDetails details) {
    _wideSwipeDistance = 0;
    _handledWideSwipe = false;
  }

  void _handleWideVerticalDragUpdate(
    DragUpdateDetails details, {
    required VoidCallback? onSwipeUp,
  }) {
    if (!widget.wideEmbeddedMode || _handledWideSwipe) {
      return;
    }
    final delta = details.primaryDelta;
    if (delta == null) {
      return;
    }
    _wideSwipeDistance += delta;

    if (_wideSwipeDistance >= _wideSwipeDismissDistance) {
      _handledWideSwipe = true;
      _dismissWideOverlayOrNowPlaying();
      return;
    }

    if (onSwipeUp != null && _wideSwipeDistance <= -_wideSwipeQueueDistance) {
      _handledWideSwipe = true;
      onSwipeUp();
    }
  }

  void _handleWideVerticalDragEnd(
    DragEndDetails details, {
    required VoidCallback? onSwipeUp,
  }) {
    if (!_handledWideSwipe) {
      _handleWideVerticalSwipe(details, onSwipeUp: onSwipeUp);
    }
    _wideSwipeDistance = 0;
    _handledWideSwipe = false;
  }

  void _handleWideVerticalDragCancel() {
    _wideSwipeDistance = 0;
    _handledWideSwipe = false;
  }

  Future<void> _openLyricsFullscreen(
    BuildContext context,
    String songId,
    String title,
  ) async {
    if (widget.wideEmbeddedMode && _widePanel != _WideNowPlayingPanel.none) {
      _updateWideOverlayState(() {
        _widePanel = _WideNowPlayingPanel.none;
      });
    }
    await _openFullscreenLyricsRoute(context, songId, title);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final motion = MotionPolicy.of(context);
    final song = widget.song;
    final playback = widget.playback;
    final isRadio = playback.isRadioMode;
    // N5c/N4: lyrics mode (the desktop stage, the touch tablet host). Radio
    // never shows it.
    final stageLyrics =
        (widget.desktopStage || widget.touchLyricsMode) &&
        _showLyrics &&
        !isRadio &&
        playback.currentSongId != null;
    final stageImmersive = widget.lyricsStyle == 'immersive';
    if (stageLyrics != _stageLyricsReported) {
      _stageLyricsReported = stageLyrics;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onStageLyricsChanged?.call(stageLyrics);
      });
    }
    final vm = _watchNowPlayingViewModel(ref, playback: playback, song: song);
    final radioMeta = playback.radioStation;
    final albumDetails =
        !isRadio && song?.albumId != null && song!.albumId!.isNotEmpty
        ? ref.watch(albumProvider(song.albumId!)).asData?.value?.album
        : null;
    final currentMediaItem = ref.watch(currentMediaItemProvider).asData?.value;
    // The Title Alignment setting applies to the phone layouts only.
    final titleStart = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.nowPlayingTitleAlign == 'start',
      ),
    );
    final fullscreenLyricsMode = ref.watch(fullscreenModeLyricsProvider);
    ref.listen<AsyncValue<TransportVisualCue>>(transportVisualCueProvider, (
      _,
      next,
    ) {
      final cue = next.asData?.value;
      if (cue != null) {
        _handleTransportVisualCue(cue);
      }
    });
    final reduced = motion.reduceMotion;
    Widget songSwapTransitionBuilder(
      Widget child,
      Animation<double> animation,
    ) => _skipTitleTransitionBuilder(child, animation, reduced: reduced);
    Widget artLyricsToggleTransitionBuilder(
      Widget child,
      Animation<double> animation,
    ) => _skipToggleTransitionBuilder(child, animation, reduced: reduced);
    // The cover-art switcher shared by the compact-wide, phone/tablet and split
    // layouts; only the keyed child differs.
    Widget songSwapArtSwitcher(Widget child) => AnimatedSwitcher(
      duration: motion.track,
      switchInCurve: Curves.linear,
      switchOutCurve: Curves.linear,
      layoutBuilder: _coverArtSwitcherLayoutBuilder,
      transitionBuilder: (child, animation) =>
          _skipArtTransitionBuilder(child, animation, reduced: reduced),
      child: child,
    );
    // The two panel overlays keep their own slide timing (not the skip clock).
    final artLyricsOverlayDuration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 220);

    final (:title, :artist, :album) = nowPlayingTrackText(
      isRadio: isRadio,
      radio: radioMeta,
      song: song,
      mediaItem: currentMediaItem,
      l10n: l10n,
    );
    final mediaItemArtistIdRaw = currentMediaItem?.extras?['artistId'];
    final mediaItemArtistId = mediaItemArtistIdRaw is String
        ? mediaItemArtistIdRaw.trim()
        : '';
    final resolvedArtistId =
        (song?.artistId != null && song!.artistId!.trim().isNotEmpty)
        ? song.artistId!.trim()
        : (mediaItemArtistId.isNotEmpty ? mediaItemArtistId : null);
    final normalTitle = song?.title ?? currentMediaItem?.title;
    final normalArtistName = song?.artistName ?? currentMediaItem?.artist;
    final normalAlbumName = song?.albumName ?? currentMediaItem?.album;
    final normalTitleTap = !isRadio && (normalTitle ?? '').trim().isNotEmpty
        ? () => unawaited(
            NormalPlaybackMetadataNavigator.goToTitle(
              context,
              ref,
              song: song,
              title: normalTitle,
              artistId: resolvedArtistId,
              artistName: normalArtistName,
              albumName: normalAlbumName,
            ),
          )
        : null;
    final normalArtistTap =
        !isRadio &&
            (resolvedArtistId != null ||
                (normalArtistName ?? '').trim().isNotEmpty)
        ? () => unawaited(
            NormalPlaybackMetadataNavigator.goToArtist(
              context,
              ref,
              song: song,
              artistId: resolvedArtistId,
              artistName: normalArtistName,
            ),
          )
        : null;
    final normalAlbumTap =
        !isRadio &&
            ((song?.albumId ?? '').trim().isNotEmpty ||
                (normalAlbumName ?? '').trim().isNotEmpty)
        ? () => unawaited(
            NormalPlaybackMetadataNavigator.goToAlbum(
              context,
              ref,
              song: song,
              albumName: normalAlbumName,
              artistId: resolvedArtistId,
              artistName: normalArtistName,
            ),
          )
        : null;
    final coverArtId = song?.coverArt;
    final mediaArtUrl = currentMediaItem?.artUri?.toString();
    // The same art the backdrop gets: the station's while radio plays.
    final artUrl = nowPlayingArtUrl(
      playback: playback,
      mediaItem: currentMediaItem,
    );

    // Local factory for the cover the three layouts (compact-wide, standard
    // and split) construct identically. Each layout still supplies its own
    // keys, geometry, swipe and animation wrappers.
    Widget buildCurrentArt(
      double maxSize, {
      Key? key,
      bool ignoreArtShape = false,
    }) => NowPlayingCover(
      key: key,
      coverArtId: coverArtId,
      artUrl: artUrl,
      isRadio: isRadio,
      isExternal: song?.isExternal ?? false,
      semanticLabel: title,
      maxSize: maxSize,
      ignoreArtShape: ignoreArtShape,
    );

    Widget buildTrackInfo({
      Key? key,
      required bool compact,
      NowPlayingPhoneLayout? phone,
      bool holdForInfo = false,
      bool startAligned = false,
      bool scriptAligned = false,
      bool phoneTitle = false,
      bool showAlbum = true,
      bool upNext = false,
    }) {
      Widget info(VoidCallback? showUpNext) => _TrackInfo(
        key: key,
        onShowUpNext: showUpNext,
        title: title,
        artist: artist,
        album: album,
        compact: compact,
        phone: phone,
        startAligned: startAligned,
        scriptAligned: scriptAligned,
        plainTitle: phoneTitle,
        showAlbum: showAlbum,
        isExternalSource: !isRadio && (song?.isExternal ?? false),
        onTitleTap: isRadio
            ? (radioMeta?.nowPlayingTitle != null &&
                      radioMeta!.nowPlayingTitle!.isNotEmpty
                  ? () {
                      NavService.openSearch(
                        context,
                        ref,
                        radioMeta.nowPlayingTitle!,
                        filter: SearchResultType.songs,
                      );
                    }
                  : null)
            : normalTitleTap,
        artistLinks: isRadio
            ? (radioMeta?.nowPlayingArtist != null &&
                      radioMeta!.nowPlayingArtist!.isNotEmpty
                  ? splitArtistNames(radioMeta.nowPlayingArtist!)
                        .map<NowPlayingArtistLink>(
                          (name) => (
                            name: name,
                            onTap: () {
                              NavService.openSearch(
                                context,
                                ref,
                                name,
                                filter: SearchResultType.artists,
                              );
                            },
                          ),
                        )
                        .toList()
                  : null)
            : null,
        onArtistTap: isRadio ? null : normalArtistTap,
        onAlbumTap: isRadio ? null : normalAlbumTap,
        // Just the Music and Cover First have no info chip: hold the title for
        // Track Info.
        onTitleLongPress:
            holdForInfo && !isRadio && playback.currentSongId != null
            ? () async {
                NavisHaptics.tick(HapticCategory.playbackButtons);
                unawaited(
                  showMediaInfo(
                    context,
                    anchorContext: context,
                    openFor: trackInfoOpenFor(
                      context,
                      ref,
                      onOpenQueue: widget.onShowQueue,
                    ),
                  ),
                );
              }
            : null,
      );
      // Assistive tech has no pull: while the sheet is hidden the title node
      // offers "Show Up Next" (the sheet's own Expand takes over from the
      // peek), a node announced with the track title.
      return upNext
          ? ValueListenableBuilder<double>(
              valueListenable: _halfFade,
              builder: (_, t, _) => info(
                t == 0 ? () => _upNextSheetKey.currentState?.showPeek() : null,
              ),
            )
          : info(null);
    }

    ValueSetter<BuildContext>? settingsSheetAction({
      required bool splitPanelOverlay,
      bool halfStop = false,
    }) => splitPanelOverlay
        ? null
        : (buttonContext) => _showNowPlayingSettingsSheet(
            context,
            ref,
            song,
            anchorContext: buttonContext,
            transportQuickActionsShown: _transportQuickActionsShown,
            // Immersive's strip has no EQ, Mix, repeat or speed buttons.
            // The half stop's quiet transport has no Mix, repeat or speed
            // buttons either.
            quickToggles:
                halfStop ||
                widget.layout == _NpLayout.justTheMusic ||
                (stageLyrics && stageImmersive),
            fullscreenLyricsSongId: playback.currentSongId,
            fullscreenLyricsTitle: playback.currentSongId == null
                ? null
                : title,
          );

    VoidCallback openWidePanelAction(_WideNowPlayingPanel panel) =>
        () => _updateWideOverlayState(() {
          _widePanel = panel;
        });
    final nowPlayingVisualKey = isRadio
        ? 'radio:${radioMeta?.nowPlayingTitle ?? ''}:${radioMeta?.nowPlayingArtist ?? ''}:${radioMeta?.nowPlayingArtUrl ?? ''}'
        : 'song:${playback.currentSongId ?? currentMediaItem?.id ?? 'none'}';
    final artVisualKey =
        '$nowPlayingVisualKey:${coverArtId ?? mediaArtUrl ?? 'no-art'}';
    final nextSongId = _resolveNextSongIdForPrefetch(playback);
    final nextSong = nextSongId == null
        ? null
        : ref.watch(songByIdProvider(nextSongId)).asData?.value;
    if (nextSong != null &&
        nextSong.albumId != null &&
        nextSong.albumId!.isNotEmpty) {
      ref.watch(albumProvider(nextSong.albumId!));
    }
    _scheduleNextSongCoverArtPrefetch(
      nextSongId: nextSongId,
      coverArtId: nextSong?.coverArt,
    );

    // Clear any open overlay panel when the player collapses in compact-wide
    // mode so it does not reappear the next time the user expands the player.
    ref.listen<bool>(playerSheetExpandedProvider, (_, nowExpanded) {
      if (widget.compactWideLandscapeMode && !nowExpanded) {
        if (_widePanel != _WideNowPlayingPanel.none) {
          _updateWideOverlayState(() {
            _widePanel = _WideNowPlayingPanel.none;
          });
        }
      }
    });

    // QU1 P2: Classic, Just the Music and Up Next host the sheet full-bleed and
    // shift their column below the status and top bars; the column keeps the
    // constraints it always had, so every fit below sees its own height. Cover
    // First already draws under the bar (its geometry is full-bleed).
    final topShift = widget.layout == _NpLayout.coverFirst
        ? 0.0
        : widget.topBarExtent;
    return LayoutBuilder(
      builder: (context, fullConstraints) {
        final constraints = topShift == 0
            ? fullConstraints
            : fullConstraints.deflate(EdgeInsets.only(top: topShift));
        // Puts a body under the bar (the status bar's padding is the bar's
        // now, as the SafeArea used to consume it).
        Widget belowBar(Widget child) => topShift == 0
            ? child
            : Padding(
                padding: EdgeInsets.only(top: topShift),
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: child,
                ),
              );
        final layoutMode = _resolveLayoutMode(
          constraints,
          MediaQuery.textScalerOf(context),
        );
        // N2a: touch tablets show Classic (side or stack) from 760 up; the
        // split and standard forms below are desktop runtime only.
        final classicWide =
            widget.desktopStage ||
            (!resolveAdaptiveContextFor(context).desktopRuntime &&
                layoutMode != _NowPlayingLayoutMode.compact);
        // N2b: Cover First covers the phone and the touch tablet bodies; the
        // compact-wide landscape branch below returns before it matters.
        final isCoverFirst = widget.layout == _NpLayout.coverFirst;
        final coverFirst = isCoverFirst ? widget.coverFirstGeometry : null;
        final splitMetrics =
            layoutMode == _NowPlayingLayoutMode.split && !classicWide
            ? _resolveSplitMetrics(constraints)
            : null;
        final isSplitNowPlaying = splitMetrics != null;
        final supportsSplitPanelOverlay =
            widget.wideEmbeddedMode && isSplitNowPlaying;
        final openFullscreenLyricsFromSettings = playback.currentSongId == null
            ? null
            : () {
                _updateWideOverlayState(() {
                  _widePanel = _WideNowPlayingPanel.none;
                });
                unawaited(
                  _openLyricsFullscreen(
                    context,
                    playback.currentSongId!,
                    title,
                  ),
                );
              };

        if (widget.compactWideLandscapeMode) {
          // Include MediaQuery safe-area insets so the player content
          // stays clear of camera cut-outs.  The outer SafeArea is skipped
          // in compact-wide mode so the overlay panels can be truly
          // full-screen, making this the only place the insets are applied.
          final mediaPadding = MediaQuery.paddingOf(context);
          // The app shell's compact wide layout pads its pane by the left and
          // right insets already (it does not remove them from MediaQuery),
          // so this page adds them only where it is its own host (the desktop
          // mini player, which has none).
          final shellOwnsSideInsets = resolveAdaptiveContextFor(context)
              .useCompactWideLandscape;
          final sideInset = shellOwnsSideInsets
              ? EdgeInsets.zero
              : EdgeInsets.only(
                  left: mediaPadding.left,
                  right: mediaPadding.right,
                );
          // Left padding is deliberately larger to give the album art some
          // breathing room from the navigation rail.
          final compactPadding = EdgeInsets.fromLTRB(
            20 + sideInset.left,
            (constraints.maxHeight < 520 ? 8 : 12) + mediaPadding.top,
            12 + sideInset.right,
            10 + mediaPadding.bottom,
          );
          // Short phone windows have no room for the format pills.
          final showInfoPanel =
              !(shellOwnsSideInsets && constraints.maxHeight < 400);
          const gap = 10.0;
          // The mini window gives the cover only the width it can draw (the
          // rest goes to the controls column, which needs it for one row).
          final artPaneWidth =
              (widget.miniPlayerWindow
                      ? math.min(
                          constraints.maxWidth * 0.44,
                          constraints.maxHeight * 0.68 + 12,
                        )
                      : constraints.maxWidth * 0.44)
                  .clamp(220.0, 440.0);
          final artMaxSize = math
              .min(artPaneWidth - 12, constraints.maxHeight * 0.68)
              .clamp(180.0, 380.0);
          final showInlineLyrics =
              _showLyrics && playback.currentSongId != null;

          final compactWideArtSwitcher = songSwapArtSwitcher(
            _buildInteractiveSwipeableArt(
              key: ValueKey<String>('compact-wide-cover-$artVisualKey'),
              swipeEnabled: !isRadio,
              currentArt: buildCurrentArt(artMaxSize),
            ),
          );

          final coverOrLyrics = isRadio
              ? buildCurrentArt(artMaxSize)
              : AnimatedSwitcher(
                  key: const ValueKey<String>(
                    'compactWideNowPlayingArtLyricsSwitcher',
                  ),
                  duration: motion.track,
                  layoutBuilder: _coverArtSwitcherLayoutBuilder,
                  transitionBuilder: artLyricsToggleTransitionBuilder,
                  child: showInlineLyrics
                      ? PlaybackLyricsContent(
                          key: ValueKey<String>(
                            'compact-wide-inline-lyrics-$nowPlayingVisualKey',
                          ),
                          songId: playback.currentSongId!,
                          maxSize: artMaxSize,
                        )
                      : KeyedSubtree(
                          key: const ValueKey<String>('compact-wide-art-shell'),
                          child: compactWideArtSwitcher,
                        ),
                );

          // Car layout: all content (track info + controls) is centered
          // vertically as a single unit so it aligns with the album art
          // center. Using mainAxisSize.min + Center avoids the large dead
          // spaces that a Spacer approach creates on the 628dp usable height.
          // Spacing between the two groups (info and playback) is proportional
          // to the available height so the layout breathes on larger screens.
          final vSpacing = (constraints.maxHeight * 0.06).clamp(10.0, 28.0);
          // The slot grid is 360 px wide; the narrowest mini window's column is
          // a little less, so the row scales down to the seek bar's width.
          Widget miniTransport(Widget transport) => !widget.miniPlayerWindow
              ? transport
              : LayoutBuilder(
                  builder: (context, box) => box.maxWidth >= 360
                      ? transport
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: SizedBox(width: 360, child: transport),
                        ),
                );
          // The smallest wide window and large text scales leave the column a
          // few px short: the mini window scales it down rather than clip.
          Widget miniFit(Widget column) => !widget.miniPlayerWindow
              ? column
              : LayoutBuilder(
                  builder: (context, box) => FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(width: box.maxWidth, child: column),
                  ),
                );
          final infoColumn = Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: miniFit(
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    AnimatedSwitcher(
                      key: const ValueKey<String>(
                        'compactWideNowPlayingTrackInfoSwitcher',
                      ),
                      duration: motion.track,
                      transitionBuilder: songSwapTransitionBuilder,
                      child: Padding(
                        key: ValueKey<String>(
                          'compact-wide-track-$nowPlayingVisualKey',
                        ),
                        // The Pin and Return buttons float over the top right.
                        padding: EdgeInsets.only(
                          right: widget.miniPlayerWindow ? 80 : 0,
                        ),
                        // The switcher's loose Stack would shrink and centre a
                        // start-aligned block: fill the column's width.
                        child: SizedBox(
                          width: widget.miniPlayerWindow
                              ? double.infinity
                              : null,
                          child: buildTrackInfo(
                            compact: true,
                            startAligned: widget.miniPlayerWindow,
                          ),
                        ),
                      ),
                    ),
                    if (!isRadio) ...<Widget>[
                      if (showInfoPanel) ...<Widget>[
                        SizedBox(height: vSpacing * 0.4),
                        _NowPlayingInfoPanel(
                          key: ValueKey<String>(
                            'compact-wide-info-$nowPlayingVisualKey',
                          ),
                          song: song,
                          album: albumDetails,
                          playback: playback,
                          currentMediaItem: currentMediaItem,
                          onOpenQueue: _showQueuePanel,
                        ),
                      ],
                      SizedBox(height: vSpacing),
                      _SeekBar(
                        vm: vm,
                        remaining:
                            !widget.desktopStage && !widget.miniPlayerWindow,
                      ),
                      SizedBox(height: vSpacing * 0.6),
                    ] else ...<Widget>[SizedBox(height: vSpacing)],
                    miniTransport(
                      _TransportControls(
                        vm: vm,
                        compact: true,
                        showVolumeControl: false,
                        spanColumn: widget.miniPlayerWindow,
                        quickActionsShown: _transportQuickActionsShown,
                        onSkipPrevious: _handleManualPreviousButton,
                        onSkipNext: _handleManualNextButton,
                      ),
                    ),
                    if (!isRadio) ...<Widget>[
                      SizedBox(height: vSpacing * 0.6),
                      _ActionRow(
                        // The volume ends the one secondary row, right-aligned
                        // to the seek bar (its own row below when too narrow).
                        trailing: widget.miniPlayerWindow
                            ? const _NowPlayingEmbeddedVolumeControl()
                            : null,
                        denseTrailing: widget.miniPlayerWindow,
                        vm: vm,
                        showLyrics: _showLyrics,
                        onLyricsToggle: playback.currentSongId == null
                            ? null
                            : () => _updateWideOverlayState(() {
                                _showLyrics = !_showLyrics;
                              }),
                        wideEmbeddedMode: true,
                        onOpenQueuePanel: _showQueuePanel,
                        onOpenSettingsPanel: openWidePanelAction(
                          _WideNowPlayingPanel.settings,
                        ),
                      ),
                    ],
                    if (widget.miniPlayerWindow && isRadio) ...<Widget>[
                      SizedBox(height: vSpacing * 0.35),
                      const _NowPlayingEmbeddedVolumeControl(),
                    ],
                  ],
                ),
              ),
            ),
          );

          final compactPlayerPage = Padding(
            key: const ValueKey<String>('compact-wide-player-page'),
            padding: compactPadding,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                SizedBox(
                  width: artPaneWidth,
                  child: Center(child: coverOrLyrics),
                ),
                SizedBox(width: gap),
                Expanded(child: infoColumn),
              ],
            ),
          );

          Widget? compactOverlayPage;
          var compactOverlayKey = const ValueKey<String>(
            'compact-wide-overlay-none',
          );
          if (_widePanel == _WideNowPlayingPanel.queue) {
            compactOverlayKey = const ValueKey<String>('compact-wide-queue');
            compactOverlayPage = _CompactWideOverlaySheet(
              key: compactOverlayKey,
              title: l10n.queueTitle,
              showTopBar: false,
              dismissRequested: _isCompactWidePanelDismissing,
              onDismiss: () => _updateWideOverlayState(() {
                _isCompactWidePanelDismissing = false;
                _widePanel = _WideNowPlayingPanel.none;
              }),
              child: QueueSheet(
                scrollController: _embeddedQueueScrollController,
                embeddedMode: true,
                onClose: _dismissCompactWidePanel,
              ),
            );
          } else if (_widePanel == _WideNowPlayingPanel.settings) {
            compactOverlayKey = const ValueKey<String>('compact-wide-settings');
            compactOverlayPage = _CompactWideOverlaySheet(
              key: compactOverlayKey,
              title: l10n.settingsTitle,
              dismissRequested: _isCompactWidePanelDismissing,
              onDismiss: () => _updateWideOverlayState(() {
                _isCompactWidePanelDismissing = false;
                _widePanel = _WideNowPlayingPanel.none;
              }),
              child: _NowPlayingSettingsPanel(
                song: song,
                transportQuickActionsShown: _transportQuickActionsShown,
                onCollapse: widget.onCollapse,
                fullscreenLyricsSongId: playback.currentSongId,
                fullscreenLyricsTitle: title,
                onOpenFullscreenLyrics: openFullscreenLyricsFromSettings,
              ),
            );
          }

          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Positioned.fill(child: compactPlayerPage),
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: compactOverlayPage == null,
                  child: AnimatedSwitcher(
                    duration: artLyricsOverlayDuration,
                    reverseDuration: artLyricsOverlayDuration,
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    // _CompactWideOverlaySheet owns all its animation;
                    // the switcher just manages tree membership.
                    transitionBuilder: (child, animation) => child,
                    layoutBuilder: (currentChild, previousChildren) {
                      return Stack(
                        fit: StackFit.expand,
                        children: <Widget>[...previousChildren, ?currentChild],
                      );
                    },
                    child: compactOverlayPage == null
                        ? const SizedBox.shrink()
                        : KeyedSubtree(
                            key: compactOverlayKey,
                            child: compactOverlayPage,
                          ),
                  ),
                ),
              ),
            ],
          );
        }

        if (!supportsSplitPanelOverlay &&
            _widePanel != _WideNowPlayingPanel.none) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _updateWideOverlayState(() {
                _widePanel = _WideNowPlayingPanel.none;
              });
            }
          });
        }

        final tightHeight = constraints.maxHeight < 640;
        final compactHeight = constraints.maxHeight < 760;
        final compactTransport =
            compactHeight || layoutMode == _NowPlayingLayoutMode.compact;
        final showDesktopTransportVolume =
            widget.wideEmbeddedMode &&
            resolveAdaptiveContextFor(context).desktopRuntime &&
            !compactTransport;
        final embeddedTabletPane =
            widget.wideEmbeddedMode &&
            !resolveAdaptiveContextFor(context).desktopRuntime &&
            layoutMode != _NowPlayingLayoutMode.split;
        // A short embedded tablet pane keeps compact spacing at standard
        // width: its art budget below assumes phone-normal gaps.
        final compactSpacing =
            tightHeight ||
            layoutMode == _NowPlayingLayoutMode.compact ||
            (embeddedTabletPane && compactHeight);
        final splitGap =
            splitMetrics?.gap ?? (widget.wideEmbeddedMode ? 14.0 : 20.0);
        final horizontalPadding =
            splitMetrics?.outerPadding ??
            switch (layoutMode) {
              _NowPlayingLayoutMode.compact => 24.0,
              _NowPlayingLayoutMode.standard =>
                widget.wideEmbeddedMode ? 14.0 : 22.0,
              _NowPlayingLayoutMode.split =>
                widget.wideEmbeddedMode ? 8.0 : 18.0,
            };
        final topInset = isSplitNowPlaying && widget.wideEmbeddedMode
            ? 2.0
            : tightHeight
            ? 4.0
            : 8.0;
        final artToMetaGap = compactSpacing ? 8.0 : 16.0;
        final metadataBottomGap = isSplitNowPlaying && widget.wideEmbeddedMode
            ? 4.0
            : tightHeight
            ? 4.0
            : 8.0;
        // Portrait phones size the cover, text and gaps from the body height
        // (see NowPlayingPhoneLayout); standard, split and embedded layouts
        // keep their own geometry.
        // Cover First and Cover with What's Next (phone body) hide the info
        // chip: the cover is the point. Track Info opens from the title.
        final hidesInfoChip =
            isCoverFirst ||
            (widget.layout == _NpLayout.upNext &&
                !isRadio &&
                layoutMode == _NowPlayingLayoutMode.compact &&
                !widget.wideEmbeddedMode);
        // Unlike Cover First, What's Next keeps the info block while any cast
        // session is active (connecting included): its "Playing on X" page
        // lives in the chip, so the info must not pop in and out.
        final upNextCasting =
            widget.layout == _NpLayout.upNext &&
            !isRadio &&
            ref.watch(castActiveDeviceNameProvider) != null;
        final fullPhoneLayout =
            layoutMode == _NowPlayingLayoutMode.compact &&
                (!widget.wideEmbeddedMode || coverFirst != null)
            ? NowPlayingPhoneLayout.compute(
                width: constraints.maxWidth,
                height: constraints.maxHeight,
                textScaler: MediaQuery.textScalerOf(context),
                isRadio: isRadio,
                isExternalSource: !isRadio && (song?.isExternal ?? false),
                castHint: !isRadio && ref.watch(castRenderedProvider),
                // The cover stays unobstructed: only the cast next-track hint
                // keeps the info block.
                showInfoChip: !hidesInfoChip || upNextCasting,
              )
            : null;
        // QP1 P2b: a portrait phone body that hosts the Up Next sheet, hidden
        // at rest (Classic; Cover First and Just the Music follow). Radio keeps
        // the overlay: it has no upcoming list to show.
        final hostsQueueSheet =
            !isRadio &&
            !widget.wideEmbeddedMode &&
            !widget.compactWideLandscapeMode &&
            !widget.desktopStage &&
            !widget.miniPlayerWindow;

        // N2c: Cover with What's Next gives the phone cover's room to the peek
        // (radio and the embedded forms stay Classic).
        final upNextFit =
            widget.layout == _NpLayout.upNext &&
                !isRadio &&
                fullPhoneLayout != null &&
                coverFirst == null
            ? nowPlayingUpNextPhoneFit(
                context,
                fullPhoneLayout,
                bodyHeight: constraints.maxHeight,
              )
            : null;
        final phoneLayout = upNextFit?.layout ?? fullPhoneLayout;
        // A tablet pane beside the rail (embedded, compact or standard width)
        // keeps its own layout but takes its cover size from the phone height
        // budget: the cover gets only what is left after the title, seek bar,
        // transport and actions, with the "Now Playing" label reserved. A
        // short, wide pane such as 633x669 would otherwise push the controls
        // off the bottom. Desktop and split layouts are unchanged.
        // The pane shows the full metadata (info line, album) whatever its
        // height, so budget it as a normal-tier phone body and take the
        // shortfall off the cover, not the short tier that hides those blocks.
        final embeddedArtBudget = embeddedTabletPane
            ? () {
                final scaler = MediaQuery.textScalerOf(context);
                // The "Now Playing" label, and the roomier gaps of the embedded
                // metadata pane than the phone body's minimum.
                final room =
                    constraints.maxHeight - (6 + scaler.scale(14) * 1.5) - 24;
                final budgetHeight = math.max(
                  room,
                  NowPlayingPhoneLayout.shortBelow,
                );
                final art = NowPlayingPhoneLayout.compute(
                  width: constraints.maxWidth,
                  height: budgetHeight,
                  textScaler: scaler,
                  isRadio: isRadio,
                  isExternalSource: !isRadio && (song?.isExternal ?? false),
                  actionsOnSafeArea: false,
                  castHint: !isRadio && ref.watch(castRenderedProvider),
                ).artSize;
                return math.max(
                  NowPlayingPhoneLayout.artFloorMin,
                  art - (budgetHeight - room),
                );
              }()
            : null;
        final artMaxSize =
            phoneLayout?.artSize ??
            splitMetrics?.artSize ??
            math.min(
              embeddedArtBudget ?? double.infinity,
              layoutMode == _NowPlayingLayoutMode.standard
                  ? math.min(
                      constraints.maxWidth - (horizontalPadding * 2),
                      constraints.maxHeight * (tightHeight ? 0.48 : 0.54),
                    )
                  : math.min(
                      constraints.maxWidth - (horizontalPadding * 2),
                      constraints.maxHeight * (tightHeight ? 0.52 : 0.62),
                    ),
            );
        final availableContentHeight = math.max(
          0,
          constraints.maxHeight - topInset - artToMetaGap - metadataBottomGap,
        );
        double artRegionHeight;
        if (availableContentHeight <= 0) {
          artRegionHeight = 0;
        } else {
          final minMetadataHeight = compactSpacing ? 230.0 : 280.0;
          // The budgeted cover may be smaller than the usual minimum region.
          final minArtHeight = math.min(
            compactSpacing ? 210.0 : 250.0,
            embeddedArtBudget == null ? double.infinity : artMaxSize + 10,
          );
          final targetArtShare = switch (layoutMode) {
            _NowPlayingLayoutMode.compact => 0.56,
            _NowPlayingLayoutMode.standard => 0.53,
            _NowPlayingLayoutMode.split => 0.5,
          };
          final preferredArtHeight = math.min(
            artMaxSize + (compactSpacing ? 4.0 : 10.0),
            availableContentHeight * targetArtShare,
          );
          final maxArtHeight = math.max(
            minArtHeight,
            availableContentHeight - minMetadataHeight,
          );
          artRegionHeight = maxArtHeight <= minArtHeight
              ? maxArtHeight
              : preferredArtHeight.clamp(minArtHeight, maxArtHeight);
        }
        final metadataRegionHeight = math.max<double>(
          0,
          availableContentHeight - artRegionHeight,
        );

        // The stage never swaps the cover for lyrics: lyrics mode is its own
        // body (`stageOut`).
        final showInlineLyrics =
            _showLyrics &&
            playback.currentSongId != null &&
            !supportsSplitPanelOverlay &&
            !widget.desktopStage &&
            !widget.touchLyricsMode;
        // The inline lyrics (LY1): faded at both ends, never framed square.
        Widget inlineLyricsContent() => PlaybackLyricsContent(
          key: ValueKey<String>('inline-lyrics-$nowPlayingVisualKey'),
          songId: playback.currentSongId!,
          fadeEdges: true,
        );
        // The layer that fills the room above the title block on the phone
        // Classic, Up Next and Just the Music bodies; the cover fades out
        // under it (see [buildArtOrLyrics]'s `lyricsInBand`).
        final lyricsBandLayer = AnimatedSwitcher(
          key: const ValueKey<String>('nowPlayingLyricsBandSwitcher'),
          duration: motion.track,
          transitionBuilder: artLyricsToggleTransitionBuilder,
          layoutBuilder: (current, previous) => Stack(
            fit: StackFit.expand,
            children: <Widget>[...previous, ?current],
          ),
          child: showInlineLyrics
              ? inlineLyricsContent()
              : const SizedBox.shrink(key: ValueKey<String>('lyrics-band-off')),
        );
        // [bleed] (Cover First): fill the band edge to edge, the cover ignoring
        // its shape, the lyrics clear of the status bar and the controls.
        // [wideLyrics] (Cover with What's Next): the lyrics fill the slot the
        // caller sized (the content column by the cover's height), not a
        // square of [size].
        Widget buildArtOrLyrics(
          double size, {
          ({Size band, double overlap})? bleed,
          bool wideLyrics = false,
          bool lyricsInBand = false,
        }) {
          final band = bleed?.band;
          final artSide = band == null
              ? size
              : math.max(band.width, band.height);
          Widget bleedArt() => SizedBox.fromSize(
            size: band,
            child: OverflowBox(
              minWidth: artSide,
              maxWidth: artSide,
              minHeight: artSide,
              maxHeight: artSide,
              child: buildCurrentArt(artSide, ignoreArtShape: true),
            ),
          );
          final artSwitcher = songSwapArtSwitcher(
            _buildInteractiveSwipeableArt(
              key: ValueKey<String>('cover-$artVisualKey'),
              swipeEnabled: !isRadio,
              // The phone layout draws every cover, placeholder and radio art
              // as an exact square of the computed size.
              currentArt: band != null
                  ? bleedArt()
                  : phoneLayout == null
                  ? buildCurrentArt(size)
                  : SizedBox.square(
                      dimension: size,
                      child: buildCurrentArt(size),
                    ),
            ),
          );
          Widget lyrics() {
            if (band == null) {
              final content = PlaybackLyricsContent(
                key: ValueKey<String>('inline-lyrics-$nowPlayingVisualKey'),
                songId: playback.currentSongId!,
                maxSize: wideLyrics ? null : size,
                fadeEdges: true,
              );
              return wideLyrics ? SizedBox.expand(child: content) : content;
            }
            // LY1: from just under the drag handle to 12 dp above the title
            // block (the controls start [overlap] up into the band), 24 dp
            // side margins, faded at both ends.
            final clear = MediaQuery.paddingOf(context).top + 18;
            return SizedBox.fromSize(
              size: band,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  clear,
                  24,
                  bleed!.overlap + _lyricsBandGap,
                ),
                child: inlineLyricsContent(),
              ),
            );
          }

          return isRadio
              ? (band != null ? bleedArt() : buildCurrentArt(size))
              : AnimatedSwitcher(
                  key: const ValueKey<String>('nowPlayingArtLyricsSwitcher'),
                  duration: motion.track,
                  layoutBuilder: _coverArtSwitcherLayoutBuilder,
                  transitionBuilder: artLyricsToggleTransitionBuilder,
                  child: showInlineLyrics && !lyricsInBand
                      ? lyrics()
                      : KeyedSubtree(
                          key: ValueKey<String>(
                            showInlineLyrics ? 'art-hidden' : 'art-shell',
                          ),
                          child: showInlineLyrics
                              ? const SizedBox.shrink()
                              : artSwitcher,
                        ),
                );
        }

        // Classic builds its own art at the geometry size.
        final upNextLyrics = showInlineLyrics && upNextFit != null;
        final artOrLyrics = classicWide
            ? const SizedBox.shrink()
            : buildArtOrLyrics(
                artMaxSize,
                wideLyrics: upNextLyrics,
                lyricsInBand: phoneLayout != null,
              );

        final infoPanel =
            isRadio ||
                (hidesInfoChip &&
                    !upNextCasting &&
                    !ref.watch(castRenderedProvider))
            ? null
            : _NowPlayingInfoPanel(
                key: ValueKey<String>('info-panel-$nowPlayingVisualKey'),
                song: song,
                album: albumDetails,
                playback: playback,
                currentMediaItem: currentMediaItem,
                onOpenQueue: supportsSplitPanelOverlay
                    ? openWidePanelAction(_WideNowPlayingPanel.queue)
                    : classicWide
                    ? widget.onShowQueue
                    : null,
              );
        final seekBar = isRadio
            ? null
            : _SeekBar(
                vm: vm,
                remaining: !widget.desktopStage && !widget.miniPlayerWindow,
              );

        final trackInfoSwitcher = AnimatedSwitcher(
          key: const ValueKey<String>('nowPlayingTrackInfoSwitcher'),
          duration: motion.track,
          transitionBuilder: songSwapTransitionBuilder,
          // A start-aligned phone title fills the row: the switcher's Stack
          // would otherwise centre a shrink-wrapped block.
          child: SizedBox(
            key: ValueKey<String>('track-info-$nowPlayingVisualKey'),
            width: phoneLayout != null && titleStart ? double.infinity : null,
            child: buildTrackInfo(
              compact: compactSpacing,
              phone: phoneLayout,
              startAligned: phoneLayout != null && titleStart,
              scriptAligned: true,
              holdForInfo: hidesInfoChip,
              upNext: hostsQueueSheet && upNextFit == null && !classicWide,
            ),
          ),
        );

        final nowPlayingLabel = widget.wideEmbeddedMode
            ? Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  l10n.nowPlayingTitle,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    letterSpacing: 0.2,
                  ),
                ),
              )
            : null;
        final metadataTopChildren = <Widget>[
          ?nowPlayingLabel,
          trackInfoSwitcher,
          if (infoPanel != null) ...[
            SizedBox(height: isSplitNowPlaying ? (compactHeight ? 8 : 10) : 12),
            infoPanel,
          ],
          SizedBox(height: isSplitNowPlaying ? (compactHeight ? 6 : 10) : 16),
          if (seekBar != null) ...[
            seekBar,
            SizedBox(height: compactSpacing ? 6 : 8),
          ],
        ];

        final transportControls = _TransportControls(
          vm: vm,
          compact: compactTransport && !classicWide,
          large: phoneLayout?.largeTransport ?? false,
          showVolumeControl: showDesktopTransportVolume,
          spanColumn: classicWide,
          quickActionsShown: _transportQuickActionsShown,
          outerHalfSpan: phoneLayout == null ? null : _transportOuterHalfSpan,
          onSkipPrevious: _handleManualPreviousButton,
          onSkipNext: _handleManualNextButton,
        );
        final onLyricsToggle = playback.currentSongId == null
            ? null
            : () {
                // The stage is already full: lyrics mode, never a route.
                if (fullscreenLyricsMode &&
                    !widget.desktopStage &&
                    !widget.touchLyricsMode) {
                  unawaited(
                    _openLyricsFullscreen(
                      context,
                      playback.currentSongId!,
                      title,
                    ),
                  );
                  return;
                }
                if (widget.wideEmbeddedMode &&
                    _widePanel != _WideNowPlayingPanel.none) {
                  _updateWideOverlayState(() {
                    _widePanel = _WideNowPlayingPanel.none;
                    _showLyrics = !_showLyrics;
                  });
                  return;
                }
                setState(() {
                  _showLyrics = !_showLyrics;
                });
              };
        Widget? actionRowFor({bool halfStop = false}) => isRadio
            ? null
            : _ActionRow(
                vm: vm,
                showLyrics: _showLyrics,
                onSlotGrid: classicWide,
                // N2a: the touch top bar owns cast; desktop keeps it here.
                // Cover First puts it in the row.
                includeCast:
                    (resolveAdaptiveContextFor(context).desktopRuntime &&
                        !widget.desktopStage) ||
                    coverFirst != null ||
                    phoneLayout != null,
                phoneGrid: phoneLayout != null,
                phoneHalfSpan: _transportOuterHalfSpan,
                trailing: widget.desktopStage
                    ? const _NowPlayingEmbeddedVolumeControl()
                    : null,
                onOpenSettingsSheet: settingsSheetAction(
                  splitPanelOverlay: supportsSplitPanelOverlay,
                  halfStop: halfStop,
                ),
                onLyricsToggle: onLyricsToggle,
                wideEmbeddedMode: supportsSplitPanelOverlay,
                onOpenQueuePanel: supportsSplitPanelOverlay
                    ? openWidePanelAction(_WideNowPlayingPanel.queue)
                    : classicWide
                    ? widget.onShowQueue
                    : null,
                onOpenSettingsPanel: supportsSplitPanelOverlay
                    ? openWidePanelAction(_WideNowPlayingPanel.settings)
                    : null,
              );
        final actionRow = actionRowFor();

        final metadataBottom = Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            transportControls,
            SizedBox(height: compactSpacing ? 4 : 8),
            ?actionRow,
            if (widget.miniPlayerWindow) ...<Widget>[
              SizedBox(height: compactSpacing ? 2 : 6),
              const _NowPlayingEmbeddedVolumeControl(),
            ],
          ],
        );
        final metadataTop = Column(
          mainAxisSize: MainAxisSize.min,
          children: metadataTopChildren,
        );

        Widget buildMetadataPane({required bool splitLayout}) {
          final shouldFlattenToSingleScroll =
              constraints.maxHeight < (splitLayout ? 620 : 700);
          if (shouldFlattenToSingleScroll) {
            return SingleChildScrollView(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  metadataTop,
                  SizedBox(height: compactSpacing ? 10 : 14),
                  metadataBottom,
                ],
              ),
            );
          }

          return Column(
            children: <Widget>[
              Expanded(
                child: LayoutBuilder(
                  builder: (context, topConstraints) => SingleChildScrollView(
                    padding: EdgeInsets.zero,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: topConstraints.maxHeight,
                      ),
                      child: Align(
                        alignment: splitLayout
                            ? Alignment.topCenter
                            : Alignment.center,
                        child: metadataTop,
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(height: compactSpacing ? 10 : 14),
              metadataBottom,
            ],
          );
        }

        void showQueue() =>
            (widget.onShowQueue ?? () => NavService.showQueue(context, ref))();

        // Sheet entrance (N3). Wrapped here, at the sheet-hosted call sites,
        // never on the shared locals above; outside a sheet it is the child.
        Widget? entrance(NowPlayingEntranceGroup group, Widget? child) =>
            child == null
            ? null
            : NowPlayingEntrance(group: group, child: child);

        // The queue sheet's two exits, shared by every body that hosts it.
        void openQueueFromSheet() {
          // Without a shell the close below restores focus itself.
          _fallbackQueueReturnFocus = FocusManager.instance.primaryFocus;
          showQueue();
        }

        void closeQueueFromSheet() {
          NavisHaptics.dragEnd(HapticCategory.playerGestures);
          ref.read(playerOverlayStackProvider.notifier).hideQueue();
          final node = _fallbackQueueReturnFocus;
          _fallbackQueueReturnFocus = null;
          if (node == null) return;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && node.canRequestFocus) node.requestFocus();
          });
        }

        // The peek stop: its panel covers whatever of the action row,
        // transport and seek bar sits under its top (by geometry: a short
        // phone peeks a single row and leaves the transport clear). What it
        // covers leaves semantics and focus from then on.
        final peekStop = nowPlayingPeekStopFit(
          context,
          bodyHeight: constraints.maxHeight,
        );
        // The sheet's own coordinates start at the full-bleed top.
        final peekTop = peekStop.top + topShift;
        bool underPeek(GlobalKey key) {
          final box = key.currentContext?.findRenderObject();
          final sheet = _upNextSheetKey.currentContext?.findRenderObject();
          if (box is! RenderBox || sheet is! RenderBox) return false;
          if (!box.attached || !box.hasSize) return false;
          final centre = box.localToGlobal(
            box.size.center(Offset.zero),
            ancestor: sheet,
          );
          return centre.dy >= peekTop;
        }

        Widget? coveredAtPeek(Widget? child, GlobalKey key) =>
            child == null || !hostsQueueSheet
            ? child
            : ValueListenableBuilder<double>(
                valueListenable: _halfFade,
                child: child,
                builder: (_, t, child) {
                  final covered = t >= 0.5 && underPeek(key);
                  return ExcludeFocus(
                    excluding: covered,
                    child: ExcludeSemantics(excluding: covered, child: child),
                  );
                },
              );

        // The one way a phone body hosts the sheet: [body] under it, a pull
        // from [claimRegions] raising it to the peek (3, 2 or 1 rows) and on
        // to full. Full is the queue route: the body then rests like Up Next's.
        Widget withQueueSheet(
          Widget body, {
          List<GlobalKey> claimRegions = const <GlobalKey>[],
          List<GlobalKey> claimExclusions = const <GlobalKey>[],
        }) {
          final full =
              ref.watch(queueOverlayVisibleProvider) &&
              ref.watch(playerSheetExpandedProvider);
          return Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned.fill(
                child: ExcludeFocus(
                  excluding: full,
                  child: ExcludeSemantics(
                    excluding: full,
                    child: TickerMode(enabled: !full, child: belowBar(body)),
                  ),
                ),
              ),
              Positioned.fill(
                child: NowPlayingQueueSheet(
                  key: _upNextSheetKey,
                  hiddenRest: true,
                  peekRows: 0,
                  peekHeight: 0,
                  halfTop: peekTop,
                  halfRows: peekStop.rows,
                  halfFade: _halfFade,
                  topBarExtent: widget.topBarExtent,
                  topBarFade: widget.topBarFade,
                  bodyHeight: constraints.maxHeight + topShift,
                  bottomInset: widget.bottomInset,
                  onOpenQueue: openQueueFromSheet,
                  onCloseQueue: widget.onHideQueue ?? closeQueueFromSheet,
                  onHostedChanged: widget.onHostsQueueChanged,
                  innerDrag: widget.innerDrag,
                  claimRegions: claimRegions,
                  claimExclusions: claimExclusions,
                ),
              ),
            ],
          );
        }

        // The wide controls column (Classic and Cover First). It only ever
        // shrinks, at extreme text scale on a short window. Never a scroll
        // view: that would take the swipe-down drag.
        Widget controls(double room, {required double width}) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: math.max(room, 0)),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ?entrance(
                    NowPlayingEntranceGroup.meta,
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: metadataTopChildren,
                    ),
                  ),
                  ?entrance(
                    NowPlayingEntranceGroup.transport,
                    transportControls,
                  ),
                  const SizedBox(height: 8),
                  ?entrance(NowPlayingEntranceGroup.actions, actionRow),
                ],
              ),
            ),
          ),
        );

        // N5c: lyrics mode replaces the stage body (all four layouts) with one
        // crossfaded body.
        // [topReserve]: Cover First's body runs under the status bar, its
        // lyrics body starts below the floating bar like Classic's.
        Widget stageOut(Widget rest, {double topReserve = 0}) {
          if (!stageLyrics) {
            return _StageLyricsSwitcher(rest: rest, lyrics: null);
          }
          final stripHeight = _desktopLyricsStripHeight(
            DesktopPlaybackProgress.playerHeight(context) +
                (stageImmersive ? 8 : 0),
            constraints.maxWidth,
          );
          void skipPrevious() => _handleManualPreviousButton();
          void skipNext() => _handleManualNextButton();
          final strip = _DesktopLyricsStrip(
            immersive: stageImmersive,
            height: stripHeight,
            transport: _TransportControls(
              vm: vm,
              compact: true,
              quiet: stageImmersive,
              onSkipPrevious: skipPrevious,
              onSkipNext: skipNext,
            ),
            seek: _SeekBar(vm: vm, inlineTimes: true),
            actions: _ActionRow(
              vm: vm,
              showLyrics: true,
              includeCast: false,
              onLyricsToggle: onLyricsToggle,
              onOpenSettingsSheet: settingsSheetAction(
                splitPanelOverlay: false,
              ),
              onOpenQueuePanel: widget.onShowQueue,
            ),
            // Touch has no volume control: hardware buttons own it.
            volume: widget.touchLyricsMode
                ? null
                : const _NowPlayingEmbeddedVolumeControl(),
            volumeIcon: widget.touchLyricsMode
                ? null
                : const _NowPlayingEmbeddedVolumeControl(iconOnly: true),
            thumb: stageImmersive ? buildCurrentArt(48) : null,
            title: title,
            artist: artist,
          );
          return _StageLyricsSwitcher(
            rest: rest,
            lyrics: Padding(
              padding: EdgeInsets.only(top: topReserve),
              child: _desktopLyricsBody(
                constraints: BoxConstraints.tight(
                  Size(
                    constraints.maxWidth,
                    math.max(constraints.maxHeight - topReserve, 0),
                  ),
                ),
                immersive: stageImmersive,
                stripHeight: stripHeight,
                lyrics: (g) => PlaybackLyricsContent(
                  key: ValueKey<String>('stage-lyrics-$nowPlayingVisualKey'),
                  songId: playback.currentSongId!,
                  stageStyle: LyricsStageStyle(
                    currentSize: g.currentSize,
                    currentHeight: g.currentHeight,
                    lineSize: g.lineSize,
                    lineHeight: g.lineHeight,
                    gap: g.gap,
                    maxWidth: g.lyricsWidth,
                    followAlignment: g.followAlignment,
                    pastAlpha: stageImmersive ? (0.5, 0.5) : (0.5, 0.14),
                    futureAlpha: stageImmersive ? (0.36, 0.36) : (0.36, 0.10),
                  ),
                ),
                cover: (size) => songSwapArtSwitcher(
                  KeyedSubtree(
                    key: ValueKey<String>('stage-cover-$artVisualKey'),
                    child: buildCurrentArt(size),
                  ),
                ),
                // C3: the title starts at the cover's left edge, like the lyrics.
                title: AnimatedSwitcher(
                  key: const ValueKey<String>('nowPlayingTrackInfoSwitcher'),
                  duration: motion.track,
                  transitionBuilder: songSwapTransitionBuilder,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: AlignmentDirectional.topStart,
                    children: <Widget>[...previous, ?current],
                  ),
                  child: buildTrackInfo(
                    key: ValueKey<String>('track-info-$nowPlayingVisualKey'),
                    compact: compactSpacing,
                    phone: phoneLayout,
                    startAligned: true,
                    holdForInfo: isCoverFirst,
                  ),
                ),
                chip: infoPanel,
                strip: strip,
              ),
            ),
          );
        }

        if (widget.desktopStage && widget.layout != _NpLayout.justTheMusic) {
          return stageOut(
            _desktopStageBody(
              form: desktopStageForm(
                layout: widget.layout.name,
                width: constraints.maxWidth,
                isRadio: isRadio,
                upNextHidden: widget.upNextHidden,
              ),
              onShowQueue: showQueue,
              constraints: constraints,
              buildArtOrLyrics: buildArtOrLyrics,
              metadataTopChildren: metadataTopChildren,
              transportControls: transportControls,
              actionRow: actionRow,
            ),
          );
        }

        if (coverFirst != null) {
          final tablet = classicWide;
          final overlap = nowPlayingCoverFirstOverlap(tablet: tablet);
          final scrim = tablet ? 96.0 : 128.0;
          final column = coverFirst.column;
          // The side form has no controls overlapping the band.
          Widget band({required bool fadeBottom}) => _CoverFirstBand(
            scrim: scrim,
            overlap: overlap,
            fadeBottom: fadeBottom,
            buildArt: (size) => entrance(
              NowPlayingEntranceGroup.cover,
              buildArtOrLyrics(
                0,
                bleed: (band: size, overlap: fadeBottom ? overlap : 0),
              ),
            )!,
          );
          late final Widget cfLayout;
          if (tablet && coverFirst.side) {
            cfLayout = Row(
              children: <Widget>[
                SizedBox(
                  width: constraints.maxWidth / 2,
                  child: band(fadeBottom: false),
                ),
                Expanded(
                  child: Center(
                    child: controls(constraints.maxHeight - 112, width: column),
                  ),
                ),
              ],
            );
          } else {
            final stackControls = tablet
                ? controls(double.infinity, width: column)
                : () {
                    const inset = EdgeInsets.symmetric(
                      horizontal: NowPlayingPhoneLayout.contentMargin,
                    );
                    final p = phoneLayout!;
                    return FittedBox(
                      key: _controlsKey,
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: constraints.maxWidth,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Padding(
                              padding: inset,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  ?nowPlayingLabel,
                                  ?entrance(
                                    NowPlayingEntranceGroup.meta,
                                    SizedBox(
                                      width: double.infinity,
                                      height: p.titleBlock,
                                      child: ClipRect(
                                        child: OverflowBox(
                                          alignment: Alignment.topCenter,
                                          minHeight: 0,
                                          maxHeight: double.infinity,
                                          child: coveredAtPeek(
                                            KeyedSubtree(
                                              key: _titleKey,
                                              child: trackInfoSwitcher,
                                            ),
                                            _titleKey,
                                          )!,
                                        ),
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: p.afterTitle),
                                  if (p.showInfo)
                                    ?entrance(
                                      NowPlayingEntranceGroup.meta,
                                      infoPanel,
                                    ),
                                  SizedBox(height: p.afterInfo),
                                  ?entrance(
                                    NowPlayingEntranceGroup.meta,
                                    coveredAtPeek(
                                      seekBar == null
                                          ? null
                                          : KeyedSubtree(
                                              key: _seekKey,
                                              child: seekBar,
                                            ),
                                      _seekKey,
                                    ),
                                  ),
                                  SizedBox(height: p.afterSeek),
                                  ?entrance(
                                    NowPlayingEntranceGroup.transport,
                                    coveredAtPeek(
                                      KeyedSubtree(
                                        key: _transportKey,
                                        child: transportControls,
                                      ),
                                      _transportKey,
                                    ),
                                  ),
                                  SizedBox(height: p.afterTransport),
                                ],
                              ),
                            ),
                            // Full width, like the transport's outer buttons.
                            ?entrance(
                              NowPlayingEntranceGroup.actions,
                              coveredAtPeek(
                                actionRow == null
                                    ? null
                                    : KeyedSubtree(
                                        key: _actionsKey,
                                        child: actionRow,
                                      ),
                                _actionsKey,
                              ),
                            ),
                            SizedBox(height: p.bottom),
                          ],
                        ),
                      ),
                    );
                  }();
            cfLayout = CustomMultiChildLayout(
              delegate: _CoverFirstStackDelegate(
                tablet: tablet,
                column: tablet ? column : constraints.maxWidth,
              ),
              children: <Widget>[
                LayoutId(
                  id: _CoverFirstStackDelegate.band,
                  child: band(fadeBottom: true),
                ),
                LayoutId(
                  id: _CoverFirstStackDelegate.controls,
                  child: stackControls,
                ),
              ],
            );
          }
          if (!widget.wideEmbeddedMode) {
            return hostsQueueSheet && !tablet
                ? withQueueSheet(
                    cfLayout,
                    claimRegions: <GlobalKey>[_controlsKey],
                    claimExclusions: <GlobalKey>[_seekKey],
                  )
                : cfLayout;
          }
          final onSwipeUp = tablet ? showQueue : null;
          final cfSwipe = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: _handleWideVerticalDragStart,
            onVerticalDragUpdate: (details) =>
                _handleWideVerticalDragUpdate(details, onSwipeUp: onSwipeUp),
            onVerticalDragEnd: (details) =>
                _handleWideVerticalDragEnd(details, onSwipeUp: onSwipeUp),
            onVerticalDragCancel: _handleWideVerticalDragCancel,
            child: cfLayout,
          );
          // Lyrics drags scroll the lyrics: the swipe wraps the rest body only.
          return widget.touchLyricsMode
              ? stageOut(
                  cfSwipe,
                  topReserve: MediaQuery.paddingOf(context).top + 56,
                )
              : cfSwipe;
        }

        if (widget.layout == _NpLayout.justTheMusic &&
            (layoutMode == _NowPlayingLayoutMode.compact || classicWide)) {
          // N2d: Just the Music. Its own title, transport and row instances;
          // the shared ones above stay Classic's.
          final tablet = classicWide;
          final g = nowPlayingWideGeometry(constraints.biggest);
          final column = math.min<double>(g.column, 440);
          final phoneStart = titleStart && !tablet && !widget.desktopStage;
          final quietTitle = AnimatedSwitcher(
            key: const ValueKey<String>('nowPlayingTrackInfoSwitcher'),
            duration: motion.track,
            transitionBuilder: songSwapTransitionBuilder,
            child: SizedBox(
              key: ValueKey<String>('track-info-$nowPlayingVisualKey'),
              width: phoneStart ? double.infinity : null,
              child: buildTrackInfo(
                compact: false,
                holdForInfo: true,
                startAligned: phoneStart,
                scriptAligned: true,
                phoneTitle: !tablet && !widget.desktopStage,
                upNext: hostsQueueSheet && !tablet,
              ),
            ),
          );
          final quietTransport = _TransportControls(
            vm: vm,
            spanColumn: tablet,
            quiet: true,
            onSkipPrevious: _handleManualPreviousButton,
            onSkipNext: _handleManualNextButton,
          );
          final quietRow = _ActionRow(
            vm: vm,
            showLyrics: _showLyrics,
            // The stage has cast in its top bar and the volume ending the
            // cluster (the icon-only mute button when the column is narrow).
            includeCast: !widget.desktopStage,
            trailing: widget.desktopStage
                ? const _NowPlayingEmbeddedVolumeControl()
                : null,
            trailingCompact: widget.desktopStage
                ? const _NowPlayingEmbeddedVolumeControl(iconOnly: true)
                : null,
            quiet: true,
            onOpenSettingsSheet: settingsSheetAction(splitPanelOverlay: false),
            onLyricsToggle: onLyricsToggle,
            onOpenQueuePanel: tablet ? widget.onShowQueue : null,
            phoneGrid: !tablet,
            phoneHalfSpan: null,
          );
          // Tablet and stage: Like and the title share one row (radio has
          // no Like). The phone has the title alone and Like in the row.
          Widget quietControls(double room, {required double width}) =>
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: math.max(room, 0)),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: width,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        ?entrance(
                          NowPlayingEntranceGroup.meta,
                          Row(
                            children: <Widget>[
                              const SizedBox(width: 56),
                              Expanded(child: quietTitle),
                              SizedBox(
                                width: 56,
                                child: isRadio
                                    ? null
                                    : Center(child: _LikeAction(vm: vm)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        ?entrance(NowPlayingEntranceGroup.meta, seekBar),
                        SizedBox(height: isRadio ? 24 : 28),
                        ?entrance(
                          NowPlayingEntranceGroup.transport,
                          quietTransport,
                        ),
                        const SizedBox(height: 24),
                        ?entrance(NowPlayingEntranceGroup.actions, quietRow),
                      ],
                    ),
                  ),
                ),
              );
          // The cover takes what the controls leave; slack splits around it.
          Widget stack({
            required double coverCap,
            required double gap,
            required double width,
          }) => _coverControlsStack(
            coverCap: coverCap,
            gap: gap,
            coverFloor: NowPlayingPhoneLayout.artFloorMin,
            cover: (size) => entrance(
              NowPlayingEntranceGroup.cover,
              buildArtOrLyrics(size),
            )!,
            controls: (room) => quietControls(room, width: width),
          );
          Widget quiet;
          if (widget.desktopStage) {
            final sg = desktopStageStackGeometry(
              constraints.biggest,
              minimal: true,
            );
            quiet = Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(48, 8, 48, 48),
              child: stack(coverCap: sg.cover, gap: sg.gap, width: sg.column),
            );
          } else if (!tablet) {
            // Phone: the controls are pinned to the bottom, the cover is
            // centred in what is left (at least 24 above and below) and
            // hidden under 80.
            const m = NowPlayingPhoneLayout.contentMargin;
            const inset = EdgeInsets.symmetric(horizontal: m);
            quiet = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      LayoutBuilder(
                        builder: (context, room) {
                          final side = math.min(
                            constraints.maxWidth - 2 * m,
                            room.maxHeight - 48,
                          );
                          return side < 80
                              ? const SizedBox.shrink()
                              : Center(
                                  child: SizedBox.square(
                                    dimension: side,
                                    child: entrance(
                                      NowPlayingEntranceGroup.cover,
                                      buildArtOrLyrics(
                                        side,
                                        lyricsInBand: true,
                                      ),
                                    ),
                                  ),
                                );
                        },
                      ),
                      // LY1: the lyrics fill the room above the title.
                      Positioned(
                        left: m,
                        right: m,
                        top: 0,
                        bottom: _lyricsBandGap,
                        child: lyricsBandLayer,
                      ),
                    ],
                  ),
                ),
                Padding(
                  key: _controlsKey,
                  padding: inset,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      ?entrance(
                        NowPlayingEntranceGroup.meta,
                        coveredAtPeek(
                          KeyedSubtree(key: _titleKey, child: quietTitle),
                          _titleKey,
                        ),
                      ),
                      const SizedBox(height: 20),
                      ?entrance(
                        NowPlayingEntranceGroup.meta,
                        coveredAtPeek(
                          seekBar == null
                              ? null
                              : KeyedSubtree(key: _seekKey, child: seekBar),
                          _seekKey,
                        ),
                      ),
                      SizedBox(height: isRadio ? 24 : 28),
                      ?entrance(
                        NowPlayingEntranceGroup.transport,
                        coveredAtPeek(
                          KeyedSubtree(
                            key: _transportKey,
                            child: quietTransport,
                          ),
                          _transportKey,
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ),
                ),
                ?entrance(
                  NowPlayingEntranceGroup.actions,
                  coveredAtPeek(
                    KeyedSubtree(key: _actionsKey, child: quietRow),
                    _actionsKey,
                  ),
                ),
              ],
            );
          } else {
            const margin = nowPlayingWideMargin;
            const pad = nowPlayingWideVerticalPad;
            quiet = Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: margin,
                vertical: pad,
              ),
              child: g.side
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        SizedBox.square(
                          dimension: g.cover,
                          child: entrance(
                            NowPlayingEntranceGroup.cover,
                            buildArtOrLyrics(g.cover),
                          ),
                        ),
                        SizedBox(width: g.gap),
                        quietControls(
                          constraints.maxHeight - 2 * pad,
                          width: column,
                        ),
                      ],
                    )
                  : stack(coverCap: g.cover, gap: g.gap, width: column),
            );
          }
          if (widget.desktopStage) return stageOut(quiet);
          if (!widget.wideEmbeddedMode) {
            return hostsQueueSheet && !tablet
                ? withQueueSheet(
                    quiet,
                    claimRegions: <GlobalKey>[_controlsKey, _actionsKey],
                    claimExclusions: <GlobalKey>[_seekKey],
                  )
                : quiet;
          }
          final onSwipeUp = tablet ? showQueue : null;
          final jtmSwipe = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: _handleWideVerticalDragStart,
            onVerticalDragUpdate: (details) =>
                _handleWideVerticalDragUpdate(details, onSwipeUp: onSwipeUp),
            onVerticalDragEnd: (details) =>
                _handleWideVerticalDragEnd(details, onSwipeUp: onSwipeUp),
            onVerticalDragCancel: _handleWideVerticalDragCancel,
            child: quiet,
          );
          return widget.touchLyricsMode ? stageOut(jtmSwipe) : jtmSwipe;
        }

        if (phoneLayout != null) {
          final column = _PhoneNowPlayingColumn(
            layout: phoneLayout,
            art: entrance(
              NowPlayingEntranceGroup.cover,
              SizedBox(
                width: upNextLyrics
                    ? constraints.maxWidth -
                          2 * NowPlayingPhoneLayout.contentMargin
                    : phoneLayout.artSize,
                height: phoneLayout.artSize,
                child: artOrLyrics,
              ),
            )!,
            titleBlock: entrance(
              NowPlayingEntranceGroup.meta,
              trackInfoSwitcher,
            )!,
            info: entrance(
              NowPlayingEntranceGroup.meta,
              phoneLayout.showInfo ? infoPanel : null,
            ),
            seek: entrance(
              NowPlayingEntranceGroup.meta,
              upNextFit == null
                  ? coveredAtPeek(
                      seekBar == null
                          ? null
                          : KeyedSubtree(key: _seekKey, child: seekBar),
                      _seekKey,
                    )
                  : seekBar,
            ),
            transport: entrance(
              NowPlayingEntranceGroup.transport,
              upNextFit == null
                  ? coveredAtPeek(transportControls, _transportKey)!
                  : transportControls,
            )!,
            actions: entrance(
              NowPlayingEntranceGroup.actions,
              upNextFit == null
                  ? coveredAtPeek(actionRow, _actionsKey)
                  : actionRow,
            ),
            lyricsBand: lyricsBandLayer,
            // The sheet (below) draws the panel; the column keeps its height.
            // Always keyed (lyrics toggling must not remount them).
            transportKey: _transportKey,
            actionsKey: _actionsKey,
            peek: upNextFit == null
                ? null
                : SizedBox(
                    height: nowPlayingUpNextPeekHeight(
                      context,
                      upNextFit.rows,
                      compact: true,
                    ),
                  ),
          );
          if (upNextFit == null) {
            return hostsQueueSheet
                ? withQueueSheet(
                    column,
                    claimRegions: <GlobalKey>[_transportKey, _actionsKey],
                  )
                : column;
          }
          // Full ⇔ the queue route; the column's tickers (the title marquee)
          // pause under it, the sheet's own controller keeps running.
          final full =
              ref.watch(queueOverlayVisibleProvider) &&
              ref.watch(playerSheetExpandedProvider);
          // NPW1 P3a: the half stop, offered with lyrics off and room for
          // its header and more rows than the peek (the sheet adds "two
          // upcoming songs").
          final half = !showInlineLyrics && fullPhoneLayout != null
              ? nowPlayingUpNextHalfFit(
                  context,
                  fullPhoneLayout,
                  width: constraints.maxWidth,
                  bodyHeight: constraints.maxHeight,
                  peekRows: upNextFit.rows,
                  externalSource: !isRadio && (song?.isExternal ?? false),
                )
              : null;
          Widget? halfBlock;
          if (half != null) {
            const m = NowPlayingPhoneLayout.contentMargin;
            final extra = half.slack / 3;
            halfBlock = Column(
              key: const ValueKey<String>('nowPlayingHalfHeader'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                SizedBox(height: 16 + extra),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: m),
                  child: SizedBox(
                    height: nowPlayingHalfArt,
                    child: Row(
                      children: <Widget>[
                        SizedBox.square(
                          dimension: nowPlayingHalfArt,
                          child: buildCurrentArt(nowPlayingHalfArt),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Expanded(
                                child: ClipRect(
                                  child: OverflowBox(
                                    alignment: AlignmentDirectional.topStart,
                                    minHeight: 0,
                                    maxHeight: double.infinity,
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: buildTrackInfo(
                                        compact: true,
                                        holdForInfo: true,
                                        startAligned: true,
                                        scriptAligned: true,
                                        showAlbum: false,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                height: nowPlayingHalfTransport,
                                child: _TransportControls(
                                  vm: vm,
                                  compact: true,
                                  quiet: true,
                                  onSkipPrevious: _handleManualPreviousButton,
                                  onSkipNext: _handleManualNextButton,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: 12 + extra),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: m),
                  child: _SeekBar(
                    vm: vm,
                    remaining: !widget.desktopStage && !widget.miniPlayerWindow,
                  ),
                ),
                SizedBox(height: 8 + extra),
                ?actionRowFor(halfStop: true),
              ],
            );
          }
          return Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned.fill(
                // The rest block gives way to the half header over the first
                // half of the sheet's rise to the half stop.
                child: ValueListenableBuilder<double>(
                  valueListenable: _halfFade,
                  builder: (context, t, _) {
                    final hidden = full || t >= 0.5;
                    return IgnorePointer(
                      ignoring: t >= 0.5,
                      child: Opacity(
                        opacity: 1 - (t * 2).clamp(0.0, 1.0),
                        child: ExcludeFocus(
                          excluding: hidden,
                          child: ExcludeSemantics(
                            excluding: hidden,
                            child: TickerMode(
                              enabled: !full,
                              child: belowBar(column),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Positioned.fill(
                child: entrance(
                  NowPlayingEntranceGroup.actions,
                  NowPlayingQueueSheet(
                    key: _upNextSheetKey,
                    halfTop: half == null ? null : half.top + topShift,
                    halfRows: half?.rows ?? 0,
                    halfBlock: halfBlock == null ? null : belowBar(halfBlock),
                    halfFade: _halfFade,
                    topBarExtent: widget.topBarExtent,
                    topBarFade: widget.topBarFade,
                    peekRows: upNextFit.rows,
                    peekHeight: nowPlayingUpNextPeekHeight(
                      context,
                      upNextFit.rows,
                      compact: true,
                    ),
                    bodyHeight: constraints.maxHeight + topShift,
                    bottomInset: widget.bottomInset,
                    onOpenQueue: openQueueFromSheet,
                    onCloseQueue: widget.onHideQueue ?? closeQueueFromSheet,
                    onHostedChanged: widget.onHostsQueueChanged,
                    innerDrag: widget.innerDrag,
                    claimRegions: <GlobalKey>[_transportKey, _actionsKey],
                  ),
                )!,
              ),
            ],
          );
        }

        if (classicWide) {
          final g = nowPlayingWideGeometry(constraints.biggest);
          const margin = nowPlayingWideMargin;
          const pad = nowPlayingWideVerticalPad;
          // N2c: the Up Next peek (radio stays Classic).
          final upNext = widget.layout == _NpLayout.upNext && !isRadio;
          // The embedded host's drag detector below already opens the queue
          // on a swipe up; the peek's own listener would open it twice.
          Widget wideUpNext({double topGap = 0}) => entrance(
            NowPlayingEntranceGroup.actions,
            NowPlayingUpNextFit(
              // NP-o2: every row the height allows, never fewer than two
              // (the controls give up the room, see `sideUpNextRoom`).
              minRows: 2,
              topGap: topGap,
              onOpenQueue: showQueue,
              swipeOpens: !widget.wideEmbeddedMode,
            ),
          )!;
          // NP-fix1: with system bar insets (52/32 dp on the emulator) the
          // side-form peek had no room for a row. Up Next drops the outer
          // bottom pad so its column runs to the safe edge; the cover takes
          // the pad itself, so its rect and the controls stay as they were.
          final sideUpNext = g.side && upNext;
          // The side form's controls leave 20 + two rows for the list; the
          // list takes every row beyond that.
          final sideUpNextRoom =
              constraints.maxHeight -
              2 * pad -
              (sideUpNext ? 20 + nowPlayingUpNextPeekHeight(context, 2) : 0);
          Widget classicLayout = Padding(
            padding: EdgeInsets.fromLTRB(
              margin,
              pad,
              margin,
              sideUpNext ? 0 : pad,
            ),
            child: g.side
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Padding(
                        padding: EdgeInsets.only(bottom: sideUpNext ? pad : 0),
                        child: SizedBox.square(
                          dimension: g.cover,
                          child: entrance(
                            NowPlayingEntranceGroup.cover,
                            buildArtOrLyrics(g.cover),
                          ),
                        ),
                      ),
                      SizedBox(width: g.gap),
                      upNext
                          ? SizedBox(
                              width: g.column,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  controls(sideUpNextRoom, width: g.column),
                                  // A tight, top-aligned slot: a short queue
                                  // ends the list sooner instead of
                                  // re-centring the controls.
                                  Flexible(
                                    fit: FlexFit.tight,
                                    child: Align(
                                      alignment: Alignment.topCenter,
                                      child: wideUpNext(topGap: 20),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : controls(
                              constraints.maxHeight - 2 * pad,
                              width: g.column,
                            ),
                    ],
                  )
                : upNext
                ? LayoutBuilder(
                    builder: (context, c) => CustomMultiChildLayout(
                      delegate: NowPlayingUpNextStackDelegate(
                        cover: g.cover,
                        gap: g.gap,
                        minPeek: nowPlayingUpNextPeekHeight(context, 2),
                        coverWidth: showInlineLyrics ? g.column : null,
                      ),
                      children: <Widget>[
                        LayoutId(
                          id: NowPlayingUpNextStackDelegate.coverId,
                          child: LayoutBuilder(
                            builder: (context, cc) => entrance(
                              NowPlayingEntranceGroup.cover,
                              buildArtOrLyrics(
                                cc.maxHeight,
                                wideLyrics: showInlineLyrics,
                              ),
                            )!,
                          ),
                        ),
                        LayoutId(
                          id: NowPlayingUpNextStackDelegate.controlsId,
                          child: controls(double.infinity, width: g.column),
                        ),
                        LayoutId(
                          id: NowPlayingUpNextStackDelegate.peekId,
                          // Top-aligned in the delegate's tight slot, so a
                          // short queue ends the list sooner.
                          child: SizedBox(
                            width: g.column,
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: wideUpNext(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, c) => Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Flexible(
                          child: LayoutBuilder(
                            builder: (context, cc) {
                              final size = math.min(cc.maxHeight, g.cover);
                              return SizedBox.square(
                                dimension: size,
                                child: entrance(
                                  NowPlayingEntranceGroup.cover,
                                  buildArtOrLyrics(size),
                                ),
                              );
                            },
                          ),
                        ),
                        SizedBox(height: g.gap),
                        controls(
                          c.maxHeight -
                              g.gap -
                              NowPlayingPhoneLayout.artFloorMin,
                          width: g.column,
                        ),
                      ],
                    ),
                  ),
          );
          if (widget.wideEmbeddedMode) {
            classicLayout = GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: _handleWideVerticalDragStart,
              onVerticalDragUpdate: (details) =>
                  _handleWideVerticalDragUpdate(details, onSwipeUp: showQueue),
              onVerticalDragEnd: (details) =>
                  _handleWideVerticalDragEnd(details, onSwipeUp: showQueue),
              onVerticalDragCancel: _handleWideVerticalDragCancel,
              child: classicLayout,
            );
          }
          return widget.touchLyricsMode
              ? stageOut(classicLayout)
              : classicLayout;
        }

        if (!isSplitNowPlaying) {
          Widget standardLayout = Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            child: Column(
              children: <Widget>[
                SizedBox(height: topInset),
                SizedBox(
                  height: artRegionHeight,
                  child: Center(child: artOrLyrics),
                ),
                SizedBox(height: artToMetaGap),
                SizedBox(
                  height: metadataRegionHeight,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: metadataBottomGap),
                    child: buildMetadataPane(splitLayout: false),
                  ),
                ),
              ],
            ),
          );
          if (widget.wideEmbeddedMode) {
            standardLayout = GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: _handleWideVerticalDragStart,
              onVerticalDragUpdate: (details) =>
                  _handleWideVerticalDragUpdate(details, onSwipeUp: null),
              onVerticalDragEnd: (details) =>
                  _handleWideVerticalDragEnd(details, onSwipeUp: null),
              onVerticalDragCancel: _handleWideVerticalDragCancel,
              child: standardLayout,
            );
          }
          return standardLayout;
        }

        final colorScheme = Theme.of(context).colorScheme;
        final metrics = splitMetrics;
        final rightPaneWidth = metrics.rightPaneWidth;
        final splitCoverArtMaxSize = math
            .min(rightPaneWidth - 56, constraints.maxHeight * 0.36)
            .clamp(170.0, 340.0);
        final artworkLyricsFill = nowPlayingArtworkPanelFill(
          context,
          Colors.transparent,
        );
        final artworkPanelsActive = NowPlayingArtworkLayerScope.of(context);
        final lyricsPane = DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: NavisShapeData.of(context).xlAll,
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.4),
            ),
            // Flat: the gradient's end colour as a solid fill.
            color: artworkPanelsActive
                ? artworkLyricsFill
                : (NavisColorStyleData.of(context).flatNowPlaying
                      ? colorScheme.surfaceContainerLow
                      : null),
            gradient:
                artworkPanelsActive ||
                    NavisColorStyleData.of(context).flatNowPlaying
                ? null
                : LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      colorScheme.surfaceContainerLowest,
                      colorScheme.surfaceContainerLow,
                    ],
                  ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: playback.currentSongId == null
                ? Center(
                    child: Text(
                      l10n.lyricsNoneAvailable,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge
                          ?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  )
                : PlaybackLyricsContent(songId: playback.currentSongId!),
          ),
        );
        final splitTopInfo = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: AnimatedSwitcher(
            duration: motion.track,
            transitionBuilder: songSwapTransitionBuilder,
            child: _NowPlayingInfoGrid(
              key: ValueKey<String>('split-top-info-$nowPlayingVisualKey'),
              song: song,
              album: albumDetails,
              playback: playback,
              currentMediaItem: currentMediaItem,
              onOpenQueue: supportsSplitPanelOverlay
                  ? openWidePanelAction(_WideNowPlayingPanel.queue)
                  : null,
            ),
          ),
        );
        final splitCoverArt = songSwapArtSwitcher(
          isRadio
              ? buildCurrentArt(
                  splitCoverArtMaxSize,
                  key: ValueKey<String>('split-radio-art-$artVisualKey'),
                )
              : _buildInteractiveSwipeableArt(
                  key: ValueKey<String>('split-cover-$artVisualKey'),
                  swipeEnabled: !isRadio,
                  currentArt: buildCurrentArt(splitCoverArtMaxSize),
                ),
        );
        final splitBottomStack = Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // The cover's own maxSize only applies on an unbounded axis, and
            // this column sits in a scroll view: pin the side explicitly.
            Center(
              child: SizedBox.square(
                dimension: splitCoverArtMaxSize,
                child: splitCoverArt,
              ),
            ),
            const SizedBox(height: 12),
            AnimatedSwitcher(
              duration: motion.track,
              transitionBuilder: songSwapTransitionBuilder,
              child: buildTrackInfo(
                key: ValueKey<String>('split-track-info-$nowPlayingVisualKey'),
                compact: true,
              ),
            ),
            if (!isRadio) ...<Widget>[
              const SizedBox(height: 12),
              _SeekBar(
                vm: vm,
                remaining: !widget.desktopStage && !widget.miniPlayerWindow,
              ),
              const SizedBox(height: 8),
            ],
            _TransportControls(
              vm: vm,
              compact: compactTransport,
              showVolumeControl: showDesktopTransportVolume,
              quickActionsShown: _transportQuickActionsShown,
              onSkipPrevious: _handleManualPreviousButton,
              onSkipNext: _handleManualNextButton,
            ),
            const SizedBox(height: 8),
            if (!isRadio)
              _ActionRow(
                vm: vm,
                showLyrics: false,
                onOpenSettingsSheet: settingsSheetAction(
                  splitPanelOverlay: supportsSplitPanelOverlay,
                ),
                onLyricsToggle: playback.currentSongId == null
                    ? null
                    : () => unawaited(
                        _openLyricsFullscreen(
                          context,
                          playback.currentSongId!,
                          title,
                        ),
                      ),
                wideEmbeddedMode: supportsSplitPanelOverlay,
                onOpenQueuePanel: supportsSplitPanelOverlay
                    ? openWidePanelAction(_WideNowPlayingPanel.queue)
                    : null,
                onOpenSettingsPanel: supportsSplitPanelOverlay
                    ? openWidePanelAction(_WideNowPlayingPanel.settings)
                    : null,
              ),
          ],
        );
        final rightPaneContent = LayoutBuilder(
          builder: (context, rightConstraints) {
            final estimatedBottomHeight =
                splitCoverArtMaxSize + (isRadio ? 250 : 390);
            final canPinBottom =
                rightConstraints.maxHeight > estimatedBottomHeight + 64;
            if (!canPinBottom) {
              return SingleChildScrollView(
                padding: EdgeInsets.zero,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    splitTopInfo,
                    const SizedBox(height: 14),
                    splitBottomStack,
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                splitTopInfo,
                const SizedBox(height: 12),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, bottomConstraints) =>
                        SingleChildScrollView(
                          padding: EdgeInsets.zero,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: bottomConstraints.maxHeight,
                            ),
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: splitBottomStack,
                            ),
                          ),
                        ),
                  ),
                ),
              ],
            );
          },
        );
        String? rightPanePanelTitle;
        String? rightPanePanelSubtitle;
        var rightPanePanelHeightFactor = 0.6;
        Widget? rightPanePanelChild;
        var usePanelHeader = true;
        var rightPanePanelColor = colorScheme.surfaceContainerHigh;

        if (supportsSplitPanelOverlay) {
          if (_widePanel == _WideNowPlayingPanel.settings) {
            rightPanePanelTitle = l10n.settingsTitle;
            rightPanePanelHeightFactor = 0.52;
            // Now Playing's own panel follows its background; the queue never does.
            rightPanePanelColor = nowPlayingArtworkPanelFill(
              context,
              colorScheme.surfaceContainerHigh,
            );
            rightPanePanelChild = _NowPlayingSettingsPanel(
              song: song,
              transportQuickActionsShown: _transportQuickActionsShown,
              onCollapse: widget.onCollapse,
              fullscreenLyricsSongId: playback.currentSongId,
              fullscreenLyricsTitle: title,
              onOpenFullscreenLyrics: openFullscreenLyricsFromSettings,
            );
          } else if (_widePanel == _WideNowPlayingPanel.queue) {
            rightPanePanelTitle = l10n.queueTitle;
            rightPanePanelHeightFactor = 0.7;
            usePanelHeader = false;
            rightPanePanelChild = MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: QueueSheet(
                scrollController: _embeddedQueueScrollController,
                onClose: () => _updateWideOverlayState(() {
                  _widePanel = _WideNowPlayingPanel.none;
                }),
              ),
            );
          }
        }

        final rightPanePanelOverlay = rightPanePanelChild == null
            ? const SizedBox.shrink()
            : _EmbeddedRightPaneBottomSheet(
                key: ValueKey<String>('right-pane-panel-${_widePanel.name}'),
                title: rightPanePanelTitle,
                subtitle: rightPanePanelSubtitle,
                heightFactor: rightPanePanelHeightFactor,
                useHeader: usePanelHeader,
                color: rightPanePanelColor,
                onClose: () => _updateWideOverlayState(() {
                  _widePanel = _WideNowPlayingPanel.none;
                }),
                child: rightPanePanelChild,
              );

        Widget splitLayout = Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            topInset,
            horizontalPadding,
            metadataBottomGap,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SizedBox(width: metrics.leftPaneWidth, child: lyricsPane),
              SizedBox(width: splitGap),
              SizedBox(
                width: rightPaneWidth,
                child: Stack(
                  children: <Widget>[
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: nowPlayingArtworkPanelFill(
                            context,
                            colorScheme.surfaceContainerLow,
                          ),
                          borderRadius: NavisShapeData.of(context).xlAll,
                          border: Border.all(
                            color: colorScheme.outlineVariant.withValues(
                              alpha: 0.5,
                            ),
                          ),
                          boxShadow:
                              NavisColorStyleData.of(context).flatNowPlaying
                              ? null
                              : <BoxShadow>[
                                  BoxShadow(
                                    color: colorScheme.shadow.withValues(
                                      alpha: 0.08,
                                    ),
                                    blurRadius: 22,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                          child: rightPaneContent,
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: AnimatedSwitcher(
                        duration: artLyricsOverlayDuration,
                        reverseDuration: artLyricsOverlayDuration,
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        layoutBuilder: (currentChild, previousChildren) {
                          return Stack(children: <Widget>[?currentChild]);
                        },
                        transitionBuilder: (child, animation) {
                          final curved = CurvedAnimation(
                            parent: animation,
                            curve: Curves.easeOut,
                            reverseCurve: Curves.easeIn,
                          );
                          return ClipRect(
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0, 0.08),
                                end: Offset.zero,
                              ).animate(curved),
                              child: child,
                            ),
                          );
                        },
                        child: rightPanePanelOverlay,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
        if (widget.wideEmbeddedMode) {
          splitLayout = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: _handleWideVerticalDragStart,
            onVerticalDragUpdate: (details) => _handleWideVerticalDragUpdate(
              details,
              onSwipeUp: _showQueuePanel,
            ),
            onVerticalDragEnd: (details) =>
                _handleWideVerticalDragEnd(details, onSwipeUp: _showQueuePanel),
            onVerticalDragCancel: _handleWideVerticalDragCancel,
            child: splitLayout,
          );
        }
        return splitLayout;
      },
    );
  }
}
