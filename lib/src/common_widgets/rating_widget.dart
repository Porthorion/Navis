import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/star_button.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

class RatingWidget extends StatefulWidget {
  const new({
    required this.rating,
    required this.onChanged,
    super.key,
    this.maxRating = 5,
    this.iconSize = 18,
    this.compact = false,
    this.dense = false,
    this.starPitch,
  });

  final int? rating;

  /// Null draws the stars read-only: no tap target, no button semantics.
  final ValueChanged<int>? onChanged;
  final int maxRating;
  final double iconSize;
  final bool compact;

  /// Icon-sized stars with no extra hit area, for the Now Playing info chip,
  /// which has no room to grow.
  final bool dense;

  /// Draws the stars this far apart (start to start) with each hit area still
  /// [kMinInteractiveDimension] wide: neighbouring hit areas overlap, the later
  /// star winning the overlap. Null spaces them by their own width.
  final double? starPitch;

  @override
  State<RatingWidget> createState() => _RatingWidgetState();
}

class _RatingWidgetState extends State<RatingWidget>
    with SingleTickerProviderStateMixin {
  // Created on the first tap, so list rows hold no ticker until then.
  AnimationController? _bounce;
  Animation<double>? _bounceScale;
  int _bouncedStar = 0;

  @override
  void dispose() {
    _bounce?.dispose();
    super.dispose();
  }

  void _bounceStar(int star) {
    if (MotionPolicy.of(context).reduceMotion) {
      return;
    }
    final controller = _bounce ??= AnimationController(
      vsync: this,
      duration: kLikeBounceDuration,
    );
    _bounceScale ??= likeBounce.animate(controller);
    setState(() => _bouncedStar = star);
    controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final effectiveRating = widget.rating ?? 0;
    final dense = widget.dense;
    final compact = widget.compact;
    final iconSize = widget.iconSize;
    final pitch = widget.starPitch;
    final onChanged = widget.onChanged;
    final hitWidth = pitch != null
        ? kMinInteractiveDimension
        : dense
        ? iconSize
        : (compact ? 28.0 : kMinInteractiveDimension);
    final hitHeight = dense ? iconSize : kMinInteractiveDimension;

    Widget starAt(int i) {
      final filled = i <= effectiveRating;
      void onTap() {
        NavisHaptics.tick(HapticCategory.likesAndAlerts);
        // Setting a rating pulses the tapped star; clearing does not.
        if (i != effectiveRating) {
          _bounceStar(i);
        }
        onChanged!(i == effectiveRating ? 0 : i);
      }

      final star = Icon(
        filled ? Icons.star : Icons.star_border,
        size: iconSize,
        color: filled
            ? Theme.of(context).colorScheme.secondary
            : Theme.of(context).colorScheme.onSurfaceVariant,
      );
      // The icon stays small; the hit area is 48 px tall. Paint-only scale: the
      // dense chip's layout stays put.
      final box = SizedBox(
        width: hitWidth,
        height: hitHeight,
        child: Center(
          child: i == _bouncedStar && _bounceScale != null
              ? ScaleTransition(
                  key: const ValueKey<String>('ratingStarBounce'),
                  scale: _bounceScale!,
                  child: star,
                )
              : star,
        ),
      );
      if (onChanged == null) return ExcludeSemantics(child: box);
      return Semantics(
        button: true,
        selected: filled,
        label: l10n.ratingStarLabel(i),
        excludeSemantics: true,
        onTap: onTap,
        child: InkResponse(onTap: onTap, radius: compact ? 16 : 20, child: box),
      );
    }

    if (pitch != null) {
      return SizedBox(
        width: (widget.maxRating - 1) * pitch + hitWidth,
        height: hitHeight,
        child: Stack(
          children: <Widget>[
            for (var i = 1; i <= widget.maxRating; i++)
              PositionedDirectional(
                start: (i - 1) * pitch,
                top: 0,
                width: hitWidth,
                height: hitHeight,
                child: starAt(i),
              ),
          ],
        ),
      );
    }
    // Stars share the row's width, so a narrow parent (a dialog at 320 dp)
    // never overflows; compact list-tile rows prefer narrower stars.
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 1; i <= widget.maxRating; i++) Flexible(child: starAt(i)),
      ],
    );
  }
}
