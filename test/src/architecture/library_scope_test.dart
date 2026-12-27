import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A library table, by its drift getter or after an SQL keyword. A table name
/// that is interpolated may be any of them.
final _libraryTable = RegExp(
  r'\b(songsTable|albumsTable|artistsTable|playlistsTable)\b'
  r'''|\b(FROM|JOIN|UPDATE|INTO)[\s'"]+((songs|albums|artists|playlists)\b|\$)''',
);
final _scope = RegExp(r'\b(serverId|server_id)\b');

/// Methods and functions of [source] that name a library table and no owner.
/// Comments do not count.
Set<String> _unscoped(String source) {
  final visitor = _Methods();
  parseString(content: source).unit.accept(visitor);
  return {
    for (final MapEntry(:key, :value) in visitor.sources.entries)
      if (_libraryTable.hasMatch(value) && !_scope.hasMatch(value)) key,
  };
}

class _Methods extends RecursiveAstVisitor<void> {
  final sources = <String, String>{};

  void _add(AstNode node, String name) {
    final type = node.thisOrAncestorOfType<CompilationUnitMember>();
    final owner = switch (type) {
      ClassDeclaration() => '${type.namePart.typeName.lexeme}.',
      MixinDeclaration() => '${type.name.lexeme}.',
      _ => '',
    };
    sources.update(
      '$owner$name',
      (seen) => '$seen ${node.toSource()}',
      ifAbsent: node.toSource,
    );
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) =>
      _add(node, node.name.lexeme);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) =>
      _add(node, node.name.lexeme);
}

/// Why a query may read or write the library for every server:
/// `byId` acts on ids or rows given to it, and ids name their server;
/// `global` is meant for all servers; `display` serves the UI, `step6` is on
/// the entry list of the step that lifts the one-profile limit.
const _reasons = <String, String>{
  'CacheDao.getPermanentDownloadMetadata': 'display',
  'EntityIdentityReconciler._hasRetainedSongs': 'byId',
  'EntityIdentityReconciler.recordingsOf': 'byId',
  'HistoryDao.watchAlbumLastPlayedAt': 'display',
  'HistoryDao.watchRecentlyPlayedAlbums': 'display',
  'HistoryDao.watchRecentlyPlayedSongs': 'display',
  'HistoryDao.watchSongsPlayedAround': 'display',
  'LibraryDao._artistAlbumCandidates': 'display',
  'LibraryDao._artistIdsByInitials': 'display',
  'LibraryDao._artistNameIndex': 'display',
  'LibraryDao._clearPreservationIds': 'byId',
  'LibraryDao._committedAlbums': 'display',
  'LibraryDao._committedArtists': 'display',
  'LibraryDao._fillPreservationIds': 'byId',
  'LibraryDao._hasStaleSongSearchIndexRows': 'global',
  'LibraryDao._idsOfArtists': 'byId',
  'LibraryDao._latestSongCreatedByAlbum': 'display',
  'LibraryDao._likedAlbumPredicate': 'display',
  'LibraryDao._loadArtistAlbumBuckets': 'display',
  'LibraryDao._mapSongRowsInChunks': 'byId',
  'LibraryDao._orderedAlbumsQuery': 'display',
  'LibraryDao._ownedSongIds': 'byId',
  'LibraryDao._queryGenres': 'display',
  'LibraryDao._refreshAlbumArtistIndex': 'global',
  'LibraryDao._refreshSongGenreIndex': 'global',
  'LibraryDao._setEntityAnnotation': 'byId',
  'LibraryDao._songsSortedQuery': 'display',
  'LibraryDao._watchAlbumsCustom': 'display',
  'LibraryDao._watchSongGenreWrites': 'global',
  'LibraryDao.batchReconcileStarred': 'byId',
  'LibraryDao.bumpCoverArtRevisions': 'byId',
  'LibraryDao.countArtists': 'display',
  'LibraryDao.countSongsByAlbum': 'byId',
  'LibraryDao.debugArtistAlbumBucketsByFullScan': 'display',
  'LibraryDao.debugGenreSummarySql': 'display',
  'LibraryDao.debugTrackMatchCandidatesByFullScan': 'step6',
  'LibraryDao.getAlbumById': 'byId',
  'LibraryDao.getAlbumSongCountsByIds': 'byId',
  'LibraryDao.getAlbumsByArtist': 'byId',
  'LibraryDao.getAlbumsByGenre': 'display',
  'LibraryDao.getAlbumsByIds': 'byId',
  'LibraryDao.getAllSongs': 'display',
  'LibraryDao.getAllStarredSongs': 'step6',
  'LibraryDao.getArtistById': 'byId',
  'LibraryDao.getArtistIds': 'byId',
  'LibraryDao.getArtistPlaybackAlbum': 'display',
  'LibraryDao.getArtistPlaybackSnapshot': 'display',
  'LibraryDao.getArtistsByIds': 'byId',
  'LibraryDao.getArtistsByLibraryWeight': 'display',
  'LibraryDao.getCatalogCounts': 'step6',
  'LibraryDao.getDownloadReconciliationSongsByTitleKey': 'step6',
  'LibraryDao.getLikedAlbums': 'display',
  'LibraryDao.getLikedDownloadCandidates': 'step6',
  'LibraryDao.getLikedSongIdsForDownloadReconciliation': 'step6',
  'LibraryDao.getPendingHydrationAlbumsByIds': 'byId',
  'LibraryDao.getRandomSongs': 'display',
  'LibraryDao.getSongById': 'byId',
  'LibraryDao.getSongStarred': 'byId',
  'LibraryDao.getSongsByGenre': 'display',
  'LibraryDao.getSongsByIds': 'byId',
  'LibraryDao.getStarredSongAlbumIds': 'display',
  'LibraryDao.getTopPlayedArtists': 'display',
  'LibraryDao.getTrackMatchCandidates': 'step6',
  'LibraryDao.isDownloadReconciliationSong': 'byId',
  'LibraryDao.isSongSearchIndexCurrent': 'global',
  'LibraryDao.markAlbumSongsHydrated': 'byId',
  'LibraryDao.markAlbumsExternalAndProvisional': 'byId',
  'LibraryDao.markAlbumsPendingHydrationByIds': 'byId',
  'LibraryDao.markAlbumsSongsHydratedByIds': 'byId',
  'LibraryDao.markSongsSuspectedMissing': 'byId',
  'LibraryDao.preserveCachedLegacyRowsAsProvisional': 'byId',
  'LibraryDao.raiseMaxSongCounts': 'byId',
  'LibraryDao.refreshSongSearchIndex': 'global',
  'LibraryDao.retainOrRemoveServerSongs': 'byId',
  'LibraryDao.searchAlbumsLocal': 'display',
  'LibraryDao.searchArtistsLocal': 'display',
  'LibraryDao.searchCachedSongs': 'display',
  'LibraryDao.searchDownloadReconciliationCandidates': 'step6',
  'LibraryDao.searchSongsLocal': 'display',
  'LibraryDao.selectableForBulkUse': 'display',
  'LibraryDao.trackGainMedian': 'display',
  'LibraryDao.updateSongRecordingMbid': 'byId',
  'LibraryDao.upsertArtists': 'byId',
  'LibraryDao.upsertProvisionalAlbums': 'byId',
  'LibraryDao.upsertProvisionalArtists': 'byId',
  'LibraryDao.upsertProvisionalSongs': 'byId',
  'LibraryDao.upsertSongs': 'byId',
  'LibraryDao.watchAlbumById': 'display',
  'LibraryDao.watchAlbumCount': 'display',
  'LibraryDao.watchAlbumDecades': 'display',
  'LibraryDao.watchAlbumDownloadSummaries': 'display',
  'LibraryDao.watchAlbumRating': 'display',
  'LibraryDao.watchAlbumsByArtist': 'byId',
  'LibraryDao.watchAlbumsInDecade': 'display',
  'LibraryDao.watchAllStarredSongs': 'display',
  'LibraryDao.watchArtistAlbumBuckets': 'display',
  'LibraryDao.watchArtistById': 'display',
  'LibraryDao.watchArtists': 'display',
  'LibraryDao.watchDownloadRelatedSongs': 'display',
  'LibraryDao.watchDownloadedContentIds': 'display',
  'LibraryDao.watchHasRadioCandidate': 'display',
  'LibraryDao.watchLikedArtists': 'display',
  'LibraryDao.watchMostPlayedSongs': 'display',
  'LibraryDao.watchRecentlyLikedAlbums': 'display',
  'LibraryDao.watchSongById': 'display',
  'LibraryDao.watchSongRating': 'display',
  'LibraryDao.watchSongStarred': 'display',
  'LibraryDao.watchSongsByAlbum': 'byId',
  'LibraryDao.watchSongsByArtist': 'display',
  'LibraryDao.watchSongsFromLikedAlbums': 'display',
  'LibraryDao.watchStarredSongs': 'display',
  'LibrarySyncDao.pruneCompletedBefore': 'global',
  'LibrarySyncDao.userChosenIds': 'byId',
  'LibrarySyncDao.userChosenSongSql': 'byId',
  'MatchFlowDao._mapFlowRows': 'display',
  'MatchFlowDao.watchFlowsWithSongs': 'display',
  'PlayQueueDao._queueRowsQuery': 'display',
  'PlayQueueDao._queueSongs': 'display',
  'PlayQueueDao.getQueueEntries': 'display',
  'PlayQueueDao.getQueueSongIds': 'display',
  'PlayQueueDao.saveQueue': 'byId',
  'PlaylistDao.createLocalPlaylist': 'byId',
  'PlaylistDao.deletePlaylist': 'byId',
  'PlaylistDao.renamePlaylist': 'byId',
  'PlaylistDao.replaceHydratedPlaylist': 'byId',
  'PlaylistDao.replaceLocalWithServer': 'byId',
  'PlaylistDao.setLocalPlaylistSongs': 'byId',
  'PlaylistDao.upsertPlaylists': 'byId',
  'PlaylistDao.watchLocalPlaylistCoverArtIds': 'display',
  'PlaylistDao.watchPlaylistById': 'display',
  'PlaylistDao.watchPlaylistSongs': 'byId',
  'PlaylistDao.watchPlaylists': 'display',
  'ServerDao.clearServer': 'step6',
  'SongIdentityDao._hasSomethingToLose': 'byId',
  'SongIdentityDao._identityTable': 'byId',
  'SongIdentityDao._plainReferences': 'byId',
  'SongIdentityDao.garbageCollectUnreferencedProvisionalMetadata': 'global',
  'SongIdentityDao.getExternalProvisionalSongs': 'byId',
  'SongIdentityDao.getLibrarySongsByMatchTitle': 'global',
  'SongIdentityDao.getMovedParents': 'global',
  'SongIdentityDao.markAlbumPendingIfRemoteCopies': 'byId',
  'SongIdentityDao.markCanonical': 'byId',
  'SongIdentityDao.pruneParentMoves': 'global',
  'SongIdentityDao.recordLeavingSongs': 'byId',
  'SongIdentityDao.recordParentMoves': 'byId',
  'StarSyncDao.dropRemoteSongLikes': 'global',
  'StarSyncDao.toggleSongStarred': 'byId',
};

void main() {
  test('finds a query without an owner, not one that names it', () {
    expect(
      _unscoped('''
class Dao {
  // serverId in a comment scopes nothing.
  void bySql() => run('SELECT id FROM songs');
  void byGetter() => select(albumsTable);
  void byName(String kind) => run('DELETE FROM \${kind}s');
  void scoped(int serverId) => run('SELECT * FROM songs WHERE x', serverId);
  void column() => run('UPDATE albums SET a = 1 WHERE server_id = 1');
  void other() => select(cachedTracksTable);
}
'''),
      {'Dao.bySql', 'Dao.byGetter', 'Dao.byName'},
    );
  });

  test('every library query is scoped or says why not', () {
    final root = p.join(Directory.current.path, 'lib', 'src');
    final files = [
      for (final file in Directory(
        p.join(root, 'database', 'daos'),
      ).listSync()..sort((a, b) => a.path.compareTo(b.path)))
        if (file.path.endsWith('_dao.dart')) file.path,
      for (final name in [
        'library_sync_engine',
        'song_identity_reconciler',
        'entity_identity_reconciler',
      ])
        p.join(root, 'features', 'library', 'data', '$name.dart'),
    ];
    final found = {
      for (final path in files) ..._unscoped(File(path).readAsStringSync()),
    };

    expect(
      found.difference(_reasons.keys.toSet()),
      isEmpty,
      reason: 'scope the query to a server, or add it to _reasons',
    );
    expect(
      _reasons.keys.toSet().difference(found),
      isEmpty,
      reason: 'no longer unscoped: remove it from _reasons',
    );
    expect(
      _reasons.values.toSet().difference({
        'byId',
        'global',
        'display',
        'step6',
      }),
      isEmpty,
    );
  });
}
