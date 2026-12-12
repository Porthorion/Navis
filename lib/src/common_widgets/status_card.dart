import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

/// A status notice on the mini player's surface: a [glyph], a [title], an
/// optional one-line [detail], an optional accent action and, when [onDismiss]
/// is set, a close button. A [footer] adds more actions under the text. It
/// announces itself to screen readers when it appears.
class StatusCard extends StatelessWidget {
  const new({
    required this.glyph,
    required this.title,
    this.onDismiss,
    this.detail,
    this.actionLabel,
    this.onAction,
    this.actionKey,
    this.actionBusy = false,
    this.titleMaxLines,
    this.footer,
    this.dismissKey,
    super.key,
  });

  final Widget glyph;
  final String title;
  final String? detail;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? actionKey;

  /// Shows a spinner in place of the action label and disables the action.
  final bool actionBusy;

  /// Caps the title at this many lines with an ellipsis; null wraps it fully.
  /// The full title stays in the semantics label either way.
  final int? titleMaxLines;

  /// Extra content under the text, such as a second action.
  final Widget? footer;

  /// Closes the card; without it the card has no close button.
  final VoidCallback? onDismiss;
  final Key? dismissKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = this.detail;
    final actionLabel = this.actionLabel;
    final footer = this.footer;
    final onDismiss = this.onDismiss;
    return Semantics(
      container: true,
      liveRegion: true,
      label: title,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: MiniDockCard(
          // Card radius, not the pill-in-Pill `control`: a multi-line card would
          // turn into an oval that clips its content.
          radius: NavisShapeData.of(context).lg,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                16,
                4,
                onDismiss == null ? 12 : 4,
                4,
              ),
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
                          maxLines: titleMaxLines,
                          // An ellipsis without maxLines would cut it to one line.
                          overflow: titleMaxLines == null
                              ? TextOverflow.clip
                              : TextOverflow.ellipsis,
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
                        ?footer,
                      ],
                    ),
                  ),
                  if (actionLabel != null)
                    TextButton(
                      key: actionKey,
                      onPressed: actionBusy ? null : onAction,
                      child: actionBusy
                          ? Semantics(
                              label: actionLabel,
                              child: const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : Text(actionLabel),
                    ),
                  if (onDismiss != null)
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
