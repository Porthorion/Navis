import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/providers/app_providers.dart';

/// Shows a Cancel / confirm [AlertDialog]; resolves `true` only when the
/// confirm button is pressed. [destructive] paints the confirm button with the
/// error colours. [cancelLabel] defaults to the shared "Cancel" string.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  required String confirmLabel,
  bool destructive = false,
  Key? confirmKey,
  String? cancelLabel,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      // Long texts at a large text size scroll instead of overflowing.
      scrollable: true,
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(
            cancelLabel ?? AppLocalizations.of(dialogContext)!.cancelAction,
          ),
        ),
        FilledButton(
          key: confirmKey,
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                  foregroundColor: Theme.of(dialogContext).colorScheme.onError,
                )
              : null,
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Whether [confirmAndRemoveDownloads] is looking at files. That can take
/// seconds before the question shows, and a second tap must not ask twice.
bool _lookingAtFiles = false;

/// Asks, removes the downloads of [songIds] and says so when some stayed. The
/// question also warns when some may be the person's own files. Resolves `true`
/// only when the person confirmed and all of them went. [title], [message] and
/// [confirmLabel] default to "Remove Download?". [onConfirmed] runs before the
/// first delete.
Future<bool> confirmAndRemoveDownloads(
  BuildContext context,
  WidgetRef ref,
  List<String> songIds, {
  String? title,
  String? message,
  String? confirmLabel,
  VoidCallback? onConfirmed,
}) async {
  final l10n = AppLocalizations.of(context)!;
  // Read before the awaits: the menu or row that asked can be gone by then.
  final service = ref.read(downloadServiceProvider);
  final notices = AppNoticeScope.maybeOf(context);
  if (_lookingAtFiles) return false;
  _lookingAtFiles = true;
  final Map<String, String> own;
  try {
    own = await service.ownDownloads(songIds);
  } finally {
    _lookingAtFiles = false;
  }
  if (!context.mounted) return false;
  final ask =
      message ??
      (songIds.length == 1
          ? l10n.downloadsRemoveConfirmContent
          : l10n.downloadsRemoveConfirmContentSeveral);
  final warning = songIds.length == 1
      ? l10n.downloadsRemoveOwnFile
      : l10n.downloadsRemoveOwnFiles(own.length);
  final confirmed = await showConfirmDialog(
    context,
    title: title ?? l10n.downloadsRemoveConfirmTitle,
    message: own.isEmpty ? ask : '$ask\n\n$warning',
    confirmLabel: confirmLabel ?? l10n.downloadsRemoveAction,
    destructive: true,
  );
  if (!confirmed) return false;
  onConfirmed?.call();
  String failed;
  try {
    final kept = await service.removeDownloadedTracks(songIds, confirmed: own);
    if (kept == 0) return true;
    failed = l10n.downloadsRemoveKept(kept);
  } on DownloadFolderUnavailableException {
    failed = l10n.downloadsFailureFolderUnavailable;
  } on FileSystemException {
    failed = songIds.length == 1
        ? l10n.downloadsRemoveKept(1)
        : l10n.downloadsRemoveIncomplete;
  }
  notices?.show(message: failed, level: AppNoticeLevel.error);
  return false;
}

/// Asks before a playlist edit that also removes [count] songs the server holds
/// but cannot list, shared by the playlist detail and Library screens.
Future<bool> confirmRemoveUnavailableSongs(BuildContext context, int count) {
  final l10n = AppLocalizations.of(context)!;
  return showConfirmDialog(
    context,
    title: l10n.playlistUnavailableSongsTitle,
    message: l10n.playlistUnavailableSongsMessage(count),
    confirmLabel: l10n.playlistUnavailableSongsAction,
    destructive: true,
  );
}
