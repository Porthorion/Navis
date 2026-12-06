import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/new_feature_tag.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/library/presentation/unavailable_review_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/features/settings/presentation/settings_scroll_provider.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/theme/motion_policy.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  // Shared by the phone, tablet and desktop lists; only one is shown.
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsScrollToTopRequestProvider, (previous, next) {
      if (_scrollController.hasClients) {
        if (MotionPolicy.of(context).reduceMotion) {
          _scrollController.jumpTo(0);
        } else {
          _scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          );
        }
      }
    });
    final l10n = AppLocalizations.of(context)!;
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final adaptiveLayoutClass = adaptiveContext.adaptiveLayoutClass;
    final compactWideLandscapeMode = adaptiveContext.useCompactWideLandscape;
    final compactHorizontalInset = compactWideLandscapeMode ? 10.0 : 12.0;
    final tabletMode =
        !adaptiveContext.useDesktopShell &&
        adaptiveLayoutClass != AdaptiveLayoutClass.phoneCompact;
    final appearanceHasNewOptions = ref.watch(appearanceHasNewOptionsProvider);
    final interfaceHasNewOptions = ref.watch(interfaceHasNewOptionsProvider);
    final playbackHasNewOptions = ref.watch(playbackHasNewOptionsProvider);
    final quickHasNewOptions = ref.watch(
      quickCustomizationHasNewOptionsProvider,
    );
    final newOptionsTag = NewFeatureTag(
      semanticsLabel: l10n.settingsAppearanceNewOptionsSemantics,
    );
    final castEqBlocked = ref.watch(
      castFeatureUnavailableProvider(CastFeature.eq),
    );
    final eqSupported =
        ref.watch(eqCapabilitiesProvider).supported && !castEqBlocked;
    final unavailableCount =
        ref.watch(pendingUnavailableCountProvider).asData?.value ?? 0;
    // Groups render in this order on every layout; About is always last.
    final groups = <String, List<_SettingsEntry>>{
      l10n.settingsGroupServerAccounts: <_SettingsEntry>[
        _SettingsEntry(
          icon: Icons.storage_outlined,
          title: l10n.settingsServerTitle,
          subtitle: l10n.settingsServerSubtitle,
          page: SettingsPage.server,
        ),
        _SettingsEntry(
          icon: Icons.hub_outlined,
          title: l10n.integrationsTitle,
          subtitle: l10n.integrationsSubtitle,
          page: SettingsPage.integrations,
        ),
      ],
      l10n.settingsGroupPlayback: <_SettingsEntry>[
        _SettingsEntry(
          icon: Icons.graphic_eq_outlined,
          title: l10n.settingsPlaybackTitle,
          subtitle: l10n.settingsPlaybackSubtitle,
          page: SettingsPage.playback,
          adornment: playbackHasNewOptions ? newOptionsTag : null,
        ),
        _SettingsEntry(
          icon: Icons.equalizer,
          title: l10n.eqTitle,
          subtitle: castEqBlocked
              ? l10n.castNotAvailableWhileCasting
              : eqSupported
              ? l10n.eqSubtitle
              : l10n.eqUnavailable,
          page: SettingsPage.equalizer,
          enabled: eqSupported,
        ),
      ],
      l10n.settingsGroupLibraryStorage: <_SettingsEntry>[
        _SettingsEntry(
          icon: Icons.sync_outlined,
          title: l10n.settingsSyncTitle,
          subtitle: l10n.settingsSyncSubtitle,
          page: SettingsPage.sync,
        ),
        _SettingsEntry(
          icon: Icons.download_outlined,
          title: l10n.downloadsTitle,
          subtitle: l10n.settingsDownloadsSubtitle,
          page: SettingsPage.downloads,
        ),
        _SettingsEntry(
          icon: Icons.folder_copy_outlined,
          title: l10n.settingsCacheTitle,
          subtitle: l10n.settingsCacheSubtitle,
          page: SettingsPage.cache,
        ),
        _SettingsEntry(
          icon: Icons.playlist_remove,
          title: l10n.unavailableReviewTitle,
          subtitle: unavailableCount > 0
              ? l10n.settingsUnavailableItemsSubtitle(unavailableCount)
              : null,
          page: SettingsPage.unavailableItems,
        ),
      ],
      l10n.settingsGroupLookFeel: <_SettingsEntry>[
        _SettingsEntry(
          icon: Icons.palette_outlined,
          title: l10n.settingsAppearanceTitle,
          subtitle: l10n.settingsAppearanceSubtitle,
          page: SettingsPage.appearance,
          adornment: appearanceHasNewOptions ? newOptionsTag : null,
        ),
        _SettingsEntry(
          icon: Icons.dashboard_customize_outlined,
          title: l10n.settingsInterfaceTitle,
          subtitle: l10n.settingsInterfaceSubtitle,
          page: SettingsPage.interface,
          adornment: interfaceHasNewOptions ? newOptionsTag : null,
        ),
        // Desktop haptics are silent, so there is nothing to set there.
        if (adaptiveContext.desktopRuntime)
          _SettingsEntry(
            icon: Icons.desktop_windows_outlined,
            title: l10n.desktopSettingsTitle,
            subtitle: l10n.desktopSettingsSubtitle,
            page: SettingsPage.desktop,
          )
        else
          _SettingsEntry(
            icon: Icons.vibration,
            title: l10n.hapticsTitle,
            subtitle: l10n.hapticsSubtitle,
            page: SettingsPage.haptics,
          ),
      ],
      l10n.settingsGroupHelpAbout: <_SettingsEntry>[
        _SettingsEntry(
          icon: Icons.auto_awesome_outlined,
          title: l10n.settingsRunQuickCustomizationTitle,
          subtitle: l10n.settingsRunQuickCustomizationSubtitle,
          adornment: quickHasNewOptions ? newOptionsTag : null,
        ),
        _SettingsEntry(
          icon: Icons.info_outline,
          title: l10n.aboutTitle,
          subtitle: null,
          page: SettingsPage.about,
        ),
      ],
    };

    if (!adaptiveContext.useDesktopShell && !tabletMode) {
      final portraitPhone =
          MediaQuery.orientationOf(context) == Orientation.portrait;
      return Scaffold(
        appBar: portraitPhone ? null : AppBar(title: Text(l10n.settingsTitle)),
        body: SafeArea(
          top: portraitPhone,
          child: ListView(
            controller: _scrollController,
            padding: const EdgeInsets.only(top: 12),
            children: <Widget>[
              for (final group in groups.entries) ...<Widget>[
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
                  child: Semantics(
                    header: true,
                    child: Text(
                      group.key,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                for (final entry in group.value)
                  ListTile(
                    leading: Icon(entry.icon),
                    title: Text(entry.title),
                    subtitle: entry.subtitle == null
                        ? null
                        : Text(entry.subtitle!),
                    trailing: entry.trailing,
                    onTap: entry.enabled
                        ? () => _open(context, ref, entry)
                        : null,
                  ),
              ],
            ],
          ),
        ),
      );
    }

    if (tabletMode) {
      final maxWidth = adaptiveLayoutClass == AdaptiveLayoutClass.tabletExpanded
          ? (compactWideLandscapeMode ? double.infinity : 980.0)
          : 860.0;
      final tabletList = ListView(
        controller: _scrollController,
        padding: EdgeInsets.fromLTRB(
          compactHorizontalInset,
          12,
          compactHorizontalInset,
          20,
        ),
        children: <Widget>[
          for (final group in groups.entries) ...<Widget>[
            if (compactWideLandscapeMode) ...<Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
                child: Text(
                  group.key,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              for (final entry in group.value)
                ListTile(
                  leading: Icon(entry.icon),
                  title: Text(entry.title),
                  subtitle: entry.subtitle == null
                      ? null
                      : Text(entry.subtitle!),
                  trailing: entry.trailing,
                  onTap: entry.enabled
                      ? () => _open(context, ref, entry)
                      : null,
                ),
              const SizedBox(height: 8),
            ] else ...<Widget>[
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                      child: Text(
                        group.key,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    for (final entry in group.value)
                      ListTile(
                        leading: Icon(entry.icon),
                        title: Text(entry.title),
                        subtitle: entry.subtitle == null
                            ? null
                            : Text(entry.subtitle!),
                        trailing: entry.trailing,
                        onTap: entry.enabled
                            ? () => _open(context, ref, entry)
                            : null,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
          ],
        ],
      );
      return Scaffold(
        appBar: AppBar(title: Text(l10n.settingsTitle)),
        body: SafeArea(
          top: false,
          left: !compactWideLandscapeMode,
          right: !compactWideLandscapeMode,
          child: compactWideLandscapeMode
              ? tabletList
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: tabletList,
                  ),
                ),
        ),
      );
    }

    final desktopIconsOnly = DesktopNavigationPresentationScope.iconsOnlyOf(
      context,
    );
    return Scaffold(
      body: SafeArea(
        child: ListView(
          controller: _scrollController,
          padding: EdgeInsets.fromLTRB(24, desktopIconsOnly ? 20 : 16, 24, 24),
          children: <Widget>[
            if (desktopIconsOnly) ...<Widget>[
              NavisSectionHeader(
                title: l10n.settingsTitle,
                compact: true,
                maxLines: null,
              ),
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 10),
                child: Text(
                  l10n.settingsDesktopWorkspaceSubtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 4),
            ],
            for (final group in groups.entries) ...<Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                child: Text(
                  group.key,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              for (final entry in group.value)
                DesktopListRow(
                  leading: Icon(entry.icon),
                  title: entry.title,
                  subtitle: entry.subtitle,
                  trailing: entry.trailing,
                  onTap: entry.enabled
                      ? () => _open(context, ref, entry)
                      : null,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

void _open(BuildContext context, WidgetRef ref, _SettingsEntry entry) {
  final page = entry.page;
  if (page == null) {
    NavService.openOnboardingReview(context, ref);
  } else {
    NavService.openSettingsPage(context, ref, page);
  }
}

class _SettingsEntry {
  const new({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.page,
    this.enabled = true,
    this.adornment,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// The Settings page this entry opens; null opens the onboarding review.
  final SettingsPage? page;
  final bool enabled;

  /// Shown before the chevron, for example a "New" tag.
  final Widget? adornment;

  Widget get trailing {
    const chevron = Icon(Icons.chevron_right);
    final tag = adornment;
    if (tag == null) return chevron;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[tag, const SizedBox(width: 8), chevron],
    );
  }
}
