import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/features/auto/domain/android_auto_layout.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_reorder_list.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/app_logger.dart';

// Cached on the stored string, so the reorder list is not reset by writes to
// other settings.
final _layoutProvider = Provider.autoDispose<AndroidAutoLayout>(
  (ref) => AndroidAutoLayout.decode(
    ref.watch(
      appSettingsProvider.select(
        (value) => (value.asData?.value ?? const AppSettingsModel.defaults())
            .androidAutoLayout,
      ),
    ),
  ),
);

/// Settings › Interface › Android Auto: which tabs and rows the car shows, and
/// the tab order. Each change writes at once.
class AndroidAutoSettingsScreen extends ConsumerWidget {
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
        title: Text(l10n.settingsAndroidAutoTitle),
      ),
      body: AsyncBody(
        value: ref.watch(appSettingsProvider),
        data: (_) => _content(context, ref),
        errorTitle: l10n.androidAutoLoadError,
        onRetry: () => ref.invalidate(appSettingsProvider),
      ),
    );
  }

  Widget _content(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final layout = ref.watch(_layoutProvider);
    String label(String id) => switch (id) {
      AutoMediaRoot.liked => l10n.androidAutoTabLiked,
      AutoMediaRoot.recent => l10n.androidAutoTabRecent,
      AutoMediaRoot.playlists => l10n.androidAutoTabPlaylists,
      AutoMediaRoot.library => l10n.androidAutoTabLibrary,
      AutoMediaRoot.shuffleLiked => l10n.androidAutoRowShuffleLiked,
      AutoMediaRoot.instantMix => l10n.androidAutoRowInstantMix,
      AutoMediaRoot.instantRadio => l10n.androidAutoRowInstantRadio,
      AutoMediaRoot.likedSongs => l10n.androidAutoRowSongs,
      AutoMediaRoot.resumeQueue => l10n.androidAutoRowResumeQueue,
      AndroidAutoLayout.recentlyPlayed => l10n.androidAutoRowRecentlyPlayed,
      AutoMediaRoot.downloads => l10n.androidAutoRowDownloads,
      AutoMediaRoot.artists => l10n.androidAutoRowArtists,
      _ => l10n.androidAutoRowAlbums,
    };
    Widget heading(String title) =>
        AppearanceHeading(title: title, level: AppearanceHeadingLevel.section);

    return SettingsFocusScope(
      focus: focus,
      child: SettingsPageWidth(
        child: DockInsetBuilder(
          builder: (context, dockInset) => ListView(
            scrollCacheExtent: focus != null
                ? const ScrollCacheExtent.pixels(20000)
                : null,
            padding: EdgeInsets.only(
              top: NavisSpace.xs,
              bottom: NavisSpace.xxl + dockInset,
            ),
            children: <Widget>[
              heading(l10n.androidAutoTabsHeading),
              SettingsReorderList<String>(
                order: layout.tabs,
                rowKey: (id) => ValueKey<String>('android-auto-tab-$id'),
                onReorder: (order) => unawaited(
                  _write(context, ref, (current) => current.withTabs(order)),
                ),
                row: (context, id) {
                  final locked = layout.isLocked(id);
                  final theme = Theme.of(context);
                  return (
                    // Dimmed when off, like a Library page.
                    title: Text(
                      label(id),
                      style: layout.shows(id)
                          ? null
                          : theme.textTheme.bodyLarge?.copyWith(
                              color: theme.colorScheme.onSurface.withAlpha(100),
                            ),
                    ),
                    subtitle: locked ? Text(l10n.androidAutoKeepOneTab) : null,
                    value: layout.shows(id),
                    onChanged: locked
                        ? null
                        : (shown) => unawaited(
                            _write(
                              context,
                              ref,
                              (current) => current.withShown(id, shown: shown),
                            ),
                          ),
                    highlighted: false,
                  );
                },
              ),
              for (final tab in layout.tabs)
                if (AndroidAutoLayout.rows[tab] case final rows?) ...<Widget>[
                  heading(label(tab)),
                  for (final id in rows)
                    NavisSwitchListTile(
                      key: ValueKey<String>('android-auto-row-$id'),
                      contentPadding: const EdgeInsetsDirectional.symmetric(
                        horizontal: NavisSpace.md,
                      ),
                      title: Text(label(id)),
                      subtitle: layout.shows(tab) && layout.isLocked(id)
                          ? Text(l10n.androidAutoKeepOneRow)
                          : null,
                      value: layout.shows(id),
                      onChanged: !layout.shows(tab) || layout.isLocked(id)
                          ? null
                          : (shown) => unawaited(
                              _write(
                                context,
                                ref,
                                (current) =>
                                    current.withShown(id, shown: shown),
                              ),
                            ),
                    ),
                ],
            ],
          ),
        ),
      ),
    );
  }

  /// Changes the stored layout, not the possibly stale shown one.
  Future<void> _write(
    BuildContext context,
    WidgetRef ref,
    AndroidAutoLayout Function(AndroidAutoLayout current) change,
  ) async {
    try {
      await ref
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateAndroidAutoLayout(
            (json) => change(AndroidAutoLayout.decode(json)).encode(),
          );
    } on Object catch (error, stackTrace) {
      AppLogger.error(
        'Android Auto layout could not be saved',
        error,
        stackTrace,
      );
      if (!context.mounted) return;
      showAppNotice(
        context,
        message: AppLocalizations.of(context)!.androidAutoSaveError,
        level: AppNoticeLevel.error,
      );
    }
  }
}
