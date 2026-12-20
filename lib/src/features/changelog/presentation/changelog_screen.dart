import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/changelog/changelog_data.dart';
import 'package:navis/src/features/changelog/presentation/changelog_highlight_list.dart';
import 'package:navis/src/features/changelog/presentation/changelog_release_details.dart';
import 'package:navis/src/features/changelog/presentation/changelog_release_header.dart';
import 'package:navis/src/features/changelog/presentation/changelog_release_row.dart';
import 'package:navis/src/features/changelog/presentation/changelog_style.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// Every app release, accessible from Settings > About.
///
/// A release reads like an album page: its cover and name, its highlights,
/// then every change. Phones show one release (the newest, or
/// [initialVersion]) followed by a list of the others; tapping one shows it.
/// The desktop shell keeps that list beside the selected release, except in
/// the Settings pane, which uses the phone column.
class ChangelogScreen extends StatefulWidget {
  const new({super.key, this.initialVersion, this.versions = changelogs});

  /// Version to show first, e.g. from the Home "What's New" card.
  final String? initialVersion;

  /// Releases, newest first. Overridable for tests.
  final List<ChangelogVersion> versions;

  @override
  State<ChangelogScreen> createState() => _ChangelogScreenState();
}

class _ChangelogScreenState extends State<ChangelogScreen> {
  late ChangelogVersion? _focused = _initialFocus();
  final ScrollController _scrollController = ScrollController();

  ChangelogVersion? _initialFocus() {
    final versions = widget.versions;
    if (versions.isEmpty) return null;
    return versions.firstWhere(
      (v) => v.version == widget.initialVersion,
      orElse: () => versions.first,
    );
  }

  @override
  void didUpdateWidget(covariant ChangelogScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialVersion != widget.initialVersion ||
        oldWidget.versions != widget.versions) {
      _focused = _initialFocus();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _focus(ChangelogVersion version) {
    setState(() => _focused = version);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  /// The major release a patch belongs to, when it is in the list.
  ChangelogVersion? _parentMajor(ChangelogVersion version) {
    if (version.isMajor) return null;
    for (final candidate in widget.versions) {
      if (candidate.isMajor && candidate.series == version.series) {
        return candidate;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final focused = _focused;
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;

    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
        automaticallyImplyLeading: !desktopMode && !settingsInPane(context),
        leading: desktopMode && !settingsInPane(context)
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () =>
                    NavService.back(context, fallback: AppRoutes.settings),
              )
            : null,
        title: Text(l10n.aboutChangelog),
      ),
      body: focused == null
          ? Center(child: Text(l10n.changelogEmpty))
          : LayoutBuilder(
              builder: (context, constraints) {
                if (desktopMode &&
                    !settingsInPane(context) &&
                    constraints.maxWidth >= kAdaptiveExpandedWidth) {
                  return _buildDesktop(context, focused);
                }
                return _buildPhone(context, focused);
              },
            ),
    );
  }

  Widget _buildPhone(BuildContext context, ChangelogVersion focused) {
    final l10n = AppLocalizations.of(context)!;
    final others = widget.versions
        .where((v) => v.version != focused.version)
        .toList();
    final focusedIsNewest = focused.version == widget.versions.first.version;

    return SettingsPageWidth(
      child: DockInsetBuilder(
        builder: (context, dockInset) => ListView.builder(
          key: const ValueKey<String>('changelogList'),
          controller: _scrollController,
          padding: const EdgeInsets.fromLTRB(
            0,
            NavisSpace.xs,
            0,
            NavisSpace.xxl,
          ).add(EdgeInsets.only(bottom: dockInset)),
          itemCount: others.isEmpty ? 1 : others.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) {
              return _ReleaseBody(
                key: ValueKey<String>('changelogFocused-${focused.version}'),
                version: focused,
                parentMajor: _parentMajor(focused),
                onOpen: _focus,
              );
            }
            if (index == 1) {
              return AppearanceHeading(
                title: focusedIsNewest
                    ? l10n.changelogEarlierReleases
                    : l10n.changelogReleases,
                level: AppearanceHeadingLevel.section,
                topPadding: NavisSpace.xxl,
              );
            }
            final version = others[index - 2];
            return ChangelogReleaseRow(
              version: version,
              showChevron: true,
              onTap: () => _focus(version),
            );
          },
        ),
      ),
    );
  }

  Widget _buildDesktop(BuildContext context, ChangelogVersion focused) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          width: 300,
          child: ListView.builder(
            key: const ValueKey<String>('changelogVersionRail'),
            padding: const EdgeInsets.symmetric(vertical: NavisSpace.sm),
            itemCount: widget.versions.length,
            itemBuilder: (context, index) {
              final version = widget.versions[index];
              return ChangelogReleaseRow(
                version: version,
                selected: version.version == focused.version,
                onTap: () => _focus(version),
              );
            },
          ),
        ),
        VerticalDivider(width: 1, color: colorScheme.outlineVariant),
        Expanded(
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: ListView(
                key: const ValueKey<String>('changelogDesktopDetail'),
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(
                  NavisSpace.sm,
                  NavisSpace.sm,
                  NavisSpace.sm,
                  NavisSpace.xxl,
                ),
                children: <Widget>[
                  _ReleaseBody(
                    key: ValueKey<String>(
                      'changelogFocused-${focused.version}',
                    ),
                    version: focused,
                    parentMajor: _parentMajor(focused),
                    onOpen: _focus,
                    desktop: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One release in full: header, highlights for a major (or the major a
/// patch belongs to), then every change.
class _ReleaseBody extends StatefulWidget {
  const new({
    required this.version,
    required this.parentMajor,
    required this.onOpen,
    super.key,
    this.desktop = false,
  });

  final ChangelogVersion version;
  final ChangelogVersion? parentMajor;
  final ValueChanged<ChangelogVersion> onOpen;
  final bool desktop;

  @override
  State<_ReleaseBody> createState() => _ReleaseBodyState();
}

class _ReleaseBodyState extends State<_ReleaseBody> {
  /// The chosen type chip; null is All. The body is keyed by version, so a
  /// release starts on All.
  ChangelogEntryType? _filter;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final version = widget.version;
    final desktop = widget.desktop;
    final onOpen = widget.onOpen;
    final parent = widget.parentMajor;
    final parentCodename = parent?.codename;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ChangelogReleaseHeader(version: version),
        // Under the hero, in thumb reach. They filter everything visible
        // below. Highlights carry no type, so they hide while a chip is
        // active and return when it clears.
        ChangelogTypeChips(
          version: version,
          filter: _filter,
          onChanged: (type) => setState(() => _filter = type),
        ),
        if (version.isMajor && _filter == null) ...<Widget>[
          const SizedBox(height: NavisSpace.xl),
          ChangelogHighlightList(version: version, columns: desktop ? 2 : 1),
        ] else if (parent != null) ...<Widget>[
          const SizedBox(height: NavisSpace.md),
          ChangelogReleaseRow(
            key: const ValueKey<String>('changelogParentMajor'),
            version: parent,
            showChevron: true,
            label: parentCodename == null
                ? l10n.changelogPartOf(releaseProductName(parent))
                : l10n.changelogPartOfNamed(
                    releaseProductName(parent),
                    parentCodename,
                  ),
            onTap: () => onOpen(parent),
          ),
        ],
        const SizedBox(height: NavisSpace.xl),
        ChangelogReleaseDetails(version: version, filter: _filter),
      ],
    );
  }
}
