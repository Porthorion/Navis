import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/presentation/now_playing_backdrop.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/motion_policy.dart';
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

/// A placeholder cover (no id, so no server request).
Widget _cover(double side, ArtworkShapeRole shape) =>
    CoverArtImage(coverArtId: null, width: side, height: side, shape: shape);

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
              for (final name in const <String>[_sampleAlbum, 'Sundial'])
                AlbumCardContent(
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
                  child: ArtistCard.grid(artist: _artist),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The Cover Shape stage: the Now Playing cover and the mini player card
/// that follows it (a square strip with a top hairline when the style is
/// Docked, which has no card).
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
            shape: ref.watch(nowPlayingArtShapeProvider),
            child: _MiniPlayerSample(
              shape: ref.watch(nowPlayingArtShapeProvider),
              docked:
                  ref.watch(
                    appSettingsProvider.select(
                      (s) => s.asData?.value.miniPlayerStyle,
                    ),
                  ) ==
                  'docked',
            ),
          ),
        ),
      ],
    );
  }
}

/// The phone mini player drawn at 200 px: cover, two text bars, play.
class _MiniPlayerSample extends StatelessWidget {
  const new({required this.shape, required this.docked});

  final String shape;
  final bool docked;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget bar(double width) => Container(
      width: width,
      height: 6,
      decoration: BoxDecoration(
        color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
        borderRadius: NavisRadius.xsAll,
      ),
    );
    final row = Padding(
      padding: const EdgeInsets.all(kMiniDockInset),
      child: Row(
        spacing: NavisSpace.xs,
        children: <Widget>[
          _cover(48, ArtworkShapeRole.nowPlaying),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: NavisSpace.xxs,
              children: <Widget>[bar(80), bar(52)],
            ),
          ),
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: scheme.primary,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.play_arrow, size: 20, color: scheme.onPrimary),
          ),
        ],
      ),
    );
    return SizedBox(
      width: 200,
      child: docked
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: row,
            )
          : MiniDockCard(radius: miniDockCardRadius(shape, 48), child: row),
    );
  }
}

/// Flat Surfaces: a panel with its shadow, the Now Playing backdrop round a
/// cover, and text over artwork. Each reads its own Flat area from the theme.
class FlatPreviewStage extends StatelessWidget {
  const new({super.key});

  /// A stand-in for the playing cover's tint, so the Now Playing backdrop
  /// shows its gradient (or the Flat solid wash) with nothing playing.
  static const Color _tint = Color(0xFF7C6FD8);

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
                previewTint: _tint,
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
          child: const AlbumCardContent(name: 'Slow Bloom', extent: 96),
        ),
      ],
    );
  }
}
