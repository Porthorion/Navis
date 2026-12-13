import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/changelog/changelog_data.dart';
import 'package:navis/src/features/changelog/presentation/changelog_style.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// One changelog entry: a small type tag ("NEW"), then the text as a
/// paragraph, ruled from the entry above by a hairline when [ruled].
///
/// An entry that is not for everyone names its platforms after the tag
/// ([platformLabel]); [muted] quiets entries for other platforms.
class ChangelogEntryTile extends StatelessWidget {
  const new({
    required this.entry,
    this.platformLabel,
    this.muted = false,
    this.ruled = true,
    super.key,
  });

  final ChangelogEntry entry;
  final String? platformLabel;
  final bool muted;
  final bool ruled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final quiet = colors.onSurfaceVariant;
    final label = platformLabel;
    final tag = entryLabel(entry.type, AppLocalizations.of(context)!);
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: NavisSpace.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: ruled
              ? Border(top: BorderSide(color: colors.outlineVariant))
              : null,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: NavisSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text.rich(
                TextSpan(
                  children: <InlineSpan>[
                    TextSpan(
                      text: tag.toUpperCase(),
                      style: TextStyle(
                        color: muted ? quiet : colors.primary,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                    if (label != null)
                      TextSpan(
                        text: ' · $label',
                        style: TextStyle(color: quiet),
                      ),
                  ],
                ),
                style: theme.textTheme.labelSmall,
              ),
              const SizedBox(height: 2),
              Text(
                entry.text,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: muted ? quiet : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
