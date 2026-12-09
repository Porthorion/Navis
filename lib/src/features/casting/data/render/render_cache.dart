// ignore_for_file: experimental_member_use, LockCachingAudioSource is the rolling cache the player uses.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart'
    show isRadioItem;
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/downloads/data/download_storage_capacity.dart';
import 'package:navis/src/features/player/data/lock_cache_follower_source.dart';
import 'package:path/path.dart' as p;

/// The engine: [renderTrack] in the app, a fake in tests.
typedef RenderFn = Future<RenderedTrack> Function({
  required String input,
  required File out,
  required RenderSpec spec,
  required Duration sourceDuration,
  required Future<void> cancel,
});

class _Job {
  new(this.key, this.out, this.input, this.spec, this.duration, this.est);
  final String key;
  final File out;
  final String input;
  final RenderSpec spec;
  final Duration duration;
  final int est;
  final cancel = Completer<void>();
  final result = Completer<RenderedTrack>();
  Future<void>? running;
  bool cancelled = false;
  RenderedTrack? track;
  int refs = 0;

  /// `<key>-<id>`: every file of this job starts with it plus a dot.
  String get stem => p.basenameWithoutExtension(out.path);
}

/// The rendered tracks of one cast session, in [dir] (the app cache dir, never
/// `/tmp`). Jobs dedupe by key; files are per job (`<key>-<id>.wav`), so a
/// cancelled A -> B -> A never touches the restarted A's files and a file
/// whose delete failed (Windows open handle) is never reused: the next
/// [sweep]/[close] retries it. A finished file is deleted when its last
/// holder ([hold]/[release]: the deck, the bridge) lets go, or by [retain]
/// when nobody holds it.
class RenderCache {
  new({
    required this.dir,
    this.render = renderTrack,
    this.freeBytes = downloadStorageFreeBytes,
  });

  final Directory dir;
  final RenderFn render;
  final Future<int?> Function(String directory) freeBytes;

  final _jobs = <String, _Job>{}; // pending, running and finished-with-file
  final _pending = <_Job>[];
  final _active = <_Job>{};
  final _byFile = <String, _Job>{};
  var _ids = 0;
  var _closed = false;

  /// Above this a job runs alone (never two long jobs at once).
  static const largeBytes = 512 << 20;
  static const _maxBytes = 0x7fffffff; // signed 32-bit RIFF readers
  static const _reserveBytes = 1 << 30;

  /// Upper bound of the output: 48 kHz stereo 16-bit over [speed].
  static int estimateBytes(Duration duration, double speed) =>
      (duration.inMilliseconds / 1000 / speed).ceil() * renderMaxRate * 4 + 44;

  /// FNV-1a over everything that changes the bytes. Not the basename: two
  /// songs in two dirs (or two URLs) share one.
  static String keyOf({
    required String songId,
    required String input,
    required RenderSpec spec,
    int sampleRate = 0,
  }) {
    // ignore: avoid_js_rounded_ints, 64-bit FNV on the VM (desktop only).
    var h = 0xcbf29ce484222325;
    for (final c
        in '$songId\u0000$input\u0000${spec.cacheKey}\u0000$sampleRate'
            .codeUnits) {
      h = (h ^ c) * 0x100000001b3;
    }
    return h.toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }

  /// Whether this entry may be rendered: not live, duration known, stereo or
  /// mono, `est < 2^31 - 1`, and free space for the copy window
  /// (`2 x est`: the ao=pcm file plus the canonical copy) + 1 GB + that of the
  /// jobs not finished yet. Unknown capacity allows (write errors still end in
  /// [RenderFailed]).
  Future<bool> admit({
    required Duration? duration,
    double speed = 1,
    int? channels,
    bool live = false,
  }) async {
    if (live ||
        duration == null ||
        duration <= Duration.zero ||
        speed <= 0 ||
        (channels ?? 0) > 2) {
      return false;
    }
    final est = estimateBytes(duration, speed);
    if (est >= _maxBytes) return false;
    try {
      await dir.create(recursive: true);
    } on FileSystemException catch (_) {
      // The job itself ends in RenderFailed.
    }
    final free = await freeBytes(dir.path);
    if (free == null) return true;
    final unfinished = _jobs.values
        .where((j) => j.track == null)
        .fold<int>(0, (sum, j) => sum + 2 * j.est);
    return free >= 2 * est + _reserveBytes + unfinished;
  }

  /// The job for this render (shared if the key is already running or
  /// finished). A job above [largeBytes] runs alone: it waits for the running
  /// ones, and later ones wait for it. The result is [RenderCancelled] or
  /// [RenderFailed] on failure; nothing is left on disk then.
  ({String key, Future<RenderedTrack> result}) job({
    required String songId,
    required String input,
    required RenderSpec spec,
    required Duration duration,
    int sampleRate = 0,
  }) {
    final key = keyOf(
      songId: songId,
      input: input,
      spec: spec,
      sampleRate: sampleRate,
    );
    var j = _jobs[key];
    if (j == null) {
      j = _Job(
        key,
        _freshFile(key),
        input,
        spec,
        duration,
        estimateBytes(duration, spec.speed),
      );
      j.result.future.ignore();
      if (_closed) {
        j.result.completeError(RenderCancelled());
      } else {
        _jobs[key] = j;
        _pending.add(j);
        _pump();
      }
    }
    return (key: key, result: j.result.future);
  }

  /// A path no earlier job or session used: a leftover whose delete failed
  /// (Windows open handle) is never reused.
  File _freshFile(String key) {
    File f;
    do {
      f = File(p.join(dir.path, '$key-${_ids++}.wav'));
    } while (f.existsSync() || File('${f.path}.part').existsSync());
    return f;
  }

  void _pump() {
    for (final j in List.of(_pending)) {
      final alone =
          j.est > largeBytes || _active.any((a) => a.est > largeBytes);
      if (_active.isNotEmpty && alone) continue;
      _pending.remove(j);
      _active.add(j);
      j.running = _run(j);
    }
  }

  Future<void> _run(_Job j) async {
    try {
      dir.createSync(recursive: true); // sync: the engine starts at once
      final t = await render(
        input: j.input,
        out: j.out,
        spec: j.spec,
        sourceDuration: j.duration,
        cancel: j.cancel.future,
      );
      if (j.cancelled) {
        await _sweepJob(j); // the engine won the race: nobody wants the file
      } else {
        j.track = t;
        _byFile[t.file.path] = j;
        j.result.complete(t);
      }
    } on Object catch (e) {
      await _sweepJob(j);
      if (_jobs[j.key] == j) _jobs.remove(j.key);
      if (!j.result.isCompleted) {
        j.result.completeError(
          e is RenderCancelled || e is RenderFailed ? e : RenderFailed('$e'),
        );
      }
    } finally {
      _active.remove(j);
      _pump();
    }
  }

  Future<void> _cancel(_Job j) {
    j.cancelled = true;
    if (!j.cancel.isCompleted) j.cancel.complete();
    if (_jobs[j.key] == j) _jobs.remove(j.key);
    _pending.remove(j);
    if (!j.result.isCompleted) j.result.completeError(RenderCancelled());
    return j.running ?? Future.value();
  }

  /// Keeps only the jobs for [keys]: the others are cancelled (the future
  /// completes once their engines have stopped and their files are gone) and
  /// finished ones nobody holds are deleted.
  Future<void> retain(Set<String> keys) => Future.wait([
    for (final j in List.of(_jobs.values))
      if (!keys.contains(j.key))
        if (j.track == null) _cancel(j) else if (j.refs == 0) _discard(j),
  ]);

  /// One more user of a finished file (no-op for an unknown or deleted one).
  void hold(File file) => _byFile[file.path]?.refs++;

  /// A user is done; the last one deletes the file.
  Future<void> release(File file) async {
    final j = _byFile[file.path];
    if (j == null) return;
    if (--j.refs <= 0) await _discard(j);
  }

  Future<void> _discard(_Job j) async {
    if (_jobs[j.key] == j) _jobs.remove(j.key);
    _byFile.remove(j.out.path);
    await _sweepJob(j);
  }

  Future<void> _sweepJob(_Job j) =>
      _deleteWhere((f) => p.basename(f).startsWith('${j.stem}.'));

  /// Deletes leftovers (a crashed run, a path whose delete failed earlier).
  Future<void> sweep() => _deleteWhere((_) => true);

  Future<void> _deleteWhere(bool Function(String path) test) async {
    if (!dir.existsSync()) return;
    for (final e in dir.listSync()) {
      if (e is! File || !test(e.path)) continue;
      try {
        await e.delete();
      } on FileSystemException catch (_) {
        // Windows open handle or a read-only dir: stays until sweep/close.
      }
    }
  }

  /// Cancels every job, waits for the engines to stop, empties [dir]. The
  /// cache serves nothing afterwards.
  Future<void> close() async {
    _closed = true;
    await Future.wait([
      for (final j in List.of(_jobs.values))
        if (j.track == null) _cancel(j),
    ]);
    _jobs.clear();
    _byFile.clear();
    await sweep();
  }

  /// The input the local player would play, without re-resolving the source
  /// (permanent download -> rolling cache -> stream): a file path, an http(s)
  /// URL, or null (live, `timeOffset` streams, HLS/DASH, clips, other
  /// sources: never rendered). A rolling-cache song counts as complete only
  /// once its final file exists (the `.part` is renamed on completion); a
  /// follower uses its leader's.
  static Future<String?> renderInputOf(IndexedAudioSource source) async {
    final tag = source.tag;
    if (source.positionOffset > Duration.zero ||
        (tag is MediaItem && isRadioItem(tag))) {
      return null;
    }
    switch (source) {
      case HlsAudioSource():
      case DashAudioSource():
        return null;
      case UriAudioSource(:final uri):
        if (uri.scheme == 'file') return File.fromUri(uri).path;
        final web = uri.scheme == 'http' || uri.scheme == 'https';
        return web && !uri.path.toLowerCase().endsWith('.m3u8')
            ? uri.toString()
            : null;
      case LockCachingAudioSource():
        return await _rolling(source);
      case LockCacheFollowerSource(:final leader):
        return await _rolling(leader);
      default:
        return null;
    }
  }

  static Future<String> _rolling(LockCachingAudioSource s) async {
    final file = await s.cacheFile;
    return file.existsSync() ? file.path : s.uri.toString();
  }
}
