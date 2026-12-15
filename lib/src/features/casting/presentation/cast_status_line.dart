import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';

/// The "Playing on" line under a header title stops growing at this text
/// scale (secondary text, like the queue position beside it), so a two-line
/// header stays within the room a short phone body has for it.
const double castStatusMaxTextScale = 1.3;

/// A header title that gains a "Playing on {device}" subtitle while casting;
/// while playback is local (or the flag is off) it is the plain [Text].
class CastTitleWithStatus extends ConsumerWidget {
  const new({required this.title, this.titleStyle, super.key});

  final String title;
  final TextStyle? titleStyle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One line, so the header is as tall as its reserve
    // (`nowPlayingQueueHeaderHeight`) at any text scale.
    final text = Text(
      title,
      style: titleStyle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final device = ref.watch(castActiveDeviceNameProvider);
    if (device == null) return text;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        text,
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: castStatusMaxTextScale,
          child: CastStatusLine(
            device: device,
            textKey: const ValueKey<String>('castStatusLine'),
          ),
        ),
      ],
    );
  }
}

/// The cast icon and "Playing on {device}" text, shared by the title status and
/// the Now Playing peek header. The text takes the width the row is given and
/// ellipsizes; [textKey] goes on it.
class CastStatusLine extends StatelessWidget {
  const new({required this.device, this.textKey, super.key});

  final String device;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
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
            key: textKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
