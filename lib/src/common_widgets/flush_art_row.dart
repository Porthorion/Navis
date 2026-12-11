import 'package:material_ui/material_ui.dart';

/// Art flush on the start, top and bottom edges of a rounded, clipping card,
/// beside [child]: the card's clip draws the outer corners, so the art itself
/// stays square. The art slot is always [artWidth] wide and as tall as the
/// card, which is as tall as [child] and at least [artWidth]: square at the
/// default text size, a centre crop when larger text makes the card taller.
class FlushArtRow extends StatelessWidget {
  const new({
    required this.art,
    required this.artWidth,
    required this.child,
    this.artKey,
    super.key,
  });

  /// Fills the slot (a cover-fit image with no radius).
  final Widget art;
  final double artWidth;

  /// Keys the art slot, for its rect.
  final Key? artKey;

  /// Everything beside the art, with its own padding.
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: artWidth),
    child: Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        Padding(
          padding: EdgeInsetsDirectional.only(start: artWidth),
          child: child,
        ),
        PositionedDirectional(
          start: 0,
          top: 0,
          bottom: 0,
          width: artWidth,
          child: KeyedSubtree(key: artKey, child: art),
        ),
      ],
    ),
  );
}
