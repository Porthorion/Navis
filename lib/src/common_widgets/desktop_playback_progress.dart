import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/routing/desktop_layout.dart';

/// Keeps playback times visible beside or below the available seek space.
class DesktopPlaybackProgress extends StatelessWidget {
  const new({
    required this.elapsed,
    required this.total,
    required this.seekBar,
    required this.liveLabel,
    this.isLive = false,
    super.key,
  });
  final String elapsed;
  final String total;
  final Widget seekBar;
  final String liveLabel;
  final bool isLive;

  static TextStyle? _style(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static Size _measure(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: _style(context)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  /// Player bar height: 72 at text scale 1, growing only when the transport
  /// row, seek row and labels, or the title, artist and remote-source lines
  /// no longer fit at the current text scale. The bar spans the full window
  /// width, so the centre cluster width (the seek bar's room, casting on as the
  /// worst case) follows exactly from the window width.
  static double playerHeight(BuildContext context) {
    final label = _measure(context, '00:00:00');
    final centre = desktopPlayerBarClusters(
      MediaQuery.sizeOf(context).width,
      actions: 6,
    ).centre;
    final stackedRows = label.width * 2 + 16 + 120 <= centre
        ? 0
        : (label.width * 2 + 8 <= centre ? 1 : 2);
    // Transport row + gap + seek row (+ stacked labels) + vertical insets.
    final controls =
        40 + 4 + math.max(20, label.height) + stackedRows * label.height + 8;
    // Title, artist and a remote-source line at the current text scale, plus
    // paddings.
    final text = Theme.of(context).textTheme;
    double line(TextStyle? style) => scaledLineHeight(context, style);
    final metadata = line(text.bodyMedium) + line(text.bodySmall) * 2 + 2 + 8;
    return math.max(72, math.max(controls, metadata));
  }

  @override
  Widget build(BuildContext context) {
    final style = _style(context);
    if (isLive) return Center(child: Text(liveLabel, style: style));
    final elapsedSize = _measure(context, elapsed);
    final totalSize = _measure(context, total);
    Widget label(String value, String key) =>
        Text(value, key: ValueKey(key), style: style, maxLines: 1);
    final bar = SizedBox(height: 20, child: seekBar);
    return LayoutBuilder(
      builder: (context, constraints) {
        final inline =
            constraints.maxWidth >=
            elapsedSize.width + totalSize.width + 16 + 120;
        if (inline) {
          return Row(
            key: const ValueKey('desktopProgressInline'),
            children: [
              label(elapsed, 'desktopPlayerElapsed'),
              const SizedBox(width: 8),
              Expanded(child: bar),
              const SizedBox(width: 8),
              label(total, 'desktopPlayerTotal'),
            ],
          );
        }
        return Column(
          key: const ValueKey('desktopProgressStacked'),
          mainAxisSize: MainAxisSize.min,
          children: [
            bar,
            if (elapsedSize.width + totalSize.width + 8 <= constraints.maxWidth)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  label(elapsed, 'desktopPlayerElapsed'),
                  label(total, 'desktopPlayerTotal'),
                ],
              )
            else ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: label(elapsed, 'desktopPlayerElapsed'),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: label(total, 'desktopPlayerTotal'),
              ),
            ],
          ],
        );
      },
    );
  }
}
