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
import 'package:navis/src/features/settings/presentation/settings_pane.dart';

/// Settings › Haptics (phones and tablets): one master switch and one switch
/// per [HapticCategory].
///
/// Every switch writes at once through the targeted haptics writers. While the
/// master is off the category tiles are disabled but keep their stored values,
/// so turning it back on restores the exact previous mix.
class HapticsSettingsScreen extends ConsumerWidget {
  const new({this.focus, super.key});

  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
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
    return SettingsFocusScope(
      focus: focus,
      child: SettingsPageWidth(
        child: DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            scrollCacheExtent: focus != null
                ? const ScrollCacheExtent.pixels(20000)
                : null,
            padding: EdgeInsets.fromLTRB(
              NavisSpace.md,
              NavisSpace.xs,
              NavisSpace.md,
              NavisSpace.xxl + dockInset,
            ),
            children: <Widget>[
              SettingsSearchTarget(
                item: SettingsSearchItem.hapticsMaster,
                child: NavisSwitchListTile(
                  key: const ValueKey<String>('haptics-master'),
                  contentPadding: EdgeInsets.zero,
                  // The master clicks for itself, whatever the preferences say,
                  // so the user feels this switch work in both directions.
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
                  title: Text(l10n.hapticsMasterTitle),
                  subtitle: Text(l10n.hapticsMasterSubtitle),
                ),
              ),
              const Divider(height: NavisSpace.lg),
              for (final category in HapticCategory.values)
                // Download notifications are Android-only (DownloadNotifier).
                if (category != HapticCategory.notifications ||
                    defaultTargetPlatform == TargetPlatform.android)
                  _target(
                    category,
                    NavisSwitchListTile(
                      key: ValueKey<String>('haptics-${category.name}'),
                      contentPadding: EdgeInsets.zero,
                      // The stored choice shows even while locked.
                      value: prefs.isOn(category),
                      onChanged: prefs.enabled
                          ? (value) => unawaited(
                              _write(
                                context,
                                ref,
                                (repository) =>
                                    repository.setHapticCategoryEnabled(
                                      category,
                                      enabled: value,
                                    ),
                              ),
                            )
                          : null,
                      title: Text(copy[category]!.$1),
                      subtitle: Text(copy[category]!.$2),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }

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
