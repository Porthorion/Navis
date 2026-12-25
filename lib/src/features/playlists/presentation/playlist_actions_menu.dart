import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/desktop/desktop_context_menu.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/utils/app_logger.dart';

/// The playlist Edit / Delete actions: a bottom sheet, or a context menu at
/// [anchor] on desktop. [onDeleted] runs after a successful delete, and only
/// while the caller is still mounted.
void showPlaylistActions(
  BuildContext context,
  WidgetRef ref,
  PlaylistsTableData playlist, {
  Offset? anchor,
  VoidCallback? onDeleted,
}) {
  if (anchor != null) {
    unawaited(
      _showDesktopPlaylistActions(
        context,
        ref,
        playlist,
        anchor: anchor,
        onDeleted: onDeleted,
      ),
    );
    return;
  }
  final l10n = AppLocalizations.of(context)!;
  unawaited(
    showNavisModalSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(l10n.playlistsEditTitle),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _showEditDialog(context, ref, playlist);
              },
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                l10n.playlistsDeleteConfirmTitle,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _confirmDelete(context, ref, playlist, onDeleted);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _showDesktopPlaylistActions(
  BuildContext context,
  WidgetRef ref,
  PlaylistsTableData playlist, {
  required Offset anchor,
  VoidCallback? onDeleted,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final colors = Theme.of(context).colorScheme;
  final action = await showDesktopContextMenu<PlaylistContextAction>(
    context: context,
    anchor: anchor,
    items: <PopupMenuEntry<PlaylistContextAction>>[
      PopupMenuItem<PlaylistContextAction>(
        value: PlaylistContextAction.edit,
        child: Text(l10n.playlistsEditTitle),
      ),
      const PopupMenuDivider(),
      PopupMenuItem<PlaylistContextAction>(
        value: PlaylistContextAction.delete,
        textStyle: TextStyle(color: colors.error),
        child: Text(l10n.playlistsDeleteConfirmTitle),
      ),
    ],
  );
  if (!context.mounted || action == null) return;
  switch (action) {
    case PlaylistContextAction.edit:
      _showEditDialog(context, ref, playlist);
      return;
    case PlaylistContextAction.delete:
      _confirmDelete(context, ref, playlist, onDeleted);
      return;
  }
}

void _showEditDialog(
  BuildContext context,
  WidgetRef ref,
  PlaylistsTableData playlist,
) {
  final l10n = AppLocalizations.of(context)!;
  final controller = TextEditingController(text: playlist.name);
  final canUpload =
      playlist.isLocal && ref.read(playlistServerCreationAvailableProvider);
  var toServer = false;
  showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (_, setDialogState) => AlertDialog(
        title: Text(l10n.playlistsEditTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.playlistsCreateNameLabel,
              ),
              onSubmitted: (_) => unawaited(
                _editPlaylist(
                  context,
                  ref,
                  dialogContext,
                  playlist,
                  controller.text.trim(),
                  toServer: toServer,
                ),
              ),
            ),
            if (playlist.isLocal)
              NavisSwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.playlistsSaveOnServerTitle),
                subtitle: Text(
                  canUpload
                      ? l10n.playlistsSaveOnServerHint
                      : l10n.playlistsSaveOnServerOffline,
                ),
                value: toServer,
                onChanged: canUpload
                    ? (value) => setDialogState(() => toServer = value)
                    : null,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.cancelAction),
          ),
          FilledButton(
            onPressed: () => unawaited(
              _editPlaylist(
                context,
                ref,
                dialogContext,
                playlist,
                controller.text.trim(),
                toServer: toServer,
              ),
            ),
            child: Text(l10n.commonSave),
          ),
        ],
      ),
    ),
  );
}

/// Renames when the name changed, then (device playlists) moves it to the
/// server. The rename lands first, so an upload failure keeps the new name.
Future<void> _editPlaylist(
  BuildContext context,
  WidgetRef ref,
  BuildContext dialogContext,
  PlaylistsTableData playlist,
  String newName, {
  required bool toServer,
}) async {
  if (newName.isEmpty) return;
  Navigator.of(dialogContext).pop();
  final l10n = AppLocalizations.of(context)!;
  final actions = ref.read(playlistActionsProvider);
  final notices = AppNoticeScope.maybeOf(context);
  if (newName != playlist.name &&
      !await _runPlaylistAction(
        notices,
        l10n,
        () => actions.rename(playlist, newName),
        l10n.playlistsRenameFailed,
      )) {
    return;
  }
  if (toServer) {
    // The upload continues after the page is gone, and its notices still show.
    await _runPlaylistAction(notices, l10n, () async {
      PlaylistUploadResult result;
      try {
        result = await actions.uploadToServer(playlist.id);
      } on PlaylistUnavailableSongsException catch (error) {
        if (!context.mounted) rethrow;
        if (!await confirmRemoveUnavailableSongs(context, error.count)) return;
        result = await actions.uploadToServer(
          playlist.id,
          dropUnavailable: true,
        );
      }
      final messages = [
        if (result.deviceCopyKept) l10n.playlistsChangedWhileSaving,
        if (result.kept < result.total)
          l10n.playlistsSavedSongCount(result.kept, result.total),
      ];
      if (messages.isNotEmpty) {
        notices?.show(message: messages.join('\n'));
      }
    }, l10n.playlistsSaveOnServerFailed);
  }
}

/// Runs a playlist change and returns whether it succeeded; a failure is
/// shown, never swallowed. [notices] is taken before the change, so it shows
/// also when the page is gone by then.
Future<bool> _runPlaylistAction(
  AppNoticeController? notices,
  AppLocalizations l10n,
  Future<void> Function() action,
  String failureMessage,
) async {
  try {
    await action();
    return true;
  } on Object catch (error) {
    AppLogger.warning('Playlist action failed: $error');
    notices?.show(
      message: error is PlaylistPartlySavedException
          ? l10n.playlistsSavedSongCount(error.kept, error.total)
          : failureMessage,
      level: AppNoticeLevel.error,
    );
    return false;
  }
}

void _confirmDelete(
  BuildContext context,
  WidgetRef ref,
  PlaylistsTableData playlist,
  VoidCallback? onDeleted,
) {
  final l10n = AppLocalizations.of(context)!;
  showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.playlistsDeleteConfirmTitle),
      content: Text(
        playlist.isLocal
            ? l10n.playlistsDeleteLocalConfirmMessage(playlist.name)
            : l10n.playlistsDeleteConfirmMessage(playlist.name),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(l10n.cancelAction),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () {
            Navigator.of(dialogContext).pop();
            unawaited(_deletePlaylist(context, ref, playlist, onDeleted));
          },
          child: Text(l10n.playlistsDeleteConfirmTitle),
        ),
      ],
    ),
  );
}

Future<void> _deletePlaylist(
  BuildContext context,
  WidgetRef ref,
  PlaylistsTableData playlist,
  VoidCallback? onDeleted,
) async {
  final l10n = AppLocalizations.of(context)!;
  final deleted = await _runPlaylistAction(
    AppNoticeScope.maybeOf(context),
    l10n,
    () => ref.read(playlistActionsProvider).delete(playlist),
    l10n.playlistsDeleteFailed,
  );
  if (deleted && context.mounted) onDeleted?.call();
}

enum PlaylistContextAction { edit, delete }
