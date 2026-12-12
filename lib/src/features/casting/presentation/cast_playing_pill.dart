import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_device_picker.dart';

/// The Now Playing "Playing on {device}" pill above the cover. A tap opens the
/// device picker. Empty while playback is local. The text stays on one line
/// (scaling capped at 1.3x, then an ellipsis) inside a 48 dp target.
class CastPlayingPill extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final device = ref.watch(castActiveDeviceNameProvider);
    if (device == null) return const SizedBox.shrink();
    final label = AppLocalizations.of(context)!.castPlayingOn(device);
    final primary = Theme.of(context).colorScheme.primary;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: () => unawaited(showCastDevicePicker(context, ref)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            heightFactor: 1,
            child: Material(
              color: primary.withValues(alpha: 0.14),
              shape: StadiumBorder(
                side: BorderSide(color: primary.withValues(alpha: 0.35)),
              ),
              child: InkWell(
                key: const ValueKey<String>('castPlayingPill'),
                customBorder: const StadiumBorder(),
                onTap: () => unawaited(showCastDevicePicker(context, ref)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.cast_connected, size: 16, color: primary),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                color: primary,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
