// ignore_for_file: experimental_member_use
// #1702: after the streaming quality changes, the next-song download must use
// the file of the queued song, not any writer registered for the song id.
import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import 'navis_audio_handler_navigation_harness.dart';

/// One URL and one cache file per streaming format, as the real resolver does.
class _Quality extends GatedSourceResolver {
  _Quality(super.delegate, this.root, this.port);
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
    return ResolvedPlaybackSource.lockCachedStream(
      songId: song.id,
      lockCachingStreamUri: uri,
      lockCachingAudioSource: LockCachingAudioSource(uri, cacheFile: file),
      cachedFilePath: file.path,
      metadata: const ResolvedPlaybackMetadata(isTranscoded: true),
    );
  }
}

typedef _Fixture = ({
  NavisAudioHandler handler,
  ControllableAudioPlayer player,
  _Quality quality,
  Directory directory,
  List<String> requests,
});

/// A server that records `id:format` and never ends the [hold] ones.
Future<_Fixture> _fixture({Set<String> hold = const {}}) async {
  final previousHttp = HttpOverrides.current;
  HttpOverrides.global = null;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final release = Completer<void>();
  final requests = <String>[];
  server.listen((request) async {
    final query = request.uri.queryParameters;
    final key = '${query['id']}:${query['format']}';
    requests.add(key);
    try {
      request.response
        ..bufferOutput = false
        ..contentLength = 8192
        ..add(List<int>.filled(4096, 1));
      await request.response.flush();
      if (hold.contains(key)) await release.future;
      request.response.add(List<int>.filled(4096, 1));
      await request.response.close();
    } on Object {
      // Cancelled transfers.
    }
  });
  final directory = await Directory.systemTemp.createTemp('navis-1702-');
  late _Quality quality;
  final (handler, player, database) = await createHandler(
    directory,
    12,
    desktopRuntimeOverride: false,
    cacheSongs: false,
    wrapResolver: (d) => quality = _Quality(d, directory, server.port),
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
      expect(old.isDownloading, isFalse);
      expect(f.writerAt(1).isDownloading, isTrue);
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
}
