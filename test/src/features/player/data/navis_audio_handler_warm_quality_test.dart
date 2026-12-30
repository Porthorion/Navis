// ignore_for_file: experimental_member_use
// #1702: after the streaming quality changes, the next-song download must use
// the file of the queued song, not any writer registered for the song id.
import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/cache/data/rolling_cache_sidecar_downloader.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import 'navis_audio_handler_navigation_harness.dart';

/// One URL and one cache file per streaming format, as the real resolver does.
class _Quality extends GatedSourceResolver {
  _Quality(super.delegate, this.root, this.port, {this.desktop = false});
  final bool desktop;
  final Directory root;
  final int port;
  String format = 'opus';

  /// Songs with a permanent download: the resolver prefers the file.
  final downloaded = <String>{};

  /// Holds the next resolve of this song, so the queue keeps filling.
  String? held;
  final filling = Completer<void>();

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    if (song.id == held) await filling.future;
    final chosen = format;
    if (downloaded.contains(song.id)) {
      final file = File('${root.path}/${song.id}.download')
        ..writeAsStringSync('x');
      return ResolvedPlaybackSource.file(
        songId: song.id,
        uri: file.uri,
        cachedFilePath: file.path,
        metadata: const ResolvedPlaybackMetadata(isTranscoded: false),
      );
    }
    final uri = Uri.parse(
      'http://127.0.0.1:$port/stream?id=${song.id}&format=$chosen',
    );
    final file = File('${root.path}/${song.id}.$chosen');
    if (desktop) {
      return ResolvedPlaybackSource.directStream(
        songId: song.id,
        uri: uri,
        sidecarCacheFilePath: file.path,
        metadata: const ResolvedPlaybackMetadata(isTranscoded: true),
      );
    }
    return ResolvedPlaybackSource.lockCachedStream(
      songId: song.id,
      lockCachingStreamUri: uri,
      lockCachingAudioSource: LockCachingAudioSource(uri, cacheFile: file),
      cachedFilePath: file.path,
      metadata: const ResolvedPlaybackMetadata(isTranscoded: true),
    );
  }
}

int _byteOf(String format) => format == 'opus' ? 1 : 2;

typedef _Fixture = ({
  NavisAudioHandler handler,
  ControllableAudioPlayer player,
  _Quality quality,
  Directory directory,
  List<String> requests,
  RollingCacheSidecarDownloader sidecar,
});

/// A server that records `id:format`, never ends the [hold] ones and fails the
/// [fail] ones. The body names the format, see [_byteOf].
Future<_Fixture> _fixture({
  Set<String> hold = const {},
  Set<String> fail = const {},
  bool desktop = false,
  // Requests the server never answers, not even with headers.
  Set<String> stall = const {},
  bool Function()? prefetchAllowed,
  // Position ticks, which re-run the warm after a mode change.
  bool ticks = false,
}) async {
  final previousHttp = HttpOverrides.current;
  HttpOverrides.global = null;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final release = Completer<void>();
  final requests = <String>[];
  server.listen((request) async {
    final query = request.uri.queryParameters;
    final key = '${query['id']}:${query['format']}';
    requests.add(key);
    final byte = _byteOf(query['format']!);
    try {
      if (stall.contains(key)) await release.future;
      if (fail.contains(key)) {
        request.response.statusCode = 500;
        await request.response.close();
        return;
      }
      request.response
        ..bufferOutput = false
        ..contentLength = 8192
        ..add(List<int>.filled(4096, byte));
      await request.response.flush();
      if (hold.contains(key)) await release.future;
      request.response.add(List<int>.filled(4096, byte));
      await request.response.close();
    } on Object {
      // Cancelled transfers.
    }
  });
  final directory = await Directory.systemTemp.createTemp('navis-1702-');
  late _Quality quality;
  final sidecar = RollingCacheSidecarDownloader();
  final (handler, player, database) = await createHandler(
    directory,
    12,
    desktopRuntimeOverride: desktop,
    sidecarDownloader: sidecar,
    positionStreams: ticks,
    cacheSongs: false,
    readNextSongPrefetchAllowed: prefetchAllowed,
    wrapResolver: (d) =>
        quality = _Quality(d, directory, server.port, desktop: desktop),
  );
  addTearDown(() async {
    await handler.disposeHandler();
    release.complete();
    await database.close();
    await server.close(force: true);
    await directory.delete(recursive: true);
    HttpOverrides.global = previousHttp;
  });
  return (
    handler: handler,
    player: player,
    quality: quality,
    directory: directory,
    requests: requests,
    sidecar: sidecar,
  );
}

extension on _Fixture {
  /// The current song counts as on disk, which opens the next-song warm.
  void onDisk(String id, String format) =>
      File('${directory.path}/$id.$format').writeAsStringSync('x');

  Future<void> play(List<int> songs, {int start = 0}) async {
    await handler.replaceQueue(
      [for (final n in songs) 'song-$n'],
      startIndex: start,
      expandMatchFlows: false,
    );
    await settleQueue(handler);
  }

  LockCachingAudioSource writerAt(int index) =>
      player.sequence[index] as LockCachingAudioSource;

  /// Time for a wrong request to reach the server.
  Future<void> quiet() =>
      Future<void>.delayed(const Duration(milliseconds: 200));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => AudioServicePlatform.instance = NoOpAudioService());

  for (final (first, second) in [('opus', 'mp3'), ('mp3', 'opus')]) {
    for (final clear in [true, false]) {
      test('the next song is fetched in the new format, $first to $second, '
          'clear=$clear', () async {
        final f = await _fixture();
        f.quality.format = first;
        f.onDisk('song-2', first);
        f.onDisk('song-5', second);
        await f.play([for (var i = 0; i < 12; i++) i], start: 2);
        await until(
          () => File('${f.directory.path}/song-3.$first').existsSync(),
        );
        if (clear) await f.handler.clearQueue();
        f.quality.format = second;
        f.requests.clear();
        await f.play([for (var i = 0; i < 12; i++) i], start: 5);
        await until(() => f.requests.isNotEmpty);
        await f.quiet();
        expect(f.requests, ['song-6:$second']);
      });
    }
  }

  test('a finished warm does not stand for the same pair in a new '
      'format', () async {
    final f = await _fixture();
    f.onDisk('song-0', 'opus');
    f.onDisk('song-0', 'mp3');
    await f.play([0, 1]);
    await until(() => File('${f.directory.path}/song-1.opus').existsSync());
    f.quality.format = 'mp3';
    await f.play([0, 1]);
    await until(
      () => f.requests.contains('song-1:mp3'),
      reason: '${f.requests}',
    );
  });

  for (final filling in [false, true]) {
    test('a warm running when the format changes is replaced, '
        'queue filling=$filling', () async {
      final f = await _fixture(hold: {'song-1:opus', 'song-1:mp3'});
      f.onDisk('song-0', 'opus');
      f.onDisk('song-0', 'mp3');
      await f.play([0, 1]);
      await until(() => f.requests.contains('song-1:opus'));
      final old = f.writerAt(1);
      f.quality.format = 'mp3';
      if (filling) f.quality.held = 'song-1';
      final replaced = f.handler.replaceQueue(
        ['song-0', 'song-1'],
        startIndex: 0,
        expandMatchFlows: false,
      );
      if (filling) {
        await f.quiet();
        expect(f.requests, ['song-1:opus'], reason: 'nothing listed yet');
        f.quality.filling.complete();
      }
      await replaced;
      await settleQueue(f.handler);
      await until(
        () => f.requests.contains('song-1:mp3'),
        reason: '${f.requests}',
      );
      // The old download is cancelled without waiting for it.
      await until(() => !old.isDownloading, reason: 'old still downloading');
      await until(() => f.writerAt(1).isDownloading, reason: 'new not running');
      expect(f.handler.debugLockCacheWarmSongId, 'song-1');
    });
  }

  test('a next song not listed yet is not fetched in the old format', () async {
    final f = await _fixture();
    await f.play([0, 1, 2]);
    f.quality
      ..format = 'mp3'
      ..held = 'song-2';
    f.onDisk('song-1', 'mp3');
    final replaced = f.handler.replaceQueue(
      ['song-1', 'song-2'],
      startIndex: 0,
      expandMatchFlows: false,
    );
    await f.quiet();
    expect(f.requests, isEmpty);
    f.quality.filling.complete();
    await replaced;
    await settleQueue(f.handler);
    await until(() => f.requests.isNotEmpty);
    await f.quiet();
    expect(f.requests, ['song-2:mp3']);
  });

  test(
    'a downloaded next song is not streamed by a writer left over',
    () async {
      final f = await _fixture();
      await f.play([0, 1, 2]);
      f.quality.downloaded.add('song-2');
      f.onDisk('song-1', 'opus');
      await f.play([1, 2]);
      await f.quiet();
      expect(f.requests, isEmpty);
    },
  );

  test(
    'a song queued twice is warmed in the quality that plays next',
    () async {
      final f = await _fixture(hold: {'song-1:mp3'});
      f.onDisk('song-0', 'opus');
      await f.play([1, 0], start: 1);
      f.quality.format = 'mp3';
      await f.handler.addToQueue(['song-1']);
      await settleQueue(f.handler);
      await until(() => f.requests.isNotEmpty);
      final warm = f.writerAt(2);
      // Another queue edit: the running warm is still the one in charge.
      await f.handler.addToQueue(['song-2']);
      await settleQueue(f.handler);
      await f.quiet();
      expect(f.requests, ['song-1:mp3']);
      expect(f.handler.debugLockCacheWarmSongId, 'song-1');
      expect(warm.isDownloading, isTrue);
      // No longer next: that download is the one cancelled.
      await f.handler.playNext(['song-3']);
      await settleQueue(f.handler);
      await until(() => !warm.isDownloading);
    },
  );

  test('cancelling a warm leaves the same song in another quality '
      'alone', () async {
    final f = await _fixture(hold: {'song-1:opus', 'song-1:mp3'});
    f.onDisk('song-0', 'opus');
    await f.play([0, 1]);
    await until(() => f.requests.contains('song-1:opus'));
    final warm = f.writerAt(1);
    f.quality.format = 'mp3';
    await f.handler.addToQueue(['song-1']);
    await settleQueue(f.handler);
    // The player prepares the later entry, two songs ahead.
    final later = f.writerAt(2);
    unawaited(later.prefetch().catchError((Object _) {}));
    await until(() => f.requests.contains('song-1:mp3'));
    await f.handler.playNext(['song-2']);
    await settleQueue(f.handler);
    await until(() => !warm.isDownloading);
    await f.quiet();
    expect(later.isDownloading, isTrue);
  });

  test('a song complete in the old format is not complete in the new '
      'one', () async {
    final f = await _fixture(hold: {'song-0:mp3'});
    await f.play([0, 1]);
    await f.writerAt(0).prefetch();
    await until(() => f.handler.debugLockCacheCompleted('song-0'));
    await until(() => File('${f.directory.path}/song-1.opus').existsSync());
    f.quality.format = 'mp3';
    f.requests.clear();
    await f.play([0, 1]);
    // The player loads the current song.
    unawaited(f.writerAt(0).prefetch().catchError((Object _) {}));
    await until(() => f.requests.contains('song-0:mp3'));
    await f.quiet();
    expect(f.handler.debugLockCacheCompleted('song-0'), isFalse);
    expect(f.requests, ['song-0:mp3'], reason: 'the next song must wait');
  });

  group('desktop', () {
    test('the URL and the file come from the same queue entry', () async {
      final f = await _fixture(desktop: true);
      f.onDisk('song-0', 'opus');
      f.onDisk('song-2', 'opus');
      await f.play([0, 2, 1]);
      f.quality.format = 'mp3';
      await f.handler.addToQueue(['song-1']);
      await settleQueue(f.handler);
      f.requests.clear();
      await f.handler.skipToNext();
      await settleQueue(f.handler);
      final file = File('${f.directory.path}/song-1.opus');
      await until(file.existsSync, reason: '${f.requests}');
      expect(f.requests, ['song-1:opus']);
      expect(file.readAsBytesSync().toSet(), {_byteOf('opus')});
    });

    test('a running warm in the old format is replaced', () async {
      final f = await _fixture(desktop: true, hold: {'song-1:opus'});
      f.onDisk('song-0', 'opus');
      f.onDisk('song-0', 'mp3');
      await f.play([0, 1]);
      await until(() => f.requests.contains('song-1:opus'));
      f.quality.format = 'mp3';
      await f.play([0, 1]);
      final file = File('${f.directory.path}/song-1.mp3');
      await until(file.existsSync, reason: '${f.requests}');
      expect(file.readAsBytesSync().toSet(), {_byteOf('mp3')});
    });

    test('a finished warm does not stand for the new format', () async {
      final f = await _fixture(desktop: true);
      f.onDisk('song-0', 'opus');
      f.onDisk('song-0', 'mp3');
      await f.play([0, 1]);
      await until(() => File('${f.directory.path}/song-1.opus').existsSync());
      f.quality.format = 'mp3';
      await f.play([0, 1]);
      await until(
        () => File('${f.directory.path}/song-1.mp3').existsSync(),
        reason: '${f.requests}',
      );
    });
  });

  test('a warm of the song that becomes current in another format is '
      'stopped', () async {
    final f = await _fixture(hold: {'song-1:opus', 'song-1:mp3'});
    f.onDisk('song-0', 'opus');
    await f.play([0, 1]);
    await until(() => f.requests.contains('song-1:opus'));
    final old = f.writerAt(1);
    f.quality.format = 'mp3';
    await f.play([1, 2]);
    await until(() => !old.isDownloading);
  });

  test('a warm started by play next is remembered', () async {
    final f = await _fixture(hold: {'song-3:opus'});
    f.onDisk('song-0', 'opus');
    f.onDisk('song-1', 'opus');
    await f.play([0, 1]);
    await f.handler.playNext(['song-3']);
    await settleQueue(f.handler);
    await until(() => f.requests.contains('song-3:opus'));
    await f.quiet();
    expect(f.handler.debugLockCacheWarmSongId, 'song-3');
  });

  test('no progress of another quality\'s file is shown for the current '
      'song', () async {
    final f = await _fixture(hold: {'song-0:opus'});
    await f.play([0, 1]);
    // The player loads the current song in the old quality: half arrives.
    unawaited(f.writerAt(0).prefetch().catchError((Object _) {}));
    await until(
      () =>
          f.handler.collectPlaybackDiagnostics()['cachedPlayableSource'] ==
          'progress',
    );
    f.quality.format = 'mp3';
    await f.play([0, 1]);
    await f.quiet();
    expect(
      f.handler.collectPlaybackDiagnostics()['cachedPlayableSource'],
      'none',
    );
  });

  test('two edits in a row leave one warm running', () async {
    final f = await _fixture(hold: {'song-3:opus', 'song-4:opus'});
    f.onDisk('song-0', 'opus');
    f.onDisk('song-1', 'opus');
    await f.play([0, 1]);
    await f.handler.playNext(['song-3']);
    final first = f.writerAt(1);
    await f.handler.playNext(['song-4']);
    await settleQueue(f.handler);
    await until(() => f.requests.contains('song-4:opus'));
    await f.quiet();
    expect(first.isDownloading, isFalse);
    expect(f.writerAt(1).isDownloading, isTrue);
  });

  test('a cancelled warm that ends late does not drop the newer one', () async {
    final f = await _fixture(stall: {'song-1:opus', 'song-3:opus'});
    f.onDisk('song-0', 'opus');
    await f.play([0, 1]);
    await until(() => f.requests.contains('song-1:opus'));
    final edits = [
      f.handler.playNext(['song-3']),
      f.handler.removeQueueItemAt(1),
    ];
    await Future.wait(edits);
    await settleQueue(f.handler);
    await f.quiet();
    expect(f.handler.debugLockCacheWarmSongId, 'song-1');
    expect(f.writerAt(1).isDownloading, isTrue);
  });

  test('two edits at once leave one download running', () async {
    final f = await _fixture(hold: {'song-3:opus', 'song-4:opus'});
    f.onDisk('song-0', 'opus');
    f.onDisk('song-1', 'opus');
    await f.play([0, 1]);
    await Future.wait([
      f.handler.playNext(['song-3']),
      f.handler.playNext(['song-4']),
    ]);
    await settleQueue(f.handler);
    await until(() => f.requests.contains('song-4:opus'));
    await f.quiet();
    expect([
      for (final source in f.player.sequence)
        if ((source as LockCachingAudioSource).isDownloading) source,
    ], hasLength(1));
  });

  for (final desktop in [false, true]) {
    final platform = desktop ? 'desktop' : 'Android';

    test('$platform: a failed warm does not delay the new format', () async {
      final f = await _fixture(desktop: desktop, fail: {'song-1:opus'});
      f.onDisk('song-0', 'opus');
      f.onDisk('song-0', 'mp3');
      await f.play([0, 1]);
      await until(() => f.requests.contains('song-1:opus'));
      await f.quiet();
      f.quality.format = 'mp3';
      await f.play([0, 1]);
      await until(
        () => f.requests.contains('song-1:mp3'),
        reason: '${f.requests}',
      );
    });

    test('$platform: a failed file still waits under another current '
        'song', () async {
      final f = await _fixture(desktop: desktop, fail: {'song-1:opus'});
      f.onDisk('song-0', 'opus');
      f.onDisk('song-2', 'opus');
      await f.play([0, 1]);
      await until(() => f.requests.contains('song-1:opus'));
      await f.quiet();
      f.requests.clear();
      await f.play([2, 1]);
      await f.quiet();
      expect(f.requests, isEmpty);
    });

    test('$platform: shuffle warms the song that plays next', () async {
      final f = await _fixture(desktop: desktop, hold: {'song-1:opus'});
      f.onDisk('song-0', 'opus');
      await f.play([0, 1, 2, 3, 4, 5]);
      await until(() => f.requests.contains('song-1:opus'));
      final old = desktop ? null : f.writerAt(1);
      await f.handler.setShuffleMode(AudioServiceShuffleMode.all);
      await settleQueue(f.handler);
      final next = f.handler.queue.value[1].id;
      expect(next, isNot('song-1'), reason: 'the shuffle must move it');
      await until(
        () => f.requests.contains('$next:opus'),
        reason: '${f.requests}',
      );
      if (desktop) {
        expect(f.sidecar.activeSongId, isNot('song-1'));
      } else {
        await until(() => !old!.isDownloading);
      }
    });

    for (final mode in [
      AudioServiceRepeatMode.one,
      AudioServiceRepeatMode.all,
    ]) {
      for (final length in [1, 2]) {
        test('$platform: repeat ${mode.name} with $length songs', () async {
          final f = await _fixture(desktop: desktop, ticks: true);
          // Start on the last song, so Repeat All has to wrap.
          f.onDisk('song-${length - 1}', 'opus');
          await f.play([for (var i = 0; i < length; i++) i], start: length - 1);
          await f.handler.setRepeatMode(mode);
          await settleQueue(f.handler);
          // Playing, so the position moves and re-runs the warm.
          f.player.simulateProgress = true;
          unawaited(f.handler.play());
          final expected = [
            if (mode == AudioServiceRepeatMode.all && length == 2)
              'song-0:opus',
          ];
          if (expected.isNotEmpty) await until(() => f.requests.isNotEmpty);
          await f.quiet();
          expect(f.requests, expected);
        });
      }
    }

    test('$platform: no warm while prefetch is not allowed', () async {
      var allowed = false;
      final f = await _fixture(
        desktop: desktop,
        prefetchAllowed: () => allowed,
      );
      f.onDisk('song-0', 'opus');
      await f.play([0, 1]);
      await f.quiet();
      expect(f.requests, isEmpty);
    });

    test('$platform: Clear stops the warm', () async {
      final f = await _fixture(desktop: desktop, hold: {'song-1:opus'});
      f.onDisk('song-0', 'opus');
      await f.play([0, 1]);
      await until(() => f.requests.contains('song-1:opus'));
      final warm = desktop ? null : f.writerAt(1);
      await f.handler.clearQueue();
      await f.quiet();
      if (warm != null) expect(warm.isDownloading, isFalse);
      expect(f.handler.debugLockCacheWarmSongId, isNull);
      expect(f.sidecar.activeSongId, isNull);
      expect(f.requests, ['song-1:opus']);
    });

    test('$platform: a server change stops the warm', () async {
      final f = await _fixture(desktop: desktop, hold: {'song-1:opus'});
      f.onDisk('song-0', 'opus');
      await f.play([0, 1]);
      await until(() => f.requests.contains('song-1:opus'));
      final warm = desktop ? null : f.writerAt(1);
      // What sign-out and a server switch call; the next session builds a new
      // handler, so no remembered URL or writer survives.
      await f.handler.resetSession();
      await f.handler.disposeHandler();
      await f.quiet();
      expect(f.sidecar.activeSongId, isNull);
      if (warm != null) expect(warm.isDownloading, isFalse);
      expect(f.requests, ['song-1:opus']);
    });
  }
}
