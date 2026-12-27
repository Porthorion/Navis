import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// The guard reads source text, so it has limits. It does not see a table picked
// at run time (`delete(_entityTable(type))`), SQL in lower case or with a schema
// name (`main.songs`), a comma join after a function, a subquery, ON or an
// interpolated name, a constructor body, or a method passed on without a call.
// It takes a method that names serverId for any other reason as scoped. In a
// sync file it checks the calls of `display` and `step6` methods by bare name,
// so an API method of the same name is reported too. Review catches the rest.

/// A library table, by its drift getter or after an SQL keyword. A table name
/// that is interpolated may be any of them.
final _libraryTable = RegExp(
  r'\b(songsTable|albumsTable|artistsTable|playlistsTable)\b'
  r'''|\b(FROM|JOIN|UPDATE([\s'"]+OR[\s'"]+\w+)?|INTO)[\s'"]+((songs|albums|artists|playlists)\b|\$)'''
  // A comma join. A lone quote before the comma ends a Dart argument, so only
  // the two quotes of adjacent strings may stand between the names.
  r'''|\bFROM[\s'"]+(\w+((\s|['"]\s*['"])+(AS\s+)?\w+)?(\s|['"]\s*['"])*,(\s|['"])*)+'''
  r'(songs|albums|artists|playlists)\b',
);
final _scope = RegExp(r'\b(serverId|server_id)\b');

/// Methods, functions and fields of [source] that name a library table and no
/// owner. Comments do not count.
Set<String> _unscoped(String source) => {
  for (final MapEntry(:key, :value) in _parse(source).sources.entries)
    if (_libraryTable.hasMatch(value) && !_scope.hasMatch(value)) key,
};

/// The names of the DAO methods that read every server for the UI or for step 6:
/// those [_reasons] lists so, and those that hand one on and name no owner.
Set<String> _everyServer(Iterable<String> daoSources) {
  final daos = daoSources.map(_parse).toList();
  final names = {
    for (final MapEntry(:key, :value) in _reasons.entries)
      if (value == 'display' || value == 'step6') key.split('.').last,
  };
  for (var grew = true; grew;) {
    grew = false;
    for (final dao in daos) {
      for (final MapEntry(:key, :value) in dao.sources.entries) {
        if (!_scope.hasMatch(value) && dao.calls[key]!.any(names.contains)) {
          grew = names.add(key.split('.').last) || grew;
        }
      }
    }
  }
  return names;
}

/// Each `caller -> callee` of [source] whose callee is one of [names].
Set<String> _callsOf(String source, Set<String> names) => {
  for (final MapEntry(:key, :value) in _parse(source).calls.entries)
    for (final name in value)
      if (!name.startsWith('_') && names.contains(name)) '$key -> $name',
};

_Members _parse(String source) {
  final members = _Members();
  parseString(content: source).unit.accept(members);
  return members;
}

class _Members extends RecursiveAstVisitor<void> {
  final sources = <String, String>{};
  final calls = <String, Set<String>>{};

  void _add(AstNode node, String name) {
    final type = node.thisOrAncestorOfType<CompilationUnitMember>();
    final owner = switch (type) {
      ClassDeclaration() => '${type.namePart.typeName.lexeme}.',
      MixinDeclaration() => '${type.name.lexeme}.',
      _ => '',
    };
    node.accept(_Calls(calls.putIfAbsent('$owner$name', () => {})));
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

  // Fields and top-level variables: the two visits above stop before locals.
  @override
  void visitVariableDeclaration(VariableDeclaration node) =>
      _add(node, node.name.lexeme);
}

class _Calls extends RecursiveAstVisitor<void> {
  new(this.names);

  final Set<String> names;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    names.add(node.methodName.name);
    super.visitMethodInvocation(node);
  }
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
  'LibraryDao._entityTables': 'byId',
  'LibraryDao._fillPreservationIds': 'byId',
  'LibraryDao._hasStaleSongSearchIndexRows': 'global',
  'LibraryDao._idsOfArtists': 'byId',
  'LibraryDao._latestSongCreatedByAlbum': 'display',
  'LibraryDao._likedAlbumPredicate': 'display',
  'LibraryDao._loadArtistAlbumBuckets': 'display',
  'LibraryDao._localOnlyDownloadIds': 'global',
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

/// Why a sync may call a method that reads every server, by `caller -> callee`.
const _syncReasons = <String, String>{
  // Only the before and after counts of the ledger entry; step 6.
  'DriftLibrarySyncEngine._promoteFullSyncCandidate -> getCatalogCounts':
      'step6',
};

void main() {
  test('finds a query without an owner, not one that names it', () {
    expect(
      _unscoped(r'''
class Dao {
  // serverId in a comment scopes nothing.
  void bySql() => run('SELECT id FROM songs');
  void byGetter() => select(albumsTable);
  void byName(String kind) => run('DELETE FROM ${kind}s');
  void scoped(int serverId) => run('SELECT * FROM songs WHERE x', serverId);
  void column() => run('UPDATE albums SET a = 1 WHERE server_id = 1');
  void other() => select(cachedTracksTable);
  void orUpdate() => run('UPDATE OR IGNORE songs SET a = 1');
  static const inField = 'SELECT id FROM albums';
  void commaJoin() => run('SELECT 1 FROM cached_tracks c, songs s');
  void splitJoin() => run(
    'SELECT 1 FROM cached_tracks AS c, '
    'songs s',
  );
  void argument() => run('SELECT * FROM cached_tracks', songs);
}
const topLevel = 'DELETE FROM artists';
'''),
      {
        'Dao.bySql',
        'Dao.byGetter',
        'Dao.byName',
        'Dao.orUpdate',
        'Dao.inField',
        'Dao.commaJoin',
        'Dao.splitJoin',
        'topLevel',
      },
    );
  });

  test('finds a sync that calls a query of every server', () {
    final names = _everyServer([
      '''
class Dao {
  Future<List<Row>> getAllAlbums() => _committedAlbums().get();
  Future<List<Row>> getAllAlbumsOf(int serverId) =>
      (_committedAlbums()..where(serverId)).get();
}
''',
    ]);
    expect(
      _callsOf('''
class Engine {
  void every() => libraryDao.getAllAlbums();
  void own() => libraryDao.getAllAlbumsOf(1);
}
''', names),
      {'Engine.every -> getAllAlbums'},
    );
  });

  test('every library query is scoped or says why not', () {
    final root = p.join(Directory.current.path, 'lib', 'src');
    final daos = [
      for (final file in Directory(
        p.join(root, 'database', 'daos'),
      ).listSync()..sort((a, b) => a.path.compareTo(b.path)))
        if (file.path.endsWith('_dao.dart')) File(file.path).readAsStringSync(),
    ];
    final syncs = [
      for (final name in [
        'library_sync_engine',
        'song_identity_reconciler',
        'entity_identity_reconciler',
      ])
        File(p.join(root, 'features', 'library', 'data', '$name.dart'))
            .readAsStringSync(),
    ];
    final found = {
      for (final source in [...daos, ...syncs]) ..._unscoped(source),
    };
    final names = _everyServer(daos);
    final calls = {for (final source in syncs) ..._callsOf(source, names)};

    expect(
      calls.difference(_syncReasons.keys.toSet()),
      isEmpty,
      reason: 'call the query of one server, or add the call to _syncReasons',
    );
    expect(
      _syncReasons.keys.toSet().difference(calls),
      isEmpty,
      reason: 'no longer called: remove it from _syncReasons',
    );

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
