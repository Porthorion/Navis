import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/changelog/changelog_data.dart';
import 'package:navis/src/features/changelog/changelog_provider.dart';
import 'package:navis/src/features/changelog/presentation/changelog_release_cover.dart';
import 'package:navis/src/features/changelog/presentation/changelog_style.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// The top of a release: a small cover beside the release's name, version and
/// change count. Patches have no cover.
class ChangelogReleaseHeader extends ConsumerWidget {
  const new({required this.version, super.key});

  final ChangelogVersion version;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colorScheme = theme.colorScheme;
    final major = version.isMajor;
    final codename = version.codename;
    final summary = version.summary;

    final titleStyle = textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
      height: 1.15,
    );

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          header: true,
          child: Text(
            major ? releaseTitle(version) : releaseProductName(version),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
        ),
        if (major && codename != null)
          Padding(
            padding: const EdgeInsets.only(top: NavisSpace.xxs),
            child: Text(
              releaseProductName(version),
              style: textTheme.titleMedium?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        const SizedBox(height: 2),
        Text(
          releaseMeta(context, version, ref.watch(changelogPlatformProvider)),
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: NavisSpace.md),
      child: Column(
        key: ValueKey<String>('changelogReleaseHeader-${version.version}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (major)
            Row(
              children: <Widget>[
                ChangelogReleaseCover(version: version, size: 56),
                const SizedBox(width: NavisSpace.md),
                Expanded(child: text),
              ],
            )
          else
            text,
          if (summary != null)
            Padding(
              padding: const EdgeInsets.only(top: NavisSpace.md),
              child: Text(summary, style: textTheme.bodyLarge),
            ),
        ],
      ),
    );
  }
}
