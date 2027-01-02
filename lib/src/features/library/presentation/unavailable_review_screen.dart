import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/library/data/song_identity_cache_epoch.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/artist_utils.dart';
import 'package:navis/src/utils/song_id_utils.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/routing/offline_glyph.dart';

/// Pending review rows plus the saved song rows behind them (album names live
/// on `songs`, which keeps tombstoned rows), read in one batched query.
class UnavailableReviewData {
  const new(this.rows, this.songs, [this.likedParents = const <String>{}]);

  final List<LibraryRecoveryReviewTableData> rows;
  final Map<String, SongsTableData> songs;

  /// `type:id` of the album and artist rows that carry a like.
  final Set<String> likedParents;
}

/// Review entries for items that identity recovery could not relink.
final unavailableReviewProvider = StreamProvider.autoDispose
    .family<UnavailableReviewData, int>((ref, serverId) {
      final database = ref.watch(navisDatabaseProvider);
      return database.librarySyncDao
          .watchPendingRecoveryReview(serverId)
          .asyncMap((rows) async {
            final songs = await database.libraryDao.getSongsByIds([
              for (final row in rows)
                if (row.entityType == 'song') row.oldId,
            ]);
            return UnavailableReviewData(rows, {
              for (final song in songs) song.id: song,
            }, await _goneLikedParents(database, rows));
          });
    });

/// Live count of rows awaiting review for the signed-in server.
final pendingUnavailableCountProvider = StreamProvider.autoDispose<int>((ref) {
  final serverId = ref.watch(serverConfigStateProvider).asData?.value?.id;
  if (serverId == null) {
    return Stream.value(0);
  }
  return ref
      .watch(navisDatabaseProvider)
      .librarySyncDao
      .watchPendingRecoveryReviewCount(serverId);
});

/// References an identity remap carries over, assembled from the same tables
/// the remap transaction touches so the preview never promises more than the
/// apply actually moves.
class _ReferenceSummary {
  const new({
    this.copies = 0,
    this.playlistEntries = 0,
    this.history = 0,
    this.queueEntries = 0,
    this.pendingAnnotations = 0,
    this.followingSongs = 0,
  });

  final int copies;
  final int playlistEntries;
  final int history;
  final int queueEntries;
  final int pendingAnnotations;
  final int followingSongs;

  bool get isEmpty =>
      copies == 0 &&
      playlistEntries == 0 &&
      history == 0 &&
      queueEntries == 0 &&
      pendingAnnotations == 0 &&
      followingSongs == 0;
}

Future<_ReferenceSummary> _collectReferences(
  NavisDatabase database,
  LibraryRecoveryReviewTableData entry,
) async {
  Future<int> count(String sql, String oldId) async {
    final row = await database
        .customSelect(
          sql,
          variables: <Variable<Object>>[Variable<String>(oldId)],
        )
        .getSingle();
    return row.read<int>('amount');
  }

  switch (entry.entityType) {
    case 'album':
      return _ReferenceSummary(
        followingSongs: await count(
          'SELECT COUNT(*) AS amount FROM songs WHERE album_id = ?;',
          entry.oldId,
        ),
        pendingAnnotations: await count(
          'SELECT COUNT(*) AS amount FROM star_sync_queue '
          "WHERE item_type = 'album' AND item_id = ?;",
          entry.oldId,
        ),
      );
    case 'artist':
      final songs = await count(
        'SELECT COUNT(*) AS amount FROM songs WHERE artist_id = ?;',
        entry.oldId,
      );
      final albums = await count(
        'SELECT COUNT(*) AS amount FROM albums WHERE artist_id = ?;',
        entry.oldId,
      );
      return _ReferenceSummary(
        followingSongs: songs + albums,
        pendingAnnotations: await count(
          'SELECT COUNT(*) AS amount FROM star_sync_queue '
          "WHERE item_type = 'artist' AND item_id = ?;",
          entry.oldId,
        ),
      );
    default:
      return _ReferenceSummary(
        copies: await count(
          'SELECT COUNT(*) AS amount FROM cached_tracks '
          "WHERE song_id = ? AND download_status = 'complete';",
          entry.oldId,
        ),
        playlistEntries: await count(
          'SELECT COUNT(*) AS amount FROM playlist_songs WHERE song_id = ?;',
          entry.oldId,
        ),
        history: await count(
          'SELECT COUNT(*) AS amount FROM play_history WHERE song_id = ?;',
          entry.oldId,
        ),
        queueEntries: await count(
          'SELECT COUNT(*) AS amount FROM play_queue_items WHERE song_id = ?;',
          entry.oldId,
        ),
        pendingAnnotations: await count(
          'SELECT COUNT(*) AS amount FROM star_sync_queue '
          "WHERE item_type = 'song' AND item_id = ?;",
          entry.oldId,
        ),
      );
  }
}

class UnavailableReviewScreen extends ConsumerStatefulWidget {
  const new({this.focus, this.focusOpt, super.key});

  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  ConsumerState<UnavailableReviewScreen> createState() =>
      _UnavailableReviewScreenState();
}

/// A live song, one a library reset has yet to reconfirm, or a hidden one that
/// a server search or the queue stored again: that clears the deletion mark
/// only (#1534).
bool _mayBeThere(SongsTableData? song) =>
    song != null &&
    song.serverDeletedAt == null &&
    (!song.isProvisional ||
        song.catalogAvailability == CatalogAvailability.pendingRebuild.name ||
        song.catalogAvailability == CatalogAvailability.confirmedMissing.name);

/// As [_mayBeThere], for an album or artist row (null when there is none).
bool _parentMayBeThere(bool? isProvisional, String? availability) =>
    isProvisional == false ||
    availability == CatalogAvailability.pendingRebuild.name;

/// The liked albums and artists of [rows] that are gone, as `type:id`.
Future<Set<String>> _goneLikedParents(
  NavisDatabase database,
  Iterable<LibraryRecoveryReviewTableData> rows,
) async {
  List<String> idsOf(String type) => [
    for (final row in rows)
      if (row.entityType == type) row.oldId,
  ];
  return {
    for (final a in await database.libraryDao.getAlbumsByIds(idsOf('album')))
      if (a.starred != null &&
          !_parentMayBeThere(a.isProvisional, a.catalogAvailability))
        'album:${a.id}',
    for (final a in await database.libraryDao.getArtistsByIds(idsOf('artist')))
      if (a.starred != null &&
          !_parentMayBeThere(a.isProvisional, a.catalogAvailability))
        'artist:${a.id}',
  };
}

/// A song that cannot be un-liked from here: a remote catalog copy, or one the
/// server may still have (an older build listed those, or the song was
/// stored again after it was listed).
bool _keepsLike(LibraryRecoveryReviewTableData row, SongsTableData? song) =>
    isRemoteSong(id: row.oldId, isExternal: song?.isExternal) ||
    _mayBeThere(song);

/// Rows Remove from Liked (single and bulk) covers: liked songs that are gone
/// and not remote copies, and liked albums and artists.
bool _isRemovableLike(
  UnavailableReviewData data,
  LibraryRecoveryReviewTableData row,
) {
  if (row.entityType != 'song') {
    return data.likedParents.contains('${row.entityType}:${row.oldId}');
  }
  final song = data.songs[row.oldId];
  return song?.starred != null && !_keepsLike(row, song);
}

class _AlbumGroup {
  new(this.title, this.artist);

  final String title;
  final String artist;
  final List<LibraryRecoveryReviewTableData> rows = [];
}

class _UnavailableReviewScreenState
    extends ConsumerState<UnavailableReviewScreen> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final serverId = ref.watch(serverConfigStateProvider).asData?.value?.id;
    final data = serverId == null
        ? const AsyncValue<UnavailableReviewData>.data(
            UnavailableReviewData([], {}),
          )
        : ref.watch(unavailableReviewProvider(serverId));

    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
        automaticallyImplyLeading: !settingsInPane(context),
        title: Text(l10n.unavailableReviewTitle),
      ),
      body: data.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) =>
            Center(child: Text(l10n.unavailableReviewLoadError)),
        data: (data) {
          if (data.rows.isEmpty) {
            return EmptyState(
              icon: Icons.check_circle_outline,
              title: l10n.unavailableReviewEmptyTitle,
              subtitle: l10n.unavailableReviewEmpty,
            );
          }
          final blocks = _blocks(l10n, data);
          Widget item(Object entry) => switch (entry) {
            final _Header header => header.build(context),
            final LibraryRecoveryReviewTableData row => _ReviewCard(
              entry: row,
              onKeep: () => _setDisposition(row, 'keptForLater'),
              onRemoveFromLiked: _isRemovableLike(data, row)
                  ? () => _removeFromLiked([row])
                  : null,
            ),
            _ => const SizedBox.shrink(),
          };
          // The lead spans the page. On a wide pane the blocks split in two
          // columns after the block that passes half the entries; narrow
          // pages keep the lazy list.
          // ponytail: the wide split builds every block at once; a lazy two
          // column list if reviews with thousands of rows turn up.
          final lead = blocks.first;
          final rest = blocks.skip(1).toList();
          final total = rest.fold<int>(0, (sum, block) => sum + block.length);
          var seen = 0;
          final split = settingsTwoColumns(context) && rest.length > 1;
          final breakAfter = rest.indexWhere(
            (block) => (seen += block.length) * 2 >= total,
          );
          final children = <Widget>[
            for (final entry in lead) item(entry),
            ...split
                ? SettingsColumns.split(context, <Widget>[
                    for (var i = 0; i < rest.length; i++) ...<Widget>[
                      for (final entry in rest[i]) item(entry),
                      if (i == breakAfter.clamp(0, rest.length - 2))
                        const SettingsColumnBreak(),
                    ],
                  ])
                : <Widget>[
                    for (final block in rest)
                      for (final entry in block) item(entry),
                  ],
          ];
          return SettingsFocusScope(
            focus: widget.focus,
            opt: widget.focusOpt,
            child: SettingsPageWidth(
              fill: split,
              child: DockInsetBuilder(
                builder: (context, dockInset) => ListView.builder(
                  scrollCacheExtent: widget.focus != null
                      ? const ScrollCacheExtent.pixels(20000)
                      : null,
                  padding: EdgeInsets.only(bottom: 16 + dockInset),
                  itemCount: children.length,
                  itemBuilder: (context, index) => children[index],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// The lead with its bulk actions, then one block per section: Albums,
  /// Artists, each album's songs (songs without an album name go last, under
  /// Other Songs). A block is its header and the rows under it.
  List<List<Object>> _blocks(
    AppLocalizations l10n,
    UnavailableReviewData data,
  ) {
    int byTitle(
      LibraryRecoveryReviewTableData a,
      LibraryRecoveryReviewTableData b,
    ) => (a.savedTitle ?? '').toLowerCase().compareTo(
      (b.savedTitle ?? '').toLowerCase(),
    );
    List<LibraryRecoveryReviewTableData> ofType(String type) =>
        data.rows.where((row) => row.entityType == type).toList()
          ..sort(byTitle);
    final albums = ofType('album');
    final artists = ofType('artist');
    final groups = <String, _AlbumGroup>{};
    final other = <LibraryRecoveryReviewTableData>[];
    for (final row in ofType('song')) {
      final song = data.songs[row.oldId];
      final album = song?.albumName?.trim() ?? '';
      if (album.isEmpty) {
        other.add(row);
        continue;
      }
      final artist = song?.artistName?.trim() ?? '';
      groups
          .putIfAbsent('$album\u0000$artist', () => _AlbumGroup(album, artist))
          .rows
          .add(row);
    }
    final sortedGroups = groups.values.toList()
      ..sort((a, b) {
        final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        return byTitle != 0
            ? byTitle
            : a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
      });
    return <List<Object>>[
      <Object>[
        _Header.lead(
          title: l10n.unavailableReviewLead(data.rows.length),
          intro: l10n.unavailableReviewIntro,
          onKeepAll: _keepAll,
          onRemoveAll: data.rows.any((r) => _isRemovableLike(data, r))
              ? () => _removeFromLiked([
                  for (final r in data.rows)
                    if (_isRemovableLike(data, r)) r,
                ])
              : null,
        ),
      ],
      if (albums.isNotEmpty)
        <Object>[
          _Header.section(l10n.unavailableReviewSectionAlbums),
          ...albums,
        ],
      if (artists.isNotEmpty)
        <Object>[
          _Header.section(l10n.unavailableReviewSectionArtists),
          ...artists,
        ],
      for (final group in sortedGroups)
        <Object>[
          _Header.album(
            group.title,
            artist: group.artist,
            subtitle: [
              if (group.artist.isNotEmpty) group.artist,
              l10n.unavailableReviewGroupSongs(group.rows.length),
            ].join(' · '),
            // Only the rows Remove from Liked covers; none, no button.
            onRemoveAll: group.rows.any((r) => _isRemovableLike(data, r))
                ? () => _removeFromLiked([
                    for (final r in group.rows)
                      if (_isRemovableLike(data, r)) r,
                  ])
                : null,
          ),
          ...group.rows,
        ],
      if (other.isNotEmpty)
        <Object>[
          _Header.section(l10n.unavailableReviewSectionOtherSongs),
          ...other,
        ],
    ];
  }

  Future<void> _setDisposition(
    LibraryRecoveryReviewTableData entry,
    String disposition,
  ) async {
    await ref
        .read(navisDatabaseProvider)
        .librarySyncDao
        .setRecoveryReviewDisposition(id: entry.id, disposition: disposition);
  }

  Future<void> _keepAll() async {
    final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
    if (serverId == null) {
      return;
    }
    await ref
        .read(navisDatabaseProvider)
        .librarySyncDao
        .keepAllPendingRecoveryReview(serverId);
  }

  /// Asks first, then un-likes the rows in one transaction. A song the
  /// server no longer has, and every album or artist row (its old id is not
  /// in the catalog by construction), is cleared locally only (an unstar for
  /// such an id could never be delivered and would retry forever); a held song
  /// with no deletion mark queues the unstar, and a live song keeps its like.
  /// Downloaded files are never deleted.
  Future<void> _removeFromLiked(
    List<LibraryRecoveryReviewTableData> entries,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.unavailableReviewRemoveConfirmTitle,
      message: l10n.unavailableReviewRemoveConfirmMessage(entries.length),
      confirmLabel: l10n.unavailableReviewRemoveConfirmAction,
      destructive: true,
    );
    if (!confirmed || !mounted) {
      return;
    }
    final database = ref.read(navisDatabaseProvider);
    await database.transaction(() async {
      // Re-read at apply time: a sync may have changed the songs meanwhile.
      final songs = {
        for (final song in await database.libraryDao.getSongsByIds([
          for (final entry in entries) entry.oldId,
        ]))
          song.id: song,
      };
      final likedParents = await _goneLikedParents(database, entries);
      final goneIds = <String>[];
      final goneParents = <String, List<String>>{};
      for (final entry in entries) {
        final song = songs[entry.oldId];
        if (entry.entityType != 'song') {
          if (!likedParents.contains('${entry.entityType}:${entry.oldId}')) {
            continue;
          }
          (goneParents[entry.entityType] ??= <String>[]).add(entry.oldId);
        } else if (_keepsLike(entry, song)) {
          continue;
        } else if (song != null && song.serverDeletedAt != null) {
          goneIds.add(entry.oldId);
        } else if (song != null) {
          await database.starSyncDao.setStarred(
            itemId: entry.oldId,
            itemType: 'song',
            liked: false,
          );
        }
        await database.librarySyncDao.setRecoveryReviewDisposition(
          id: entry.id,
          disposition: 'removedFromLiked',
        );
      }
      await database.starSyncDao.clearSongLikesLocally(goneIds);
      for (final MapEntry(key: type, value: ids) in goneParents.entries) {
        await database.starSyncDao.clearSongLikesLocally(ids, itemType: type);
      }
    });
  }
}

/// A non-row entry of the list: the lead with bulk actions, a section
/// header, or an album header with its own Remove All.
class _Header {
  const new lead({
    required String this.title,
    required String this.intro,
    required this.onKeepAll,
    required this.onRemoveAll,
  }) : subtitle = null,
       artist = null,
       album = false;

  const new section(String this.title)
    : intro = null,
      subtitle = null,
      artist = null,
      album = false,
      onKeepAll = null,
      onRemoveAll = null;

  const new album(
    String this.title, {
    required String this.artist,
    this.subtitle,
    this.onRemoveAll,
  }) : intro = null,
       album = true,
       onKeepAll = null;

  final String? intro;
  final Future<void> Function()? onKeepAll;
  final Future<void> Function()? onRemoveAll;
  final String? title;
  final String? subtitle;

  /// The album's artist: with the title it keys the header, as two albums can share a title.
  final String? artist;
  final bool album;

  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    if (intro != null) {
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title!, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              intro!,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (onRemoveAll != null)
                  FilledButton.icon(
                    onPressed: onRemoveAll,
                    icon: const Icon(Icons.favorite_border, size: 18),
                    label: Text(l10n.unavailableReviewRemoveAllFromLiked),
                  ),
                OutlinedButton(
                  onPressed: onKeepAll,
                  child: Text(l10n.unavailableReviewKeepAll),
                ),
              ],
            ),
          ],
        ),
      );
    }
    final sub = subtitle;
    if (album) {
      final removeAll = onRemoveAll == null
          ? null
          : Semantics(
              label: '${l10n.unavailableReviewGroupRemoveAll}, $title',
              container: true,
              button: true,
              excludeSemantics: true,
              onTap: onRemoveAll,
              child: FilledButton.tonal(
                onPressed: onRemoveAll,
                child: Text(l10n.unavailableReviewGroupRemoveAll),
              ),
            );
      // Under large text the button drops below the album, so the title
      // keeps its width.
      final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
      return Padding(
        key: ValueKey<String>('unavailable-album-$title\u0000$artist'),
        padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 2),
        child: Semantics(
          header: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: NavisShapeData.of(context).smAll,
                    ),
                    child: SizedBox.square(
                      dimension: 48,
                      child: Icon(Icons.music_note_outlined, color: muted),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(title!, style: theme.textTheme.titleSmall),
                        if (sub != null && sub.isNotEmpty)
                          Text(
                            sub,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (removeAll != null && !stacked) ...<Widget>[
                    const SizedBox(width: 8),
                    removeAll,
                  ],
                ],
              ),
              if (removeAll != null && stacked)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(top: 8),
                    child: removeAll,
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 2),
      child: Semantics(
        header: true,
        child: Text(title!, style: theme.textTheme.titleSmall),
      ),
    );
  }
}

/// What a choice needs after its row is gone.
typedef _Origin = ({
  NavisDatabase database,
  ProviderContainer container,
  BuildContext page,
});

class _ReviewCard extends ConsumerWidget {
  const new({
    required this.entry,
    required this.onKeep,
    required this.onRemoveFromLiked,
  });

  final LibraryRecoveryReviewTableData entry;
  final Future<void> Function() onKeep;

  /// Null when there is no like to remove here, see [_isRemovableLike].
  final Future<void> Function()? onRemoveFromLiked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final subtitle = entry.savedSubtitle;
    final candidateIds = _parsedCandidateIds(entry);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Text(
                    entry.savedTitle ?? l10n.unavailableReviewUnknownTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (onRemoveFromLiked != null)
                  IconButton(
                    tooltip: l10n.unavailableReviewRemoveFromLiked,
                    icon: const Icon(Icons.close),
                    onPressed: onRemoveFromLiked,
                  ),
              ],
            ),
            if (subtitle != null && subtitle.isNotEmpty)
              Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(
              _reasonLabel(l10n),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: <Widget>[
                OutlinedButton(
                  onPressed: () => _findMatch(context, ref),
                  child: Text(l10n.unavailableReviewFindMatch),
                ),
                if (candidateIds.isNotEmpty)
                  OutlinedButton(
                    onPressed: () =>
                        _considerReplacements(context, ref, candidateIds),
                    child: Text(l10n.unavailableReviewPossibleReplacements),
                  ),
                TextButton(
                  onPressed: onKeep,
                  child: Text(l10n.unavailableReviewKeepForLater),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _reasonLabel(AppLocalizations l10n) {
    return switch (entry.reason) {
      'ambiguousMatch' => l10n.unavailableReviewReasonAmbiguous,
      'conflictingMbid' => l10n.unavailableReviewReasonConflicting,
      _ => l10n.unavailableReviewReasonMissing,
    };
  }

  List<String> _parsedCandidateIds(LibraryRecoveryReviewTableData entry) {
    final json = entry.candidateJson;
    if (json == null || json.isEmpty) {
      return const <String>[];
    }
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) {
        return const <String>[];
      }
      final ids = decoded['candidateIds'];
      if (ids is! List) {
        return const <String>[];
      }
      return ids.whereType<String>().toList(growable: false);
    } on FormatException {
      return const <String>[];
    }
  }

  Future<void> _findMatch(BuildContext context, WidgetRef ref) async {
    final origin = _origin(context, ref);
    final (:database, :page, container: _) = origin;
    final title = entry.savedTitle?.trim();
    if (title == null || title.isEmpty) {
      return;
    }
    final l10n = AppLocalizations.of(page)!;
    switch (entry.entityType) {
      case 'album':
        final candidates = await database.libraryDao.searchAlbumsLocal(
          title,
          limit: 25,
        );
        if (!page.mounted) return;
        final selected = await _pickFromCandidates<AlbumsTableData>(
          page,
          candidates,
          (album) => album.name,
          (album) => album.artistName ?? '',
        );
        if (selected != null) {
          await _previewAndApply(
            origin,
            newTitle: selected.name,
            newSubtitle: selected.artistName ?? '',
            newId: selected.id,
          );
        }
      case 'artist':
        final candidates = await database.libraryDao.searchArtistsLocal(
          title,
          limit: 25,
        );
        if (!page.mounted) return;
        final selected = await _pickFromCandidates<ArtistsTableData>(
          page,
          candidates,
          (artist) => artist.name,
          (artist) => '',
        );
        if (selected != null) {
          await _previewAndApply(
            origin,
            newTitle: selected.name,
            newSubtitle: '',
            newId: selected.id,
          );
        }
      default:
        final candidates = await database.libraryDao.searchSongsLocal(
          title,
          limit: 25,
          includeProvisional: false,
        );
        if (candidates.isEmpty) {
          if (page.mounted) {
            showAppNotice(
              page,
              message: l10n.unavailableReviewNoMatchFound,
              level: AppNoticeLevel.info,
            );
          }
          return;
        }
        if (!page.mounted) return;
        final selected = await _pickFromCandidates<SongsTableData>(
          page,
          candidates,
          (song) => song.title,
          (song) => songArtistLine(song.artists, song.artistName) ?? '',
        );
        if (selected != null) {
          await _previewAndApply(
            origin,
            newTitle: selected.title,
            newSubtitle:
                songArtistLine(selected.artists, selected.artistName) ?? '',
            newId: selected.id,
          );
        }
    }
  }

  Future<void> _considerReplacements(
    BuildContext context,
    WidgetRef ref,
    List<String> candidateIds,
  ) async {
    final origin = _origin(context, ref);
    final (:database, :page, container: _) = origin;
    switch (entry.entityType) {
      case 'album':
        final candidates =
            (await database.libraryDao.getAlbumsByIds(candidateIds))
                .where(
                  (album) => album.id != entry.oldId && !album.isProvisional,
                )
                .toList(growable: false);
        if (!page.mounted) return;
        final selected = await _pickFromCandidates<AlbumsTableData>(
          page,
          candidates,
          (album) => album.name,
          (album) => album.artistName ?? '',
        );
        if (selected != null) {
          await _previewAndApply(
            origin,
            newTitle: selected.name,
            newSubtitle: selected.artistName ?? '',
            newId: selected.id,
          );
        }
      case 'artist':
        final candidates =
            (await database.libraryDao.getArtistsByIds(candidateIds))
                .where(
                  (artist) => artist.id != entry.oldId && !artist.isProvisional,
                )
                .toList(growable: false);
        if (!page.mounted) return;
        final selected = await _pickFromCandidates<ArtistsTableData>(
          page,
          candidates,
          (artist) => artist.name,
          (artist) => '',
        );
        if (selected != null) {
          await _previewAndApply(
            origin,
            newTitle: selected.name,
            newSubtitle: '',
            newId: selected.id,
          );
        }
      default:
        final candidates =
            (await database.libraryDao.getSongsByIds(
                  candidateIds,
                  includeLocalOnly: false,
                ))
                .where((song) => song.id != entry.oldId && !song.isProvisional)
                .toList(growable: false);
        if (!page.mounted) return;
        final selected = await _pickFromCandidates<SongsTableData>(
          page,
          candidates,
          (song) => song.title,
          (song) => songArtistLine(song.artists, song.artistName) ?? '',
        );
        if (selected != null) {
          await _previewAndApply(
            origin,
            newTitle: selected.title,
            newSubtitle:
                songArtistLine(selected.artists, selected.artistName) ?? '',
            newId: selected.id,
          );
        }
    }
  }

  /// Read before the first wait: a sync can rebuild this row away (it also
  /// leaves the list once relinked), and then `ref` and `context` are gone.
  _Origin _origin(BuildContext context, WidgetRef ref) => (
    database: ref.read(navisDatabaseProvider),
    container: ProviderScope.containerOf(context, listen: false),
    page: context
        .findAncestorStateOfType<_UnavailableReviewScreenState>()!
        .context,
  );

  Future<bool> _isLiveSong(NavisDatabase database, String id) async {
    final song = await database.libraryDao.getSongById(id);
    return song != null && !song.isProvisional && song.serverDeletedAt == null;
  }

  Future<T?> _pickFromCandidates<T>(
    BuildContext context,
    List<T> candidates,
    String Function(T) title,
    String Function(T) subtitle,
  ) async {
    if (candidates.isEmpty) {
      if (context.mounted) {
        showAppNotice(
          context,
          message: AppLocalizations.of(context)!.unavailableReviewNoMatchFound,
          level: AppNoticeLevel.info,
        );
      }
      return null;
    }
    if (!context.mounted) {
      return null;
    }
    return await showNavisModalSheet<T>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: candidates.length,
          itemBuilder: (sheetContext, index) {
            final candidate = candidates[index];
            return ListTile(
              title: Text(title(candidate)),
              subtitle: subtitle(candidate).isEmpty
                  ? null
                  : Text(subtitle(candidate)),
              onTap: () => Navigator.pop(sheetContext, candidate),
            );
          },
        ),
      ),
    );
  }

  /// Shows the old/new preview with the references the remap carries over
  /// and applies only after explicit confirmation.
  Future<void> _previewAndApply(
    _Origin origin, {
    required String newTitle,
    required String newSubtitle,
    required String newId,
  }) async {
    final (:database, :container, :page) = origin;
    // The page may belong to another server (or to none) by now.
    bool sameLibrary() =>
        container.read(serverConfigStateProvider).asData?.value?.id ==
            entry.serverId &&
        identical(container.read(navisDatabaseProvider), database);
    if (!page.mounted || newId == entry.oldId || !sameLibrary()) {
      return;
    }
    final l10n = AppLocalizations.of(page)!;
    final references = await _collectReferences(database, entry);
    if (!page.mounted) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: page,
      builder: (dialogContext) => _RelinkPreviewDialog(
        entry: entry,
        newTitle: newTitle,
        newSubtitle: newSubtitle,
        newId: newId,
        references: references,
      ),
    );
    if (confirmed != true || !sameLibrary()) {
      return;
    }

    // Revalidation at apply time (plan E8), in one transaction with the
    // change so that no sync slips in between: the entry must still be
    // pending, the replacement live and the old item gone.
    final deferredFiles = <String>[];
    try {
      final problem = await database.transaction(() async {
        final current = await (database.select(
          database.libraryRecoveryReviewTable,
        )..where((table) => table.id.equals(entry.id))).getSingleOrNull();
        if (current == null || current.disposition != 'pending') {
          return (l10n.unavailableReviewAlreadyResolved, AppNoticeLevel.info);
        }
        final library = database.libraryDao;
        final identities = database.songIdentityDao;
        const stale = AppNoticeLevel.error;
        switch (entry.entityType) {
          case 'album':
            final old = await library.getAlbumById(entry.oldId);
            if ((await library.getAlbumById(newId))?.isProvisional != false ||
                _parentMayBeThere(
                  old?.isProvisional,
                  old?.catalogAvailability,
                )) {
              return (l10n.unavailableReviewStaleSelection, stale);
            }
            await identities.remapAlbumIdentity(
              oldAlbumId: entry.oldId,
              canonicalAlbumId: newId,
              matchReason: 'manualReview',
            );
          case 'artist':
            final old = await library.getArtistById(entry.oldId);
            if ((await library.getArtistById(newId))?.isProvisional != false ||
                _parentMayBeThere(
                  old?.isProvisional,
                  old?.catalogAvailability,
                )) {
              return (l10n.unavailableReviewStaleSelection, stale);
            }
            await identities.remapArtistIdentity(
              oldArtistId: entry.oldId,
              canonicalArtistId: newId,
              matchReason: 'manualReview',
            );
          default:
            // A song the server may have is never moved away: older builds
            // listed some.
            if (!await _isLiveSong(database, newId) ||
                _mayBeThere(await library.getSongById(entry.oldId))) {
              return (l10n.unavailableReviewStaleSelection, stale);
            }
            await identities.remapSongIdentity(
              oldSongId: entry.oldId,
              canonicalSongId: newId,
              matchReason: 'manualReview',
              // The player may be reading the song's cache file.
              playingSongId: container
                  .read(audioHandlerProvider)
                  ?.snapshot
                  .currentSongId,
              deferredFileDeletions: deferredFiles,
            );
        }
        await database.librarySyncDao.setRecoveryReviewDisposition(
          id: entry.id,
          disposition: 'relinked',
        );
        return null;
      });
      // Only now: a refused answer must tell the player nothing.
      if (problem == null && entry.entityType == 'song') {
        try {
          SongIdentityCacheEpoch.invalidate();
          await container.read(audioHandlerProvider)?.applySongIdentityAliases({
            entry.oldId: newId,
          });
        } on Object catch (error) {
          AppLogger.warning('Player missed relink of ${entry.oldId}: $error');
        }
      }
      await database.libraryDao.cleanupRemovedCacheFiles(deferredFiles);
      if (problem case (final message, final level) when page.mounted) {
        showAppNotice(page, message: message, level: level);
      }
    } on Object catch (error) {
      AppLogger.warning('Manual relink failed for ${entry.oldId}: $error');
      if (page.mounted) {
        showAppNotice(
          page,
          message: l10n.unavailableReviewRelinkFailed,
          level: AppNoticeLevel.error,
        );
      }
    }
  }
}

class _RelinkPreviewDialog extends StatelessWidget {
  const new({
    required this.entry,
    required this.newTitle,
    required this.newSubtitle,
    required this.newId,
    required this.references,
  });

  final LibraryRecoveryReviewTableData entry;
  final String newTitle;
  final String newSubtitle;
  final String newId;
  final _ReferenceSummary references;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l10n.unavailableReviewRelinkTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              l10n.unavailableReviewRelinkOld,
              style: Theme.of(context).textTheme.labelSmall,
            ),
            Text(entry.savedTitle ?? entry.oldId),
            if ((entry.savedSubtitle ?? '').isNotEmpty)
              Text(
                entry.savedSubtitle!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 12),
            Text(
              l10n.unavailableReviewRelinkNew,
              style: Theme.of(context).textTheme.labelSmall,
            ),
            Text(newTitle),
            if (newSubtitle.isNotEmpty)
              Text(newSubtitle, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            Text(
              l10n.unavailableReviewReferences,
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 4),
            if (references.isEmpty)
              Text(
                l10n.unavailableReviewRefNone,
                style: Theme.of(context).textTheme.bodySmall,
              )
            else ...<Widget>[
              if (references.copies > 0)
                _referenceRow(
                  context,
                  l10n.unavailableReviewRefCopies(references.copies),
                ),
              if (references.playlistEntries > 0)
                _referenceRow(
                  context,
                  l10n.unavailableReviewRefPlaylists(
                    references.playlistEntries,
                  ),
                ),
              if (references.history > 0)
                _referenceRow(
                  context,
                  l10n.unavailableReviewRefHistory(references.history),
                ),
              if (references.queueEntries > 0)
                _referenceRow(
                  context,
                  l10n.unavailableReviewRefQueue(references.queueEntries),
                ),
              if (references.pendingAnnotations > 0)
                _referenceRow(
                  context,
                  l10n.unavailableReviewRefLikes(references.pendingAnnotations),
                ),
              if (references.followingSongs > 0)
                _referenceRow(
                  context,
                  l10n.unavailableReviewRefSongs(references.followingSongs),
                ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.unavailableReviewRelinkDismiss),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.unavailableReviewRelinkApply),
        ),
      ],
    );
  }

  Widget _referenceRow(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(text, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}
