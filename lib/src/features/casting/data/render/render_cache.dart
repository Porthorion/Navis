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

/// The engine: [renderTrack] (desktop) or `androidRenderTrack` in the app, a
/// fake in tests.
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
  bool urgent = false;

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
  }) {
    _open.add(dir.path);
  }

  /// A session cache's dir is `<root>/session-…`.
  static const sessionPrefix = 'session-';

  /// The dirs of caches not closed yet in this process: a stale sweep never
  /// touches them.
  static final _open = <String>{};
  static var _sessions = 0;

  /// A cache in a dir of its own under [root], so one session's sweep or late
  /// close can never touch another's files.
  static RenderCache session(
    Directory root, {
    RenderFn render = renderTrack,
    Future<int?> Function(String directory) freeBytes =
        downloadStorageFreeBytes,
  }) => RenderCache(
    dir: Directory(
      p.join(
        root.path,
        '$sessionPrefix${DateTime.now().microsecondsSinceEpoch}-${_sessions++}',
      ),
    ),
    render: render,
    freeBytes: freeBytes,
  );

  bool get _isSession => p.basename(dir.path).startsWith(sessionPrefix);

  final Directory dir;
  final RenderFn render;
  final Future<int?> Function(String directory) freeBytes;

  final _jobs = <String, _Job>{}; // pending, running and finished-with-file
  final _pending = <_Job>[];
  final _active = <_Job>{};
  final _byFile = <String, _Job>{};
  var _ids = 0;
  var _closed = false;

  /// Above this a non-urgent job runs alone (never two long jobs at once).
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

  /// The job for this render, or null when it is not admitted: live, duration
  /// unknown, more than stereo, `est >= 2^31 - 1`, speed <= 0, no free space
  /// for the copy window (`2 x est`: the ao=pcm file plus the canonical copy)
  /// + 1 GB + that of the jobs not finished yet (unknown capacity allows:
  /// write errors still end in [RenderFailed]), or the cache is closed. The
  /// space check and the registration are one synchronous step after the
  /// probe, so concurrent calls cannot both claim the same room. A job whose
  /// key is already running or finished is shared (no new space needed).
  /// [urgent] (the track being heard) never waits for the serialization: a
  /// job above [largeBytes] holds back only non-urgent ones, and a non-urgent
  /// pending job becomes urgent when asked for again. The result is
  /// [RenderCancelled] or [RenderFailed] on failure; nothing is left on disk
  /// then.
  Future<({String key, Future<RenderedTrack> result})?> job({
    required String songId,
    required String input,
    required RenderSpec spec,
    required Duration? duration,
    int sampleRate = 0,
    int? channels,
    bool live = false,
    bool urgent = false,
  }) async {
    if (live ||
        duration == null ||
        duration <= Duration.zero ||
        spec.speed <= 0 ||
        (channels ?? 0) > 2) {
      return null;
    }
    final est = estimateBytes(duration, spec.speed);
    if (est >= _maxBytes) return null;
    try {
      await dir.create(recursive: true);
    } on FileSystemException catch (_) {
      // The job itself ends in RenderFailed.
    }
    final free = await freeBytes(dir.path);
    if (_closed) return null;
    final key = keyOf(
      songId: songId,
      input: input,
      spec: spec,
      sampleRate: sampleRate,
    );
    var j = _jobs[key];
    if (j == null) {
      final unfinished = _jobs.values
          .where((j) => j.track == null)
          .fold<int>(0, (sum, j) => sum + 2 * j.est);
      if (free != null && free < 2 * est + _reserveBytes + unfinished) {
        return null;
      }
      j = _jobs[key] = _Job(key, _freshFile(key), input, spec, duration, est);
      j.result.future.ignore();
      _pending.add(j);
    }
    if (urgent) j.urgent = true;
    _pump();
    return (key: key, result: j.result.future);
  }

  /// A path no earlier job or session used: a leftover whose delete failed
  /// (Windows open handle) is never reused.
  File _freshFile(String key) {
    File f;
    do {
      f = File(p.join(dir.path, '$key-${_ids++}.wav'));
    } while (f.existsSync() ||
        File('${f.path}.part').existsSync() ||
        File('${f.path}.tmp').existsSync());
    return f;
  }

  void _pump() {
    for (final j in List.of(_pending)) {
      final alone =
          !j.urgent &&
          (j.est > largeBytes || _active.any((a) => a.est > largeBytes));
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

  /// One more user of a finished file. False when it is gone (released to 0,
  /// deleted or unknown): the caller renders again or plays the original.
  bool hold(File file) {
    final j = _byFile[file.path];
    if (j == null) return false;
    j.refs++;
    return true;
  }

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

  /// Deletes the session dirs earlier (crashed) runs left next to this one,
  /// never a cache still open or closing in this process.
  Future<void> sweepStale() async {
    if (!_isSession) return;
    List<FileSystemEntity> entries;
    try {
      entries = dir.parent.listSync();
    } on FileSystemException catch (_) {
      return;
    }
    for (final e in entries) {
      if (e is! Directory ||
          !p.basename(e.path).startsWith(sessionPrefix) ||
          _open.contains(e.path)) {
        continue;
      }
      try {
        await e.delete(recursive: true);
      } on FileSystemException catch (_) {
        // In use or read-only: the next session retries.
      }
    }
  }

  Future<void> _deleteWhere(bool Function(String path) test) async {
    List<FileSystemEntity> entries;
    try {
      entries = dir.listSync();
    } on FileSystemException catch (_) {
      return; // the dir vanished: nothing left to delete
    }
    for (final e in entries) {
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
    // _active too: retain() already dropped its cancelled jobs from _jobs
    // while their engines still unwind.
    await Future.wait([
      for (final j in {..._jobs.values, ..._active}) _cancel(j),
    ]);
    _jobs.clear();
    _byFile.clear();
    await sweep();
    if (_isSession) {
      try {
        await dir.delete();
      } on FileSystemException catch (_) {
        // A file stays (Windows open handle): the next sweepStale takes it.
      }
    }
    _open.remove(dir.path);
  }

  /// The input the local player would play, without re-resolving the source
  /// (permanent download -> rolling cache -> stream): a file path, a `content:`
  /// or http(s) URL, or null (live, `timeOffset` streams, HLS/DASH, clips, other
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
        // Android SAF downloads; only the Android engine opens them.
        if (uri.scheme == 'content') return uri.toString();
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
