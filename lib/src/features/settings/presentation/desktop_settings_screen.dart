import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/settings/presentation/desktop_navbar_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';

const _headerPadding = EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8);

/// Desktop-only settings: Mini Player window, sidebar navigation and a link to
/// the keyboard shortcuts page.
class DesktopSettingsScreen extends ConsumerWidget {
  const new({this.focus, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;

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
          child: DockInsetBuilder(
            builder: (context, dockInset) => ListView(
              scrollCacheExtent: focus != null
                  ? const ScrollCacheExtent.pixels(20000)
                  : null,

              padding: EdgeInsets.fromLTRB(8, 24, 8, 32 + dockInset),
              children: <Widget>[
                NavisSectionHeader(
                  title: l10n.desktopSettingsWindowSection,
                  compact: true,
                  maxLines: null,
                  padding: _headerPadding,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    l10n.desktopWindowSubtitle,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SettingsSearchTarget(
                  item: SettingsSearchItem.miniPlayer,
                  child: _MiniPlayerTile(controller: windowController),
                ),
                const Divider(),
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
                const SizedBox(height: 24),
                SettingsSearchTarget(
                  item: SettingsSearchItem.navbar,
                  child: NavisSectionHeader(
                    title: l10n.desktopNavbarSectionLabel,
                    compact: true,
                    maxLines: null,
                    padding: _headerPadding,
                  ),
                ),
                DesktopNavbarSettings(
                  currentStyle: ref.watch(desktopNavbarStyleProvider),
                  autohideEnabled: ref.watch(desktopNavbarAutohideProvider),
                  onStyleChanged: (style) async {
                    final db = ref.read(navisDatabaseProvider);
                    await db.appSettingsDao.updateDesktopNavbarStyle(style);
                  },
                  onAutohideChanged: (enabled) async {
                    final db = ref.read(navisDatabaseProvider);
                    await db.appSettingsDao.updateDesktopNavbarAutohide(
                      enabled,
                    );
                  },
                ),
                const SizedBox(height: 24),
                SettingsSearchTarget(
                  item: SettingsSearchItem.sidePanelStyle,
                  child: NavisSectionHeader(
                    title: l10n.desktopSidePanelSectionLabel,
                    compact: true,
                    maxLines: null,
                    padding: _headerPadding,
                  ),
                ),
                DesktopSidePanelSettings(
                  currentStyle: ref.watch(
                    appSettingsProvider.select(
                      (s) => s.asData?.value.desktopSidePanelStyle ?? 'docked',
                    ),
                  ),
                  onStyleChanged: (style) => ref
                      .read(navisDatabaseProvider)
                      .appSettingsDao
                      .updateDesktopSidePanelStyle(style),
                ),
                const SizedBox(height: 24),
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
              ],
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
