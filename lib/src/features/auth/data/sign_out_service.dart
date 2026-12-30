import 'dart:async';
import 'dart:io';

import 'package:navis/src/features/player/data/waveform/waveform_providers.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/downloads/data/permanent_download_import_service.dart';
import 'package:navis/src/features/downloads/presentation/auto_download_starred_dispatch_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/file_utils.dart';
import 'package:navis/src/theme/dynamic_accent_provider.dart';
import 'package:navis/src/utils/notifications/download_notifier.dart';

abstract interface class SignOutService {
  /// Signs out, optionally wiping the server's local data.
  ///
  /// Concurrent calls: the same mode joins the running sign-out, and so does a
  /// keep-data request while a wipe runs (the wipe also signs out). A wipe
  /// requested during a keep-data sign-out runs right after it, so a wipe is
  /// never lost. The keep-data caller's future completes before that chained
  /// wipe does; only the wipe caller's future waits for it.
  Future<void> signOut({required bool wipeLocalData});

  /// Completes when the running sign-out, including a chained wipe, has
  /// finished; already complete when none runs. Never throws. Every path that
  /// saves credentials must await it first, or a late wipe clears the new
  /// session.
  Future<void> get pendingSignOut;
}

/// The sign-out phase shown to the user; teardown publishes one per group of
/// steps, never one per step.
enum SessionTransition { idle, stoppingSync, clearingData, finishing }

class SessionTransitionController extends Notifier<SessionTransition> {
  @override
  SessionTransition build() => SessionTransition.idle;

  // Keep the existing method and callback call contract for callers.
  // ignore: use_setters_to_change_properties
  void setTransition(SessionTransition value) => state = value;
}

final sessionTransitionProvider =
    NotifierProvider<SessionTransitionController, SessionTransition>(
      SessionTransitionController.new,
    );

/// Whether the last wipe left data on the device. In memory only: the login
/// screen says so, because the redirect there takes the app shell's notices
/// with it.
class SignOutWipeFailedController extends Notifier<bool> {
  @override
  bool build() => false;

  // A callback contract, like [SessionTransitionController.setTransition].
  // ignore: use_setters_to_change_properties, avoid_positional_boolean_parameters
  void setWipeFailed(bool value) => state = value;
}

final signOutWipeFailedProvider =
    NotifierProvider<SignOutWipeFailedController, bool>(
      SignOutWipeFailedController.new,
    );

final serverDataResetServiceProvider = Provider<ServerDataResetService>((ref) {
  return ServerDataResetService(
    database: ref.watch(navisDatabaseProvider),
    cacheManager: ref.watch(rollingCacheManagerProvider),
    readDefaultDownloadRoot: ref.watch(defaultDownloadRootProvider),
    // Download artwork is Navis-owned and belongs to the server's downloads.
    clearCoverArt: () async {
      await ref.read(clearCoverArtCachesProvider)();
      await ref.read(permanentArtworkStoreProvider).clear();
    },
  );
});

final signOutServiceProvider = Provider<SignOutService>((ref) {
  String? castKeyServerId; // set by the revoke step for the delete step
  return SessionLifecycleService(
    credentials: ref.watch(externalScrobbleCredentialStoreProvider),
    serverConfigRepository: ref.watch(serverConfigRepositoryProvider),
    database: ref.watch(navisDatabaseProvider),
    cancelApiRequests: () async {
      ref.read(subsonicApiProvider)?.close(force: true);
    },
    cancelSync: () =>
        ref.read(librarySyncControllerProvider.notifier).cancelAndWait(),
    dismissSyncNotifications: () =>
        ref.read(librarySyncNotifierProvider).dismissAll(),
    cancelAndroidBackgroundSync: (abandoned) async {
      final config = await ref
          .read(serverConfigRepositoryProvider)
          .getActiveServer();
      // Past the limit this can be the next session's server.
      if (config != null && !abandoned()) {
        await ref
            .read(androidBackgroundSyncReconcilerProvider)
            .cancelFor(config, abandoned: abandoned);
      }
    },
    stopDownloads: () => ref.read(downloadServiceProvider).stopAndWait(),
    resetPlayback: () async {
      await ref
          .read(audioBootstrapControllerProvider.notifier)
          .abortForSessionTeardown();
    },
    resetTransientUi: () async {
      ref.read(instantMixProvider.notifier).deactivate();
      ref.read(sameVibesProvider.notifier).deactivate();
      ref.read(playerOverlayStackProvider.notifier).clear();
      resetPlaybackActionErrors(ref);
    },
    // The controller first: it stops the renderer and hands back paused (in
    // direct mode there is no server session to close).
    closeCastSession: () async {
      await ref.read(castControllerProvider).disconnect(signOut: true);
      await ref.read(castMediaServerProvider).close();
    },
    clearCoverArt: () => ref.read(clearCoverArtCachesProvider)(),
    revokeCastApiKey: (abandoned) async {
      castKeyServerId = null;
      final server = await ref
          .read(serverConfigRepositoryProvider)
          .getActiveServer();
      if (server != null) {
        castKeyServerId = integrationAccountScopeFor(
          server.url,
          server.username,
        );
        final keys = ref.read(castApiKeyControllerProvider);
        // Independent: one failing never skips the other, and the first
        // failure is still reported. The sweep takes every recorded session
        // key, a live one included, while the password still exists.
        Object? failure;
        StackTrace? trace;
        for (final step in <Future<Object?> Function()>[
          () => keys.revokeKey(castKeyServerId!),
          () => keys.sweepSessionKeys(castKeyServerId!),
        ]) {
          // Past the limit this can be the next session: its keys stay.
          if (abandoned()) break;
          try {
            await step();
          } on Object catch (error, stackTrace) {
            failure ??= error;
            trace ??= stackTrace;
          }
        }
        if (failure != null) Error.throwWithStackTrace(failure, trace!);
      }
    },
    deleteCastApiKeys: () {
      // A create still in flight must not write after the delete below.
      ref.invalidate(castApiKeyControllerProvider);
      return ref
          .read(castApiKeyStoreProvider)
          .deleteAll(activeServerId: castKeyServerId);
    },
    wipeServerData: (abandoned) async {
      await ref
          .read(serverDataResetServiceProvider)
          .reset(fenceSync: true, abandoned: abandoned);
      // The data is gone: a failed cache clear must not count as a failed
      // reset, which keeps the server row.
      try {
        // Past the limit, what is cached may be the next session's.
        if (abandoned()) return;
        await ref.read(clearIntegrationLibraryCacheProvider)();
        if (abandoned()) return;
        // Peaks of the wiped downloads; the sweep skips an emptied table.
        await ref.read(waveformStoreProvider).deleteAll();
      } on Object catch (error) {
        AppLogger.warning('Server cache reset failed: ${error.runtimeType}.');
      }
    },
    onTransition: (transition) {
      ref.read(sessionTransitionProvider.notifier).setTransition(transition);
    },
    onWipeFailed: (wipeFailed) {
      ref.read(signOutWipeFailedProvider.notifier).setWipeFailed(wipeFailed);
    },
    invalidateSessionProviders: () {
      ref.invalidate(downloadServiceProvider);
      ref.invalidate(autoDownloadStarredDispatchControllerProvider);
      ref.invalidate(scrobbleServiceProvider);
      ref.invalidate(listenBrainzFeedbackServiceProvider);
      // Cover ids are per server; a new one must not read the old colours.
      ref.invalidate(dynamicAccentColorCacheProvider);
      ref.invalidate(castApiKeyControllerProvider);
    },
  );
});

class SessionLifecycleService implements SignOutService {
  new({
    required this._serverConfigRepository,
    required this._credentials,
    required NavisDatabase database,
    this._cancelApiRequests,
    this._cancelSync,
    this._cancelAndroidBackgroundSync,
    this._dismissSyncNotifications,
    this._stopDownloads,
    this._resetPlayback,
    this._closeCastSession,
    this._resetTransientUi,
    this._clearCoverArt,
    this._revokeCastApiKey,
    this._deleteCastApiKeys,
    Future<void> Function(bool Function() abandoned)? wipeServerData,
    this._onTransition,
    this._onWipeFailed,
    this._invalidateSessionProviders,
    this._timeoutScale = 1,
  }) : _database = database,
       _wipeServerData =
           wipeServerData ??
           ((abandoned) =>
               ServerDataResetService(database: database)
                   .reset(fenceSync: true, abandoned: abandoned));

  final ExternalScrobbleCredentialStore _credentials;
  final ServerConfigRepository _serverConfigRepository;
  final NavisDatabase _database;
  final Future<void> Function()? _cancelApiRequests;
  final Future<void> Function()? _cancelSync;
  final Future<void> Function(bool Function() abandoned)?
  _cancelAndroidBackgroundSync;
  final Future<void> Function()? _dismissSyncNotifications;
  final Future<void> Function()? _stopDownloads;
  final Future<void> Function()? _resetPlayback;
  final Future<void> Function()? _resetTransientUi;
  final Future<void> Function()? _clearCoverArt;
  final Future<void> Function()? _closeCastSession;
  final Future<void> Function(bool Function() abandoned)? _revokeCastApiKey;
  final Future<void> Function()? _deleteCastApiKeys;
  final Future<void> Function(bool Function() abandoned) _wipeServerData;
  final void Function(SessionTransition transition)? _onTransition;
  // Keep the callback contract of [_onTransition].
  // ignore: avoid_positional_boolean_parameters
  final void Function(bool wipeFailed)? _onWipeFailed;
  final void Function()? _invalidateSessionProviders;

  /// Multiplies every step timeout; tests shrink them instead of waiting.
  final double _timeoutScale;

  Future<void>? _inFlight;
  bool _inFlightWipes = false;

  @override
  Future<void> get pendingSignOut =>
      (_inFlight ?? Future<void>.value()).catchError((Object _) {});

  @override
  Future<void> signOut({required bool wipeLocalData}) {
    final running = _inFlight;
    // Same mode, or a keep request while a wipe runs, joins the run.
    if (running != null && (_inFlightWipes || !wipeLocalData)) return running;
    // A wipe asked during a keep-data run is chained after it (even if it
    // failed). The running `_signOut` never changes mode: after its wipe
    // check that would clear credentials but keep the data.
    late final Future<void> run;
    run = (running ?? Future<void>.value())
        .catchError((Object _) {})
        .then((_) => _signOut(wipeLocalData: wipeLocalData))
        .whenComplete(() {
          // The keep run finishing must not clear the chained wipe.
          if (identical(_inFlight, run)) {
            _inFlight = null;
            _inFlightWipes = false;
          }
        });
    _inFlight = run;
    _inFlightWipes = wipeLocalData;
    return run;
  }

  Future<void> _signOut({required bool wipeLocalData}) async {
    final failures = <String>[];

    // The callback reaches into providers and can throw (a disposed ref). A
    // phase is cosmetic: it must never skip a teardown step or the credentials.
    void publish(SessionTransition phase) {
      try {
        _onTransition?.call(phase);
      } on Object catch (error) {
        AppLogger.warning(
          'Session transition ${phase.name} failed: ${error.runtimeType}.',
        );
      }
    }

    // Like a phase, a report that throws must never skip a step.
    void report({required bool wipeFailed}) {
      try {
        _onWipeFailed?.call(wipeFailed);
      } on Object catch (error) {
        AppLogger.warning('Wipe report failed: ${error.runtimeType}.');
      }
    }

    report(wipeFailed: false);
    publish(SessionTransition.stoppingSync);

    // Every step is bounded: one that never completes is abandoned and teardown
    // moves on, so credentials are always cleared. Durations are logged so a
    // slow step names itself.
    //
    // Abandoning cannot cancel a step, so it is told (`abandoned`) and starts
    // no further write: the next session may be signed in by then. Accepted
    // late work, which cannot hit that session or only stops or drops what the
    // user can start or fetch again:
    // - cancel library sync: its controller checks its own session generation;
    // - stop downloads: acts on the old service, invalidated below;
    // - reset playback: may retire the player, which the next play rebuilds;
    //   its queue clear waits in the save chain ahead of any later save;
    // - reset transient UI, cancel API requests: synchronous, never late;
    // - close cast session: may end a new cast;
    // - cover caches: covers load again;
    // - revoke and delete cast keys: a call already running may remove a newer
    //   key, and the next cast makes one;
    // - the notification and credential deletes: queued at once or cosmetic.
    Future<bool> attempt(
      String label,
      FutureOr<void> Function(bool Function() abandoned) action, {
      required Duration timeout,
    }) async {
      final watch = Stopwatch()..start();
      var timedOut = false;
      try {
        // The async wrapper gives the future the static type the timeout
        // callback returns: a DAO's Future<int> would reject it.
        await (() async => await action(
          () => timedOut,
        ))().timeout(timeout * _timeoutScale, onTimeout: () => timedOut = true);
      } on Object catch (error) {
        failures.add(label);
        AppLogger.warning(
          'Session teardown step failed ($label): ${error.runtimeType}.',
        );
        return false;
      }
      if (timedOut) {
        failures.add(label);
        AppLogger.warning(
          'Session teardown step timed out ($label) after '
          '${watch.elapsedMilliseconds} ms.',
        );
        return false;
      }
      AppLogger.info(
        'Session teardown step ($label) took ${watch.elapsedMilliseconds} ms.',
      );
      return true;
    }

    // A step that writes the database does so in one transaction that first
    // asks, under the writer lock, whether the step ran out of time. It throws,
    // so a skipped step never counts as done.
    Future<bool> databaseStep(String label, Future<void> Function() writes) =>
        attempt(
          label,
          (abandoned) => _database.transaction(() async {
            throwIfAbandoned(abandoned);
            await writes();
          }),
          timeout: _databaseStepTimeout,
        );

    var dataReset = false;
    var wipeFailed = false;
    try {
      // First: the renderer stops pulling media the moment sign-out starts,
      // not after the slower steps below.
      await attempt('close cast session', (_) async {
        await _closeCastSession?.call();
      }, timeout: const Duration(seconds: 5));
      await attempt('cancel API requests', (_) async {
        await _cancelApiRequests?.call();
      }, timeout: const Duration(seconds: 5));
      await attempt('cancel library sync', (_) async {
        await _cancelSync?.call();
      }, timeout: const Duration(seconds: 30));
      await attempt('cancel Android background sync', (abandoned) async {
        await _cancelAndroidBackgroundSync?.call(abandoned);
      }, timeout: const Duration(seconds: 10));
      // Runs whether or not the cancels finished: a run that ignored its
      // cancel can no longer write once its lease is the sign-out sentinel.
      // A busy writer lock is retried until the step's own bound, because
      // this is the step that keeps a stale run out of the wipe.
      final fenceBound = _fenceTimeout * _timeoutScale;
      await attempt('fence library sync', (abandoned) async {
        final waited = Stopwatch()..start();
        var pause = const Duration(milliseconds: 50);
        while (true) {
          try {
            // No try may write once the step has given up: a late sentinel
            // would block the next session's sync.
            return await _database.transaction(() async {
              throwIfAbandoned(abandoned);
              await _database.librarySyncDao.fenceAllExecutionLeasesForSignOut(
                now: DateTime.now(),
              );
            });
          } on Object catch (error) {
            final left = fenceBound - waited.elapsed;
            if (!isDatabaseLockTimeout(error) || left <= Duration.zero) {
              rethrow;
            }
            // Back off so an instantly failing lock cannot spin, never past
            // the bound.
            await Future<void>.delayed(pause < left ? pause : left);
            pause = pause * 2 > _fenceMaxPause ? _fenceMaxPause : pause * 2;
          }
        }
      }, timeout: _fenceTimeout);
      await attempt('stop downloads', (_) async {
        await _stopDownloads?.call();
      }, timeout: const Duration(seconds: 20));
      await attempt('reset playback', (_) async {
        await _resetPlayback?.call();
      }, timeout: const Duration(seconds: 10));
      await attempt('reset transient UI', (_) async {
        await _resetTransientUi?.call();
      }, timeout: const Duration(seconds: 5));

      publish(SessionTransition.clearingData);
      await databaseStep(
        'clear persisted playback queue',
        _database.playQueueDao.clearQueue,
      );
      await databaseStep(
        'clear pending download queue',
        _database.downloadQueueDao.clearQueue,
      );
      // Keep-data holds unsent likes, ratings and plays for the next sign-in.
      // Only the same account keeps them: any other one resets the data.
      if (wipeLocalData) {
        await databaseStep(
          'clear pending star actions',
          _database.starSyncDao.clearAll,
        );
      }
      await attempt(
        'delete ListenBrainz token',
        (_) => _credentials.clearListenBrainzToken(),
        timeout: const Duration(seconds: 10),
      );
      await databaseStep(
        'reset ListenBrainz connection',
        () => _database.appSettingsDao.updateListenBrainzScrobblingState(
          tokenValid: false,
          enabled: false,
          clearUserName: true,
        ),
      );
      // The ListenBrainz token goes, and the next one may be someone else's.
      await databaseStep('clear pending scrobbles', () async {
        await (wipeLocalData
            ? _database.scrobbleDao.clearAll()
            : _database.scrobbleDao.clearProvider('listenbrainz'));
      });
      await databaseStep(
        'clear pending ListenBrainz feedback',
        _database.listenBrainzFeedbackDao.clearAll,
      );
      await databaseStep(
        'clear sync candidates',
        _database.librarySyncCandidateDao.clearAll,
      );
      await databaseStep(
        'clear sync mutations',
        _database.librarySyncDao.clearLocalMutations,
      );
      // Kept data too: the next account must not inherit these likes (#1454).
      await databaseStep(
        'clear moved album and artist evidence',
        _database.songIdentityDao.clearParentMoves,
      );
      await databaseStep(
        'clear durable sync work',
        _database.librarySyncDao.discardAllPendingSessionWork,
      );
      await attempt(
        'dismiss download notification',
        (_) => DownloadNotifier.dismissProgress(),
        timeout: const Duration(seconds: 5),
      );
      // A run abandoned by its timeout can leave the sync progress
      // notification up; its own tail no longer dismisses it.
      await attempt('dismiss sync notification', (_) async {
        await _dismissSyncNotifications?.call();
      }, timeout: const Duration(seconds: 5));

      await attempt('clear cover artwork cache', (_) async {
        await _clearCoverArt?.call();
      }, timeout: const Duration(seconds: 30));

      if (wipeLocalData) {
        // Deletes the downloaded files too, so it gets the longest bound.
        dataReset = await attempt(
          'clear server-scoped data',
          _wipeServerData,
          timeout: const Duration(seconds: 180),
        );
      }
      // While the account password still exists: the revoke logs in with it.
      await attempt('revoke cast API key', (abandoned) async {
        await _revokeCastApiKey?.call(abandoned);
      }, timeout: const Duration(seconds: 10));
    } finally {
      publish(SessionTransition.finishing);
      // Credentials are never skipped, whatever the steps above did.
      // Data a failed reset left behind keeps its server row, signed out.
      final cleared = await attempt('clear authentication', (abandoned) {
        return wipeLocalData && dataReset
            ? _serverConfigRepository.clear(
                emptyLibrary: true,
                abandoned: abandoned,
              )
            : _serverConfigRepository.signOutKeepData(abandoned: abandoned);
      }, timeout: const Duration(seconds: 60));
      wipeFailed = wipeLocalData && !(dataReset && cleared);
      // A failure after a good reset counts only if the row is still there:
      // the password alone may have been what failed.
      if (wipeLocalData && dataReset && !cleared) {
        await attempt('check for a left server row', (_) async {
          wipeFailed = await _database.serverDao.getRetainedServer() != null;
        }, timeout: _databaseStepTimeout);
      }
      // Whatever the revoke did, no cast key outlives the account.
      await attempt('delete cast API key', (_) async {
        await _deleteCastApiKeys?.call();
      }, timeout: const Duration(seconds: 10));
      // Again: by now the sync controller has left the old session, so a
      // run that reposted after the earlier dismiss cannot do it again.
      await attempt('dismiss sync notification after sign-out', (_) async {
        await _dismissSyncNotifications?.call();
      }, timeout: const Duration(seconds: 5));
      await attempt('invalidate session providers', (_) async {
        _invalidateSessionProviders?.call();
      }, timeout: const Duration(seconds: 5));
      await attempt('finish session transition', (_) async {
        _onTransition?.call(SessionTransition.idle);
      }, timeout: const Duration(seconds: 5));
    }

    // Last, with no await after it: a Replace takes the report back before
    // the login screen can paint it.
    if (wipeFailed) report(wipeFailed: true);

    if (failures.isNotEmpty) {
      AppLogger.warning(
        'Session signed out with ${failures.length} cleanup warning(s): '
        '${failures.join(', ')}.',
      );
    }
  }

  static const _fenceTimeout = Duration(seconds: 30);
  static const _fenceMaxPause = Duration(seconds: 1);
  static const _databaseStepTimeout = Duration(seconds: 30);
}

class ServerDataResetService {
  new({
    required this._database,
    this._clearCoverArt,
    this._readDefaultDownloadRoot,
    RollingCacheManager? cacheManager,
  }) : _cacheManager =
           cacheManager ?? RollingCacheManager(cacheDao: _database.cacheDao);

  final NavisDatabase _database;
  final RollingCacheManager _cacheManager;
  final Future<void> Function()? _clearCoverArt;
  final Future<Directory> Function()? _readDefaultDownloadRoot;

  /// [fenceSync] also fences every sync run as the first statement of the
  /// wipe transaction, so a run that outlived the sign-out fence cannot write
  /// between this reset and the server delete. Only sign-out passes it:
  /// a diagnostics reset must not block sync.
  ///
  /// [abandoned] is the sign-out step's time limit: past it nothing is wiped. A
  /// wipe already committed still deletes its files, except those a row names
  /// again (the next session's).
  Future<void> reset({
    bool fenceSync = false,
    bool Function()? abandoned,
  }) async {
    final cachedTracks = await _database.transaction(() async {
      throwIfAbandoned(abandoned);
      if (fenceSync) {
        await _database.librarySyncDao.fenceAllExecutionLeasesForSignOut(
          now: DateTime.now(),
        );
      }
      final tracks = await _database.cacheDao.getCachedTracks();
      await _database.delete(_database.librarySyncWorkTable).go();
      await _database.delete(_database.librarySyncLocalMutationsTable).go();
      await _database.delete(_database.librarySyncCandidateSongsTable).go();
      await _database.delete(_database.librarySyncCandidateAlbumsTable).go();
      await _database.delete(_database.librarySyncCandidateArtistsTable).go();
      await _database.delete(_database.listenBrainzFeedbackQueueTable).go();
      await _database.delete(_database.scrobbleQueueTable).go();
      await _database.delete(_database.starSyncQueueTable).go();
      await _database.delete(_database.downloadQueueTable).go();
      await _database.delete(_database.playQueueItemsTable).go();
      await _database.delete(_database.playQueueTable).go();
      await _database.delete(_database.matchFlowSongsTable).go();
      await _database.delete(_database.matchFlowsTable).go();
      await _database.delete(_database.playlistSongsTable).go();
      await _database.delete(_database.playlistsTable).go();
      await _database.delete(_database.localRadioStationsTable).go();
      await _database.delete(_database.playHistoryTable).go();
      await _database.delete(_database.recentSearchesTable).go();
      await _database.delete(_database.albumInfoCacheTable).go();
      await _database.delete(_database.externalLyricsCacheTable).go();
      await _database.delete(_database.listenBrainzWeeklyCacheTable).go();
      await _database.delete(_database.networkUsageTable).go();
      await _database.delete(_database.entityIdentityAliasTable).go();
      await _database.delete(_database.parentMoveTable).go();
      await _database.delete(_database.cachedTracksTable).go();
      await _database.delete(_database.songGenreIndexTable).go();
      await _database.delete(_database.songSearchTextTable).go();
      await _database.delete(_database.albumArtistIndexTable).go();
      await _database.delete(_database.libraryRecoveryReviewTable).go();
      await _database.delete(_database.songsTable).go();
      await _database.delete(_database.albumsTable).go();
      await _database.delete(_database.artistsTable).go();
      await _database.delete(_database.librarySyncStateTable).go();
      await _database.serverDao.clearSyncTimestamps();
      return tracks;
    });
    // App storage only: a folder of the user's keeps its files, folders and
    // index.
    Directory? root;
    try {
      root = await _readDefaultDownloadRoot?.call();
    } on Object catch (error) {
      AppLogger.warning(
        'Default download folder is unknown: ${error.runtimeType}.',
      );
    }
    var kept = 0;
    for (final track in cachedTracks) {
      // A download outside app storage is in a folder of the user's, the
      // current one or an earlier one: it stays, as it would without Navis.
      if (!await _cacheManager.mayForget(track)) {
        kept++;
        continue;
      }
      try {
        // A row that names this path now belongs to a session that signed in
        // meanwhile. A failed lookup skips the file too.
        final named =
            await (_database.select(_database.cachedTracksTable)
                  ..where((row) => row.filePath.equals(track.filePath))
                  ..limit(1))
                .get();
        if (named.isNotEmpty) continue;
        await deleteFileWithSuffixes(track.filePath);
      } on Object catch (error) {
        AppLogger.warning(
          'Server audio-file reset failed: ${error.runtimeType}.',
        );
      }
    }
    if (kept > 0) {
      AppLogger.info('Server reset kept $kept file(s) in the user folder.');
    }
    if (root != null) {
      await forgetMissingIndexedDownloads(root, abandoned: abandoned);
      await _removeEmptyFolders(root, abandoned: abandoned);
    }
    try {
      await _clearCoverArt?.call();
    } on Object catch (error) {
      AppLogger.warning('Server cover-art reset failed: ${error.runtimeType}.');
    }
  }

  /// The folders below [root] are named after artists and albums. Links are
  /// not followed; a folder that holds anything stays.
  Future<void> _removeEmptyFolders(
    Directory root, {
    bool Function()? abandoned,
  }) async {
    try {
      final folders = <Directory>[
        await for (final entry in root.list(
          recursive: true,
          followLinks: false,
        ))
          if (entry is Directory) entry,
      ]..sort((a, b) => b.path.length.compareTo(a.path.length));
      for (final folder in folders) {
        // A session that signed in meanwhile may just have made it.
        if (abandoned?.call() ?? false) return;
        try {
          await folder.delete();
        } on FileSystemException {
          // Not empty, or locked (Windows).
        }
      }
    } on FileSystemException catch (error) {
      AppLogger.warning('Empty folder cleanup failed: ${error.runtimeType}.');
    }
  }
}
