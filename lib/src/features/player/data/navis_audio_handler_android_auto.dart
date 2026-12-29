part of 'navis_audio_handler.dart';

extension _NavisAndroidAuto on NavisAudioHandler {
  Future<List<SongsTableData>> _loadAutoCollection(
    AutoMediaContextType? context,
  ) async => switch (context) {
    AutoMediaContextType.downloads => await _libraryDao.getSongsSorted(
      SongSortOrder.newest,
      onlyIds: await _rollingCacheManager.getPermanentlyCachedSongIds(),
    ),
    AutoMediaContextType.liked =>
      await _libraryDao.watchAllStarredSongs().first,
    AutoMediaContextType.recent =>
      await _historyDao.watchRecentlyPlayedSongs(limit: 50).first,
    _ => const <SongsTableData>[],
  };

  Future<bool> _loadAutoRows(
    List<SongsTableData> songs, {
    required (int, int) ticket,
    required bool autoPlay,
    int startIndex = 0,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) async {
    // Nothing is awaited from here until the load has taken over. An empty
    // list loads nothing, so it claims nothing.
    if (_carOvertaken(ticket)) return true;
    if (songs.isEmpty) return false;
    _claimCarLoad(ticket);
    _onAndroidAutoQueueReplace?.call();
    try {
      await replaceQueueWithData(
        songs,
        startIndex: startIndex,
        autoPlay: autoPlay,
        expandMatchFlows: expandMatchFlows,
        originalOrder: originalOrder,
      );
    } on PlaybackSelectionDroppedException catch (error) {
      AppLogger.warning('Android Auto play request dropped: $error');
    }
    return _hasQueue;
  }

  /// A command from the car cancels nothing by arriving, only by reaching a
  /// load. Its ticket: what a person had done by then, and its own number.
  (int, int) get _carTicket => (_carOverrides, _carArrivals);

  /// Taken by a command that selects something, the moment it arrives.
  (int, int) _takeCarTicket() {
    _carArrivals++;
    return _carTicket;
  }

  /// A person acted since, or a newer command from the car already loads.
  bool _carOvertaken((int, int) ticket) =>
      ticket.$1 != _carOverrides || _carLoaded > ticket.$2;

  /// Called directly before the load of [ticket] takes over, which overtakes
  /// the older commands still looked up. False when this one is overtaken.
  bool _claimCarLoad((int, int) ticket) {
    if (_carOvertaken(ticket)) return false;
    _carLoaded = ticket.$2;
    return true;
  }

  Future<bool> _loadAutoRadio(
    (int, int) ticket, {
    required bool autoPlay,
  }) async {
    var overtaken = false;
    final started = await _startInstantRadio(
      autoPlay: autoPlay,
      isCurrent: () => !(overtaken = !_claimCarLoad(ticket)),
    );
    return started || overtaken;
  }

  /// Loads a playlist without the songs that left the server, so that one does
  /// not stop it. A [tapped] song that is itself one of them loads as before.
  Future<bool> _loadAutoPlaylist(
    List<SongsTableData> songs, {
    required bool autoPlay,
    required (int, int) ticket,
    int startIndex = 0,
    String? tapped,
  }) async {
    final gone = await _goneSongIds(songs, repair: true);
    final (left, start) = gone.contains(tapped)
        ? (songs, startIndex)
        : _withoutSongs(songs, gone, startIndex);
    return _loadAutoRows(
      left,
      ticket: ticket,
      startIndex: start,
      autoPlay: autoPlay,
    );
  }

  Future<bool> _loadFromMediaId(
    String mediaId, {
    required bool autoPlay,
    required (int, int) ticket,
  }) async {
    // Handle special root-level playable/browsable nodes by raw ID.
    switch (mediaId) {
      case AutoMediaRoot.shuffleLiked:
        final songs = await _libraryDao.watchAllStarredSongs().first;
        if (songs.isEmpty) return false;
        final shuffled = List<SongsTableData>.of(songs)
          ..shuffle(_shuffleRandom);
        return await _loadAutoRows(
          ticket: ticket,
          shuffled,
          originalOrder: songs.map((song) => song.id).toList(growable: false),
          autoPlay: autoPlay,
          expandMatchFlows: false,
        );
      case AutoMediaRoot.instantMix:
        if (autoPlay) {
          return _playInstantMixFromCurrentSong(ticket);
        }
        return _loadAutoRadio(ticket, autoPlay: false);
      case AutoMediaRoot.instantRadio:
        return _loadAutoRadio(ticket, autoPlay: autoPlay);
      case AutoMediaRoot.likedSongs:
      case AutoMediaRoot.downloads:
      case AutoMediaRoot.recent:
        return await _loadAutoRows(
          ticket: ticket,
          await _loadAutoCollection(switch (mediaId) {
            AutoMediaRoot.likedSongs => AutoMediaContextType.liked,
            AutoMediaRoot.downloads => AutoMediaContextType.downloads,
            _ => AutoMediaContextType.recent,
          }),
          autoPlay: autoPlay,
          expandMatchFlows: false,
        );
      case AutoMediaRoot.likedAlbums:
        final albums = await _libraryDao.watchLikedAlbums().first;
        final allSongs = <SongsTableData>[];
        for (final album in albums) {
          allSongs.addAll(await _libraryDao.watchSongsByAlbum(album.id).first);
        }
        return await _loadAutoRows(
          allSongs,
          ticket: ticket,
          autoPlay: autoPlay,
        );
      case AutoMediaRoot.resumeQueue:
        // A newer command than a queue still coming: that one is dropped, as
        // Stop drops it. A listed queue is the one to resume, loading or not.
        // Nothing listed (a station): dropped too, unless a Clear is owed.
        if (autoPlay && _incoming != null && (_hasQueue || !_clearOwed)) {
          if (!_claimCarLoad(ticket)) return true;
          _userPlaybackIntent++;
          _invalidatePendingStartupSelection();
          _completeQueueLoad(_supersedeQueueWork());
        }
        // The station's Play is not one for the songs that replace it, nor is
        // one that ended with the queue, or when another app took the sound for
        // good.
        if (!autoPlay &&
            (_radioStation != null ||
                _queueFinished ||
                _interruptedTransportGeneration == _transportGeneration &&
                    !_audioInterrupted)) {
          _supersedeTransportIntent(shouldPlay: false);
        }
        if (!autoPlay || _radioStation != null || !_hasQueue) {
          await _restoreQueueInLane(reload: true);
        }
        // Pause, Stop or a newer selection meanwhile wins over this Resume.
        if (_carOvertaken(ticket)) return true;
        if (!_hasQueue) return false;
        if (autoPlay) {
          _claimCarLoad(ticket);
          await play();
        } else if (!_requestedPlaying && _player.playing) {
          await _player.pause();
        }
        return true;
    }

    // Handle entity media IDs (artist/album/playlist/song).
    final parsed = AutoMediaId.parse(mediaId);
    if (parsed == null) {
      final rawSongId = AutoMediaId.songIdFrom(mediaId);
      if (rawSongId == null) {
        AppLogger.debug('Android Auto mediaId ignored: $mediaId');
        return false;
      }
      final songs = await _libraryDao.getSongsByIds([rawSongId]);
      if (songs.isEmpty) {
        AppLogger.debug('Android Auto raw song mediaId not found: $mediaId');
        return false;
      }
      return await _loadAutoRows(songs, ticket: ticket, autoPlay: autoPlay);
    }
    if (parsed.entityId == null) return false;

    switch (parsed.type) {
      case AutoMediaIdType.song:
        final songs = await _libraryDao.getSongsByIds([parsed.entityId!]);
        if (songs.isEmpty) return false;
        final song = songs.first;
        final contextualSongs = await _loadAutoCollection(parsed.contextType);
        if (contextualSongs.isNotEmpty) {
          final startIndex = contextualSongs.indexWhere(
            (item) => item.id == parsed.entityId,
          );
          if (startIndex >= 0) {
            return await _loadAutoRows(
              ticket: ticket,
              contextualSongs,
              startIndex: startIndex,
              autoPlay: autoPlay,
              expandMatchFlows: false,
            );
          }
        }
        if (parsed.contextType == AutoMediaContextType.playlist &&
            parsed.contextId != null) {
          final playlistSongs = await _playlistDao
              .watchPlaylistSongs(parsed.contextId!)
              .first;
          final startIndex = playlistSongs.indexWhere(
            (item) => item.id == parsed.entityId,
          );
          if (startIndex >= 0) {
            return await _loadAutoPlaylist(
              playlistSongs,
              startIndex: startIndex,
              tapped: parsed.entityId,
              autoPlay: autoPlay,
              ticket: ticket,
            );
          }
        }

        // Album browse context is explicit when available. The phone setting
        // still decides whether an album leaf builds the album queue.
        final albumId = parsed.contextType == AutoMediaContextType.album
            ? parsed.contextId
            : song.albumId;
        if (albumId != null && _readRuntimeSettings().albumQueueEnabled) {
          final albumSongs = await _libraryDao.watchSongsByAlbum(albumId).first;
          if (albumSongs.isNotEmpty) {
            final startIndex = albumSongs.indexWhere(
              (s) => s.id == parsed.entityId,
            );
            return await _loadAutoRows(
              ticket: ticket,
              albumSongs,
              startIndex: startIndex < 0 ? 0 : startIndex,
              autoPlay: autoPlay,
            );
          }
        }
        if (!_claimCarLoad(ticket)) return true;
        _onAndroidAutoQueueReplace?.call();
        try {
          await replaceQueue([parsed.entityId!], autoPlay: autoPlay);
        } on PlaybackSelectionDroppedException catch (error) {
          AppLogger.warning('Android Auto play request dropped: $error');
        }
        return _hasQueue;
      case AutoMediaIdType.album:
        final songs = await _libraryDao
            .watchSongsByAlbum(parsed.entityId!)
            .first;
        return await _loadAutoRows(songs, ticket: ticket, autoPlay: autoPlay);
      case AutoMediaIdType.playlist:
        final songs = await _playlistDao
            .watchPlaylistSongs(parsed.entityId!)
            .first;
        return await _loadAutoPlaylist(
          songs,
          autoPlay: autoPlay,
          ticket: ticket,
        );
      case AutoMediaIdType.artist:
        final albums = await _libraryDao
            .watchAlbumsByArtist(parsed.entityId!)
            .first;
        final allSongs = <SongsTableData>[];
        for (final album in albums) {
          allSongs.addAll(await _libraryDao.watchSongsByAlbum(album.id).first);
        }
        return await _loadAutoRows(
          allSongs,
          ticket: ticket,
          autoPlay: autoPlay,
        );
      case AutoMediaIdType.root:
      case AutoMediaIdType.rootCategory:
      case AutoMediaIdType.likedSubcategory:
        return false;
    }
  }

  /// Plays the genre a spoken [term] names ("jazz", "jazz music"), shuffled,
  /// through the normal queue load. Null when the term is not a genre of the
  /// library, so the usual search continues.
  Future<bool?> _loadGenreFromSearch(
    String term, {
    required bool autoPlay,
    required (int, int) ticket,
  }) async {
    final key = genreKey(term);
    const music = 'music';
    // The whole name first, so a genre called "World Music" matches as spoken.
    for (final candidate in <String>{
      key,
      if (key.length > music.length && key.endsWith(music))
        key.substring(0, key.length - music.length),
    }) {
      final List<SongsTableData> songs;
      try {
        songs = await _libraryDao.getSongsByGenre(candidate);
      } on Object catch (error, stackTrace) {
        // The usual search still has a chance; a genre lookup must not take
        // the whole voice request down.
        AppLogger.warning(
          'Android Auto genre lookup failed: $error\n$stackTrace',
        );
        return null;
      }
      if (songs.isEmpty) continue;
      final shuffled = List<SongsTableData>.of(songs)..shuffle(_shuffleRandom);
      return await _loadAutoRows(
        ticket: ticket,
        shuffled,
        originalOrder: songs.map((song) => song.id).toList(growable: false),
        autoPlay: autoPlay,
        expandMatchFlows: false,
      );
    }
    return null;
  }

  Future<bool> _loadFromSearch(
    String query,
    Map<String, dynamic>? extras, {
    required bool autoPlay,
    required (int, int) ticket,
  }) async {
    final request = navisAndroidAutoSearchRequest(query, extras);
    if (request.type == NavisAndroidAutoSearchType.empty) {
      return _loadAutoRadio(ticket, autoPlay: autoPlay);
    }

    switch (request.type) {
      case NavisAndroidAutoSearchType.artist:
        final artists = await _libraryDao.searchArtistsLocal(
          request.term,
          limit: 1,
        );
        if (artists.isNotEmpty) {
          return _loadFromMediaId(
            AutoMediaId.artist(artists.first.id),
            autoPlay: autoPlay,
            ticket: ticket,
          );
        }
      case NavisAndroidAutoSearchType.album:
        final albums = await _libraryDao.searchAlbumsLocal(
          request.term,
          limit: 1,
        );
        if (albums.isNotEmpty) {
          return _loadFromMediaId(
            AutoMediaId.album(albums.first.id),
            autoPlay: autoPlay,
            ticket: ticket,
          );
        }
      case NavisAndroidAutoSearchType.playlist:
        final playlists = await _playlistDao.watchPlaylists().first;
        final matches = playlists.where(
          (playlist) => _containsIgnoreCase(playlist.name, request.term),
        );
        if (matches.isNotEmpty) {
          final exactMatches = matches.where(
            (playlist) => _equalsIgnoreCase(playlist.name, request.term),
          );
          return _loadFromMediaId(
            AutoMediaId.playlist(
              exactMatches.isNotEmpty
                  ? exactMatches.first.id
                  : matches.first.id,
            ),
            autoPlay: autoPlay,
            ticket: ticket,
          );
        }
      case NavisAndroidAutoSearchType.title:
        final songs = await _libraryDao.searchSongsLocal(
          request.term,
          limit: 1,
        );
        if (songs.isNotEmpty) {
          return _loadFromMediaId(
            AutoMediaId.song(songs.first.id),
            autoPlay: autoPlay,
            ticket: ticket,
          );
        }
      case NavisAndroidAutoSearchType.general:
        final songs = await _libraryDao.searchSongsLocal(
          request.term,
          limit: 20,
        );
        final exactSongs = songs.where(
          (song) => _equalsIgnoreCase(song.title, request.term),
        );
        if (exactSongs.isNotEmpty) {
          return _loadFromMediaId(
            AutoMediaId.song(exactSongs.first.id),
            autoPlay: autoPlay,
            ticket: ticket,
          );
        }
        final playlists = await _playlistDao.watchPlaylists().first;
        final exactPlaylists = playlists.where(
          (playlist) => _equalsIgnoreCase(playlist.name, request.term),
        );
        if (exactPlaylists.isNotEmpty) {
          return _loadFromMediaId(
            AutoMediaId.playlist(exactPlaylists.first.id),
            autoPlay: autoPlay,
            ticket: ticket,
          );
        }
        // An artist or album called exactly what was said beats a genre of
        // that name; the genre only answers when neither exists.
        final artists = await _libraryDao.searchArtistsLocal(request.term);
        final spokenName = _foldedName(request.term);
        final exactArtists = artists.where(
          (artist) => _foldedName(artist.name) == spokenName,
        );
        if (exactArtists.isNotEmpty &&
            await _loadFromMediaId(
              AutoMediaId.artist(exactArtists.first.id),
              autoPlay: autoPlay,
              ticket: ticket,
            )) {
          return true;
        }
        final albums = await _libraryDao.searchAlbumsLocal(request.term);
        final exactAlbums = albums.where(
          (album) => _foldedName(album.name) == spokenName,
        );
        if (exactAlbums.isNotEmpty &&
            await _loadFromMediaId(
              AutoMediaId.album(exactAlbums.first.id),
              autoPlay: autoPlay,
              ticket: ticket,
            )) {
          return true;
        }
        final genre = await _loadGenreFromSearch(
          request.term,
          autoPlay: autoPlay,
          ticket: ticket,
        );
        if (genre != null) return genre;
      case NavisAndroidAutoSearchType.genre:
        final genre = await _loadGenreFromSearch(
          request.term,
          autoPlay: autoPlay,
          ticket: ticket,
        );
        if (genre != null) return genre;
      case NavisAndroidAutoSearchType.empty:
        break;
    }

    final results = await search(request.term, extras);
    final playable = results.where((item) => item.playable == true);
    final browsable = results.where(
      (item) => item.extras?[AndroidAutoConstants.isBrowsableKey] == true,
    );
    // Overtaken, a search that found nothing is not an error to show.
    if (playable.isEmpty && browsable.isEmpty) return _carOvertaken(ticket);

    final target = playable.isNotEmpty ? playable.first : browsable.first;
    return _loadFromMediaId(target.id, autoPlay: autoPlay, ticket: ticket);
  }

  void _broadcastAndroidAutoPlaybackError(String message) {
    AppLogger.warning('Android Auto playback request failed: $message');
    final current = playbackState.value;
    playbackState.add(
      // Music still playing stays playing: the request failed, not playback.
      _visiblePlaying
          ? current.copyWith(errorCode: 1, errorMessage: message)
          : navisAndroidAutoPlaybackErrorState(current, message),
    );
  }

  Future<void> _runAndroidAutoLoad(
    Future<bool> Function() load, {
    required String failureMessage,
  }) async {
    try {
      if (await load()) {
        return;
      }
    } on Object catch (error) {
      AppLogger.warning(
        'Android Auto playback request raised ${error.runtimeType}.',
      );
    }
    _broadcastAndroidAutoPlaybackError(failureMessage);
  }

  Future<void> _notifyAndroidAutoBrowseRefresh() async {
    _androidAutoBrowseNotifier.notifyParentsChanged();
    AppLogger.info('Android Auto browse roots refresh requested.');
  }
}
