import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' show ImageFilter;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/presentation/home_section_label.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/home/presentation/home_shelves.dart'
    show homeTileGradient;
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/library/presentation/library_section_count_provider.dart';
import 'package:navis/src/features/home/presentation/cover_colour_field.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart'
    show waveformPlatformSupported;
import 'package:navis/src/features/player/presentation/now_playing_artwork_background.dart'
    show nowPlayingShowsArtworkLayer;
import 'package:navis/src/features/player/presentation/now_playing_backdrop.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover_first_layout.dart'
    show nowPlayingGlowAlpha, nowPlayingGlowBlur, nowPlayingStatusStripColour;
import 'package:navis/src/features/player/presentation/waveform_track_shape.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/settings/domain/now_playing_card_effect.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart'
    show showsMiniPlayerStyleRow, showsNavBarStyleRow, showsPlayerSeparationRow;
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/theme/navis_tokens.dart';

// Preview stages for the Appearance pages. Each one draws what an option
// changes with the live theme and providers and placeholder art (no server),
// knows nothing about scrolling, and sits in the pinned frame of
// SectionPreviewScrollView or any other host.

const String _sampleAlbum = 'Low Tide';
const String _sampleAlbumArtist = 'M. Vey';

/// Side of every tile in the grid stage: cards and avatars alike, so the
/// gaps between them are the same. A card's caption has 10 px of inset each
/// side, so this also leaves the two sample titles room to show whole.
const double _gridTile = 80;

/// A stand-in for the playing cover's tint, so the Now Playing backdrop shows
/// its gradient (or the Flat solid wash) with nothing playing.
const Color _sampleTint = Color(0xFF7C6FD8);

/// Room an artist card's one-line name needs below its square avatar.
const double _artistNameHeight = NavisSpace.xl;

/// Decorative natural-size content scaled down to the frame; text scale is
/// pinned so the drawing keeps its proportions.
class _Stage extends StatelessWidget {
  const new({
    required this.children,
    this.crossAxisAlignment = CrossAxisAlignment.end,
    this.spacing = NavisSpace.md,
  });

  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1,
      child: Center(
        child: FittedBox(
          child: Row(
            crossAxisAlignment: crossAxisAlignment,
            spacing: spacing,
            children: children,
          ),
        ),
      ),
    );
  }
}

class _Captioned extends StatelessWidget {
  const new({required this.caption, required this.child});

  final String caption;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: NavisSpace.xxs,
      children: <Widget>[
        child,
        Text(
          caption,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Fades between shapes when a shape setting changes (instant when Reduce
/// Motion is on).
class _ShapeSwitcher extends StatelessWidget {
  const new({required this.shape, required this.child});

  final String shape;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MotionPolicy.of(context).tint,
    switchInCurve: Curves.easeOut,
    child: KeyedSubtree(key: ValueKey<String>(shape), child: child),
  );
}

/// A drawn sample cover (no id, so no server request); [index] picks a
/// different hue for each tile of a row.
Widget _cover(double side, ArtworkShapeRole shape, {int index = 0}) =>
    _SampleCover(side, shape, index: index);

/// A cover filled from [homeTileGradient] in the corners of [role]: rounded
/// by [artworkBorderRadius], an oval for a circle. A null [role] draws square
/// edge to edge art; a null [side] fills its parent, which clips it.
class _SampleCover extends ConsumerWidget {
  const new(this.side, this.role, {this.index = 0});

  final double? side;
  final ArtworkShapeRole? role;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shape = role == null
        ? 'square'
        : ref.watch(artworkShapeProvider(role!));
    final circle = shape == 'circle' && side != null;
    return SizedBox(
      key: const ValueKey<String>('sampleCover'),
      width: side,
      height: side,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: homeTileGradient('$index'),
          shape: circle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: circle || side == null
              ? null
              : artworkBorderRadius(shape, extent: side!),
        ),
      ),
    );
  }
}

/// Captions that never scroll: the stage is decorative, and a title that
/// scrolls would keep animating in the pinned frame.
Widget _stillCaptions(Widget child) => TickerMode(enabled: false, child: child);

/// Corner Style: a button, a sheet's top corners and a card.
class ShapesPreviewStage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return _Stage(
      children: <Widget>[
        _Captioned(
          caption: l10n.appearancePreviewButton,
          child: FilledButton.icon(
            onPressed: () {},
            icon: const Icon(Icons.play_arrow),
            label: Text(l10n.albumDetailPlayAction),
          ),
        ),
        _Captioned(
          caption: l10n.appearancePreviewSheet,
          child: Material(
            color: theme.colorScheme.surfaceContainerHigh,
            shape: theme.bottomSheetTheme.shape,
            child: SizedBox(
              width: 96,
              height: 64,
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  margin: const EdgeInsets.only(top: NavisSpace.xs),
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurfaceVariant,
                    borderRadius: NavisRadius.pillAll,
                  ),
                ),
              ),
            ),
          ),
        ),
        _Captioned(
          caption: l10n.appearancePreviewCard,
          child: Card(
            clipBehavior: Clip.antiAlias,
            margin: EdgeInsets.zero,
            child: SizedBox(
              width: 88,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _cover(88, ArtworkShapeRole.cover),
                  Padding(
                    padding: const EdgeInsets.all(NavisSpace.xs),
                    child: Text(_sampleAlbum, style: theme.textTheme.bodySmall),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Library & carousel art and artist art: album cards beside artist tiles.
class ArtGridPreviewStage extends ConsumerWidget {
  const new({super.key});

  static const ArtistsTableData _artist = ArtistsTableData(
    id: 'preview',
    name: 'Marisol Vey',
    isProvisional: false,
    isExternal: false,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Tiles share one side and one gap; the two groups sit a step apart.
    return _Stage(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: NavisSpace.xl,
      children: <Widget>[
        _ShapeSwitcher(
          shape: ref.watch(coverArtShapeProvider),
          child: Row(
            spacing: NavisSpace.sm,
            children: <Widget>[
              for (final (i, name) in const <String>[
                _sampleAlbum,
                'Sundial',
              ].indexed)
                AlbumCardContent(
                  artwork: _SampleCover(null, null, index: i),
                  name: name,
                  artist: _sampleAlbumArtist,
                  extent: _gridTile,
                ),
            ],
          ),
        ),
        _ShapeSwitcher(
          shape: ref.watch(artistCardShapeProvider),
          child: Row(
            spacing: NavisSpace.sm,
            children: <Widget>[
              for (var i = 0; i < 2; i++)
                // Tall enough for the avatar to fill the width above a
                // one-line name.
                SizedBox(
                  width: _gridTile,
                  height: _gridTile + _artistNameHeight,
                  child: ArtistCard.grid(
                    artist: _artist,
                    artwork: _SampleCover(null, null, index: i),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The Cover Shape stage: the Now Playing cover beside the mini player card,
/// which follows Mini Player Art Shape, not this setting (a square strip with
/// a top hairline when the style is Docked, which has no card).
class NowPlayingArtPreviewStage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return _Stage(
      children: <Widget>[
        _Captioned(
          caption: l10n.nowPlayingTitle,
          child: _ShapeSwitcher(
            shape: ref.watch(nowPlayingArtShapeProvider),
            child: _cover(120, ArtworkShapeRole.nowPlaying),
          ),
        ),
        _Captioned(
          caption: l10n.appearanceMiniPlayerCaption,
          child: _ShapeSwitcher(
            shape: ref.watch(miniPlayerArtShapeProvider),
            child: _MiniPlayerSample(
              shape: ref.watch(miniPlayerArtShapeProvider),
              style: MiniDockStyle.floating,
            ),
          ),
        ),
      ],
    );
  }
}

/// A sample bar standing for a line of text.
Widget _bar(ColorScheme scheme, double width) => Container(
  width: width,
  height: 6,
  decoration: BoxDecoration(
    color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
    borderRadius: NavisRadius.xsAll,
  ),
);

/// The sample screens' bottom navigation: Home, Library, Search, Settings,
/// with [active] in the accent.
Widget _navRow(ColorScheme scheme, {required int active}) {
  const icons = <IconData>[
    Icons.home_outlined,
    Icons.library_music_outlined,
    Icons.search,
    Icons.settings_outlined,
  ];
  return Row(
    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
    children: <Widget>[
      for (var i = 0; i < icons.length; i++)
        Icon(
          icons[i],
          size: 16,
          color: i == active ? scheme.primary : scheme.onSurfaceVariant,
        ),
    ],
  );
}

/// How far the sample song has played, for the progress variants.
const double _sampleProgress = 0.4;

/// The phone mini player drawn at 200 px: cover, text bars, play, and the
/// song position in the [progress] style. Floating and Compact sit on a card,
/// Docked on a strip with a top hairline.
class _MiniPlayerSample extends StatelessWidget {
  const new({
    required this.shape,
    required this.style,
    this.progress = MiniProgressStyle.off,
    this.width = 200,
  });

  final String shape;
  final MiniDockStyle style;
  final MiniProgressStyle progress;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final compact = style.isCompact;
    final slot = miniDockGeometry(style).coverExtent;
    final track = scheme.onSurfaceVariant.withValues(alpha: 0.3);
    final coverRing = progress == MiniProgressStyle.coverRing;
    // The progress rings are the app's own painters, drawn over a box that
    // overflows the cover or the play button.
    Widget ring(double box, double cornerRadius) => Positioned.fill(
      child: OverflowBox(
        minWidth: box,
        maxWidth: box,
        minHeight: box,
        maxHeight: box,
        child: CustomPaint(
          painter: MiniProgressRingPainter(
            value: _sampleProgress,
            cornerRadius: cornerRadius,
            track: track,
            color: scheme.primary,
          ),
        ),
      ),
    );
    final art = _cover(
      coverRing ? slot - 4 : slot,
      ArtworkShapeRole.miniPlayer,
    );
    final play = Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
      child: Icon(Icons.play_arrow, size: 20, color: scheme.onPrimary),
    );
    final row = Padding(
      padding: const EdgeInsets.all(kMiniDockInset),
      child: Row(
        spacing: NavisSpace.xs,
        children: <Widget>[
          SizedBox.square(
            dimension: slot,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: <Widget>[
                art,
                if (coverRing)
                  ring(slot + 6, miniCoverRingRadius(shape, slot - 4)),
              ],
            ),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: NavisSpace.xxs,
              children: <Widget>[
                _bar(scheme, 80),
                if (!compact) _bar(scheme, 52),
              ],
            ),
          ),
          SizedBox.square(
            dimension: 32,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: <Widget>[
                play,
                if (progress == MiniProgressStyle.ring)
                  ring(32 + 2 * kMiniRingStroke, 16 + kMiniRingStroke / 2),
              ],
            ),
          ),
        ],
      ),
    );
    final body = Stack(
      children: <Widget>[
        if (progress == MiniProgressStyle.fill)
          Positioned.fill(
            child: CustomPaint(
              painter: MiniProgressFillPainter(
                value: _sampleProgress,
                color: scheme.primary.withValues(
                  alpha: miniProgressFillAlpha(Theme.of(context).brightness),
                ),
                edge: scheme.primary.withValues(alpha: 0.7),
                textDirection: Directionality.of(context),
              ),
            ),
          ),
        row,
        if (progress == MiniProgressStyle.edgeLine)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: FractionallySizedBox(
              widthFactor: _sampleProgress,
              alignment: AlignmentDirectional.centerStart,
              child: Container(height: 2.5, color: scheme.primary),
            ),
          ),
      ],
    );
    return SizedBox(
      width: width,
      child: MiniDockCard(
        shadow: !NavisColorStyleData.of(context).flatNowPlaying,
        radius: miniDockCardRadius(shape, slot),
        flat: style.isDocked,
        child: body,
      ),
    );
  }
}

/// Width of the phone bottom in the Navigation and Mini Player stages: a
/// floating card of 264 plus the shell's two 12 dp side margins.
const double _phoneBottomWidth = 288;

/// The phone's bottom as the shell draws it from the live settings: the real
/// [ShellNavBar] (Nav Bar Style, Nav Bar Labels) under the mini player
/// sample (Mini Player Style, Progress), over a few page rows the dock floats
/// on. A Floating bar with a Floating or Compact player is the one merged object
/// of #1325 with Player Separation inside, the same gate and geometry as
/// `app_shell.dart`.
class _PhoneBottom extends StatelessWidget {
  const new({
    required this.nav,
    required this.labels,
    required this.separation,
    required this.style,
    required this.progress,
    required this.shape,
  });

  final NavBarStyle nav;
  final String labels;
  final String separation;
  final MiniDockStyle style;
  final MiniProgressStyle progress;
  final String shape;

  /// Page above the dock that the floating card overlaps.
  static const double _pageAbove = 36;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final merged = showsPlayerSeparationRow(
      context,
      navBarStyle: nav.name,
      miniPlayerStyle: style.name,
    );
    final player = miniDockGeometry(style, merged: merged);
    final bar = navBarGeometry(
      nav,
      iconsOnly: labels == 'icons',
      merged: merged,
    );
    // Settings' real safe-area insets must not widen the drawing.
    final navBar = MediaQuery.removePadding(
      context: context,
      child: ExcludeSemantics(
        child: ExcludeFocus(
          child: IgnorePointer(
            child: MiniDockSeam(
              merged: merged,
              child: ShellNavBar(
                style: nav,
                shape: shape,
                labels: labels,
                merged: merged,
                selectedIndex: 0,
                onSelected: (_) {},
                destinations: <NavigationDestination>[
                  for (final (icon, selected, label)
                      in <(IconData, IconData, String)>[
                        (Icons.home_outlined, Icons.home_rounded, l10n.navHome),
                        (
                          Icons.library_music_outlined,
                          Icons.library_music_rounded,
                          l10n.navLibrary,
                        ),
                        (Icons.search, Icons.search_rounded, l10n.navSearch),
                        (
                          Icons.settings_outlined,
                          Icons.settings_rounded,
                          l10n.navSettings,
                        ),
                      ])
                    NavigationDestination(
                      icon: Icon(icon),
                      selectedIcon: Icon(selected),
                      label: label,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final sample = Padding(
      padding: EdgeInsets.fromLTRB(
        player.side,
        player.top,
        player.side,
        player.bottom,
      ),
      child: MiniDockSeam(
        merged: merged,
        child: _MiniPlayerSample(
          shape: shape,
          style: style,
          progress: progress,
          width: _phoneBottomWidth - 2 * player.side,
        ),
      ),
    );
    final objectHeight = player.cardHeight + bar.barHeight;
    final dock = Stack(
      children: <Widget>[
        if (merged)
          Positioned(
            key: const ValueKey<String>('phoneBottomMerged'),
            left: player.side,
            right: player.side,
            bottom: bar.bottomClear,
            height: objectHeight,
            child: MiniDockCard(
              shadow: !NavisColorStyleData.of(context).flatNowPlaying,
              radius: math.min(
                miniDockCardRadius(shape, player.coverExtent),
                objectHeight / 2,
              ),
              child: Stack(
                children: mergedDockSeparation(
                  scheme,
                  separation: separation,
                  radius: math.min(
                    miniDockCardRadius(shape, player.coverExtent),
                    objectHeight / 2,
                  ),
                  playerRow: player.cardHeight,
                ),
              ),
            ),
          ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[sample, navBar],
        ),
      ],
    );
    final rows = _pageAbove + player.slotHeight + bar.slotHeight;
    return Container(
      width: _phoneBottomWidth,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(
          bottom: Radius.circular(NavisRadius.xl),
        ),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Stack(
        children: <Widget>[
          // The page runs under the dock, as the shell's does.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: rows,
            child: Padding(
              padding: const EdgeInsets.all(NavisSpace.sm),
              child: Column(
                spacing: NavisSpace.xs,
                children: <Widget>[
                  for (var i = 0; i < 3; i++)
                    Row(
                      spacing: NavisSpace.sm,
                      children: <Widget>[
                        _cover(28, ArtworkShapeRole.cover, index: i),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: NavisSpace.xxs,
                          children: <Widget>[
                            _bar(scheme, 90),
                            _bar(scheme, 56),
                          ],
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: _pageAbove),
            child: dock,
          ),
        ],
      ),
    );
  }
}

/// Mini Player Style and Progress, Nav Bar Style, Floating Nav Labels and
/// Player Separation: the dock as it will look, with a song 40 % played. On
/// the phone it is drawn over the navigation bar (see [_PhoneBottom]);
/// elsewhere the player card alone.
class MiniPlayerPreviewStage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final phoneNavBar = showsNavBarStyleRow(context);
    final style = MiniDockStyle.fromKey(
      ref.watch(
        appSettingsProvider.select(
          (s) =>
              s.asData?.value.miniPlayerStyleFor(phoneNavBar: phoneNavBar) ??
              'floating',
        ),
      ),
    );
    final progress = MiniProgressStyle.fromKey(
      ref.watch(
        appSettingsProvider.select(
          (s) => s.asData?.value.miniPlayerProgress ?? 'ring',
        ),
      ),
    );
    final shape = ref.watch(miniPlayerArtShapeProvider);
    final nav = NavBarStyle.fromKey(
      ref.watch(
        appSettingsProvider.select(
          (s) => s.asData?.value.navBarStyle ?? 'floating',
        ),
      ),
    );
    final labels = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.floatingNavLabels ?? 'labels',
      ),
    );
    final separation = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.playerSeparation ?? 'none',
      ),
    );
    return _Stage(
      children: <Widget>[
        _Captioned(
          caption: switch (style) {
            MiniDockStyle.compact => l10n.appearanceMiniPlayerStyleCompact,
            MiniDockStyle.docked => l10n.appearanceMiniPlayerStyleDocked,
            MiniDockStyle.floating => l10n.appearanceMiniPlayerStyleFloating,
          },
          child: _ShapeSwitcher(
            shape:
                '${style.name}-${progress.name}-$shape-$phoneNavBar-${nav.name}-'
                '$labels-$separation',
            child: phoneNavBar
                ? _PhoneBottom(
                    nav: nav,
                    labels: labels,
                    separation: separation,
                    style: style,
                    progress: progress,
                    shape: shape,
                  )
                : _MiniPlayerSample(
                    shape: shape,
                    style: style,
                    progress: progress,
                  ),
          ),
        ),
      ],
    );
  }
}

/// Density: song rows at the setting's own row height, cover size and
/// padding ([NavisDensityData], what the real lists read). The window is as
/// tall as three comfortable rows, so a compact list shows more of them.
class DensityRowsPreviewStage extends ConsumerWidget {
  const new({super.key});

  static const double _width = 240;
  static const int _rows = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final density = NavisDensityData(ref.watch(densityProvider));
    return _Stage(
      children: <Widget>[
        SizedBox(
          width: _width,
          height: 3 * NavisDensityData.comfortable.trackRowMinHeight,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: 0,
              maxHeight: double.infinity,
              child: Column(
                children: <Widget>[
                  for (var i = 0; i < _rows; i++)
                    AnimatedContainer(
                      key: ValueKey<String>('densityPreviewRow-$i'),
                      duration: MotionPolicy.of(context).tint,
                      constraints: BoxConstraints(
                        minHeight: density.trackRowMinHeight,
                      ),
                      padding: density.trackRowPadding,
                      alignment: AlignmentDirectional.centerStart,
                      child: Row(
                        spacing: NavisSpace.sm,
                        children: <Widget>[
                          _cover(
                            density.listCover,
                            ArtworkShapeRole.cover,
                            index: i,
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: NavisSpace.xxs,
                            children: <Widget>[
                              _bar(scheme, 120),
                              _bar(scheme, 76),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Artwork Size and Artist View Mode: an album grid with the columns and tile
/// size a full-width pane of this window gets at the chosen size, beside the
/// artists as avatars or list rows. The pane is drawn at a fixed width, so the
/// tile count and size are the thing that changes.
// ponytail: window width, not the Library pane (a desktop sidebar or tablet
// rail leaves less), so wide forms may show a column more than the Library;
// pass the real pane width if that ever reads as wrong.
class GridPreviewStage extends ConsumerWidget {
  const new({super.key});

  static const double _pane = 220;
  static const double _paneHeight = 112;

  /// The tiles of [geometry] scaled from the real pane to the drawn one: as
  /// many rows as fit, never more than two.
  Widget _tiles(
    ContentGridGeometry geometry,
    double realPane,
    ArtworkShapeRole role,
    Key key,
  ) {
    final k = _pane / realPane;
    final side = math.min(geometry.extent * k, _paneHeight);
    final gap = geometry.gap * k;
    final rows = ((_paneHeight + gap) / (side + gap)).floor().clamp(1, 2);
    return Column(
      key: key,
      mainAxisSize: MainAxisSize.min,
      spacing: gap,
      children: <Widget>[
        for (var r = 0; r < rows; r++)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: gap,
            children: <Widget>[
              for (var c = 0; c < geometry.columns; c++)
                _cover(side, role, index: r * geometry.columns + c),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final size = ref.watch(gridArtworkSizeProvider);
    final list = ref.watch(artistViewModeProvider) == 'list';
    final width = MediaQuery.sizeOf(context).width;
    final realPane = math.max<double>(
      1,
      width - 2 * ContentLayout.padding(width),
    );
    return _Stage(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: NavisSpace.xl,
      children: <Widget>[
        _Captioned(
          caption: l10n.libraryTabAlbums,
          child: SizedBox(
            width: _pane,
            height: _paneHeight,
            child: Align(
              alignment: Alignment.topLeft,
              child: _ShapeSwitcher(
                shape: '${size.name}-${ref.watch(coverArtShapeProvider)}',
                child: _tiles(
                  ContentLayout.albums(realPane, size),
                  realPane,
                  ArtworkShapeRole.cover,
                  const ValueKey<String>('gridPreviewAlbums'),
                ),
              ),
            ),
          ),
        ),
        _Captioned(
          caption: l10n.libraryTabArtists,
          child: SizedBox(
            width: _pane,
            height: _paneHeight,
            child: Align(
              alignment: Alignment.topLeft,
              child: _ShapeSwitcher(
                shape:
                    '${list ? 'list' : size.name}-'
                    '${ref.watch(artistCardShapeProvider)}',
                child: list
                    ? Column(
                        key: const ValueKey<String>('gridPreviewArtistList'),
                        mainAxisSize: MainAxisSize.min,
                        spacing: NavisSpace.xs,
                        children: <Widget>[
                          for (var i = 0; i < 3; i++)
                            Row(
                              spacing: NavisSpace.sm,
                              children: <Widget>[
                                _cover(32, ArtworkShapeRole.artist, index: i),
                                _bar(scheme, 96),
                              ],
                            ),
                        ],
                      )
                    : _tiles(
                        ContentLayout.artists(realPane, size),
                        realPane,
                        ArtworkShapeRole.artist,
                        const ValueKey<String>('gridPreviewArtists'),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Flat Surfaces: a panel with its shadow, the Now Playing backdrop round a
/// cover, and text over artwork. Each reads its own Flat area from the theme.
class FlatPreviewStage extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return _Stage(
      children: <Widget>[
        _Captioned(
          caption: l10n.appearanceFlatAreaSurfacesLabel,
          child: Card(
            elevation: 6,
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(NavisSpace.sm),
              child: _cover(64, ArtworkShapeRole.cover),
            ),
          ),
        ),
        _Captioned(
          caption: l10n.appearanceFlatAreaNowPlayingLabel,
          child: ClipRRect(
            borderRadius: NavisRadius.mdAll,
            child: SizedBox(
              width: 96,
              height: 96,
              child: NowPlayingBackdrop(
                hasActivePlayback: false,
                previewTint: _sampleTint,
                coverArtId: null,
                coverArtRevision: 0,
                artUrl: null,
                child: Center(child: _cover(56, ArtworkShapeRole.nowPlaying)),
              ),
            ),
          ),
        ),
        _Captioned(
          caption: l10n.appearanceFlatAreaArtworkTextLabel,
          child: const AlbumCardContent(
            artwork: _SampleCover(null, null),
            name: 'Slow Bloom',
            extent: 96,
          ),
        ),
      ],
    );
  }
}

/// Now Playing Layout and Background: a phone-portrait schematic of the
/// selected layout over the selected background. An unknown stored layout
/// draws Classic, like the radio list.
class NowPlayingLayoutPreviewStage extends ConsumerWidget {
  const new({super.key});

  /// Natural size of the drawn phone; [_Stage] scales it to the frame.
  static const double _width = 72;
  static const double _height = 136;

  /// Inside the 1 px outline.
  static const double _inner = _width - 2;

  /// The seek row and the title bars share a width; the waveform row is
  /// 18 tall (the real 36 dp row at about half scale, so the bars read).
  static const double _seekWidth = 64;
  static const double _waveHeight = 18;
  static const double _statusHeight = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final stored = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.nowPlayingLayout ?? 'coverFirst',
      ),
    );
    // Cover with What's Next is retired on phones (QU1): drawn as Modern.
    final phone = nowPlayingUpNextRetired(
      resolveAdaptiveContextFor(context),
      bodyWidth: MediaQuery.sizeOf(context).width,
    );
    final layout =
        const <String>{'classic', 'coverFirst', 'upNext'}.contains(stored) &&
            !(phone && stored == 'upNext')
        ? stored
        : 'coverFirst';
    final background = ref.watch(nowPlayingBackgroundProvider);
    final options = _NowPlayingOptions.watch(context, ref);
    return _Stage(
      children: <Widget>[
        _Captioned(
          caption: switch (layout) {
            'coverFirst' => l10n.appearanceNowPlayingLayoutModern,
            'upNext' => l10n.appearanceNowPlayingLayoutUpNext,
            _ => l10n.appearanceNowPlayingLayoutClassic,
          },
          child: _ShapeSwitcher(
            shape: '$layout-${background.name}',
            child: _schematic(context, layout, background, options),
          ),
        ),
      ],
    );
  }

  Widget _schematic(
    BuildContext context,
    String layout,
    NowPlayingBackground background,
    _NowPlayingOptions options,
  ) {
    final style = NavisColorStyleData.of(context);
    final scheme = Theme.of(context).colorScheme;
    Widget dot(double d, {bool primary = false}) => Container(
      width: d,
      height: d,
      decoration: BoxDecoration(
        color: primary
            ? scheme.primary
            : scheme.onSurfaceVariant.withValues(alpha: 0.5),
        shape: BoxShape.circle,
      ),
    );
    Widget transport(double side, double middle) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: NavisSpace.xs,
      children: <Widget>[dot(side), dot(middle, primary: true), dot(side)],
    );
    Widget text() => SizedBox(
      key: const ValueKey<String>('nowPlayingLayoutTitle'),
      width: _seekWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 3,
        crossAxisAlignment: options.titleStart
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: <Widget>[_bar(scheme, 40), _bar(scheme, 28)],
      ),
    );
    Widget seek() {
      const key = ValueKey<String>('nowPlayingLayoutSeek');
      final style = options.waveformStyle;
      if (style == null) {
        return Container(
          key: key,
          width: _seekWidth,
          height: 3,
          decoration: BoxDecoration(
            color: scheme.onSurfaceVariant.withValues(alpha: 0.3),
            borderRadius: NavisRadius.pillAll,
          ),
        );
      }
      // The real track and playhead shapes on a fixed sample, frozen at 40 %.
      return SizedBox(
        key: key,
        width: _seekWidth,
        height: _waveHeight,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2,
            // No overlay inset: the bars get the whole row width.
            padding: EdgeInsets.zero,
            activeTrackColor: scheme.primary,
            inactiveTrackColor: scheme.onSurfaceVariant.withValues(alpha: 0.5),
            thumbColor: scheme.primary,
            trackShape: WaveformTrackShape(
              line: const RoundedRectSliderTrackShape(),
              peaks: _samplePeaks,
              style: style,
              bars: kWaveformBarsPhone,
              background: scheme.surface,
            ),
            thumbShape: options.waveformHandle
                ? PlayheadThumbShape(
                    height: _waveHeight,
                    outline: scheme.surface,
                  )
                : SliderComponentShape.noThumb,
            overlayShape: const RowHeightOverlayShape(_waveHeight),
          ),
          child: ExcludeFocus(
            child: IgnorePointer(
              child: NavisSlider(value: _sampleProgress, onChanged: (_) {}),
            ),
          ),
        ),
      );
    }

    Widget nextRow() => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: NavisSpace.xs,
      children: <Widget>[_cover(8, ArtworkShapeRole.cover), _bar(scheme, 32)],
    );
    final body = switch (layout) {
      'coverFirst' => <Widget>[
        _modernCover(scheme, style, options),
        text(),
        seek(),
        transport(10, 18),
      ],
      'upNext' => <Widget>[
        _cover(36, ArtworkShapeRole.nowPlaying),
        text(),
        seek(),
        transport(8, 14),
        Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 3,
          children: <Widget>[nextRow(), nextRow()],
        ),
      ],
      _ => <Widget>[
        _cover(48, ArtworkShapeRole.nowPlaying),
        text(),
        seek(),
        transport(10, 18),
      ],
    };
    return Container(
      key: ValueKey<String>('nowPlayingLayoutSchematic-$layout'),
      width: _width,
      height: _height,
      decoration: BoxDecoration(borderRadius: NavisRadius.mdAll),
      clipBehavior: Clip.antiAlias,
      child: NowPlayingBackdrop(
        hasActivePlayback: false,
        // Plain is the bare surface: no tint to pass.
        previewTint: background == NowPlayingBackground.plain
            ? null
            : _sampleTint,
        coverArtId: null,
        coverArtRevision: 0,
        artUrl: null,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // No cover to blur without playback: a blurred placeholder
            // stands in for the Artwork background.
            // Flat Now Playing draws no artwork layer, as the real screen.
            if (nowPlayingShowsArtworkLayer(
              background: background,
              flat: style.flatNowPlaying,
              hasImage: true,
            ))
              Opacity(
                key: const ValueKey<String>('nowPlayingLayoutArtworkBackdrop'),
                opacity: 0.5,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                  child: _cover(_height, ArtworkShapeRole.nowPlaying),
                ),
              ),
            Padding(
              padding: EdgeInsets.only(
                top: layout == 'coverFirst' ? 0 : NavisSpace.sm,
              ),
              child: Column(
                spacing: layout == 'coverFirst' ? 4 : 5,
                children: body,
              ),
            ),
            // The phone status bar, which only Modern's body runs under.
            if (layout == 'coverFirst' && options.touch) _statusBar(options),
          ],
        ),
      ),
    );
  }

  /// The Modern cover band: the cover edge to edge, or with Show Full Cover a
  /// card with the Card Effect around it. Push Status Bar Down starts the band
  /// below the status bar, over a strip of the cover's own colour.
  Widget _modernCover(
    ColorScheme scheme,
    NavisColorStyleData style,
    _NowPlayingOptions options,
  ) {
    final band = _inner - (options.pushDown ? _statusHeight : 0);
    final Widget cover;
    if (options.fullCover) {
      // Real values (14 dp radius, 16 dp margin, 24 dp blur) at about a fifth.
      final side = math.min(_inner - 2 * 6, band - 2 * 6);
      final glow = options.cardEffect == NowPlayingCardEffect.glow;
      cover = Center(
        child: DecoratedBox(
          key: const ValueKey<String>('nowPlayingLayoutFullCoverCard'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(NavisRadius.xs),
            boxShadow: style.shadows(FlatArea.nowPlaying, <BoxShadow>[
              glow
                  ? BoxShadow(
                      color: _sampleTint.withValues(
                        alpha: nowPlayingGlowAlpha(
                          _sampleTint.computeLuminance(),
                        ),
                      ),
                      blurRadius: nowPlayingGlowBlur((band - side) / 2),
                    )
                  : const BoxShadow(
                      color: Color.fromARGB(0x59, 0, 0, 0),
                      blurRadius: 5,
                      offset: Offset(0, 2),
                    ),
            ]),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(NavisRadius.xs),
            child: _SampleCover(side, null),
          ),
        ),
      );
    } else {
      // Edge to edge, with no corner shape.
      cover = const _SampleCover(null, null);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (options.pushDown)
          Container(
            key: const ValueKey<String>('nowPlayingLayoutStatusStrip'),
            width: _inner,
            height: _statusHeight,
            color: nowPlayingStatusStripColour(
              CoverColourField.uniform(_sampleTint),
              scheme.surface,
            ),
          ),
        SizedBox(
          key: const ValueKey<String>('nowPlayingLayoutCoverBand'),
          width: _inner,
          height: band,
          child: cover,
        ),
      ],
    );
  }

  Widget _statusBar(_NowPlayingOptions options) => Positioned(
    top: 0,
    left: 0,
    right: 0,
    height: _statusHeight,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Row(
        key: const ValueKey<String>('nowPlayingLayoutStatusBar'),
        spacing: 2,
        children: <Widget>[
          for (final w in const <double>[8, 0, 2, 2, 5])
            if (w == 0)
              const Spacer()
            else
              Container(
                width: w,
                height: 2,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.85),
                  borderRadius: NavisRadius.pillAll,
                ),
              ),
        ],
      ),
    ),
  );
}

/// What Now Playing options the schematic draws, from the live settings. The
/// waveform is app-wide (off in Performance Mode); the title,
/// full cover and status bar are the touch player's, so the desktop shell
/// draws none of them (the rows are hidden there too).
@immutable
class _NowPlayingOptions {
  const _NowPlayingOptions({
    required this.waveformStyle,
    required this.waveformHandle,
    required this.titleStart,
    required this.fullCover,
    required this.cardEffect,
    required this.pushDown,
    required this.touch,
  });

  factory _NowPlayingOptions.watch(BuildContext context, WidgetRef ref) {
    final v = ref.watch(appSettingsProvider.select((s) => s.asData?.value));
    final touch = showsMiniPlayerStyleRow(context);
    final waveform =
        waveformPlatformSupported &&
        (v?.waveformSeekBar ?? 'always') != 'off' &&
        !ref.watch(performanceModeActiveProvider);
    return _NowPlayingOptions(
      waveformStyle: waveform ? v?.waveformStyle ?? 'bars' : null,
      waveformHandle: v?.waveformShowHandle ?? false,
      titleStart: touch && v?.nowPlayingTitleAlign == 'start',
      fullCover: touch && (v?.nowPlayingFullCover ?? false),
      cardEffect: v?.nowPlayingCardEffect ?? NowPlayingCardEffect.shadow,
      pushDown: touch && (v?.nowPlayingPushStatusBar ?? false),
      touch: touch,
    );
  }

  /// `bars`, `mirrored` or `smooth`; null draws the plain bar.
  final String? waveformStyle;
  final bool waveformHandle;

  /// The touch player (phone/tablet): it alone has the status bar row.
  final bool touch;
  final bool titleStart;
  final bool fullCover;
  final NowPlayingCardEffect cardEffect;
  final bool pushDown;
}

/// A fixed loudness shape for the schematic's waveform: no song is playing.
final WaveformPeaks _samplePeaks = () {
  final rms = Uint8List.fromList(<int>[
    for (var i = 0; i < 96; i++)
      (150 +
              90 *
                  math.sin(i * 0.31).abs() *
                  (0.6 + 0.4 * math.sin(i * 0.07 + 1)))
          .round(),
  ]);
  return WaveformPeaks(rms: rms, peak: rms, durationMs: 9600);
}();

/// Every Colors section but Album Art Shade: a phone-portrait Now Playing
/// card beside a Home strip (two album tiles, the mini player in the chosen
/// style, a nav row), all drawn from the live theme, so Theme Mode, Color
/// Style, Accent, Dynamic Album Color, Fine-Tune and Night Schedule show
/// through with no plumbing of their own.
class MiniScreenPreviewStage extends ConsumerWidget {
  const new({super.key});

  static const double _card = 104;
  static const double _strip = 168;
  static const double _inset = 6;
  static const double _height = 134;

  /// The album tiles' side. A card's caption sits on its cover, so the whole
  /// square fits the strip between the top and the mini player.
  static const double _tile = 60;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shape = ref.watch(miniPlayerArtShapeProvider);
    final phoneNavBar = showsNavBarStyleRow(context);
    final style = MiniDockStyle.fromKey(
      ref.watch(
        appSettingsProvider.select(
          (s) =>
              s.asData?.value.miniPlayerStyleFor(phoneNavBar: phoneNavBar) ??
              'floating',
        ),
      ),
    );
    final progress = MiniProgressStyle.fromKey(
      ref.watch(
        appSettingsProvider.select(
          (s) => s.asData?.value.miniPlayerProgress ?? 'ring',
        ),
      ),
    );
    final plain =
        ref.watch(nowPlayingBackgroundProvider) == NowPlayingBackground.plain;
    return _Stage(
      children: <Widget>[
        // Inside the stage's text-scale clamp, so Flat text over artwork
        // measures its caption at the size it is drawn.
        Builder(
          builder: (context) {
            // Flat text over artwork stacks the caption under the cover.
            final captions = albumCardExtraHeight(context);
            return DecoratedBox(
              key: const ValueKey<String>('miniScreenSurface'),
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                borderRadius: NavisRadius.mdAll,
              ),
              child: Padding(
                padding: const EdgeInsets.all(_inset),
                child: SizedBox(
                  width: _card + _inset + _strip,
                  height: _height + captions,
                  child: Row(
                    spacing: _inset,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      SizedBox(
                        width: _card,
                        child: ClipRRect(
                          borderRadius: NavisRadius.smAll,
                          child: NowPlayingBackdrop(
                            hasActivePlayback: false,
                            previewTint: plain ? null : _sampleTint,
                            coverArtId: null,
                            coverArtRevision: 0,
                            artUrl: null,
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 3,
                                children: <Widget>[
                                  _cover(56, ArtworkShapeRole.nowPlaying),
                                  Text(
                                    _sampleAlbum,
                                    key: const ValueKey<String>(
                                      'miniScreenTitle',
                                    ),
                                    maxLines: 1,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    _sampleAlbumArtist,
                                    maxLines: 1,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                  DecoratedBox(
                                    key: const ValueKey<String>(
                                      'miniScreenPlay',
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.primary,
                                      shape: BoxShape.circle,
                                    ),
                                    child: SizedBox.square(
                                      dimension: 24,
                                      child: Icon(
                                        Icons.play_arrow,
                                        size: 16,
                                        color: scheme.onPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: _strip,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            _ShapeSwitcher(
                              shape: ref.watch(coverArtShapeProvider),
                              child: _stillCaptions(
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceEvenly,
                                  children: <Widget>[
                                    for (final (i, name) in const <String>[
                                      'Orchard',
                                      'Sundial',
                                    ].indexed)
                                      AlbumCardContent(
                                        artwork: _SampleCover(
                                          null,
                                          null,
                                          index: i,
                                        ),
                                        name: name,
                                        artist: _sampleAlbumArtist,
                                        extent: _tile,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            // The sample is drawn at 200 px; scaled to the strip.
                            FittedBox(
                              child: _ShapeSwitcher(
                                shape: '${style.name}-${progress.name}-$shape',
                                child: _MiniPlayerSample(
                                  shape: shape,
                                  style: style,
                                  progress: progress,
                                ),
                              ),
                            ),
                            _navRow(scheme, active: 0),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Album Art Shade: three placeholder album tiles with the real caption, so
/// the shade a toggle picks shows on the titles.
// ponytail: placeholder covers carry no id, so Use Cover Color shows the
// page-colour fade a real card shows before its cover loads; give the tiles
// a sample cover colour if that ever reads as wrong.
class AlbumArtShadePreviewStage extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _Stage(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: NavisSpace.sm,
      children: <Widget>[
        _ShapeSwitcher(
          shape: ref.watch(albumTitleShadeModeProvider).name,
          child: _stillCaptions(
            Row(
              spacing: NavisSpace.sm,
              children: <Widget>[
                for (final (i, name) in const <String>[
                  _sampleAlbum,
                  'Orchard',
                  'Sundial',
                ].indexed)
                  AlbumCardContent(
                    artwork: _SampleCover(null, null, index: i),
                    name: name,
                    artist: _sampleAlbumArtist,
                    extent: 96,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// Interface pages (Home & Library) ------------------------------------------

/// Sample song for the Song Titles stage: a long base and a version, so the
/// row truncates in both modes.
const String _sampleSongBase = 'Low Tide Over the Harbour Signals';
const String _sampleSongVersion = '(Remastered 2011)';

/// Keep Song Versions Visible: one song row whose title is the real
/// [MarqueeText], so the version is kept whole at the end (on) or the title
/// ends in a plain ellipsis (off), with no plumbing of its own: the setting
/// reaches it through the app-wide density scope.
class SongTitlesPreviewStage extends StatelessWidget {
  const new({super.key});

  /// Narrow enough that the title truncates, wide enough that the version
  /// stays under the 55% share [MarqueeText] allows it.
  static const double _titleWidth = 260;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _Stage(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        _cover(48, ArtworkShapeRole.cover),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: NavisSpace.xxs,
          children: <Widget>[
            SizedBox(
              width: _titleWidth,
              // Never scrolls: the stage is decorative, and the text change
              // is the preview.
              child: MarqueeText(
                '$_sampleSongBase $_sampleSongVersion',
                key: const ValueKey<String>('songTitlesSample'),
                active: false,
                style: theme.textTheme.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              _sampleAlbumArtist,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        Text(
          '3:42',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Home Sections: the first sections Home shows, as a heading over a row of
/// tiles, in Home's own order and visibility. Follows a drop, not a drag.
// ponytail: ReorderableListView exposes no order mid-drag; the stage changes
// on drop. Per-section shapes (the board draws one each) are generic tiles.
class HomeSectionsPreviewStage extends ConsumerWidget {
  const new({super.key});

  static const int _rows = 2;
  static const double _tile = 40;
  static const int _tiles = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ids = ref.watch(visibleHomeSectionIdsProvider);
    final shown = ids.take(_rows).toList(growable: false);
    // The footer ends Home: only when the list ends within the stage.
    final footer = ids.length <= _rows;
    final shape = ref.watch(coverArtShapeProvider);
    return _Stage(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        _ShapeSwitcher(
          shape: '${shown.join(',')}-$footer-$shape',
          child: _stillCaptions(
            SizedBox(
              width: _tiles * _tile + (_tiles - 1) * NavisSpace.sm,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: NavisSpace.sm,
                children: <Widget>[
                  for (final id in shown)
                    Column(
                      key: ValueKey<String>('homeStageSection-$id'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: NavisSpace.xs,
                      children: <Widget>[
                        Text(
                          homeSectionLabel(l10n, id),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Row(
                          spacing: NavisSpace.sm,
                          children: <Widget>[
                            for (var i = 0; i < _tiles; i++)
                              _cover(_tile, ArtworkShapeRole.cover, index: i),
                          ],
                        ),
                        _bar(scheme, _tile),
                      ],
                    ),
                  if (footer)
                    Text(
                      l10n.homeMoreShelvesFooter,
                      key: const ValueKey<String>('homeStageFooter'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Page Visibility: a mini Library (title, one dash per page, two tiles, the
/// nav row) beside the page picker, both from the pages that are on, in their
/// order. A page that is off drops out of both.
class LibraryPagesPreviewStage extends ConsumerWidget {
  const new({super.key});

  static const double _phoneWidth = 106;
  static const double _pickerWidth = 150;
  static const double _height = 164;
  static const double _row = 20;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sections = ref.watch(visibleLibrarySectionsProvider);
    final counts = <LibrarySection, int?>{
      for (final section in sections)
        section: ref.watch(librarySectionCountProvider(section)),
    };
    return _Stage(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        _ShapeSwitcher(
          shape: sections.map((s) => s.name).join(','),
          child: Row(
            spacing: NavisSpace.md,
            children: <Widget>[
              DecoratedBox(
                key: const ValueKey<String>('libraryStagePhone'),
                decoration: BoxDecoration(
                  color: theme.scaffoldBackgroundColor,
                  borderRadius: NavisRadius.mdAll,
                ),
                child: SizedBox(
                  width: _phoneWidth,
                  height: _height,
                  child: Padding(
                    padding: const EdgeInsets.all(NavisSpace.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                sections.isEmpty
                                    ? ''
                                    : librarySectionLabel(l10n, sections.first),
                                key: const ValueKey<String>(
                                  'libraryStageTitle',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.expand_more,
                              size: 14,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                        const SizedBox(height: NavisSpace.xs),
                        Row(
                          key: const ValueKey<String>('libraryStageDashes'),
                          spacing: 3,
                          children: <Widget>[
                            for (var i = 0; i < sections.length; i++)
                              Container(
                                width: i == 0 ? 16 : 8,
                                height: 3,
                                decoration: BoxDecoration(
                                  color: i == 0
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant.withValues(
                                          alpha: 0.5,
                                        ),
                                  borderRadius: NavisRadius.xsAll,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: NavisSpace.sm),
                        Row(
                          spacing: NavisSpace.xs,
                          children: <Widget>[
                            for (var i = 0; i < 2; i++)
                              _cover(32, ArtworkShapeRole.cover, index: i),
                          ],
                        ),
                        const Spacer(),
                        _navRow(scheme, active: 1),
                      ],
                    ),
                  ),
                ),
              ),
              DecoratedBox(
                key: const ValueKey<String>('libraryStagePicker'),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: NavisRadius.mdAll,
                ),
                child: SizedBox(
                  width: _pickerWidth,
                  height: _height,
                  child: Padding(
                    padding: const EdgeInsets.all(NavisSpace.sm),
                    child: Column(
                      children: <Widget>[
                        for (var i = 0; i < sections.length; i++)
                          SizedBox(
                            key: ValueKey<String>(
                              'libraryStageRow-${sections[i].name}',
                            ),
                            height: _row,
                            child: Row(
                              spacing: NavisSpace.xs,
                              children: <Widget>[
                                Icon(
                                  librarySectionIcon(sections[i]),
                                  size: 14,
                                  color: i == 0
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                Expanded(
                                  child: Text(
                                    librarySectionLabel(l10n, sections[i]),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: i == 0 ? scheme.primary : null,
                                          fontWeight: i == 0
                                              ? FontWeight.w600
                                              : null,
                                        ),
                                  ),
                                ),
                                if (counts[sections[i]] case final count?)
                                  Text(
                                    '$count',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                if (i == 0)
                                  Icon(
                                    Icons.check,
                                    size: 14,
                                    color: scheme.primary,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
