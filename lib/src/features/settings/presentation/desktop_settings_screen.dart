import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';

/// Desktop-only settings: Mini Player window, sidebar navigation and a link to
/// the keyboard shortcuts page.
class DesktopSettingsScreen extends ConsumerWidget {
  const new({this.focus, this.focusOpt, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adaptiveContext = resolveAdaptiveContextFor(context);
    final l10n = AppLocalizations.of(context)!;
    final desktopRuntime = adaptiveContext.desktopRuntime;
    final windowController = ref.watch(desktopWindowControllerProvider);

    if (!desktopRuntime) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.desktopSettingsTitle)),
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              l10n.desktopWindowUnavailable,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final dao = ref.read(navisDatabaseProvider).appSettingsDao;
    // A stored `comfortable` (the retired Large style) reads as Default.
    final navStyle = ref.watch(desktopNavbarStyleProvider) == 'icons'
        ? 'icons'
        : 'compact';
    final panelStyle = ref.watch(
      appSettingsProvider.select(
        (s) => s.asData?.value.desktopSidePanelStyle ?? 'docked',
      ),
    );
    final panelFloating = panelStyle == 'floating';

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: settingsInPane(context)
            ? null
            : IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () =>
                    NavService.back(context, fallback: AppRoutes.settings),
              ),
        title: Text(l10n.desktopSettingsTitle),
      ),
      body: SettingsFocusScope(
        focus: focus,
        child: SettingsPageWidth(
          fill: settingsTwoColumns(context),
          child: DockInsetBuilder(
            builder: (context, dockInset) => ListView(
              scrollCacheExtent: focus != null
                  ? const ScrollCacheExtent.pixels(20000)
                  : null,
              padding: EdgeInsets.fromLTRB(8, 8, 8, 16 + dockInset),
              children: SettingsColumns.split(context, <Widget>[
                AppearanceHeading(
                  title: l10n.desktopSettingsWindowSection,
                  level: AppearanceHeadingLevel.section,
                ),
                SettingsSearchTarget(
                  item: SettingsSearchItem.miniPlayer,
                  child: _MiniPlayerTile(controller: windowController),
                ),
                SettingsSearchTarget(
                  item: SettingsSearchItem.keepOnTop,
                  child: NavisSwitchListTile(
                    secondary: const Icon(Icons.push_pin_outlined),
                    title: Text(l10n.desktopMiniPlayerKeepOnTop),
                    subtitle: Text(
                      windowController.supportsMiniAlwaysOnTop
                          ? l10n.desktopMiniPlayerKeepOnTopDescription
                          : l10n.desktopMiniPlayerKeepOnTopUnavailable,
                    ),
                    value: windowController.miniAlwaysOnTop,
                    onChanged: windowController.supportsMiniAlwaysOnTop
                        ? (value) => unawaited(
                            windowController.setMiniAlwaysOnTop(value),
                          )
                        : null,
                  ),
                ),
                AppearanceHeading(
                  title: l10n.desktopSettingsKeyboardSection,
                  level: AppearanceHeadingLevel.section,
                ),
                SettingsSearchTarget(
                  item: SettingsSearchItem.keyboardShortcuts,
                  child: ListTile(
                    leading: const Icon(Icons.keyboard_command_key_rounded),
                    title: Text(l10n.settingsDesktopShortcutsTitle),
                    subtitle: Text(l10n.settingsDesktopShortcutsSubtitle),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => NavService.openSettingsPage(
                      context,
                      ref,
                      SettingsPage.shortcuts,
                    ),
                  ),
                ),
                const SettingsColumnBreak(),
                SettingsSearchTarget(
                  item: SettingsSearchItem.navbar,
                  child: AppearanceHeading(
                    title: l10n.desktopNavbarSectionLabel,
                    level: AppearanceHeadingLevel.section,
                  ),
                ),
                SettingsChoiceRow<String>(
                  searchItem: SettingsSearchItem.desktopNavbarStyle,
                  key: const ValueKey<String>('desktop-navbar-style'),
                  keyPrefix: 'desktop-navbar-style',
                  leading: const Icon(Icons.view_sidebar_outlined),
                  title: l10n.desktopNavbarStyleLabel,
                  subtitle: l10n.desktopNavbarStyleSub,
                  description: l10n.desktopNavbarStyleSub,
                  current: navStyle,
                  choices: <SettingsChoice<String>>[
                    SettingsChoice<String>(
                      'compact',
                      l10n.desktopNavbarStyleDefault,
                    ),
                    SettingsChoice<String>(
                      'icons',
                      l10n.desktopNavbarStyleIcons,
                    ),
                  ],
                  onChanged: dao.updateDesktopNavbarStyle,
                ),
                SettingsSearchTarget(
                  item: SettingsSearchItem.desktopNavbarAutohide,
                  child: NavisSwitchListTile(
                    secondary: const Icon(Icons.menu_open_rounded),
                    title: Text(l10n.desktopNavbarAutohideLabel),
                    subtitle: Text(l10n.desktopNavbarAutohideSub),
                    value: ref.watch(desktopNavbarAutohideProvider),
                    onChanged: dao.updateDesktopNavbarAutohide,
                  ),
                ),
                SettingsSearchTarget(
                  item: SettingsSearchItem.sidePanelStyle,
                  child: AppearanceHeading(
                    title: l10n.desktopSidePanelSectionLabel,
                    level: AppearanceHeadingLevel.section,
                  ),
                ),
                SettingsChoiceRow<String>(
                  searchItem: SettingsSearchItem.desktopPanelStyle,
                  key: const ValueKey<String>('desktop-side-panel-style'),
                  keyPrefix: 'desktop-side-panel-style',
                  leading: const Icon(Icons.vertical_split_outlined),
                  title: l10n.desktopSidePanelStyleLabel,
                  subtitle: l10n.desktopSidePanelStyleSub,
                  description: l10n.desktopSidePanelStyleSub,
                  current: panelFloating ? 'floating' : 'docked',
                  choices: <SettingsChoice<String>>[
                    SettingsChoice<String>(
                      'docked',
                      l10n.desktopSidePanelStyleDocked,
                    ),
                    SettingsChoice<String>(
                      'floating',
                      l10n.desktopSidePanelStyleFloating,
                    ),
                  ],
                  onChanged: dao.updateDesktopSidePanelStyle,
                ),
                AppearanceHeading(
                  title: l10n.desktopPlayerBarSectionLabel,
                  level: AppearanceHeadingLevel.section,
                ),
                SettingsSearchTarget(
                  item: SettingsSearchItem.waveformDesktopBar,
                  child: NavisSwitchListTile(
                    key: const ValueKey<String>('waveformDesktopBarSwitch'),
                    secondary: const Icon(Icons.graphic_eq_rounded),
                    title: Text(l10n.desktopWaveformBarLabel),
                    subtitle: Text(l10n.desktopWaveformBarSub),
                    value: ref.watch(
                      appSettingsProvider.select(
                        (s) => s.asData?.value.waveformDesktopBar ?? false,
                      ),
                    ),
                    onChanged: (enabled) =>
                        dao.updateWaveformDesktopBar(enabled: enabled),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Mini Player row. Large text moves its button under the text, so the
/// tile keeps room for the title in a narrow pane.
class _MiniPlayerTile extends StatelessWidget {
  const new({required this.controller});

  final DesktopWindowController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final button = FilledButton.tonal(
      style: NavisColorStyleData.tonalStyleOf(context),
      onPressed:
          controller.isApplyingMode ||
              (controller.isMiniPlayerMode && !controller.desktopViewAvailable)
          ? null
          : () => unawaited(
              controller.setMiniPlayerMode(!controller.isMiniPlayerMode),
            ),
      child: Text(
        controller.isMiniPlayerMode
            ? l10n.desktopReturnToView
            : l10n.desktopMiniPlayerOpen,
      ),
    );
    final below = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ListTile(
          leading: const Icon(Icons.picture_in_picture_alt_outlined),
          title: Text(l10n.desktopMiniPlayerTitle),
          subtitle: Text(l10n.desktopMiniPlayerDescription),
          trailing: below ? null : button,
        ),
        if (below)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(72, 0, 16, 12),
              child: button,
            ),
          ),
      ],
    );
  }
}
