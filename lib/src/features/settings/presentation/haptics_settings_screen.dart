import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// Settings › Haptics (phones and tablets): one master switch and one switch
/// per [HapticCategory].
///
/// Every switch writes at once through the targeted haptics writers. While the
/// master is off the category tiles are disabled but keep their stored values,
/// so turning it back on restores the exact previous mix.
class HapticsSettingsScreen extends ConsumerWidget {
  const new({this.focus, this.focusOpt, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
        automaticallyImplyLeading: !settingsInPane(context),
        title: Text(l10n.hapticsTitle),
      ),
      body: AsyncBody(
        value: ref.watch(appSettingsProvider),
        data: (settings) => _content(context, ref, settings.hapticsPrefs),
        errorTitle: l10n.hapticsLoadError,
        onRetry: () => ref.invalidate(appSettingsProvider),
      ),
    );
  }

  Widget _content(BuildContext context, WidgetRef ref, HapticsPrefs prefs) {
    final l10n = AppLocalizations.of(context)!;
    final copy = <HapticCategory, (String, String)>{
      HapticCategory.playerGestures: (
        l10n.hapticsPlayerGesturesTitle,
        l10n.hapticsPlayerGesturesSubtitle,
      ),
      HapticCategory.playbackButtons: (
        l10n.hapticsPlaybackButtonsTitle,
        l10n.hapticsPlaybackButtonsSubtitle,
      ),
      HapticCategory.slidersAndRulers: (
        l10n.hapticsSlidersAndRulersTitle,
        l10n.hapticsSlidersAndRulersSubtitle,
      ),
      HapticCategory.switchesAndSteppers: (
        l10n.hapticsSwitchesAndSteppersTitle,
        l10n.hapticsSwitchesAndSteppersSubtitle,
      ),
      HapticCategory.listsAndMenus: (
        l10n.hapticsListsAndMenusTitle,
        l10n.hapticsListsAndMenusSubtitle,
      ),
      HapticCategory.likesAndAlerts: (
        l10n.hapticsLikesAndAlertsTitle,
        l10n.hapticsLikesAndAlertsSubtitle,
      ),
      HapticCategory.notifications: (
        l10n.hapticsNotificationsTitle,
        l10n.hapticsNotificationsSubtitle,
      ),
    };
    final android = defaultTargetPlatform == TargetPlatform.android;
    final scheme = Theme.of(context).colorScheme;
    const rowPadding = EdgeInsetsDirectional.symmetric(horizontal: 16);
    Widget row(HapticCategory category) => _target(
      category,
      NavisSwitchListTile(
        key: ValueKey<String>('haptics-${category.name}'),
        contentPadding: rowPadding,
        secondary: Icon(_icons[category]),
        // The stored choice shows even while locked.
        value: prefs.isOn(category),
        onChanged: prefs.enabled
            ? (value) => unawaited(
                _write(
                  context,
                  ref,
                  (repository) => repository.setHapticCategoryEnabled(
                    category,
                    enabled: value,
                  ),
                ),
              )
            : null,
        title: Text(copy[category]!.$1),
        subtitle: Text(copy[category]!.$2),
      ),
    );
    const feedback = <HapticCategory>[
      HapticCategory.playerGestures,
      HapticCategory.playbackButtons,
      HapticCategory.slidersAndRulers,
      HapticCategory.switchesAndSteppers,
      HapticCategory.listsAndMenus,
      HapticCategory.likesAndAlerts,
    ];
    return SettingsFocusScope(
      focus: focus,
      child: SettingsPageWidth(
        fill: settingsTwoColumns(context),
        child: DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            scrollCacheExtent: focus != null
                ? const ScrollCacheExtent.pixels(20000)
                : null,
            padding: EdgeInsets.only(
              top: NavisSpace.xs,
              bottom: NavisSpace.xxl + dockInset,
            ),
            children: SettingsColumns.split(context, <Widget>[
              SettingsSearchTarget(
                item: SettingsSearchItem.hapticsMaster,
                // The card is the page's one status: the same surface as the
                // collapsible groups, tokens copied.
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: NavisSpace.md,
                    vertical: NavisSpace.xxs,
                  ),
                  child: Material(
                    color: scheme.surfaceContainerLow,
                    borderRadius: NavisShapeData.of(context).mdAll,
                    clipBehavior: Clip.antiAlias,
                    child: NavisSwitchListTile(
                      key: const ValueKey<String>('haptics-master'),
                      contentPadding: rowPadding,
                      secondary: Icon(
                        Icons.vibration_rounded,
                        color: scheme.primary,
                      ),
                      // The master clicks for itself, whatever the
                      // preferences say, so the user feels this switch work in
                      // both directions.
                      haptic: false,
                      value: prefs.enabled,
                      onChanged: (value) {
                        NavisHaptics.masterToggle(value);
                        unawaited(
                          _write(
                            context,
                            ref,
                            (repository) =>
                                repository.setHapticsEnabled(enabled: value),
                          ),
                        );
                      },
                      title: Text(
                        prefs.enabled
                            ? l10n.hapticsMasterOn
                            : l10n.hapticsMasterOff,
                      ),
                      subtitle: Text(l10n.hapticsMasterSubtitle),
                    ),
                  ),
                ),
              ),
              AppearanceHeading(
                title: l10n.hapticsFeedbackHeading,
                level: AppearanceHeadingLevel.section,
              ),
              for (final category in feedback.take(3)) row(category),
              const SettingsColumnBreak(),
              for (final category in feedback.skip(3)) row(category),
              // Download notifications are Android-only (DownloadNotifier).
              if (android) ...<Widget>[
                AppearanceHeading(
                  title: l10n.hapticsAlertsHeading,
                  level: AppearanceHeadingLevel.section,
                ),
                row(HapticCategory.notifications),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  static const _icons = <HapticCategory, IconData>{
    HapticCategory.playerGestures: Icons.keyboard_tab_rounded,
    HapticCategory.playbackButtons: Icons.play_arrow_outlined,
    HapticCategory.slidersAndRulers: Icons.tune_rounded,
    HapticCategory.switchesAndSteppers: Icons.toggle_on_outlined,
    HapticCategory.listsAndMenus: Icons.menu_rounded,
    HapticCategory.likesAndAlerts: Icons.favorite_border_rounded,
    HapticCategory.notifications: Icons.notifications_none_rounded,
  };

  static const _items = <HapticCategory, SettingsSearchItem>{
    HapticCategory.playerGestures: SettingsSearchItem.hapticsPlayerGestures,
    HapticCategory.playbackButtons: SettingsSearchItem.hapticsPlaybackButtons,
    HapticCategory.slidersAndRulers: SettingsSearchItem.hapticsSliders,
    HapticCategory.switchesAndSteppers: SettingsSearchItem.hapticsSwitches,
    HapticCategory.listsAndMenus: SettingsSearchItem.hapticsLists,
    HapticCategory.likesAndAlerts: SettingsSearchItem.hapticsLikes,
  };

  /// [tile] as a search target; the Android-only category has none.
  Widget _target(HapticCategory category, Widget tile) {
    final item = _items[category];
    return item == null ? tile : SettingsSearchTarget(item: item, child: tile);
  }

  Future<void> _write(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function(SettingsRepository repository) write,
  ) async {
    try {
      await write(ref.read(settingsRepositoryProvider));
    } on Object catch (error, stackTrace) {
      AppLogger.error('Haptics switch could not be saved', error, stackTrace);
      if (!context.mounted) return;
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!.hapticsSaveError,
        level: AppNoticeLevel.error,
      );
    }
  }
}
