import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/changelog/changelog_data.dart';
import 'package:navis/src/features/changelog/changelog_provider.dart';
import 'package:navis/src/features/changelog/presentation/changelog_entry_tile.dart';
import 'package:navis/src/features/changelog/presentation/changelog_style.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// Every change in a release: one tagged, hairline-ruled paragraph per change (fixes folded past
/// [collapsedFixCount]), then the release's thanks.
///
/// Only entries for the running platform (and all-platform ones) are listed;
/// the rest fold behind one line that expands them in place.
///
/// The type filter is owned by the caller, which shows [ChangelogTypeChips]
/// under the release header.
class ChangelogReleaseDetails extends ConsumerStatefulWidget {
  const new({required this.version, this.filter, super.key});

  final ChangelogVersion version;

  /// The chosen type; null is All. Ignored when this platform has no entry of
  /// that type (see [effectiveChangelogFilter]).
  final ChangelogEntryType? filter;

  static const int collapsedFixCount = 5;

  @override
  ConsumerState<ChangelogReleaseDetails> createState() =>
      _ChangelogReleaseDetailsState();
}

class _ChangelogReleaseDetailsState
    extends ConsumerState<ChangelogReleaseDetails> {
  bool _showAllFixes = false;
  bool _showOtherPlatforms = false;

  ChangelogPlatform get _platform => ref.read(changelogPlatformProvider);

  List<ChangelogEntry> _relevant() =>
      changelogRelevantEntries(widget.version, _platform);

  @override
  void didUpdateWidget(covariant ChangelogReleaseDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.version.version != widget.version.version) {
      _showAllFixes = false;
      _showOtherPlatforms = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final version = widget.version;
    final platform = ref.watch(changelogPlatformProvider);
    final relevant = _relevant();
    final types = changelogPresentTypes(version, platform);
    final selected = effectiveChangelogFilter(widget.filter, types);
    final visibleTypes = selected == null
        ? types
        : <ChangelogEntryType>[selected];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppearanceHeading(
          title: l10n.changelogAllChanges,
          level: AppearanceHeadingLevel.section,
          topPadding: NavisSpace.xl,
        ),
        for (final type in visibleTypes)
          _EntrySection(
            key: ValueKey<String>(
              'changelogSection-${version.version}-${type.name}',
            ),
            type: type,
            ruledFirst: type != visibleTypes.first,
            entries: relevant.where((e) => e.type == type).toList(),
            platform: platform,
            // A filtered view shows everything it asked for.
            collapse:
                type == ChangelogEntryType.fix &&
                selected == null &&
                !_showAllFixes,
            // Only the All view folds fixes, so only it can unfold them.
            expanded: _showAllFixes && selected == null,
            onToggle: () => setState(() => _showAllFixes = !_showAllFixes),
          ),
        _OtherPlatforms(
          entries: <ChangelogEntry>[
            for (final entry in version.entries)
              if (!entry.appliesTo(platform) &&
                  (selected == null || entry.type == selected))
                entry,
          ],
          // With nothing relevant the list is the page: open, no toggle.
          alwaysOpen: relevant.isEmpty,
          expanded: _showOtherPlatforms,
          onToggle: () =>
              setState(() => _showOtherPlatforms = !_showOtherPlatforms),
        ),
        if (version.specialThanks.isNotEmpty) ...<Widget>[
          const SizedBox(height: NavisSpace.lg),
          Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: NavisSpace.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  l10n.changelogSpecialThanks,
                  style: theme.textTheme.titleSmall,
                ),
                for (final thankYou in version.specialThanks)
                  Padding(
                    padding: const EdgeInsets.only(top: NavisSpace.xs),
                    child: Text(thankYou, style: theme.textTheme.bodyMedium),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Entries of [version] that apply on [platform].
List<ChangelogEntry> changelogRelevantEntries(
  ChangelogVersion version,
  ChangelogPlatform platform,
) => <ChangelogEntry>[
  for (final entry in version.entries)
    if (entry.appliesTo(platform)) entry,
];

/// Entry types [version] has on [platform], in section order.
List<ChangelogEntryType> changelogPresentTypes(
  ChangelogVersion version,
  ChangelogPlatform platform,
) {
  final relevant = changelogRelevantEntries(version, platform);
  return <ChangelogEntryType>[
    for (final type in changelogSectionOrder)
      if (relevant.any((e) => e.type == type)) type,
  ];
}

/// A filter whose type this platform no longer has (or a release with a
/// single type, which shows no chips) falls back to All.
ChangelogEntryType? effectiveChangelogFilter(
  ChangelogEntryType? filter,
  List<ChangelogEntryType> types,
) => types.length > 1 && types.contains(filter) ? filter : null;

/// The All / New / Improved / Fixed filter chips, with counts. Nothing when
/// the release has a single type.
class ChangelogTypeChips extends ConsumerWidget {
  const new({
    required this.version,
    required this.filter,
    required this.onChanged,
    super.key,
  });

  final ChangelogVersion version;
  final ChangelogEntryType? filter;
  final ValueChanged<ChangelogEntryType?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final platform = ref.watch(changelogPlatformProvider);
    final relevant = changelogRelevantEntries(version, platform);
    final types = changelogPresentTypes(version, platform);
    if (types.length < 2) return const SizedBox.shrink();
    final selected = effectiveChangelogFilter(filter, types);

    Widget chip(String key, String label, int count, ChangelogEntryType? type) {
      return FilterChip(
        key: ValueKey<String>('changelogFilter-$key'),
        showCheckmark: false,
        labelPadding: const EdgeInsets.symmetric(horizontal: 2),
        selected: selected == type,
        onSelected: (_) => onChanged(type),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(label),
            const SizedBox(width: 4),
            // Quieter than the label, whatever the chip's fill.
            Opacity(opacity: 0.7, child: Text('$count')),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        NavisSpace.md,
        NavisSpace.md,
        NavisSpace.md,
        0,
      ),
      child: Wrap(
        key: const ValueKey<String>('changelogTypeChips'),
        spacing: NavisSpace.xs,
        runSpacing: NavisSpace.xs,
        children: <Widget>[
          chip('all', l10n.changelogFilterAll, relevant.length, null),
          for (final type in types)
            chip(
              type.name,
              entryLabel(type, l10n),
              relevant.where((e) => e.type == type).length,
              type,
            ),
        ],
      ),
    );
  }
}

class _EntrySection extends StatelessWidget {
  const new({
    required this.type,
    required this.ruledFirst,
    required this.entries,
    required this.platform,
    required this.collapse,
    required this.expanded,
    required this.onToggle,
    super.key,
  });

  final ChangelogEntryType type;

  /// Whether the first entry gets a hairline above it (not the page's first).
  final bool ruledFirst;
  final List<ChangelogEntry> entries;
  final ChangelogPlatform platform;
  final bool collapse;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    const limit = ChangelogReleaseDetails.collapsedFixCount;
    final canCollapse =
        type == ChangelogEntryType.fix && entries.length > limit;
    final shown = collapse && canCollapse
        ? entries.take(limit).toList()
        : entries;

    return Padding(
      padding: const EdgeInsets.only(top: NavisSpace.xs),
      child: AnimatedSize(
        duration: MotionPolicy.of(context).surface,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (final (index, entry) in shown.indexed)
              ChangelogEntryTile(
                entry: entry,
                ruled: ruledFirst || index > 0,
                // A shared entry says where else it applies; one only for
                // this platform needs no label.
                platformLabel:
                    entry.platforms.length == 1 &&
                        entry.platforms.contains(platform)
                    ? null
                    : entry.platformsLabel,
              ),
            if (canCollapse && (collapse || expanded))
              Padding(
                // TextButton's own 8 puts its label on the 16 gutter.
                padding: const EdgeInsetsDirectional.only(
                  start: NavisSpace.xs,
                  top: NavisSpace.xxs,
                ),
                child: TextButton(
                  key: const ValueKey<String>('changelogToggleFixes'),
                  onPressed: onToggle,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: NavisSpace.xs,
                    ),
                    alignment: AlignmentDirectional.centerStart,
                  ),
                  child: Text(
                    collapse
                        ? l10n.changelogShowAllFixes(entries.length - limit)
                        : l10n.changelogShowFewerFixes,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// "N changes for other platforms": one quiet line that expands those entries
/// in place, grouped under one small subheading per set of platforms (the
/// release notes' groups and order). Nothing when there are none;
/// [alwaysOpen] lists them without the line.
class _OtherPlatforms extends StatelessWidget {
  const new({
    required this.entries,
    required this.alwaysOpen,
    required this.expanded,
    required this.onToggle,
  });

  final List<ChangelogEntry> entries;
  final bool alwaysOpen;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: NavisSpace.md),
      child: AnimatedSize(
        duration: MotionPolicy.of(context).surface,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (!alwaysOpen)
              // The button announces whether the list is open.
              Padding(
                padding: const EdgeInsetsDirectional.only(start: NavisSpace.xs),
                child: MergeSemantics(
                  child: Semantics(
                    expanded: expanded,
                    child: TextButton(
                      key: const ValueKey<String>(
                        'changelogToggleOtherPlatforms',
                      ),
                      onPressed: onToggle,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: NavisSpace.xs,
                        ),
                        alignment: AlignmentDirectional.centerStart,
                      ),
                      child: Text(
                        expanded
                            ? l10n.changelogHideOtherPlatforms
                            : l10n.changelogOtherPlatforms(entries.length),
                      ),
                    ),
                  ),
                ),
              ),
            if (alwaysOpen || expanded)
              for (final (label, group) in groupByPlatforms(
                entries,
              )) ...<Widget>[
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    start: NavisSpace.md,
                    end: NavisSpace.md,
                    top: NavisSpace.sm,
                  ),
                  child: Semantics(
                    header: true,
                    child: Text(
                      label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                for (final (index, entry) in group.indexed)
                  ChangelogEntryTile(
                    entry: entry,
                    muted: true,
                    ruled: index > 0,
                  ),
              ],
          ],
        ),
      ),
    );
  }
}
