import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/api/server_create_recovery.dart';
import 'package:navis/src/api/models/playlist.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/data/library_sync_response_validation.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/semver.dart';

typedef PlaylistUploadResult = ({
  String serverId,
  bool deviceCopyKept,
  int kept,
  int total,
});

/// Songs [PlaylistActions.addSongs] added, skipped because the playlist already
/// had them (or the picked list repeated them) and could not add.
typedef PlaylistAddResult = ({int added, int alreadyThere, int failed});

/// A reorder or removal was made from a list that no longer matches the
/// playlist (another edit landed meanwhile). Nothing was written; the screen
/// shows the real list.
class PlaylistChangedException implements Exception {
  const new();

  @override
  String toString() => 'The playlist changed. Try again.';
}

/// The server counts [count] more songs in the playlist than it lists, such as
/// files it marks missing. The edit would delete them for good, so it was not
/// made and no song is lost (a removal that had already hit the wrong row put it
/// back); repeat it with `dropUnavailable` once the user agrees.
class PlaylistUnavailableSongsException implements Exception {
  const new(this.count);

  final int count;

  @override
  String toString() => '$count songs in the playlist are unavailable.';
}

/// The server holds the new playlist with only [kept] of its [total] songs: it
/// left some out, or saving stopped half-way. An upload keeps the device copy
/// and completes the playlist when it is saved again.
class PlaylistPartlySavedException implements Exception {
  const new(this.kept, this.total);

  final int kept;
  final int total;

  @override
  String toString() => 'Saved $kept of $total songs.';
}

typedef _UploadSnapshot = ({String name, List<String> songIds});

/// The live client of one account, read for every request: a network or address
/// switch replaces it, and an edit of many requests must go on with the new one.
typedef _Api = SubsonicApiClient Function();

/// The account changed while an edit ran; the rest of it must not be sent.
class _AccountChangedException implements Exception {
  const new();

  @override
  String toString() => 'The account changed.';
}

final playlistActionsProvider = Provider<PlaylistActions>(PlaylistActions.new);

/// Device and server playlist mutations; failures propagate to the caller.
class PlaylistActions {
  new(this._ref);

  final Ref _ref;

  final _uploads = <String, Future<PlaylistUploadResult>>{};
  final _edits = <String, Future<Object?>>{};
  final _createRecovery = ServerCreateRecovery<_UploadSnapshot>();
  final _keptUploads = <String>{};

  /// Songs a playlist too long for one request is created with.
  static const _firstSongs = 20;

  /// The owner of [playlistId]; without one (a new playlist) the connected
  /// server.
  SubsonicApiClient _client([String? playlistId]) {
    final client = playlistId == null
        ? _ref.read(subsonicApiProvider)
        : _ref.read(sourceForProvider)(playlistId);
    if (client == null) throw StateError('The server is unavailable.');
    return client;
  }

  _Api _serverApi([String? playlistId]) {
    final account = _client(playlistId).connectionIdentity;
    return () {
      final client = _client(playlistId);
      if (client.connectionIdentity != account) {
        throw const _AccountChangedException();
      }
      return client;
    };
  }

  /// [songIds] without other servers' songs.
  /// Throws when that leaves none: nothing may be saved as an empty playlist.
  List<String> _own(SubsonicApiClient api, List<String> songIds) {
    final sourceFor = _ref.read(sourceForProvider);
    final own = [
      for (final id in songIds)
        if (identical(sourceFor(id), api)) id,
    ];
    if (own.isEmpty && songIds.isNotEmpty) {
      throw StateError('No song belongs to this server.');
    }
    return own;
  }

  /// Brings the server's playlist list after the user's edit. A page that
  /// never opened has nothing to invalidate, and its first build asks for
  /// nothing on a metered link, so the list is requested here.
  void _refreshServerList() {
    if (!_ref.mounted) return;
    if (_ref.read(playlistSyncProvider.exists)) {
      _ref.invalidate(playlistSyncProvider);
      return;
    }
    unawaited(
      _ref
          .read(librarySyncControllerProvider.notifier)
          .requestTarget(
            const LibrarySyncTarget.playlistHeaders(),
            requireFresh: true,
          )
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  String _validatedName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Must not be empty');
    }
    return trimmed;
  }

  Future<String> create(
    String name,
    List<String> songIds, {
    required bool onServer,
  }) async {
    final trimmed = _validatedName(name);
    if (!onServer) {
      return await _ref
          .read(navisDatabaseProvider)
          .playlistDao
          .createLocalPlaylist(trimmed, songIds);
    }
    final api = _serverApi();
    final own = _own(api(), songIds);
    final String id;
    try {
      id = await _create(api, trimmed, own);
    } on PlaylistPartlySavedException catch (error) {
      throw PlaylistPartlySavedException(error.kept, songIds.length);
    }
    if (own.length < songIds.length) {
      throw PlaylistPartlySavedException(own.length, songIds.length);
    }
    return id;
  }

  Future<String> _create(_Api api, String name, List<String> songIds) async {
    final Playlist playlist;
    try {
      playlist = await api().createPlaylist(name, songIds: songIds);
    } on SubsonicRequestTooLongException {
      return await _createInSteps(api, name, songIds);
    }
    _refreshServerList();
    return playlist.id;
  }

  /// Creates a playlist too long for one request from its first songs and adds
  /// the rest. A failure deletes it again.
  Future<String> _createInSteps(
    _Api api,
    String name,
    List<String> songIds,
  ) async {
    // A server may answer with a playlist it already had under that name.
    final existing = {for (final row in await api().getPlaylists()) row.id};
    try {
      final (:id, snapshot: _) = await _createOnServer(
        api,
        ServerCreateRecovery<_UploadSnapshot>(),
        name,
        (name: name, songIds: songIds),
      );
      final List<String> ids;
      try {
        ids = await _edit(id, () => _rewriteInSteps(api, id, songIds));
      } on PlaylistChangedException {
        // Someone else's songs are in it: not ours to delete.
        rethrow;
      } on Object catch (error) {
        final partial = error is PlaylistPartlySavedException
            ? error
            : PlaylistPartlySavedException(_firstSongs, songIds.length);
        if (existing.contains(id)) throw partial;
        final ours = songIds.toSet();
        try {
          // Not _entryIds: a count that is off must not keep a short playlist.
          final now = await _patiently((_) => api().getPlaylist(id));
          // Someone else's song is in it by now: not ours to delete.
          if (now.entries.any((song) => !ours.contains(song.id))) throw partial;
          await api().deletePlaylist(id);
        } on Object {
          throw partial;
        }
        throw StateError('The playlist could not be completed: $error');
      }
      if (ids.length < songIds.length) {
        throw PlaylistPartlySavedException(ids.length, songIds.length);
      }
      return id;
    } finally {
      _refreshServerList();
    }
  }

  /// Creates [snapshot] on the server and resolves its id, also when the answer
  /// is lost or does not name it. A list too long for one request is created
  /// with its first songs only, after [onTooLong]; when it stays unknown whether
  /// those landed, [PlaylistPartlySavedException] says they may have.
  Future<({String id, _UploadSnapshot snapshot})> _createOnServer(
    _Api api,
    ServerCreateRecovery<_UploadSnapshot> recovery,
    String key,
    _UploadSnapshot snapshot, {
    void Function()? onTooLong,
  }) async {
    final storedCounts = <String, int?>{};
    final first = snapshot.songIds.take(_firstSongs).toList();
    var firstSent = false;
    // The first songs were sent, and the search for them did not end in a
    // clear answer.
    var unsure = false;
    final run = recovery.run(
      key,
      snapshot: snapshot,
      name: snapshot.name,
      list: () async {
        unsure = firstSent;
        final rows = firstSent
            ? await _patiently((_) => api().getPlaylists())
            : await api().getPlaylists();
        unsure = false;
        storedCounts.addAll({for (final row in rows) row.id: row.songCount});
        return [for (final row in rows) (id: row.id, name: row.name)];
      },
      create: () async {
        Playlist created;
        try {
          created = await api().createPlaylist(
            snapshot.name,
            songIds: snapshot.songIds,
          );
        } on SubsonicRequestTooLongException {
          onTooLong?.call();
          firstSent = true;
          created = await api().createPlaylist(snapshot.name, songIds: first);
        }
        return created.id == 'created' || created.id.isEmpty
            ? null
            : created.id;
      },
      // A playlist found by name may be someone else's: adopting it replaces
      // the device copy. Fewer songs is a partial save.
      verify: (id, sent) async {
        // New since the create, under its name: most likely those songs.
        unsure = firstSent;
        final Playlist found;
        try {
          found = await api().getPlaylist(id);
        } on SubsonicEndpointNotFoundException {
          rethrow;
        } on SubsonicNotFoundException {
          return false;
        } on SubsonicIncompleteResponseException {
          // One unreadable playlist must not block every later save.
          return false;
        }
        final me = _ref.read(playlistViewerProvider)?.toLowerCase();
        return (found.entries.isNotEmpty || sent.songIds.isEmpty) &&
            (storedCounts[id] ?? 0) <= found.entries.length &&
            (me == null || (found.owner?.toLowerCase() ?? me) == me) &&
            found.entries.every((song) => sent.songIds.contains(song.id));
      },
    );
    try {
      return await run;
    } on Object {
      if (!unsure) rethrow;
      throw PlaylistPartlySavedException(first.length, snapshot.songIds.length);
    }
  }

  /// Uploads a device snapshot, preserving concurrent edits and reporting the
  /// server's accepted song count. Concurrent calls share the entire move.
  Future<PlaylistUploadResult> uploadToServer(
    String localId, {
    bool dropUnavailable = false,
  }) => _uploads.putIfAbsent(
    localId,
    () => _upload(localId, dropUnavailable).whenComplete(() {
      unawaited(_uploads.remove(localId));
    }),
  );

  Future<PlaylistUploadResult> _upload(
    String localId,
    bool dropUnavailable,
  ) async {
    final api = _serverApi();
    final db = _ref.read(navisDatabaseProvider);
    final dao = db.playlistDao;
    final device = await db.transaction(() async {
      final local = await dao.watchPlaylistById(localId).first;
      if (local == null || !local.isLocal) {
        throw StateError('Only device playlists can be saved on the server.');
      }
      return (
        name: local.name,
        songIds: [
          for (final song in await dao.watchPlaylistSongs(localId).first)
            song.id,
        ],
      );
    });
    final own = _own(api(), device.songIds);
    final foreign = device.songIds.length - own.length;
    try {
      return await _uploadSongs(api, localId, dropUnavailable, device, (
        name: device.name,
        songIds: own,
      ));
    } on PlaylistPartlySavedException catch (error) {
      throw PlaylistPartlySavedException(error.kept, error.total + foreign);
    }
  }

  /// Sends [snapshot], the part of the [device] playlist this server owns.
  Future<PlaylistUploadResult> _uploadSongs(
    _Api api,
    String localId,
    bool dropUnavailable,
    _UploadSnapshot device,
    _UploadSnapshot snapshot,
  ) async {
    final db = _ref.read(navisDatabaseProvider);
    final dao = db.playlistDao;
    // How many songs of the list the server holds, once that is known.
    int? onServer;
    final resolved = await _createOnServer(
      api,
      _createRecovery,
      localId,
      snapshot,
      // Before the first songs are sent: whatever becomes of that request, a
      // playlist found later is only the start of the list.
      onTooLong: () {
        onServer = snapshot.songIds.take(_firstSongs).length;
        _keptUploads.add(localId);
      },
    );
    final shortCreate = onServer != null;
    Future<Playlist> readBack() async {
      try {
        final playlist = await api().getPlaylist(resolved.id);
        validatePlaylistSnapshot(playlist, requestedId: resolved.id);
        return playlist;
      } on SubsonicEndpointNotFoundException {
        rethrow;
      } on SubsonicNotFoundException {
        // Deleted on the server since: the next save creates it again.
        _keptUploads.remove(localId);
        _createRecovery.complete(localId);
        rethrow;
      }
    }

    var uploadedSnapshot = resolved.snapshot;
    try {
      if (_keptUploads.contains(localId)) {
        // Navidrome 0.64 replaces exactly (duplicates and order kept) but
        // ignores several removal indexes, and an empty replace is a no-op.
        final current = await readBack();
        onServer = current.entries.length;
        final clear = snapshot.songIds.isEmpty;
        if (!dropUnavailable) {
          final hidden = await _unavailableCount(
            api,
            resolved.id,
            current.entries.length,
          );
          // Index removals on 0.65 leave them in place, so a clear is safe.
          if (hidden > 0 && !(clear && await _removalKeepsUnavailable(api))) {
            throw PlaylistUnavailableSongsException(hidden);
          }
        }
        if (clear) {
          // Rewrite the listed songs first: that drops the unlisted rows, so
          // every index below is exact.
          if (dropUnavailable && current.entries.isNotEmpty) {
            await _replaceSongs(api, resolved.id, [
              for (final song in current.entries) song.id,
            ]);
          }
          for (var i = current.entries.length - 1; i >= 0; i--) {
            await api().updatePlaylist(
              id: resolved.id,
              songIndexesToRemove: [i],
            );
          }
        } else {
          final ids = await _edit(
            resolved.id,
            () => _replaceSongs(api, resolved.id, snapshot.songIds),
          );
          onServer = ids.length;
        }
        if (current.name != snapshot.name) {
          await api().updatePlaylist(id: resolved.id, name: snapshot.name);
        }
        uploadedSnapshot = snapshot;
      }
    } on Object catch (error) {
      _refreshServerList();
      final deleted =
          error is SubsonicNotFoundException &&
          error is! SubsonicEndpointNotFoundException;
      final asks = error is PlaylistUnavailableSongsException && !shortCreate;
      final kept = onServer ?? snapshot.songIds.length;
      if (error is PlaylistPartlySavedException ||
          error is PlaylistChangedException ||
          deleted ||
          asks ||
          kept >= snapshot.songIds.length) {
        rethrow;
      }
      throw PlaylistPartlySavedException(kept, snapshot.songIds.length);
    }
    final actual = await readBack();
    final held = [for (final song in actual.entries) song.id];
    final total = uploadedSnapshot.songIds.length;
    // The server may apply a write after the rewrite has read the list.
    if (_keptUploads.contains(localId) &&
        !_inOrder(held, uploadedSnapshot.songIds)) {
      _refreshServerList();
      // Never "300 of 300": a song is there twice, or another is missing.
      throw PlaylistPartlySavedException(
        max(0, min(held.length, total - 1)),
        total,
      );
    }
    final keptDevice = await dao.replaceLocalWithServer(
      localId,
      PlaylistsTableCompanion.insert(
        id: actual.id,
        name: actual.name,
        songCount: Value(actual.entries.length),
        duration: Value(actual.duration),
        owner: Value(actual.owner),
        isPublic: Value(actual.isPublic),
        readOnly: Value(actual.readOnly),
        coverArt: Value(actual.coverArt),
        comment: Value(actual.comment),
      ),
      uploadedName: uploadedSnapshot.name,
      // Another server's songs are not among these, so a device playlist that
      // has any is kept: it is the only list that holds them.
      uploadedSongIds: uploadedSnapshot.songIds,
      songs: [
        for (final song in actual.entries)
          SongsTableCompanion.insert(
            id: song.id,
            title: song.title,
            duration: Value.absentIfNull(song.duration),
            coverArt: Value.absentIfNull(song.coverArt),
          ),
      ],
      serverSongIds: held,
    );
    // With songs left out, the copy just saved is not written again: the next
    // save would replace it and drop what was added to it on the server. Not
    // so when an earlier save's older songs were adopted: those need the next.
    if (keptDevice &&
        (device.songIds.length == snapshot.songIds.length ||
            !listEquals(uploadedSnapshot.songIds, snapshot.songIds))) {
      _keptUploads.add(localId);
    } else {
      _keptUploads.remove(localId);
      _createRecovery.complete(localId);
    }
    if (_ref.mounted) {
      if (!keptDevice) {
        _ref
            .read(playlistMovedToServerProvider.notifier)
            .moved(localId, actual.id);
      }
      _ref.invalidate(playlistSyncProvider);
    }
    return (
      serverId: actual.id,
      deviceCopyKept: keptDevice,
      kept: actual.entries.length,
      total:
          uploadedSnapshot.songIds.length +
          device.songIds.length -
          snapshot.songIds.length,
    );
  }

  Future<void> rename(PlaylistsTableData playlist, String name) async {
    final trimmed = _validatedName(name);
    if (playlist.isLocal) {
      await _ref
          .read(navisDatabaseProvider)
          .playlistDao
          .renamePlaylist(playlist.id, trimmed);
      return;
    }
    await _client(playlist.id).updatePlaylist(id: playlist.id, name: trimmed);
    _refreshServerList();
  }

  Future<void> delete(PlaylistsTableData playlist) async {
    if (playlist.isLocal) {
      await _ref
          .read(navisDatabaseProvider)
          .playlistDao
          .deletePlaylist(playlist.id);
      return;
    }
    await _client(playlist.id).deletePlaylist(playlist.id);
    if (!_ref.mounted) return;
    // The list request below may fail, so the stored row goes now, with the
    // hydration work that request would no longer find to remove.
    try {
      final db = _ref.read(navisDatabaseProvider);
      await db.transaction(() async {
        if (playlist.serverId case final serverId?) {
          await db.librarySyncDao.deleteEntityWork(
            serverId: serverId,
            kind: LibrarySyncPlanKind.targetedHydration.name,
            entityIds: {
              playlist.id,
              librarySyncTargetWorkKey(LibrarySyncTarget.playlist(playlist.id)),
            },
          );
        }
        await db.playlistDao.deletePlaylist(playlist.id);
      });
    } on Object {
      // The server delete succeeded; the refresh below repairs the list.
    }
    _refreshServerList();
  }

  /// Adds the songs the playlist does not hold yet, in the picked order; a
  /// repeated or present id counts as `alreadyThere`. `failed` counts songs
  /// that did not land (local: unknown ids; server: still missing after a
  /// read-back).
  Future<PlaylistAddResult> addSongs(
    PlaylistsTableData playlist,
    List<String> songIds,
  ) async {
    if (playlist.isLocal) {
      final db = _ref.read(navisDatabaseProvider);
      return await db.transaction(() async {
        final current = [
          for (final song
              in await db.playlistDao.watchPlaylistSongs(playlist.id).first)
            song.id,
        ];
        final fresh = _newIds(songIds, current);
        final failed = await db.playlistDao.setLocalPlaylistSongs(playlist.id, [
          ...current,
          ...fresh,
        ]);
        return (
          added: fresh.length - failed,
          alreadyThere: songIds.length - fresh.length,
          failed: failed,
        );
      });
    }
    final api = _serverApi(playlist.id);
    final own = _own(api(), songIds);
    final result = await _serverEdit(
      playlist.id,
      () => _addToServer(api, playlist.id, own),
    );
    return (
      added: result.added,
      alreadyThere: result.alreadyThere,
      failed: result.failed + songIds.length - own.length,
    );
  }

  /// One server edit of a playlist (add, remove, reorder), in order with the
  /// others. [run] returns its result and the playlist's resulting ids, which
  /// are stored at once; the refresh that follows (also after a failed edit,
  /// which may have changed the server) must not join a hydration that started
  /// before the edit, since that one carries the old list.
  Future<T> _serverEdit<T>(
    String id,
    Future<({T result, List<String> ids})> Function() run,
  ) async {
    try {
      return await _edit(id, () async {
        final (:result, :ids) = await run();
        try {
          await _storeEntries(id, ids);
        } on Object {
          // The server edit succeeded; the refresh below repairs the list.
        }
        return result;
      });
    } finally {
      if (_ref.mounted) {
        _ref.invalidate(playlistSyncProvider);
        // The owner may have gone during the edit: its playlist is not asked
        // of another server.
        if (_ref.read(sourceForProvider)(id) != null ||
            _ref.read(subsonicApiProvider) == null) {
          unawaited(
            _ref
                .read(librarySyncControllerProvider.notifier)
                .requestTarget(
                  LibrarySyncTarget.playlist(id),
                  requireFresh: true,
                )
                .then<void>((_) {}, onError: (Object _) {}),
          );
        }
      }
    }
  }

  /// Runs one server edit of a playlist at a time (add, remove, reorder): a
  /// second waits for the first, whether or not it failed.
  Future<T> _edit<T>(String id, Future<T> Function() run) {
    final previous = _edits[id];
    final task =
        (previous?.then<void>((_) {}, onError: (_) {}) ?? Future<void>.value())
            .then((_) => run());
    _edits[id] = task;
    return task.whenComplete(() {
      if (identical(_edits[id], task)) unawaited(_edits.remove(id));
    });
  }

  /// [picked] without repeats and without anything in [present], in order.
  List<String> _newIds(List<String> picked, List<String> present) {
    final seen = present.toSet();
    return [
      for (final id in picked)
        if (seen.add(id)) id,
    ];
  }

  Future<({PlaylistAddResult result, List<String> ids})> _addToServer(
    _Api api,
    String id,
    List<String> picked,
  ) async {
    final before = await _entryIds(api, id);
    final songIds = _newIds(picked, before);
    final alreadyThere = picked.length - songIds.length;
    if (songIds.isEmpty) {
      return (
        result: (added: 0, alreadyThere: alreadyThere, failed: 0),
        ids: before,
      );
    }
    // One id per request, never a multi-id add (#268): Navidrome 0.64 answers
    // ok to a multi-id add, adds nothing visible and leaves a hidden row that
    // shifts every later `songIndexToRemove`. A failed request leaves its id
    // missing; the read-back decides.
    for (final song in songIds) {
      try {
        await api().updatePlaylist(id: id, songIdsToAdd: [song]);
      } on Object {
        // Counted as missing below.
      }
    }
    final after = await _entryIds(api, id);
    final missing = _missing(songIds, before, after);
    return (
      result: (
        added: songIds.length - missing.length,
        alreadyThere: alreadyThere,
        failed: missing.length,
      ),
      ids: after,
    );
  }

  /// Makes the playlist hold [songIds] and returns what it holds then: in one
  /// request, or in steps when that is too long for the server.
  Future<List<String>> _replaceSongs(
    _Api api,
    String id,
    List<String> songIds,
  ) async {
    try {
      await api().replacePlaylistSongs(playlistId: id, songIds: songIds);
      return songIds;
    } on SubsonicRequestTooLongException {
      return await _rewriteInSteps(api, id, songIds);
    }
  }

  /// [_rewriteOnce], checked against the list it left. A server may apply a
  /// write it gave no answer for after the list was read, so a song sent again
  /// can be there twice: one more pass takes such rows out. Rows this edit
  /// cannot have added are another client's, and nothing more is written.
  Future<List<String>> _rewriteInSteps(
    _Api api,
    String id,
    List<String> songIds,
  ) async {
    final resent = <String>[];
    final (:rows, :appendOnly) = await _rewriteOnce(api, id, songIds, resent);
    // Songs the server left out are counted by the caller.
    if (_inOrder(rows, songIds)) return rows;
    final extra = _missing(rows, const [], songIds);
    if (resent.isEmpty || _missing(extra, const [], resent).isNotEmpty) {
      throw const PlaylistChangedException();
    }
    try {
      final target = songIds.toList();
      for (final song in _missing(songIds, const [], rows)) {
        target.removeAt(target.lastIndexOf(song));
      }
      final second = await _rewriteOnce(api, id, target, resent, after: rows);
      if (!_inOrder(second.rows, target)) {
        throw StateError('The server holds songs twice');
      }
      return second.rows;
    } on PlaylistChangedException {
      rethrow;
    } on Object {
      if (!appendOnly) rethrow;
      throw await _partlySaved(api, id, rows.length, songIds.length);
    }
  }

  /// How far an append got: what the server lists, else [known], always less
  /// than the [total] that was asked for.
  Future<PlaylistPartlySavedException> _partlySaved(
    _Api api,
    String id,
    int known,
    int total,
  ) async {
    var kept = known;
    try {
      kept = (await _entryIds(api, id)).length;
    } on Object {
      // As far as the answers tell.
    }
    return PlaylistPartlySavedException(min(kept, total - 1), total);
  }

  /// Turns the playlist into [songIds] with short requests: everything from
  /// the first difference on is added at the end, and only once that is read
  /// back are the old rows taken out. A failure at any point therefore leaves
  /// songs twice at worst, never missing; one while adding also takes the added
  /// rows out again. A playlist that only grows keeps them, and
  /// [PlaylistPartlySavedException] tells how far it got.
  // ponytail: one request per moved row and song (a multi-id add or removal
  // does nothing on Navidrome 0.64), so a move to the top of a long list takes
  // two per song. Only servers without `formPost` behind such a proxy get here.
  Future<({List<String> rows, bool appendOnly})> _rewriteOnce(
    _Api api,
    String id,
    List<String> songIds,
    List<String> resent, {
    List<String>? after,
  }) async {
    final old = await _patiently((_) => _entryIds(api, id));
    // A second pass goes on from the list the first one left ([after]). Only
    // a song sent twice may have landed behind it since.
    if (after != null &&
        (!_startsWith(old, after) ||
            _missing(
              _missing(old, const [], songIds),
              const [],
              resent,
            ).isNotEmpty)) {
      throw const PlaylistChangedException();
    }
    var same = 0;
    while (same < old.length &&
        same < songIds.length &&
        old[same] == songIds[same]) {
      same++;
    }
    final added = songIds.sublist(same);
    final appendOnly = same == old.length && added.isNotEmpty;
    // Unlisted rows shift the indexes below, and only one request drops them.
    if (!appendOnly && await _unavailableCount(api, id, old.length) > 0) {
      throw const SubsonicRequestTooLongException();
    }
    var rows = old;
    var sent = 0;
    try {
      for (final (i, song) in added.indexed) {
        var gone = false;
        var mayHaveLanded = false;
        void took() {
          if (mayHaveLanded) resent.add(song);
          mayHaveLanded = true;
        }

        await _sendUntilLanded(api, id, () async {
          try {
            await api().updatePlaylist(id: id, songIdsToAdd: [song]);
            took();
          } on SubsonicEndpointNotFoundException {
            rethrow;
          } on SubsonicNotFoundException {
            // A song the server no longer has: the read-back below decides.
            gone = true;
          } on Object catch (error) {
            if (!_refused(error)) took();
            rethrow;
          }
        }, (now) => _missing([song], [...old, ...added.take(i)], now).isEmpty);
        if (!gone) sent++;
      }
      rows = await _patiently((_) => _entryIds(api, id));
      if (!_startsWith(rows, old)) throw const PlaylistChangedException();
      // The server may leave out songs it does not know, but not ones the
      // playlist already had.
      final result = [...old.take(same), ...rows.skip(old.length)];
      int copies(List<String> ids, String song) =>
          ids.where((id) => id == song).length;
      if (_missing(
        songIds,
        const [],
        result,
      ).any((song) => copies(result, song) < copies(old, song))) {
        throw StateError('The server did not take every song');
      }
    } on Object {
      if (appendOnly) {
        throw await _partlySaved(api, id, old.length + sent, songIds.length);
      }
      await _takeOutAdded(api, id, old, added);
      rethrow;
    }
    rows = rows.toList();
    for (var i = old.length - 1; i >= same; i--) {
      await _removeRow(api, id, rows, i);
      // The first removal shows whether the server counts rows as listed.
      if (i != old.length - 1 && i != same) continue;
      final now = await _patiently((_) => _entryIds(api, id));
      if (!_startsWith(now, rows)) {
        for (final song in _missing(songIds, const [], now)) {
          await api().updatePlaylist(id: id, songIdsToAdd: [song]);
        }
        throw const PlaylistChangedException();
      }
      rows = now.toList();
    }
    return (rows: rows, appendOnly: appendOnly);
  }

  /// Best effort: takes the rows [_rewriteOnce] added behind [old] out again,
  /// unless another client changed the list meanwhile.
  Future<void> _takeOutAdded(
    _Api api,
    String id,
    List<String> old,
    List<String> added,
  ) async {
    try {
      final rows = (await _entryIds(api, id)).toList();
      if (!_startsWith(rows, old) ||
          _missing(rows.sublist(old.length), const [], added).isNotEmpty) {
        return;
      }
      for (var i = rows.length - 1; i >= old.length; i--) {
        await _removeRow(api, id, rows, i);
      }
    } on Object {
      // The list still holds every song; the caller reports the failure.
    }
  }

  /// Removes row [at] of [rows], the list the server holds, from both. An index
  /// removal applied twice takes the row that moved up, so it goes out again
  /// only when the answer proves it was not applied. After any other failure
  /// the server may still apply it: the list is only read again.
  Future<void> _removeRow(
    _Api api,
    String id,
    List<String> rows,
    int at,
  ) async {
    final left = rows.toList()..removeAt(at);
    bool landed(List<String> now) {
      // "Still there" first: with repeats or a late add behind, both match.
      if (_startsWith(now, rows)) return false;
      if (_startsWith(now, left)) return true;
      throw const PlaylistChangedException();
    }

    (Object, StackTrace)? unclear;
    await _sendUntilLanded(api, id, () async {
      try {
        await api().updatePlaylist(id: id, songIndexesToRemove: [at]);
      } on Object catch (error, stack) {
        if (error is _AccountChangedException || _refused(error)) rethrow;
        unclear = (error, stack);
      }
    }, landed);
    if (unclear case (final error, final stack)) {
      await _patiently((_) async {
        if (!landed(await _entryIds(api, id))) {
          Error.throwWithStackTrace(error, stack);
        }
      });
    }
    rows.removeAt(at);
  }

  /// Whether [error] says the server did not apply the write: a Subsonic error
  /// answer, a bare 404 or 405, or 429.
  bool _refused(Object error) =>
      error is SubsonicApiException &&
      switch (error.code) {
        final code? => code < 100 || code == 405 || code == 429,
        null => false,
      };

  /// Sends one write. A failed one may still have landed, so the list is read
  /// before it goes out again.
  Future<void> _sendUntilLanded(
    _Api api,
    String id,
    Future<void> Function() send,
    bool Function(List<String> now) landed,
  ) => _patiently((attempt) async {
    if (attempt > 1 && landed(await _entryIds(api, id))) return;
    await send();
  });

  /// Runs one step of a long edit up to three times, no sooner than the server
  /// asks (Retry-After, up to a minute).
  Future<T> _patiently<T>(Future<T> Function(int attempt) step) async {
    for (var tries = 1; ; tries++) {
      try {
        return await step(tries);
      } on _AccountChangedException {
        rethrow;
      } on PlaylistChangedException {
        rethrow;
      } on Object catch (error) {
        final retryAt = error is SubsonicApiException ? error.retryAt : null;
        final asked = retryAt?.difference(DateTime.now()) ?? Duration.zero;
        if (tries == 3 || asked > const Duration(minutes: 1)) rethrow;
        final pause = Duration(milliseconds: 500 * tries);
        await Future<void>.delayed(asked > pause ? asked : pause);
      }
    }
  }

  bool _startsWith(List<String> ids, List<String> start) =>
      listEquals(ids.take(start.length).toList(), start);

  /// How many more songs the server's playlist header counts than the
  /// [listed] ones `getPlaylist` returned: a rewrite from that list deletes
  /// them. Zero when the server sends no count.
  Future<int> _unavailableCount(_Api api, String id, int listed) async {
    for (final row in await api().getPlaylists()) {
      final count = row.songCount;
      if (row.id == id && count != null && count > listed) {
        return count - listed;
      }
    }
    return 0;
  }

  /// Navidrome 0.65 and later count `songIndexToRemove` among the listed songs
  /// only, so a removal by index leaves unavailable ones in place.
  Future<bool> _removalKeepsUnavailable(_Api api) async {
    final server = await api().serverFingerprint();
    final version = parseSemver(server.serverVersion?.split(' ').first);
    return server.type?.toLowerCase() == 'navidrome' &&
        version != null &&
        compareSemver(version, const [0, 65, 0]) >= 0;
  }

  /// The playlist's song ids on the server; throws when the read is
  /// inconclusive (the entry list does not match the reported song count).
  Future<List<String>> _entryIds(_Api api, String id) async {
    final playlist = await api().getPlaylist(id);
    final count = playlist.songCount;
    if (count != null && count != playlist.entries.length) {
      throw StateError('Playlist read-back is incomplete');
    }
    return [for (final song in playlist.entries) song.id];
  }

  /// [wanted] minus the ids that [after] gained over [before], as a multiset.
  List<String> _missing(
    List<String> wanted,
    List<String> before,
    List<String> after,
  ) {
    final gained = <String, int>{};
    for (final id in after) {
      gained[id] = (gained[id] ?? 0) + 1;
    }
    for (final id in before) {
      gained[id] = (gained[id] ?? 0) - 1;
    }
    final missing = <String>[];
    for (final id in wanted) {
      final left = gained[id] ?? 0;
      if (left > 0) {
        gained[id] = left - 1;
      } else {
        missing.add(id);
      }
    }
    return missing;
  }

  /// Removes one occurrence of [songId]: the [occurrence]-th (0-based) entry
  /// with that id, in a list the caller saw with [copies] of it. With
  /// `dropUnavailable` it rewrites the list, so the unlisted songs the user
  /// agreed to lose are gone for certain. Otherwise it removes by
  /// index, reads back and, when the index missed (playlists built by 1.5.1
  /// may hold hidden rows that Navidrome 0.64 counts but `getPlaylist`
  /// omits), repairs by rewriting the list, which drops such rows. A song
  /// already gone removes nothing, and a song whose
  /// copies changed throws [PlaylistChangedException] without writing, since
  /// the occurrence no longer names the row the user chose.
  Future<void> removeAt(
    PlaylistsTableData playlist, {
    required String songId,
    required int occurrence,
    required int copies,
    bool dropUnavailable = false,
  }) async {
    if (playlist.isLocal) {
      final db = _ref.read(navisDatabaseProvider);
      await db.transaction(() async {
        final ids = [
          for (final song
              in await db.playlistDao.watchPlaylistSongs(playlist.id).first)
            song.id,
        ];
        final at = _occurrenceIndex(ids, songId, occurrence, copies);
        if (at < 0) return;
        await db.playlistDao.setLocalPlaylistSongs(
          playlist.id,
          ids..removeAt(at),
        );
      });
      return;
    }
    final api = _serverApi(playlist.id);
    final id = playlist.id;
    await _serverEdit(id, () async {
      final ids = await _entryIds(api, id);
      final at = _occurrenceIndex(ids, songId, occurrence, copies);
      if (at < 0) return (result: null, ids: ids);
      var hidden = 0;
      if (!dropUnavailable) {
        hidden = await _unavailableCount(api, id, ids.length);
        if (hidden > 0 && !await _removalKeepsUnavailable(api)) {
          throw PlaylistUnavailableSongsException(hidden);
        }
      }
      final expected = ids.toList()..removeAt(at);
      Future<({Null result, List<String> ids})> rewrite() async {
        await _replaceSongs(api, id, expected);
        final written = await _entryIds(api, id);
        if (!listEquals(written, expected)) {
          throw StateError('The server did not apply the removal');
        }
        return (result: null, ids: written);
      }

      if (dropUnavailable) {
        if (expected.isNotEmpty) return await rewrite();
        // An empty replace is a no-op: drop the unlisted rows by rewriting
        // the last song, then remove it by index.
        await _replaceSongs(api, id, ids);
      }
      // Navidrome 0.64 counts hidden rows that `getPlaylist` omits (left by
      // 1.5.1's multi-id adds), so an index can miss. Classify every read-back
      // before the next write: removed (maybe with rows another client added),
      // untouched (the index hit a hidden row: send it again), or a visible
      // row above the chosen one went (repair), else the list changed under
      // us and nothing more is written. An empty replace is a no-op, so the
      // last song only ever goes by index.
      for (var calls = 1; calls <= 10; calls++) {
        await api().updatePlaylist(id: id, songIndexesToRemove: [at]);
        final now = await _entryIds(api, id);
        if (_removedOnly(now, expected, songId, copies - 1)) {
          return (result: null, ids: now);
        }
        if (listEquals(now, ids)) continue;
        // A hidden row in front shifts the index to an earlier row.
        var wrong = 0;
        while (wrong < at && !listEquals(now, ids.toList()..removeAt(wrong))) {
          wrong++;
        }
        if (wrong == at) throw const PlaylistChangedException();
        // The replace drops the hidden rows, so later removals are exact. It
        // would drop unavailable songs too, which this server was trusted to
        // keep: put the wrongly removed song back (at the end) and ask.
        if (hidden > 0) {
          await api().updatePlaylist(id: id, songIdsToAdd: [ids[wrong]]);
          throw PlaylistUnavailableSongsException(hidden);
        }
        return await rewrite();
      }
      throw StateError('The server kept the song');
    });
  }

  /// Whether [now] is [expected] plus rows another client added meanwhile:
  /// [expected] is an ordered subsequence of it and it holds [left] copies of
  /// [songId], so no extra row is one we removed.
  bool _removedOnly(
    List<String> now,
    List<String> expected,
    String songId,
    int left,
  ) {
    return _inOrder(expected, now) &&
        now.where((id) => id == songId).length == left;
  }

  /// Whether [whole] holds all of [part], in that order.
  bool _inOrder(List<String> part, List<String> whole) {
    var next = 0;
    for (final id in whole) {
      if (next < part.length && id == part[next]) next++;
    }
    return next == part.length;
  }

  /// Index of the [occurrence]-th [songId] in [ids], or -1 when none is left.
  /// Throws [PlaylistChangedException] when [ids] holds other than [copies]
  /// of it: another edit or a repeated tap changed which copy is which.
  int _occurrenceIndex(
    List<String> ids,
    String songId,
    int occurrence,
    int copies,
  ) {
    final fresh = ids.where((id) => id == songId).length;
    if (fresh == 0) return -1;
    if (fresh != copies) throw const PlaylistChangedException();
    var seen = 0;
    for (var i = 0; i < ids.length; i++) {
      if (ids[i] == songId && seen++ == occurrence) return i;
    }
    return -1;
  }

  /// Stores a server playlist's entries right after an edit. Ids the library
  /// does not hold yet are left for the hydration the caller starts next.
  Future<void> _storeEntries(String id, List<String> ids) async {
    final db = _ref.read(navisDatabaseProvider);
    final known = {
      for (final song in await db.libraryDao.getSongsByIds(ids)) song.id,
    };
    await db.playlistDao.replacePlaylistSongs(id, [
      for (final songId in ids.where(known.contains).indexed)
        PlaylistSongsTableCompanion.insert(
          playlistId: id,
          songId: songId.$2,
          sortOrder: songId.$1,
        ),
    ]);
  }

  /// Moves one song within [currentIds], the list the caller is showing.
  /// Throws [PlaylistChangedException] without writing when the playlist no
  /// longer matches it, so a stale list cannot resurrect removed songs or drop
  /// added ones.
  Future<void> reorder(
    PlaylistsTableData playlist,
    List<String> currentIds,
    int from,
    int to, {
    bool dropUnavailable = false,
  }) async {
    if (from == to) return;
    final reordered = currentIds.toList();
    final songId = reordered.removeAt(from);
    reordered.insert(to, songId);
    if (playlist.isLocal) {
      final db = _ref.read(navisDatabaseProvider);
      await db.transaction(() async {
        final stored = [
          for (final song
              in await db.playlistDao.watchPlaylistSongs(playlist.id).first)
            song.id,
        ];
        if (!listEquals(stored, currentIds)) {
          throw const PlaylistChangedException();
        }
        await db.playlistDao.setLocalPlaylistSongs(playlist.id, reordered);
      });
      return;
    }
    final api = _serverApi(playlist.id);
    final id = playlist.id;
    await _serverEdit(id, () async {
      final ids = await _entryIds(api, id);
      if (!listEquals(ids, currentIds)) {
        throw const PlaylistChangedException();
      }
      if (!dropUnavailable) {
        final hidden = await _unavailableCount(api, id, ids.length);
        if (hidden > 0) throw PlaylistUnavailableSongsException(hidden);
      }
      return (result: null, ids: await _replaceSongs(api, id, reordered));
    });
  }
}
