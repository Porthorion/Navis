import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/settings/domain/update_delivery_resolver.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/app_logger.dart';

/// Settings › Notifications: one switch per [AppNoticeCategory]. A switch off
/// mutes that routine notice; errors and notices that need an action carry no
/// category and always show. Each switch writes at once.
class NotificationsSettingsScreen extends ConsumerWidget {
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
        title: Text(l10n.notificationsSettingsTitle),
      ),
      body: AsyncBody(
        value: ref.watch(appSettingsProvider),
        data: (settings) => _content(context, ref, settings.mutedNotices),
        errorTitle: l10n.notificationsLoadError,
        onRetry: () => ref.invalidate(appSettingsProvider),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    WidgetRef ref,
    Set<AppNoticeCategory> muted,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final copy = <AppNoticeCategory, (String, String, SettingsSearchItem)>{
      AppNoticeCategory.backOnline: (
        l10n.notificationsBackOnlineTitle,
        l10n.notificationsBackOnlineSubtitle,
        SettingsSearchItem.notificationsBackOnline,
      ),
      AppNoticeCategory.addedToQueue: (
        l10n.notificationsAddedToQueueTitle,
        l10n.notificationsAddedToQueueSubtitle,
        SettingsSearchItem.notificationsAddedToQueue,
      ),
      AppNoticeCategory.castingTips: (
        l10n.notificationsCastingTipsTitle,
        l10n.notificationsCastingTipsSubtitle,
        SettingsSearchItem.notificationsCastingTips,
      ),
      AppNoticeCategory.downloadQueued: (
        l10n.notificationsDownloadQueuedTitle,
        l10n.notificationsDownloadQueuedSubtitle,
        SettingsSearchItem.notificationsDownloadQueued,
      ),
      AppNoticeCategory.downloadComplete: (
        l10n.notificationsDownloadCompleteTitle,
        l10n.notificationsDownloadCompleteSubtitle,
        SettingsSearchItem.notificationsDownloadComplete,
      ),
      AppNoticeCategory.downloadFailed: (
        l10n.notificationsDownloadFailedTitle,
        l10n.notificationsDownloadFailedSubtitle,
        SettingsSearchItem.notificationsDownloadFailed,
      ),
      AppNoticeCategory.playlistCreated: (
        l10n.notificationsPlaylistCreatedTitle,
        l10n.notificationsPlaylistCreatedSubtitle,
        SettingsSearchItem.notificationsPlaylistCreated,
      ),
      AppNoticeCategory.lookApplied: (
        l10n.notificationsLookAppliedTitle,
        l10n.notificationsLookAppliedSubtitle,
        SettingsSearchItem.notificationsLookApplied,
      ),
      AppNoticeCategory.updateAvailable: (
        l10n.notificationsUpdateAvailableTitle,
        l10n.notificationsUpdateAvailableSubtitle,
        SettingsSearchItem.notificationsUpdateAvailable,
      ),
    };
    Widget row(AppNoticeCategory category) {
      final (title, subtitle, item) = copy[category]!;
      return SettingsSearchTarget(
        item: item,
        child: NavisSwitchListTile(
          key: ValueKey<String>('notifications-${category.name}'),
          contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
          value: !muted.contains(category),
          onChanged: (on) => unawaited(_write(context, ref, category, on: on)),
          title: Text(title),
          subtitle: Text(subtitle),
        ),
      );
    }

    Widget heading(String title) =>
        AppearanceHeading(title: title, level: AppearanceHeadingLevel.section);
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
              heading(l10n.notificationsGroupConnection),
              row(AppNoticeCategory.backOnline),
              heading(l10n.notificationsGroupPlayback),
              row(AppNoticeCategory.addedToQueue),
              if (ref.watch(castingEnabledProvider))
                row(AppNoticeCategory.castingTips),
              const SettingsColumnBreak(),
              heading(l10n.notificationsGroupLibraryDownloads),
              row(AppNoticeCategory.downloadQueued),
              row(AppNoticeCategory.downloadComplete),
              row(AppNoticeCategory.downloadFailed),
              row(AppNoticeCategory.playlistCreated),
              heading(l10n.notificationsGroupApp),
              row(AppNoticeCategory.lookApplied),
              if (updateUiAvailable) row(AppNoticeCategory.updateAvailable),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _write(
    BuildContext context,
    WidgetRef ref,
    AppNoticeCategory category, {
    required bool on,
  }) async {
    try {
      await ref
          .read(settingsRepositoryProvider)
          .setNoticeMuted(category, muted: !on);
    } on Object catch (error, stackTrace) {
      AppLogger.error(
        'Notification switch could not be saved',
        error,
        stackTrace,
      );
      if (!context.mounted) return;
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!.notificationsSaveError,
        level: AppNoticeLevel.error,
      );
    }
  }
}
