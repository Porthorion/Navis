import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery, UpdateKind;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart'
    show SessionTransition, sessionTransitionProvider;
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/features/player/data/waveform/waveform_decoder.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/features/player/data/waveform/waveform_store.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/connectivity.dart';

final waveformStoreProvider = Provider<WaveformStore>((ref) => WaveformStore());

/// [decodeWaveform]'s shape; tests inject a fake.
typedef WaveformDecoder = Future<WaveformPeaks?> Function({
  required String input,
  required Duration duration,
  required Future<void> cancel,
});

final waveformDecoderProvider = Provider<WaveformDecoder>(
  (ref) => decodeWaveform,
);

/// How long a song must have been playing, with no seek pending, before a
/// decode starts: playback start is never delayed or glitched by it.
final waveformStartDelayProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 2),
);

/// Android and desktop only until the iOS reader lands (Phase 3).
bool get _platformSupported => switch (defaultTargetPlatform) {
  TargetPlatform.android ||
  TargetPlatform.linux ||
  TargetPlatform.windows ||
  TargetPlatform.macOS => true,
  _ => false,
};

bool get _mobile =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// Whether the seek bar row shows a waveform and whether a new decode may
/// run. [peaksStored] is "this song's peaks are already on disk", which keeps
/// the waveform off Wi-Fi when the setting allows it.
@immutable
class WaveformGate {
  const new({
    required this.eligible,
    required this.always,
    required this.unmetered,
    required this.storedOffWifi,
    required this.casting,
    this.peaksStored = false,
  });

  /// Every term except the network: not Performance Mode, mode not off,
  /// platform supported, not radio, seekable, known duration.
  final bool eligible;
  final bool always;
  final bool unmetered;
  final bool storedOffWifi;
  final bool casting;
  final bool peaksStored;

  bool get showWaveform =>
      eligible && (always || unmetered || (storedOffWifi && peaksStored));

  /// New decodes wait for Wi-Fi (or Always) and never run while casting.
  bool get decodeAllowed => eligible && !casting && (always || unmetered);

  WaveformGate withPeaksStored({required bool stored}) => WaveformGate(
    eligible: eligible,
    always: always,
    unmetered: unmetered,
    storedOffWifi: storedOffWifi,
    casting: casting,
    peaksStored: stored,
  );

  @override
  bool operator ==(Object other) =>
      other is WaveformGate &&
      other.eligible == eligible &&
      other.always == always &&
      other.unmetered == unmetered &&
      other.storedOffWifi == storedOffWifi &&
      other.casting == casting &&
      other.peaksStored == peaksStored;

  @override
  int get hashCode => Object.hash(
    eligible,
    always,
    unmetered,
    storedOffWifi,
    casting,
    peaksStored,
  );
}

final _gateInputsProvider = Provider<WaveformGate>((ref) {
  final settings = ref.watch(
    appSettingsProvider.select(
      (s) => (
        mode: s.asData?.value.waveformSeekBar ?? 'wifi',
        stored: s.asData?.value.waveformStoredOffWifi ?? true,
      ),
    ),
  );
  final (:songId, :radio, :hasDuration) = ref.watch(
    playerStateProvider.select(
      (s) => (
        songId: s.currentSongId,
        radio: s.isRadioMode,
        hasDuration: s.duration > Duration.zero,
      ),
    ),
  );
  final canSeek =
      !radio && !ref.watch(castFeatureUnavailableProvider(CastFeature.seek));
  return WaveformGate(
    eligible:
        !ref.watch(performanceModeActiveProvider) &&
        settings.mode != 'off' &&
        _platformSupported &&
        songId != null &&
        canSeek &&
        hasDuration,
    always: settings.mode == 'always',
    unmetered: nextSongPrefetchAllowed(
      setting: false,
      networkType: ref.watch(networkTypeProvider),
      nativeMetered: ref.watch(nativeNetworkMeteredProvider).asData?.value,
    ),
    storedOffWifi: settings.stored,
    casting: ref.watch(castActiveProvider),
  );
});

/// What the seek bar needs: [WaveformGate.showWaveform] decides the row
/// height, the controller's peaks decide what is drawn.
final waveformGateProvider = Provider<WaveformGate>(
  (ref) => ref
      .watch(_gateInputsProvider)
      .withPeaksStored(
        stored: ref.watch(
          currentWaveformProvider.select((s) => s.peaks != null),
        ),
      ),
);

enum WaveformStatus { none, waiting, decoding, ready, failed, skipped }

@immutable
class WaveformState {
  const new(this.status, [this.peaks]);

  final WaveformStatus status;

  /// Set exactly when [status] is [WaveformStatus.ready].
  final WaveformPeaks? peaks;
}

/// Signed in and not in the middle of a sign-out. The wipe deletes rows and
/// peaks before the config clears, so the config alone would let a decode that
/// ends in between write a file nothing deletes.
final _sessionActiveProvider = Provider<bool>(
  (ref) =>
      !ref.watch(
        serverConfigStateProvider.select((c) => c.hasValue && c.value == null),
      ) &&
      ref.watch(sessionTransitionProvider) == SessionTransition.idle,
);

/// The playing song's `cached_tracks` row, live, by the canonical id rows
/// are stored under.
final _cachedRowProvider = StreamProvider.autoDispose
    .family<CachedTracksTableData?, String>((ref, songId) async* {
      final database = ref.watch(navisDatabaseProvider);
      final id = await database.songIdentityDao.resolveCanonicalId(songId);
      yield* database.cacheDao.watchCachedTrack(id);
    });

typedef _Situation = ({
  String? songId,
  CachedTracksTableData? row,
  bool eligible,
  bool decodeAllowed,
  bool playing,
  bool seekPending,
});

final _situationProvider = Provider<_Situation>((ref) {
  final gate = ref.watch(_gateInputsProvider);
  final (:songId, :playing, :seekPending) = ref.watch(
    playerStateProvider.select(
      (s) => (
        songId: s.currentSongId,
        playing: s.playing,
        seekPending: s.pendingSeekPosition != null,
      ),
    ),
  );
  return (
    songId: songId,
    row: songId == null
        ? null
        : ref.watch(_cachedRowProvider(songId)).asData?.value,
    eligible: gate.eligible,
    decodeAllowed: gate.decodeAllowed,
    playing: playing,
    seekPending: seekPending,
  );
});

final currentWaveformProvider =
    NotifierProvider<CurrentWaveform, WaveformState>(CurrentWaveform.new);

/// Peaks for the playing song: a stored file, else one app-wide decode job
/// once the song has played for [waveformStartDelayProvider] with no seek
/// pending. Never reads or writes in `build`; every change funnels through
/// [_evaluate], which is idempotent.
class CurrentWaveform extends Notifier<WaveformState> {
  String? _songId;
  WaveformKey? _key;
  var _looked = false;
  var _reading = false;
  var _gen = 0;
  var _background = false;
  var _sessionGone = false;
  Timer? _timer;
  Completer<void>? _cancel;
  final _failed = <WaveformKey>{};

  @override
  WaveformState build() {
    // Sign-out rebuilds the controller, which runs the old build's
    // `_stopJob`: a decode in flight is cancelled, not merely paused.
    _sessionGone = !ref.watch(_sessionActiveProvider);
    _songId = null;
    _key = null;
    _looked = false;
    _reading = false;
    final lifecycle = AppLifecycleListener(
      onStateChange: (next) {
        final away =
            _mobile &&
            (next == AppLifecycleState.paused ||
                next == AppLifecycleState.hidden);
        if (away == _background) return;
        _background = away;
        _evaluate();
      },
    );
    ref
      ..onDispose(lifecycle.dispose)
      ..onDispose(_stopJob)
      ..listen(_situationProvider, (_, _) => _evaluate());
    scheduleMicrotask(_evaluate);
    return const WaveformState(WaveformStatus.none);
  }

  /// Cancels the timer and a running decode. A cancel never marks a key
  /// failed: stale results are dropped by [_gen].
  void _stopJob() {
    _gen++;
    _timer?.cancel();
    _timer = null;
    final cancel = _cancel;
    _cancel = null;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
  }

  void _set(WaveformState next) {
    if (ref.mounted) state = next;
  }

  void _evaluate() {
    if (!ref.mounted) return;
    final s = ref.read(_situationProvider);
    final eligible = s.eligible && !_sessionGone;
    final row = s.row;
    final key = row != null && row.downloadStatus == DownloadStatus.complete
        ? WaveformKey(
            songId: row.songId,
            fileSize: row.fileSize,
            format: row.format,
          )
        : null;
    if (s.songId != _songId || key != _key || !eligible) {
      _stopJob();
      _looked = false;
      _reading = false;
      if (state.status != WaveformStatus.none) {
        _set(const WaveformState(WaveformStatus.none));
      }
      _songId = s.songId;
      _key = key;
    }
    if (key == null || !eligible || state.status == WaveformStatus.ready) {
      return;
    }
    if (!_looked) {
      _looked = true;
      _reading = true;
      unawaited(_read(key));
      return;
    }
    // The stored file decides first: no timer while the look-up is pending.
    if (_reading) return;
    if (_failed.contains(key)) {
      if (state.status != WaveformStatus.failed) {
        _set(const WaveformState(WaveformStatus.failed));
      }
      return;
    }
    final blocked = !s.decodeAllowed || _background;
    if (_cancel != null) {
      // A running decode only stops for a blocker, not for a pause or seek.
      if (blocked) {
        _stopJob();
        _set(const WaveformState(WaveformStatus.none));
      }
      return;
    }
    if (blocked || !s.playing || s.seekPending) {
      _stopJob();
      if (state.status != WaveformStatus.none) {
        _set(const WaveformState(WaveformStatus.none));
      }
      return;
    }
    if (_timer != null) return;
    final input = waveformInputFor(row!);
    if (input == null) {
      _failed.add(key);
      _set(const WaveformState(WaveformStatus.skipped));
      return;
    }
    _set(const WaveformState(WaveformStatus.waiting));
    final gen = _gen;
    _timer = Timer(
      ref.read(waveformStartDelayProvider),
      () => unawaited(_decode(key, input, gen)),
    );
  }

  /// Stale only when the key changed: a pause or seek bumps [_gen] but must
  /// not drop a stored hit.
  Future<void> _read(WaveformKey key) async {
    WaveformPeaks? peaks;
    try {
      peaks = await ref.read(waveformStoreProvider).read(key);
    } on Object catch (error) {
      // A miss: the song decodes instead of stalling on a failed look-up.
      AppLogger.debug('Waveform read failed: ${error.runtimeType}.');
    }
    if (!ref.mounted || key != _key) return;
    _reading = false;
    if (peaks != null) {
      _stopJob();
      _set(WaveformState(WaveformStatus.ready, peaks));
    } else {
      _evaluate();
    }
  }

  Future<void> _decode(WaveformKey key, String input, int gen) async {
    if (!ref.mounted || gen != _gen || state.status == WaveformStatus.ready) {
      return;
    }
    _timer = null;
    final cancel = Completer<void>();
    _cancel = cancel;
    _set(const WaveformState(WaveformStatus.decoding));
    final peaks = await ref.read(waveformDecoderProvider)(
      input: input,
      duration: ref.read(playerStateProvider).duration,
      cancel: cancel.future,
    );
    if (!ref.mounted || gen != _gen) return;
    _cancel = null;
    if (peaks == null) {
      _failed.add(key);
      _set(const WaveformState(WaveformStatus.failed));
      return;
    }
    final store = ref.read(waveformStoreProvider);
    final wrote = await store.write(key, peaks);
    if (!ref.mounted) return;
    if (gen != _gen) {
      if (_sessionGone) {
        // Landed after the sign-out wipe: never keep it.
        await store.delete(key);
      } else if (wrote && key == _key) {
        // A pause or seek during the write dropped the result, but the file
        // is there: read it back instead of decoding again.
        _looked = false;
        _reading = false;
        _evaluate();
      }
      return;
    }
    _set(WaveformState(WaveformStatus.ready, peaks));
  }
}

/// Diagnostics `waveform` entry: whether the row shows a waveform, the
/// controller's state and the gate inputs behind `effective`.
final waveformDiagnosticsProvider = Provider<Map<String, Object?>>((ref) {
  final gate = ref.watch(waveformGateProvider);
  final situation = ref.watch(_situationProvider);
  // Signed out: reading the backfill would open the database.
  final backfill =
      ref.watch(serverConfigStateProvider.select((c) => c.value == null))
      ? _backfillIdle
      : ref.watch(waveformBackfillProvider);
  return {
    'effective': gate.showWaveform,
    'state': ref.watch(currentWaveformProvider.select((s) => s.status.name)),
    'eligible': gate.eligible,
    'always': gate.always,
    'unmetered': gate.unmetered,
    'storedOffWifi': gate.storedOffWifi,
    'casting': gate.casting,
    'decodeAllowed': gate.decodeAllowed,
    'songId': situation.songId,
    'downloadStatus': situation.row?.downloadStatus.name,
    'backfill': {
      'running': backfill.running,
      'done': backfill.done,
      'pending': backfill.pending,
    },
  };
});

/// Deletes peaks no `complete` row names: once after the first frame (and
/// whenever a reset or cache upgrade finishes) and after any `cached_tracks`
/// delete (cache clear, library reset, download delete, rolling eviction), so
/// no caller threads keys. Sweeps never overlap: deletes arriving mid-sweep
/// queue one more run. Also keeps [currentWaveformProvider] alive while signed
/// in: its only other readers are one-shot, and Riverpod 3 pauses a notifier
/// nobody listens to, so the controller would never see the song change.
/// Watched by the app shell.
final waveformSweepProvider = Provider<void>((ref) {
  // Signed out: no downloads, and no reason to open the database.
  if (ref.watch(serverConfigStateProvider.select((c) => c.value == null))) {
    return;
  }
  ref
    ..listen(currentWaveformProvider, (_, _) {})
    ..listen(waveformBackfillProvider, (_, _) {});
  final database = ref.watch(navisDatabaseProvider);
  var running = false;
  var again = false;
  Future<void> sweep() async {
    if (running) {
      again = true;
      return;
    }
    running = true;
    try {
      do {
        again = false;
        if (!ref.mounted) return;
        await ref
            .read(waveformStoreProvider)
            .reconcile(
              database.cacheDao,
              resetRunning:
                  ref.read(cacheSystemUpgradeRequiredProvider) != false,
            );
      } while (again);
      // New downloads, or a reset that just ended: look for songs to backfill.
      if (ref.mounted) ref.read(waveformBackfillProvider.notifier).trigger();
    } on Object catch (error) {
      AppLogger.debug('Waveform sweep failed: ${error.runtimeType}.');
    } finally {
      running = false;
    }
  }

  // Off the startup path: after the first frame.
  void afterFrame() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(sweep()));

  final deletes = database
      .tableUpdates(
        TableUpdateQuery.onTable(
          database.cachedTracksTable,
          limitUpdateKind: UpdateKind.delete,
        ),
      )
      .listen((_) => unawaited(sweep()));
  ref
    ..onDispose(deletes.cancel)
    ..listen(cacheSystemUpgradeRequiredProvider, (_, upgrade) {
      if (upgrade == false) afterFrame();
    }, fireImmediately: true);
});

/// Pause between backfill songs, so a long backlog never hogs the decoder.
final waveformBackfillGapProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 500),
);

/// Quiet time after a `cached_tracks` change before a backfill pass starts.
final waveformBackfillDebounceProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 5),
);

/// The backfill may run: signed in and not signing out, mode not off, supported platform, no
/// Performance Mode, not casting, no reset or upgrade. Not network-gated: a
/// decode reads a local file and uses no data.
final _backfillAllowedProvider = Provider<bool>((ref) {
  if (!ref.watch(_sessionActiveProvider)) return false;
  final mode = ref.watch(
    appSettingsProvider.select(
      (s) => s.asData?.value.waveformSeekBar ?? 'wifi',
    ),
  );
  return mode != 'off' &&
      _platformSupported &&
      !ref.watch(performanceModeActiveProvider) &&
      !ref.watch(castActiveProvider) &&
      ref.watch(cacheSystemUpgradeRequiredProvider) == false;
});

typedef BackfillStatus = ({bool running, int done, int pending});

const BackfillStatus _backfillIdle = (running: false, done: 0, pending: 0);

final waveformBackfillProvider =
    NotifierProvider<WaveformBackfill, BackfillStatus>(WaveformBackfill.new);

/// Decodes peaks for downloads that have none, one song at a time, behind
/// the Now Playing controller. A cancel (blocker, controller wants the
/// decoder, sign-out) never marks a song failed; a failed decode is skipped
/// for the rest of the session. Passes never overlap: a trigger mid-pass
/// queues exactly one more. A peaks file written for the playing song shows
/// the next time the controller looks (song change or re-evaluation).
class WaveformBackfill extends Notifier<BackfillStatus> {
  var _running = false;
  var _again = false;
  var _gen = 0;
  Completer<void>? _cancel;
  Timer? _debounce;
  final _failed = <WaveformKey>{};

  /// Keys known to have a file, so later passes (every play touches a row)
  /// only stat new ones. Pruned to the current downloads each pass and
  /// cleared when the backfill stops being allowed (sign-out included).
  final _known = <WaveformKey>{};

  @override
  BackfillStatus build() {
    final database = ref.watch(navisDatabaseProvider);
    final changes = database
        .tableUpdates(TableUpdateQuery.onTable(database.cachedTracksTable))
        .listen((_) {
          _debounce?.cancel();
          _debounce = Timer(
            ref.read(waveformBackfillDebounceProvider),
            trigger,
          );
        });
    ref
      ..onDispose(changes.cancel)
      ..onDispose(() => _debounce?.cancel())
      ..onDispose(_stopDecode)
      ..listen(_backfillAllowedProvider, (_, allowed) {
        if (allowed) {
          trigger();
        } else {
          _known.clear();
          _stopDecode();
        }
      }, fireImmediately: true)
      ..listen(currentWaveformProvider.select((s) => _busy(s.status)), (
        _,
        busy,
      ) {
        if (busy) {
          _stopDecode();
        } else {
          trigger();
        }
      });
    return _backfillIdle;
  }

  static bool _busy(WaveformStatus s) =>
      s == WaveformStatus.waiting || s == WaveformStatus.decoding;

  bool get _ready =>
      ref.mounted &&
      ref.read(_backfillAllowedProvider) &&
      !_busy(ref.read(currentWaveformProvider).status);

  /// Cancels the decode in flight, if any; its result is dropped.
  void _stopDecode() {
    _gen++;
    final cancel = _cancel;
    _cancel = null;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
  }

  void _set(BackfillStatus next) {
    if (ref.mounted) state = next;
  }

  /// Starts a pass, or queues one more when a pass is running.
  void trigger() {
    if (!ref.mounted) return;
    if (_running) {
      _again = true;
      return;
    }
    unawaited(_loop());
  }

  Future<void> _loop() async {
    _running = true;
    try {
      do {
        _again = false;
        if (_ready) await _pass();
      } while (_again && ref.mounted);
    } on Object catch (error) {
      if (ref.mounted) {
        AppLogger.debug('Waveform backfill failed: ${error.runtimeType}.');
      }
    } finally {
      _running = false;
      _set(_backfillIdle);
    }
  }

  Future<void> _pass() async {
    final database = ref.read(navisDatabaseProvider);
    final store = ref.read(waveformStoreProvider);
    final rows = <(CachedTracksTableData, WaveformKey)>[
      for (final row in await database.cacheDao.getPermanentEntries())
        if (row.downloadStatus == DownloadStatus.complete)
          (
            row,
            WaveformKey(
              songId: row.songId,
              fileSize: row.fileSize,
              format: row.format,
            ),
          ),
    ];
    _known.retainAll([for (final (_, key) in rows) key]);
    final todo = <(CachedTracksTableData, WaveformKey)>[];
    for (final (row, key) in rows) {
      if (_failed.contains(key) || _known.contains(key)) continue;
      if (await store.exists(key)) {
        _known.add(key);
      } else {
        todo.add((row, key));
      }
    }
    var done = 0;
    for (final (row, key) in todo) {
      if (!_ready) break;
      _set((running: true, done: done, pending: todo.length - done));
      // Before the awaits below: a blocker arriving during them cancels this
      // song instead of being missed.
      final gen = ++_gen;
      final cancel = _cancel = Completer<void>();
      if (await store.exists(key)) {
        _known.add(key);
        done++;
        continue;
      }
      final input = waveformInputFor(row);
      final song = await database.libraryDao.getSongById(
        await database.songIdentityDao.resolveCanonicalId(row.songId),
      );
      final seconds = song?.duration ?? 0;
      if (input == null || seconds <= 0) {
        _failed.add(key);
        done++;
        continue;
      }
      if (gen != _gen || !_ready) break;
      final peaks = await ref.read(waveformDecoderProvider)(
        input: input,
        duration: Duration(seconds: seconds),
        cancel: cancel.future,
      );
      if (!ref.mounted) return;
      if (identical(_cancel, cancel)) _cancel = null;
      // Deleted while decoding: nothing to write for it.
      final current = await database.cacheDao.getCachedTrack(row.songId);
      if (!ref.mounted) return;
      // Cancelled or blocked meanwhile: the result is dropped and the unblock
      // or the controller going idle triggers a retry.
      if (gen != _gen || !_ready) break;
      if (peaks == null) {
        _failed.add(key);
      } else if (current?.downloadStatus == DownloadStatus.complete &&
          current!.fileSize == row.fileSize &&
          current.format == row.format) {
        final wrote = await store.write(key, peaks);
        if (!ref.mounted) return;
        if (!ref.read(_sessionActiveProvider)) {
          await store.delete(key);
          break;
        }
        if (wrote) {
          _known.add(key);
        } else {
          _failed.add(key);
        }
      }
      done++;
      await Future<void>.delayed(ref.read(waveformBackfillGapProvider));
    }
  }
}
