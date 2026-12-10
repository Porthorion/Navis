import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

/// A dismissible status notice on the mini player's surface: a [glyph], a
/// [title], an optional one-line [detail], an optional accent action and a
/// close button. It announces itself to screen readers when it appears.
class StatusCard extends StatelessWidget {
  const new({
    required this.glyph,
    required this.title,
    required this.onDismiss,
    this.detail,
    this.actionLabel,
    this.onAction,
    this.actionKey,
    this.dismissKey,
    super.key,
  });

  final Widget glyph;
  final String title;
  final String? detail;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;
  final VoidCallback onDismiss;
  final Key? dismissKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = this.detail;
    final actionLabel = this.actionLabel;
    return Semantics(
      container: true,
      liveRegion: true,
      label: title,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: MiniDockCard(
          radius: NavisShapeData.of(context).control,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
              child: Row(
                children: <Widget>[
                  glyph,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge,
                        ),
                        if (detail != null)
                          Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (actionLabel != null)
                    TextButton(
                      key: actionKey,
                      onPressed: onAction,
                      child: Text(actionLabel),
                    ),
                  IconButton(
                    key: dismissKey,
                    tooltip: AppLocalizations.of(context)!.updateDismiss,
                    onPressed: onDismiss,
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(48),
                    ),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
