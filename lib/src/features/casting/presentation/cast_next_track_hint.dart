import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';

/// "Applies from the next track" with an optional "Apply now", shown only
/// while the cast session plays Navis-rendered audio; empty otherwise.
class CastNextTrackHint extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(castRenderedProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            Icons.info_outline,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.castNextTrackHint,
              key: const ValueKey<String>('castNextTrackHint'),
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (ref.watch(castApplyNowProvider))
            Flexible(
              child: Tooltip(
                message: l10n.castApplyNowHint,
                child: TextButton(
                  key: const ValueKey<String>('castApplyNow'),
                  onPressed: () => unawaited(
                    ref.read(castControllerProvider).applyProcessingNow(),
                  ),
                  child: Text(l10n.castApplyNow),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
