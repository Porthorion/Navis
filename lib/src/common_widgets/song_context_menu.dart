import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/desktop/desktop_context_menu.dart';
import 'package:navis/src/common_widgets/genre_chips.dart';
import 'package:navis/src/common_widgets/rating_widget.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/song_sheet_header.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/domain/set_rating.dart';
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart';
import 'package:navis/src/features/library/domain/toggle_song_star.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart'
    show OperationCancelledException;
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/presentation/add_to_playlist_sheet.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/utils/song_id_utils.dart';

/// The context and ref to act with after a song menu's selection. A list row
/// can move or leave while its menu is open, and so can the section around it,
/// so it acts through the outermost screen [ConsumerState] below its own
/// navigator (#1821). A [ConsumerWidget] has a [ConsumerState] too, which dies
/// with the row, so it does not count. A screen that passes its own context
/// keeps it.
(BuildContext, WidgetRef) songActionHost(BuildContext context, WidgetRef ref) {
  bool isScreen(Element element) =>
      element is StatefulElement &&
      element.state is ConsumerState &&
      element.widget is! ConsumerWidget;
  if (context is Element && isScreen(context)) return (context, ref);
  ConsumerState? screen;
  context.visitAncestorElements((element) {
    if (element is StatefulElement && element.state is NavigatorState) {
      return false;
    }
    if (isScreen(element)) {
      screen = (element as StatefulElement).state as ConsumerState;
    }
    return true;
  });
  if (screen case final host?) return (host.context, host.ref);
  return (context, ref);
}

/// Shows a generic bottom sheet context menu for a [SongsTableData] song.
///
/// Includes: Play Now, Add to Queue, Play Next, Open Artist, Open Album,
/// Add to Playlist, and a toggled Download / Delete Download action.
///
/// A touch caller passes the context of the widget it opened from as
/// [anchorContext]: on a wide window the same menu then opens as an anchored
/// popover instead of a sheet.
Future<void> showSongContextMenu(
  BuildContext context,
  WidgetRef ref,
  SongsTableData song, {
  Offset? anchor,
  BuildContext? anchorContext,
}) async {
  // [context] is the row's: it places and styles the menu. The host acts.
  final (host, hostRef) = songActionHost(context, ref);
  if (anchor != null && secondaryClickMenusEnabled(context)) {
    await _showDesktopSongContextMenu(
      context,
      host,
      hostRef,
      song,
      anchor: anchor,
    );
    return;
  }
  // Read now: the sheet rebuilds after the row may be gone.
  final l10n = AppLocalizations.of(context)!;
  final theme = Theme.of(context);

  await showNavisModalSheet<void>(
    context: context,
    anchorContext: anchorContext,
    isScrollControlled: true,
    builder: (sheetContext) {
      return Consumer(
        builder: (ctx, menuRef, _) {
          final downloadState = menuRef.watch(
            songDownloadStateProvider(song.id),
          );
          final isDownloaded =
              downloadState.status == SongDownloadStatus.downloaded;
          final canDownload =
              downloadState.status == SongDownloadStatus.none ||
              downloadState.status == SongDownloadStatus.cached;
          final isLiked =
              menuRef.watch(songStarredProvider(song.id)).asData?.value ??
              song.starred != null;
          final rating = menuRef
              .watch(songRatingProvider(song.id))
              .asData
              ?.value;
          final isServerActionUnavailable =
              isRemoteSong(id: song.id, isExternal: song.isExternal) ||
              song.serverDeletedAt != null;
          final disabledColor = theme.colorScheme.onSurface.withValues(
            alpha: 0.38,
          );

          final maxHeight = MediaQuery.of(sheetContext).size.height * 0.85;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SongSheetHeader(
                      title: song.title,
                      artist: song.artistName,
                      album: song.albumName,
                      coverArtId: song.coverArt,
                      coverArtRevision: song.coverArtRevision ?? 0,
                      isExternal: song.isExternal,
                    ),
                    if (_hasGenreChips(song)) ...<Widget>[
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            16,
                            12,
                            16,
                            8,
                          ),
                          child: GenreChips(genres: song.genres!),
                        ),
                      ),
                      const Divider(height: 1),
                    ],
                    ListTile(
                      leading: const Icon(Icons.play_arrow_outlined),
                      title: Text(l10n.librarySongMenuPlayNow),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(
                          hostRef
                              .read(queueProvider.notifier)
                              .replaceWithTableData(<SongsTableData>[song]),
                        );
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.queue_music_outlined),
                      title: Text(l10n.librarySongMenuAddToQueue),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(() async {
                          try {
                            await hostRef
                                .read(queueProvider.notifier)
                                .add(song.id);
                          } on Object {
                            if (!host.mounted) return;
                            _showQueueActionToast(
                              host,
                              l10n.playbackActionFailed,
                            );
                            return;
                          }
                          if (!host.mounted) return;
                          _showQueueActionToast(
                            host,
                            l10n.librarySongAddedToQueue(song.title),
                          );
                        }());
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.playlist_add_outlined),
                      title: Text(l10n.librarySongMenuPlayNext),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(() async {
                          try {
                            await hostRef
                                .read(queueProvider.notifier)
                                .playNext(song.id);
                          } on Object {
                            if (!host.mounted) return;
                            _showQueueActionToast(
                              host,
                              l10n.playbackActionFailed,
                            );
                            return;
                          }
                          if (!host.mounted) return;
                          _showQueueActionToast(
                            host,
                            l10n.librarySongPlayNextQueued(song.title),
                          );
                        }());
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      iconColor: isServerActionUnavailable
                          ? disabledColor
                          : null,
                      textColor: isServerActionUnavailable
                          ? disabledColor
                          : null,
                      leading: Icon(
                        isLiked ? Icons.favorite : Icons.favorite_border,
                      ),
                      title: Text(isLiked ? l10n.actionLiked : l10n.actionLike),
                      onTap: () {
                        if (isServerActionUnavailable) {
                          showRemoteSourceActionUnavailable(host);
                          return;
                        }
                        unawaited(
                          toggleSongStar(song.id, hostRef).catchError((_) {
                            if (host.mounted) {
                              showAppNotice(
                                host,
                                message: l10n.albumDetailStarFailure,
                                level: AppNoticeLevel.error,
                              );
                            }
                            return false;
                          }),
                        );
                      },
                    ),
                    ListTile(
                      iconColor: isServerActionUnavailable
                          ? disabledColor
                          : null,
                      textColor: isServerActionUnavailable
                          ? disabledColor
                          : null,
                      leading: const Icon(Icons.star_outline),
                      title: Text(l10n.ratingTitle),
                      subtitle: Text(l10n.ratingHint),
                      trailing: isServerActionUnavailable
                          ? IgnorePointer(
                              child: Opacity(
                                opacity: 0.38,
                                child: RatingWidget(
                                  rating: rating,
                                  compact: true,
                                  onChanged: (_) {},
                                ),
                              ),
                            )
                          : RatingWidget(
                              rating: rating,
                              compact: true,
                              onChanged: (next) {
                                unawaited(
                                  setSongRating(
                                    song.id,
                                    next,
                                    hostRef,
                                  ).catchError((_) {
                                    if (host.mounted) {
                                      showAppNotice(
                                        host,
                                        message: l10n.ratingUpdateFailed,
                                        level: AppNoticeLevel.error,
                                      );
                                    }
                                  }),
                                );
                              },
                            ),
                      onTap: isServerActionUnavailable
                          ? () => showRemoteSourceActionUnavailable(host)
                          : null,
                    ),
                    if (song.artistId != null && song.artistId!.isNotEmpty)
                      ListTile(
                        leading: const Icon(Icons.person_outline),
                        title: Text(l10n.librarySongMenuOpenArtist),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          NavService.openArtistDetail(
                            host,
                            hostRef,
                            song.artistId!,
                            name: song.artistName,
                          );
                        },
                      ),
                    if (song.albumId != null && song.albumId!.isNotEmpty)
                      ListTile(
                        leading: const Icon(Icons.album_outlined),
                        title: Text(l10n.librarySongMenuOpenAlbum),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          NavService.openAlbumDetail(
                            host,
                            hostRef,
                            song.albumId!,
                            name: song.albumName,
                            artistName: song.artistName,
                          );
                        },
                      ),
                    ListTile(
                      leading: const Icon(Icons.playlist_add),
                      title: Text(l10n.librarySongMenuAddToPlaylist),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        unawaited(
                          showAddToPlaylistSheet(host, hostRef, <String>[
                            song.id,
                          ]),
                        );
                      },
                    ),
                    if (isDownloaded) ...<Widget>[
                      const Divider(height: 1),
                      ListTile(
                        leading: Icon(
                          Icons.delete_outline,
                          color: theme.colorScheme.error,
                        ),
                        title: Text(
                          l10n.deleteDownloadAction,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          unawaited(
                            confirmAndDeleteDownload(host, hostRef, song.id),
                          );
                        },
                      ),
                    ] else if (canDownload)
                      ListTile(
                        iconColor: isServerActionUnavailable
                            ? disabledColor
                            : null,
                        textColor: isServerActionUnavailable
                            ? disabledColor
                            : null,
                        leading: const Icon(Icons.download_outlined),
                        title: Text(l10n.downloadAction),
                        onTap: () {
                          if (isServerActionUnavailable) {
                            showRemoteSourceActionUnavailable(host);
                            return;
                          }
                          Navigator.of(sheetContext).pop();
                          unawaited(
                            downloadSongWithQualityPrompt(
                              host,
                              hostRef,
                              song.id,
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

enum _SongContextAction {
  playNow,
  addQueue,
  playNext,
  toggleLike,
  openArtist,
  openAlbum,
  addPlaylist,
  download,
  deleteDownload,
}

/// Genre chips lead the song menus. A remote (external) song's genres are not
/// indexed, so its chips would open an empty page.
bool _hasGenreChips(SongsTableData song) =>
    !song.isExternal && (song.genres?.isNotEmpty ?? false);

/// The song's genre chips as a row of the desktop popup menu; tapping one
/// dismisses the menu and opens the genre.
class _GenreChipsEntry extends PopupMenuEntry<_SongContextAction> {
  const new(this.genres);

  final List<String> genres;

  @override
  double get height => 48;

  @override
  bool represents(_SongContextAction? value) => false;

  @override
  State<_GenreChipsEntry> createState() => _GenreChipsEntryState();
}

class _GenreChipsEntryState extends State<_GenreChipsEntry> {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: GenreChips(genres: widget.genres),
  );
}

Future<void> _showDesktopSongContextMenu(
  BuildContext context,
  BuildContext host,
  WidgetRef ref,
  SongsTableData song, {
  required Offset anchor,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final downloadState = ref.read(songDownloadStateProvider(song.id));
  final isDownloaded = downloadState.status == SongDownloadStatus.downloaded;
  final canDownload =
      downloadState.status == SongDownloadStatus.none ||
      downloadState.status == SongDownloadStatus.cached;
  final isLiked =
      ref.read(songStarredProvider(song.id)).asData?.value ??
      song.starred != null;
  final isServerActionUnavailable =
      isRemoteSong(id: song.id, isExternal: song.isExternal) ||
      song.serverDeletedAt != null;

  final action = await showDesktopContextMenu<_SongContextAction>(
    context: context,
    anchor: anchor,
    items: <PopupMenuEntry<_SongContextAction>>[
      if (_hasGenreChips(song)) ...<PopupMenuEntry<_SongContextAction>>[
        _GenreChipsEntry(song.genres!),
        const PopupMenuDivider(),
      ],
      PopupMenuItem<_SongContextAction>(
        value: _SongContextAction.playNow,
        child: Text(l10n.librarySongMenuPlayNow),
      ),
      PopupMenuItem<_SongContextAction>(
        value: _SongContextAction.addQueue,
        child: Text(l10n.librarySongMenuAddToQueue),
      ),
      PopupMenuItem<_SongContextAction>(
        value: _SongContextAction.playNext,
        child: Text(l10n.librarySongMenuPlayNext),
      ),
      const PopupMenuDivider(),
      // Dimmed but clickable, so a click can explain itself (a disabled popup
      // item swallows it).
      PopupMenuItem<_SongContextAction>(
        value: _SongContextAction.toggleLike,
        textStyle: isServerActionUnavailable
            ? TextStyle(
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: 0.38),
              )
            : null,
        child: Text(isLiked ? l10n.actionLiked : l10n.actionLike),
      ),
      if (song.artistId != null && song.artistId!.isNotEmpty)
        PopupMenuItem<_SongContextAction>(
          value: _SongContextAction.openArtist,
          child: Text(l10n.librarySongMenuOpenArtist),
        ),
      if (song.albumId != null && song.albumId!.isNotEmpty)
        PopupMenuItem<_SongContextAction>(
          value: _SongContextAction.openAlbum,
          child: Text(l10n.librarySongMenuOpenAlbum),
        ),
      PopupMenuItem<_SongContextAction>(
        value: _SongContextAction.addPlaylist,
        child: Text(l10n.librarySongMenuAddToPlaylist),
      ),
      if (isDownloaded) const PopupMenuDivider(),
      PopupMenuItem<_SongContextAction>(
        value: isDownloaded
            ? _SongContextAction.deleteDownload
            : _SongContextAction.download,
        enabled: isDownloaded || (canDownload && !isServerActionUnavailable),
        textStyle: isDownloaded
            ? TextStyle(color: Theme.of(context).colorScheme.error)
            : null,
        child: Text(
          isDownloaded ? l10n.deleteDownloadAction : l10n.downloadAction,
        ),
      ),
    ],
  );

  if (!host.mounted || action == null) {
    return;
  }

  switch (action) {
    case _SongContextAction.playNow:
      await ref.read(queueProvider.notifier).replaceWithTableData(
        <SongsTableData>[song],
      );
      return;
    case _SongContextAction.addQueue:
      try {
        await ref.read(queueProvider.notifier).add(song.id);
      } on OperationCancelledException {
        // A queue replacement arrived first and discarded the edit.
        return;
      }
      if (host.mounted) {
        _showQueueActionToast(host, l10n.librarySongAddedToQueue(song.title));
      }
      return;
    case _SongContextAction.playNext:
      try {
        await ref.read(queueProvider.notifier).playNext(song.id);
      } on OperationCancelledException {
        // A queue replacement arrived first and discarded the edit.
        return;
      }
      if (host.mounted) {
        _showQueueActionToast(host, l10n.librarySongPlayNextQueued(song.title));
      }
      return;
    case _SongContextAction.toggleLike:
      if (isServerActionUnavailable) {
        showRemoteSourceActionUnavailable(host);
        return;
      }
      try {
        await toggleSongStar(song.id, ref);
      } on Object {
        if (host.mounted) {
          showAppNotice(
            host,
            message: l10n.albumDetailStarFailure,
            level: AppNoticeLevel.error,
          );
        }
      }
      return;
    case _SongContextAction.openArtist:
      NavService.openArtistDetail(
        host,
        ref,
        song.artistId!,
        name: song.artistName,
      );
      return;
    case _SongContextAction.openAlbum:
      NavService.openAlbumDetail(
        host,
        ref,
        song.albumId!,
        name: song.albumName,
        artistName: song.artistName,
      );
      return;
    case _SongContextAction.addPlaylist:
      await showAddToPlaylistSheet(host, ref, <String>[song.id]);
      return;
    case _SongContextAction.download:
      await downloadSongWithQualityPrompt(host, ref, song.id);
      return;
    case _SongContextAction.deleteDownload:
      await confirmAndDeleteDownload(host, ref, song.id);
      return;
  }
}

void _showQueueActionToast(BuildContext context, String message) {
  AppNoticeMessenger.of(context).clearSnackBars();
  showAppNotice(
    context,
    message: message,
    level: AppNoticeLevel.success,
    category: AppNoticeCategory.addedToQueue,
  );
}
