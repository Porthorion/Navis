import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';

/// A header title that gains a "Playing on {device}" subtitle while casting;
/// while playback is local (or the flag is off) it is the plain [Text].
class CastTitleWithStatus extends ConsumerWidget {
  const new({required this.title, this.titleStyle, super.key});

  final String title;
  final TextStyle? titleStyle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Text(title, style: titleStyle);
    final device = ref.watch(castActiveDeviceNameProvider);
    if (device == null) return text;
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        text,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.cast_connected,
              size: 14,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                AppLocalizations.of(context)!.castPlayingOn(device),
                key: const ValueKey<String>('castStatusLine'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
