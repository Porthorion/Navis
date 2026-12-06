import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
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

/// Decorative natural-size content scaled down to the frame; text scale is
/// pinned so the drawing keeps its proportions.
class _Stage extends StatelessWidget {
  const new({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1,
      child: Center(
        child: FittedBox(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: NavisSpace.md,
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
    return _Stage(
      children: <Widget>[
        _ShapeSwitcher(
          shape: ref.watch(coverArtShapeProvider),
          child: Row(
            spacing: NavisSpace.sm,
            children: <Widget>[
              for (final name in const <String>[_sampleAlbum, 'Slow Bloom'])
                AlbumCardContent(name: name, artist: _artist.name, extent: 72),
            ],
          ),
        ),
        _ShapeSwitcher(
          shape: ref.watch(artistCardShapeProvider),
          child: Row(
            spacing: NavisSpace.sm,
            children: <Widget>[
              for (var i = 0; i < 3; i++)
                SizedBox(
                  width: 64,
                  height: 92,
                  child: ArtistCard.grid(artist: _artist),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The Now Playing cover. Interim: the mini player joins it later.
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
      ],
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
