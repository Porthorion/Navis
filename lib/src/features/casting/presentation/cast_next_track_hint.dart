import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// "Applies from the next track" with an optional "Apply now", shown only
/// while processing reaches the receiver through Navis rendering
/// ([castRenderedProvider]); empty otherwise.
class CastNextTrackHint extends ConsumerStatefulWidget {
  const new({this.card = false, super.key});

  /// The Now Playing form: a 48 dp rounded card in place of the info chip,
  /// instead of the plain row under a panel.
  final bool card;

  @override
  ConsumerState<CastNextTrackHint> createState() => _CastNextTrackHintState();
}

class _CastNextTrackHintState extends ConsumerState<CastNextTrackHint> {
  // A restart is audible; one tap at a time.
  bool _applying = false;

  Future<void> _applyNow() async {
    if (_applying) return;
    setState(() => _applying = true);
    try {
      await ref.read(castControllerProvider).applyProcessingNow();
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(castRenderedProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(
          Icons.info_outline,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        // Text keeps its natural width; Apply now wraps below when the
        // row is too narrow (large text, small phones).
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                l10n.castNextTrackHint,
                key: const ValueKey<String>('castNextTrackHint'),
                style: theme.textTheme.bodySmall,
              ),
              if (ref.watch(castApplyNowProvider))
                Tooltip(
                  message: l10n.castApplyNowHint,
                  child: TextButton(
                    key: const ValueKey<String>('castApplyNow'),
                    onPressed: _applying ? null : () => unawaited(_applyNow()),
                    child: Text(l10n.castApplyNow),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    if (!widget.card) {
      return Padding(padding: const EdgeInsets.only(top: 12), child: row);
    }
    return DecoratedBox(
      key: const ValueKey<String>('castNextTrackHintCard'),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: NavisRadius.lgAll,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: row,
      ),
    );
  }
}
