import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/player/data/lock_cache_follower_source.dart';
import 'package:navis/src/features/player/data/seek_preview_request.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;
import 'package:path/path.dart' as p;
import 'package:mocktail/mocktail.dart';

import 'ogg_opus_splicer_test.dart' show cutAfter;

class _StalledConnection extends Fake implements HttpClient {
  bool closed = false;
  @override
  set connectionTimeout(Duration? value) {}
  @override
  Future<HttpClientRequest> getUrl(Uri uri) =>
      Completer<HttpClientRequest>().future;
  @override
  void close({bool force = false}) {
    closed = force;
  }
}

class _ProxyPlatform extends platform.JustAudioPlatform {
  late _ProxyPlayer player;

  @override
  Future<platform.AudioPlayerPlatform> init(
    platform.InitRequest request,
  ) async => player = _ProxyPlayer(request.id);

  @override
  Future<platform.DisposeAllPlayersResponse> disposeAllPlayers(
    platform.DisposeAllPlayersRequest request,
  ) async => platform.DisposeAllPlayersResponse();

  @override
  Future<platform.DisposePlayerResponse> disposePlayer(
    platform.DisposePlayerRequest request,
  ) async {
    await player.events.close();
    return platform.DisposePlayerResponse();
  }
}

class _ProxyPlayer extends platform.AudioPlayerPlatform {
  new(super.id);

  final events = StreamController<platform.PlaybackEventMessage>.broadcast();
  late Uri proxyUri;
  List<Uri> childUris = [];
  Duration? loadedPosition;

  /// While set, [concatenatingRemoveRange] waits for it to complete.
  Completer<void>? removeGate;

  @override
  Stream<platform.PlaybackEventMessage> get playbackEventMessageStream =>
      events.stream;

  @override
  Future<platform.LoadResponse> load(platform.LoadRequest request) async {
    loadedPosition = request.initialPosition;
    final playlist =
        request.audioSourceMessage as platform.ConcatenatingAudioSourceMessage;
    platform.AudioSourceMessage first = playlist;
    while (first is platform.ConcatenatingAudioSourceMessage) {
      first = first.children.first;
    }
    proxyUri = Uri.parse((first as platform.ProgressiveAudioSourceMessage).uri);
    childUris = [];
    void collect(platform.AudioSourceMessage m) {
      if (m is platform.ConcatenatingAudioSourceMessage) {
        m.children.forEach(collect);
      } else {
        childUris.add(
          Uri.parse((m as platform.ProgressiveAudioSourceMessage).uri),
        );
      }
    }

    collect(playlist);
    events.add(
      platform.PlaybackEventMessage(
        processingState: platform.ProcessingStateMessage.ready,
        updateTime: DateTime.now(),
        updatePosition: Duration.zero,
        bufferedPosition: Duration.zero,
        duration: null,
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
    return platform.LoadResponse(duration: null);
  }

  @override
  Future<platform.ConcatenatingInsertAllResponse> concatenatingInsertAll(
    platform.ConcatenatingInsertAllRequest request,
  ) async {
    childUris.addAll([
      for (final child in request.children)
        Uri.parse((child as platform.ProgressiveAudioSourceMessage).uri),
    ]);
    return platform.ConcatenatingInsertAllResponse();
  }

  @override
  Future<platform.ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    platform.ConcatenatingRemoveRangeRequest request,
  ) async {
    await removeGate?.future;
    return platform.ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<platform.SetVolumeResponse> setVolume(
    platform.SetVolumeRequest request,
  ) async => platform.SetVolumeResponse();

  @override
  Future<platform.SetSpeedResponse> setSpeed(
    platform.SetSpeedRequest request,
  ) async => platform.SetSpeedResponse();

  @override
  Future<platform.SetLoopModeResponse> setLoopMode(
    platform.SetLoopModeRequest request,
  ) async => platform.SetLoopModeResponse();

  @override
  Future<platform.SetShuffleModeResponse> setShuffleMode(
    platform.SetShuffleModeRequest request,
  ) async => platform.SetShuffleModeResponse();
}

// ignore: experimental_member_use, reason: exercises the public stream proxy contract.
class _ResponseSource extends StreamAudioSource {
  new(this.response);

  // ignore: experimental_member_use, reason: fixtures exercise the intended stream response API.
  final StreamAudioResponse response;

  @override
  // ignore: experimental_member_use, reason: fixtures exercise the intended stream response API.
  Future<StreamAudioResponse> request([int? start, int? end]) async => response;
}

enum _OriginFailure { disconnect, stall }

/// Serves [body] slowly, optionally interrupting its first response,
/// and counts the downloads it starts.
Future<(HttpServer, List<int>)> _serve(
  List<int> body, {
  required bool ranges,
  _OriginFailure? firstFailure,
  _OriginFailure? rangeFailure,
  bool knownLength = false,
  List<int>? closedRanges,
  bool rangeHeadersPending = false,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final downloads = <int>[];
  var rangeRequests = 0;
  server.listen((request) async {
    downloads.add(downloads.length);
    final response = request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType('audio', 'mpeg');
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final start = range == null
        ? 0
        : int.parse(range.split('=')[1].split('-')[0]);
    final endText = range?.split('-')[1];
    final end = endText == null || endText.isEmpty
        ? body.length
        : int.parse(endText) + 1;
    if (range != null) {
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-${end - 1}/${body.length}',
      );
    }
    if (range != null && closedRanges != null) {
      response.contentLength = end - start;
      final socket = await response.detachSocket(
        writeHeaders: !rangeHeadersPending,
      );
      final closed = Completer<void>();
      var disconnected = false;
      final peer = socket.listen(
        (_) {},
        onDone: () {
          disconnected = true;
          closedRanges.add(start);
          if (!closed.isCompleted) closed.complete();
        },
        onError: (Object _) {
          disconnected = true;
          closedRanges.add(start);
          if (!closed.isCompleted) closed.complete();
        },
      );
      socket.done.ignore();
      try {
        if (rangeHeadersPending || rangeFailure == _OriginFailure.stall) {
          if (!rangeHeadersPending) {
            socket.add(body.sublist(start, start + 1024));
            await socket.flush();
          }
          await closed.future;
          return;
        }
        for (
          var offset = start;
          offset < end && !disconnected;
          offset += 1024
        ) {
          socket.add(body.sublist(offset, (offset + 1024).clamp(0, end)));
          await socket.flush();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      } on Object {
        if (!disconnected) closedRanges.add(start);
      } finally {
        await peer.cancel();
        socket.destroy();
      }
      return;
    }
    final failure = range == null
        ? (downloads.length == 1 ? firstFailure : null)
        : (++rangeRequests == 1 ? rangeFailure : null);
    if (failure == null || knownLength) response.contentLength = end - start;
    response.bufferOutput = false;
    if (ranges) response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    try {
      for (var offset = start; offset < end; offset += 1024) {
        response.add(body.sublist(offset, (offset + 1024).clamp(0, end)));
        await response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (failure != null) {
          if (failure == _OriginFailure.disconnect) {
            // Expiry destroys the socket without a terminating chunk.
            response.deadline = Duration.zero;
          }
          return;
        }
      }
      await response.close();
    } on Object {
      if (range != null) closedRanges?.add(start);
      // The client went away.
    }
  });
  return (server, downloads);
}

void main() {
  final native = _ProxyPlatform();
  final previousPlatform = platform.JustAudioPlatform.instance;
  setUpAll(() => platform.JustAudioPlatform.instance = native);
  tearDownAll(() => platform.JustAudioPlatform.instance = previousPlatform);
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navis-lock-cache-');
  });
  tearDown(() => directory.delete(recursive: true));

  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 400 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(condition(), isTrue);
  }

  for (final splice in [false, true]) {
    for (final action in [
      'remove',
      'clear',
      'replace',
      if (!splice) 'dispose',
    ]) {
      test('$action retains whole-file caching, splice=$splice', () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final release = Completer<void>();
        addTearDown(() {
          if (!release.isCompleted) release.complete();
        });
        final body = List<int>.generate(32 * 1024, (i) => i % 251);
        server.listen((request) async {
          final response = request.response..bufferOutput = false;
          try {
            response.add(body.sublist(0, 1024));
            await response.flush();
            await release.future;
            response.add(body.sublist(1024));
            await response.close();
          } on Object {
            // A regression may cancel the origin before the gate is released.
          }
        });
        final uri = Uri.parse('http://127.0.0.1:${server.port}/song');
        final file = File(p.join(directory.path, 'retained.mp3'));
        // ignore: experimental_member_use, reason: verifies source-removal caching semantics.
        final source = LockCachingAudioSource(
          uri,
          cacheFile: file,
          continuationUri: splice ? (_) => uri : null,
        );
        addTearDown(source.cancelDownload);
        final other = AudioSource.uri(Uri.parse('https://example.com/other'));
        final player = AudioPlayer(
          handleAudioSessionActivation: false,
          handleInterruptions: false,
          androidApplyAudioAttributes: false,
        );
        addTearDown(player.dispose);
        await player.setAudioSources([source, other]);
        final response = await source.request();
        final bytes = <int>[];
        final errors = <Object>[];
        final done = Completer<void>();
        response.stream.listen(
          bytes.addAll,
          onError: errors.add,
          onDone: done.complete,
        );
        await until(() => source.downloadedBytes == 1024);
        switch (action) {
          case 'remove':
            await player.removeAudioSourceAt(0);
          case 'clear':
            await player.clearAudioSources();
          case 'replace':
            await player.setAudioSources([other]);
          case 'dispose':
            source.pauseDownload();
            await player.dispose();
        }
        expect(
          source.isDownloading,
          isTrue,
          reason: 'removal must retain the original whole-file download',
        );
        release.complete();
        await done.future.timeout(const Duration(seconds: 2));
        await until(() => !source.isDownloading);
        expect(errors, isEmpty);
        expect(bytes, body);
        expect(file.readAsBytesSync(), body);
      });
    }
  }

  test('dispose cancels a continuation waiting for headers', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final connecting = Completer<void>();
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    server.listen((request) async {
      if (request.uri.queryParameters.containsKey('timeOffset')) {
        connecting.complete();
        await release.future;
        return;
      }
      request.response.bufferOutput = false;
      request.response.headers.contentType = ContentType('audio', 'ogg');
      final bytes = cutAfter(100800);
      for (var at = 0; at < bytes.length; at += 1024) {
        request.response.add(
          bytes.sublist(at, (at + 1024).clamp(0, bytes.length)),
        );
        await request.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      request.response.deadline = Duration.zero;
    });
    final uri = Uri.parse('http://127.0.0.1:${server.port}/song');
    final file = File(p.join(directory.path, 'dispose.opus'));
    final events = <OggSpliceEvent>[];
    // ignore: experimental_member_use, reason: exercises dispose of the public source.
    final source = LockCachingAudioSource(
      uri,
      cacheFile: file,
      continuationUri: (seconds) =>
          uri.replace(queryParameters: {'timeOffset': '$seconds'}),
      onOggSplice: events.add,
    );
    final player = AudioPlayer(
      handleAudioSessionActivation: false,
      handleInterruptions: false,
      androidApplyAudioAttributes: false,
    );
    addTearDown(player.dispose);
    await player.setAudioSource(source).timeout(const Duration(seconds: 2));
    final response = await source.request().timeout(const Duration(seconds: 2));
    final done = response.stream.drain<void>().catchError((Object _) {});
    await connecting.future.timeout(const Duration(seconds: 2));
    await player.dispose().timeout(const Duration(seconds: 2));
    await done.timeout(const Duration(milliseconds: 500));
    await until(() => !source.isDownloading);
    expect(file.existsSync(), isFalse);
    expect(File('${file.path}.part').existsSync(), isFalse);
    expect(events, isEmpty);
  });

  test('replaced adopted previews release their owners', () async {
    final player = AudioPlayer(
      handleAudioSessionActivation: false,
      handleInterruptions: false,
      androidApplyAudioAttributes: false,
    );
    addTearDown(player.dispose);
    for (var i = 0; i < 20; i++) {
      final client = _StalledConnection();
      final source = SeekPreviewRequest(
        Uri.parse('http://fixture.invalid/offset'),
        client: client,
      ).asAudioSource();
      await player.setAudioSource(source);
      await player.setAudioSource(
        AudioSource.uri(Uri.parse('https://fixture.invalid/replaced')),
      );
      expect(client.closed, isTrue);
      expect(SeekPreviewRequest.hasOwner(source), isFalse);
      expect(SeekPreviewRequest.retryCount(source), 0);
    }
  });

  test(
    'nested removal preserves a source referenced by another playlist',
    () async {
      final client = _StalledConnection();
      final source = SeekPreviewRequest(
        Uri.parse('http://fixture.invalid/shared'),
        client: client,
      ).asAudioSource();
      final left = ConcatenatingAudioSource(children: [source]);
      final right = ConcatenatingAudioSource(children: [source]);
      final player = AudioPlayer(
        handleAudioSessionActivation: false,
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      addTearDown(player.dispose);
      await player.setAudioSources([left, right]);
      await player.setShuffleModeEnabled(true);
      await left.clear();
      expect(client.closed, isFalse);
      expect(SeekPreviewRequest.hasOwner(source), isTrue);
      expect(player.sequence, [source]);
      expect(player.shuffleIndices, [0]);
      await right.clear();
      expect(client.closed, isTrue);
      expect(SeekPreviewRequest.hasOwner(source), isFalse);
    },
  );

  Future<int> statusOf(Uri uri) async {
    final http = HttpClient();
    try {
      final response = await (await http.getUrl(uri)).close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      http.close(force: true);
    }
  }

  // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
  Future<(AudioPlayer, List<LockCachingAudioSource>)> loadedPair() async {
    final body = List<int>.filled(2048, 5);
    final (server, _) = await _serve(body, ranges: false);
    addTearDown(() => server.close(force: true));
    final sources = [
      for (final name in ['a', 'b'])
        // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
        LockCachingAudioSource(
          Uri.parse('http://127.0.0.1:${server.port}/$name'),
          cacheFile: File('${directory.path}/$name.mp3'),
        ),
    ];
    final player = AudioPlayer(
      handleAudioSessionActivation: false,
      handleInterruptions: false,
      androidApplyAudioAttributes: false,
    );
    addTearDown(player.dispose);
    await player.setAudioSources(sources);
    return (player, sources);
  }

  test(
    'a removed source is served until the platform edit completes',
    () async {
      final (player, [a, b]) = await loadedPair();
      final removedUri = native.player.childUris[0];
      expect(await statusOf(removedUri), HttpStatus.ok);
      final gate = native.player.removeGate = Completer<void>();
      final removal = player.removeAudioSourceAt(0);
      await until(() => player.sequence.length == 1);
      expect(await statusOf(removedUri), HttpStatus.ok);
      gate.complete();
      await removal;
      native.player.removeGate = null;
    },
  );

  test('a removed source re-added to the playlist is served again', () async {
    final (player, [a, b]) = await loadedPair();
    await player.removeAudioSourceAt(0);
    await player.addAudioSource(a);
    expect(player.sequence, [b, a]);
    expect(await statusOf(native.player.childUris.last), HttpStatus.ok);
  });

  test('a response read only after the download was published plays', () async {
    final body = List<int>.generate(2048, (i) => i % 251);
    final (server, _) = await _serve(body, ranges: false);
    addTearDown(() => server.close(force: true));
    final file = File('${directory.path}/fast.mp3');
    // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
    final source = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:${server.port}/fast'),
      cacheFile: file,
    );
    final response = await source.request();
    // The proxy listens later than the download needs for its last bytes.
    await until(() => file.existsSync() && !source.isDownloading);
    expect(await response.stream.expand((chunk) => chunk).toList(), body);
  });

  test('a partial file removed under a finishing download fails it', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    final body = List<int>.generate(2048, (i) => i % 251);
    var downloads = 0;
    server.listen((request) async {
      downloads++;
      final response = request.response..bufferOutput = false;
      try {
        response.headers.contentType = ContentType('audio', 'mpeg');
        response.add(body.sublist(0, 1024));
        await response.flush();
        await release.future;
        response.add(body.sublist(1024));
        await response.close();
      } on Object {
        // The test ends the transfer.
      }
    });
    final file = File('${directory.path}/gone.mp3');
    // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
    final source = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:${server.port}/gone'),
      cacheFile: file,
    );
    await source.prefetch();
    await until(() => source.downloadedBytes == 1024);
    // Cleanup (or a second writer's rename) takes the partial file away.
    File('${file.path}.part').deleteSync();
    release.complete();
    await until(() => !source.isDownloading);
    expect(file.existsSync(), isFalse);
    // The failed download leaves no progress behind (not "caching 99%").
    expect(source.downloadedBytes, 0);
    expect(await source.downloadProgressStream.first, 0.0);
    // The source stays usable: a later request downloads again.
    final response = await source.request();
    expect(await response.stream.expand((chunk) => chunk).toList(), body);
    await until(() => file.existsSync());
    expect(downloads, 2);
  });

  for (final prefetch in [false, true]) {
    test('a request after the completed file was deleted downloads again, '
        'prefetch=$prefetch', () async {
      final body = List<int>.generate(2048, (i) => i % 251);
      final (server, downloads) = await _serve(body, ranges: false);
      addTearDown(() => server.close(force: true));
      final file = File('${directory.path}/evicted.mp3');
      // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/evicted'),
        cacheFile: file,
      );
      final first = await source.request();
      expect(await first.stream.expand((chunk) => chunk).toList(), body);
      await until(() => file.existsSync() && !source.isDownloading);
      expect(downloads, hasLength(1));
      // Rolling-cache eviction or "clear cache" removes the finished file.
      file.deleteSync();
      if (prefetch) {
        await source.prefetch().timeout(const Duration(seconds: 3));
        await until(() => file.existsSync());
      }
      final second = await source.request().timeout(const Duration(seconds: 3));
      expect(await second.stream.expand((chunk) => chunk).toList(), body);
      await until(() => file.existsSync());
      expect(downloads, hasLength(2));
    });
  }

  group('origin HTTP error cooldown (#670)', () {
    Future<HttpServer> serveStatus(
      List<int> hits, {
      int status = HttpStatus.internalServerError,
    }) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        hits.add(hits.length);
        request.response.statusCode = status;
        await request.response.close();
      });
      return server;
    }

    // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
    LockCachingAudioSource sourceFor(
      HttpServer server,
      String name, {
      Duration cooldown = const Duration(seconds: 30),
      Duration headerTimeout = const Duration(seconds: 15),
    }) {
      // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/$name'),
        cacheFile: File('${directory.path}/$name.mp3'),
        failureCooldown: cooldown,
        headerTimeout: headerTimeout,
      );
      addTearDown(source.close);
      return source;
    }

    // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
    Future<Object?> failureOf(Future<StreamAudioResponse> request) async {
      try {
        await request;
      } on Object catch (error) {
        return error;
      }
      return null;
    }

    test(
      'a first 500 is forgotten; the second in a row is remembered',
      () async {
        final hits = <int>[];
        final source = sourceFor(await serveStatus(hits), 'dead');
        final first = await failureOf(source.request());
        expect(first.toString(), contains('HTTP Status Error: 500'));
        final second = await failureOf(source.request());
        expect(hits, hasLength(2), reason: 'the first 500 was not remembered');
        final third = await failureOf(source.request());
        expect(
          hits,
          hasLength(2),
          reason: 'the second 500 starts the cooldown',
        );
        expect(third.toString(), second.toString());
      },
    );

    test('a 404 is remembered at once', () async {
      final hits = <int>[];
      final source = sourceFor(
        await serveStatus(hits, status: HttpStatus.notFound),
        'gone',
      );
      final first = await failureOf(source.request());
      final second = await failureOf(source.request());
      expect(hits, hasLength(1));
      expect(first.toString(), contains('HTTP Status Error: 404'));
      expect(second.toString(), first.toString());
    });

    test('a single 503 followed by a 200 streams with no cooldown', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var hits = 0;
      final body = List<int>.generate(1024, (i) => i % 251);
      server.listen((request) async {
        if (++hits == 1) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
        } else {
          request.response
            ..contentLength = body.length
            ..headers.contentType = ContentType('audio', 'mpeg')
            ..add(body);
        }
        await request.response.close();
      });
      final source = sourceFor(server, 'blip');
      expect(
        (await failureOf(source.request())).toString(),
        contains('HTTP Status Error: 503'),
      );
      final response = await source.request().timeout(
        const Duration(seconds: 3),
      );
      expect(await response.stream.expand((c) => c).toList(), body);
      expect(hits, 2);
    });

    test('clearCache() resets the 5xx streak', () async {
      final hits = <int>[];
      final source = sourceFor(
        await serveStatus(hits, status: HttpStatus.serviceUnavailable),
        'reset',
      );
      await failureOf(source.request());
      await source.clearCache();
      await failureOf(source.request()); // a first 503 again: forgotten
      await failureOf(source.request());
      expect(hits, hasLength(3));
    });

    test('after the cooldown the next request asks the origin again', () async {
      final hits = <int>[];
      final source = sourceFor(
        await serveStatus(hits),
        'recover',
        cooldown: const Duration(milliseconds: 50),
      );
      await failureOf(source.request());
      await failureOf(source.request()); // second 500: remembered
      expect(hits, hasLength(2));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await failureOf(source.request());
      expect(hits, hasLength(3));
    });

    test('a cancelled download is not remembered', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var hits = 0;
      server.listen((request) async {
        hits++; // never answers the first request
        if (hits > 1) {
          request.response.statusCode = HttpStatus.internalServerError;
          await request.response.close();
        }
      });
      final source = sourceFor(server, 'cancelled');
      final first = failureOf(source.request());
      await until(() => hits == 1);
      await source.cancelDownload();
      await first;
      await failureOf(source.request());
      expect(hits, 2);
    });

    test('a header timeout is not remembered', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var hits = 0;
      server.listen((request) => hits++); // silent origin
      final source = sourceFor(
        server,
        'silent',
        headerTimeout: const Duration(milliseconds: 100),
      );
      await failureOf(source.request());
      await failureOf(source.request());
      expect(hits, 2);
    });

    test('a completed cache file is served during the cooldown', () async {
      final hits = <int>[];
      final source = sourceFor(await serveStatus(hits), 'done');
      await failureOf(source.request());
      await failureOf(source.request());
      File('${directory.path}/done.mp3').writeAsBytesSync([1, 2, 3, 4]);
      final response = await source.request();
      expect(await response.stream.expand((c) => c).toList(), [1, 2, 3, 4]);
      expect(hits, hasLength(2));
    });

    test('prefetch() honours the cooldown', () async {
      final hits = <int>[];
      final source = sourceFor(await serveStatus(hits), 'pre');
      for (var i = 0; i < 3; i++) {
        await source.prefetch().then<void>((_) {}, onError: (Object _) {});
      }
      expect(hits, hasLength(2));
    });
  });

  test('a request in the finishing window is served', () async {
    var hung = 0;
    var reached = 0;
    for (var round = 0; round < 6; round++) {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final body = List<int>.generate(256 * 1024, (i) => i % 251);
      server.listen((request) async {
        final response = request.response
          ..contentLength = body.length
          ..headers.contentType = ContentType('audio', 'mpeg')
          ..add(body);
        await response.close();
      });
      final file = File('${directory.path}/w$round.mp3');
      // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/w$round'),
        cacheFile: file,
      );
      await source.prefetch();
      // All bytes received, still downloading, the file not yet published.
      for (var i = 0; i < 20000; i++) {
        if (source.downloadedBytes == body.length && !file.existsSync()) break;
        await Future<void>.delayed(Duration.zero);
      }
      if (source.downloadedBytes != body.length || file.existsSync()) continue;
      reached++;
      try {
        final response = await source.request().timeout(
          const Duration(seconds: 2),
        );
        expect(await response.stream.expand((c) => c).toList(), body);
      } on TimeoutException {
        hung++;
      }
    }
    expect(reached, 6, reason: 'the finishing window was missed');
    expect(hung, 0, reason: '$hung of $reached requests never completed');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'removing the item loaded natively keeps the next item served',
    () async {
      final (player, [a, b]) = await loadedPair();
      final nextUri = native.player.childUris[1];
      await player.removeAudioSourceAt(0);
      expect(player.sequence, [b]);
      expect(await statusOf(nextUri), HttpStatus.ok);
    },
  );

  test('replaced idle platforms stop listening to the sequence', () async {
    final (player, [a, b]) = await loadedPair();
    for (var i = 0; i < 3; i++) {
      await player.setAudioSource(a, preload: false);
      await player.load();
    }
    expect(player.debugHasSequenceListeners, isFalse);
  });

  for (final end in ['disconnect', 'dispose', 'clear', 'replace']) {
    test(
      'adopted preview $end closes origin before response headers',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final accepted = Completer<Socket>();
        final serverSubscription = server.listen((request) async {
          accepted.complete(
            await request.response.detachSocket(writeHeaders: false),
          );
        });
        addTearDown(() async {
          await server.close(force: true);
          await serverSubscription.cancel();
        });
        final preview = SeekPreviewRequest(
          Uri.parse('http://127.0.0.1:${server.port}/offset'),
        );
        addTearDown(preview.cancel);
        final socket = await accepted.future;
        final closed = Completer<void>();
        final peer = socket.listen(
          (_) {},
          onDone: closed.complete,
          onError: (Object _) {
            if (!closed.isCompleted) closed.complete();
          },
        );
        addTearDown(() async {
          socket.destroy();
          await peer.cancel();
        });
        final player = AudioPlayer(
          handleAudioSessionActivation: false,
          handleInterruptions: false,
          androidApplyAudioAttributes: false,
        );
        addTearDown(player.dispose);
        await player.setAudioSource(
          preview.asAudioSource(positionOffset: const Duration(seconds: 90)),
          initialPosition: const Duration(seconds: 90),
        );
        expect(
          player.playbackEvent.updatePosition,
          const Duration(seconds: 90),
        );
        expect(native.player.loadedPosition, Duration.zero);
        if (end == 'disconnect') {
          final client = HttpClient();
          final request = await client.getUrl(native.player.proxyUri);
          request.close().ignore();
          await pumpEventQueue(times: 30);
          client.close(force: true);
        } else if (end == 'dispose') {
          await player.dispose();
        } else if (end == 'clear') {
          await player.clearAudioSources();
        } else {
          await player.setAudioSource(
            AudioSource.uri(Uri.parse('https://fixture.invalid/replaced')),
          );
        }
        await closed.future.timeout(const Duration(seconds: 2));
        expect(preview.usable, isFalse);
      },
    );
  }

  test('a silently killed proxy rebinds for the next load and keeps a live '
      'response going (#527)', () async {
    final body = StreamController<List<int>>();
    final player = AudioPlayer(
      handleInterruptions: false,
      androidApplyAudioAttributes: false,
    );
    addTearDown(player.dispose);
    await player.setAudioSource(
      _ResponseSource(
        // ignore: experimental_member_use, reason: exercises the stream proxy.
        StreamAudioResponse(
          sourceLength: null,
          contentLength: 3,
          offset: null,
          stream: body.stream,
          contentType: 'audio/mpeg',
        ),
      ),
    );
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(native.player.proxyUri);
    final response = await request.close();
    final received = response.expand((bytes) => bytes).toList();
    body.add([1, 2]);
    await pumpEventQueue(times: 30);
    await player.debugKillProxy();
    // The next load must not throw from the dead server, and must rebind.
    await player.setAudioSource(
      _ResponseSource(
        // ignore: experimental_member_use, reason: exercises the stream proxy.
        StreamAudioResponse(
          sourceLength: null,
          contentLength: 1,
          offset: null,
          stream: Stream.value([9]),
          contentType: 'audio/mpeg',
        ),
      ),
    );
    final retry = await client.getUrl(native.player.proxyUri);
    expect(await (await retry.close()).expand((bytes) => bytes).toList(), [9]);
    expect(player.debugProxyState.running, isTrue);
    body.add([3]);
    await body.close();
    expect(await received, [1, 2, 3]);
  });

  for (final framing in [
    'exact',
    'chunked',
    'short',
    'long',
    'mime',
    'injection',
  ]) {
    test('stream proxy preserves $framing framing and validation', () async {
      final source = _ResponseSource(
        // ignore: experimental_member_use, reason: exercises HTTP framing of source responses.
        StreamAudioResponse(
          sourceLength: null,
          contentLength: switch (framing) {
            'chunked' => null,
            'short' => 4,
            'long' => 2,
            _ => 3,
          },
          offset: null,
          stream: Stream.fromIterable([
            if (framing == 'long')
              [1, 2, 3]
            else ...[
              <int>[],
              [1, 2],
              [3],
            ],
          ]),
          contentType: switch (framing) {
            'mime' =>
              'null', // An origin without a Content-Type uses this value.
            'injection' => 'audio/mpeg\r\nx-injected: true',
            _ => 'audio/mpeg',
          },
        ),
      );
      final player = AudioPlayer(
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      addTearDown(player.dispose);
      await player.setAudioSource(source);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(native.player.proxyUri);
      Future<List<int>> read() async {
        final response = await request.close();
        expect(
          response.statusCode,
          framing == 'injection'
              ? HttpStatus.internalServerError
              : HttpStatus.ok,
        );
        expect(response.headers.value('x-injected'), isNull);
        return await response.expand((bytes) => bytes).toList();
      }

      if (framing == 'short' || framing == 'long') {
        await expectLater(read(), throwsA(isA<HttpException>()));
      } else {
        expect(await read(), framing == 'injection' ? isEmpty : [1, 2, 3]);
      }
    });
  }

  for (final end in [
    'client',
    'two probes',
    'cancel',
    'dispose',
    'clear',
    'replace',
  ]) {
    test('range lifetime follows $end', () async {
      final closed = <int>[];
      final (server, _) = await _serve(
        List<int>.filled(256 * 1024, 7),
        ranges: true,
        closedRanges: closed,
      );
      addTearDown(() => server.close(force: true));
      // ignore: experimental_member_use, reason: real proxy range lifecycle.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File(p.join(directory.path, 'ranges.mp3')),
      );
      final player = AudioPlayer(
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      addTearDown(player.dispose);
      addTearDown(source.cancelDownload);
      await player.setAudioSource(source);
      Future<HttpClient> probe(int start) async {
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final request = await client.getUrl(native.player.proxyUri);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-');
        final response = await request.close();
        final received = Completer<void>();
        response.listen((_) {
          if (!received.isCompleted) received.complete();
        }, onError: (Object _) {});
        await received.future;
        return client;
      }

      final first = await probe(65536);
      final second = await probe(131072);
      if (end == 'cancel') {
        await source.cancelDownload();
      } else if (end == 'dispose') {
        await player.dispose();
      } else if (end == 'clear') {
        await player.clearAudioSources();
      } else if (end == 'replace') {
        await player.setAudioSource(
          AudioSource.uri(Uri.parse('https://fixture.invalid/replacement')),
        );
      } else {
        first.close(force: true);
      }
      await until(() => closed.contains(65536));
      if (['cancel', 'dispose', 'clear', 'replace'].contains(end)) {
        await until(() => closed.contains(131072));
      } else {
        expect(closed, isNot(contains(131072)));
        second.close(force: true);
        await until(() => closed.contains(131072));
      }
    });
  }

  test('subscribing after range cancellation emits no late errors', () async {
    final (server, _) = await _serve(
      List<int>.filled(256 * 1024, 7),
      ranges: true,
    );
    addTearDown(() => server.close(force: true));
    // ignore: experimental_member_use, reason: late subscription to a cancelled origin range.
    final source = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:${server.port}/song'),
      cacheFile: File(p.join(directory.path, 'late.mp3')),
    );
    addTearDown(source.cancelDownload);
    final response = await source.request(65536);
    await source.cancelDownload();
    await response.stream.drain<void>();
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });

  for (final pendingHeaders in [true, false]) {
    test('client disconnect cancels a silent range with '
        '${pendingHeaders ? 'pending headers' : 'a stalled body'}', () async {
      final closed = <int>[];
      final (server, downloads) = await _serve(
        List<int>.filled(256 * 1024, 7),
        ranges: true,
        closedRanges: closed,
        rangeHeadersPending: pendingHeaders,
        rangeFailure: _OriginFailure.stall,
      );
      addTearDown(() => server.close(force: true));
      // ignore: experimental_member_use, reason: observes cancellation without origin writes.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File(p.join(directory.path, 'silent.mp3')),
      );
      final player = AudioPlayer(
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      addTearDown(player.dispose);
      addTearDown(source.cancelDownload);
      await player.setAudioSource(source);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(native.player.proxyUri);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=65536-');
      final response = request.close();
      response.ignore();
      await until(() => downloads.length == 2);
      if (!pendingHeaders) {
        final received = Completer<void>();
        (await response).listen((_) {
          if (!received.isCompleted) received.complete();
        }, onError: (Object _) {});
        await received.future.timeout(const Duration(seconds: 2));
      }
      client.close(force: true);
      await until(() => closed.contains(65536))
          .timeout(const Duration(milliseconds: 500));
      expect(source.hasActiveRangeFetch, isFalse);
    });
  }

  test('range subscription cancellation closes its origin', () async {
    final closed = <int>[];
    final (server, _) = await _serve(
      List<int>.filled(256 * 1024, 7),
      ranges: true,
      closedRanges: closed,
    );
    addTearDown(() => server.close(force: true));
    // ignore: experimental_member_use, reason: range subscription cancellation.
    final source = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:${server.port}/song'),
      cacheFile: File(p.join(directory.path, 'direct.mp3')),
    );
    addTearDown(source.cancelDownload);
    final response = await source.request(65536);
    await response.stream.take(1).drain<void>();
    await until(() => closed.contains(65536));
  });

  test(
    'failed range aborts its proxy response and a fresh probe succeeds',
    () async {
      final body = List<int>.generate(16 * 1024, (i) => i % 251);
      final (server, _) = await _serve(
        body,
        ranges: true,
        rangeFailure: _OriginFailure.disconnect,
        knownLength: true,
      );
      addTearDown(() => server.close(force: true));
      // ignore: experimental_member_use, reason: real origin range retry lifecycle.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File(p.join(directory.path, 'retry.mp3')),
      );
      final player = AudioPlayer(
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      addTearDown(player.dispose);
      addTearDown(source.cancelDownload);
      await player.setAudioSource(source);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final activity = <bool>[];
      final progress = source.downloadProgressStream.listen(
        (_) => activity.add(source.hasActiveRangeFetch),
      );
      addTearDown(progress.cancel);
      Future<HttpClientResponse> probe() async {
        final request = await client.getUrl(native.player.proxyUri);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=8192-');
        return await request.close();
      }

      final cut = await probe();
      await expectLater(cut.drain<void>(), throwsA(isA<HttpException>()));
      await until(() => !source.hasActiveRangeFetch);
      expect(activity, containsAllInOrder([true, false]));
      final retried = await probe();
      expect(
        await retried.expand((bytes) => bytes).toList(),
        body.sublist(8192),
      );
    },
  );

  test('paused main reads and inactivity deadline resume byte-exact', () async {
    final body = List<int>.generate(64 * 1024, (i) => i % 251);
    final (server, _) = await _serve(body, ranges: true);
    addTearDown(() => server.close(force: true));
    final file = File(p.join(directory.path, 'paused.mp3'));
    // ignore: experimental_member_use, reason: cache download pause contract.
    final source = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:${server.port}/song'),
      cacheFile: file,
      bodyProgressTimeout: const Duration(milliseconds: 100),
    );
    addTearDown(source.cancelDownload);
    final response = await source.request();
    final drained = response.stream.drain<void>();
    source.pauseDownload();
    source.pauseDownload();
    final before = source.downloadedBytes;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(source.downloadedBytes, before);
    expect(File('${file.path}.part').existsSync(), isTrue);
    // New probes must dispatch even though the main no longer emits chunks.
    final range = await source
        .request(32768, 34816)
        .timeout(const Duration(seconds: 1));
    expect(
      await range.stream.expand((b) => b).toList(),
      body.sublist(32768, 34816),
    );
    source.resumeDownload();
    source.resumeDownload();
    await drained;
    await source.downloadProgressStream
        .firstWhere((p) => p == 1)
        .timeout(const Duration(seconds: 2));
    expect(await file.readAsBytes(), body);
  });

  test(
    'main cut leaves independent range byte-exact and reports range bytes',
    () async {
      final body = List<int>.generate(16 * 1024, (i) => i % 251);
      final (server, _) = await _serve(
        body,
        ranges: true,
        firstFailure: _OriginFailure.disconnect,
        knownLength: true,
      );
      addTearDown(() => server.close(force: true));
      // ignore: experimental_member_use, reason: independent origin range ownership.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File(p.join(directory.path, 'cut.mp3')),
      );
      addTearDown(source.cancelDownload);
      final response = await source.request(8192);
      expect(source.hasActiveRangeFetch, isTrue);
      expect(
        await response.stream.expand((b) => b).toList(),
        body.sublist(8192),
      );
      expect(source.rangeFetchBytes, 8192);
      expect(source.hasActiveRangeFetch, isFalse);
    },
  );

  for (final knownLength in [true, false]) {
    test('body bytes emit progress before a whole percent '
        '(knownLength=$knownLength)', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final finish = Completer<void>();
      addTearDown(() {
        if (!finish.isCompleted) finish.complete();
      });
      server.listen((request) async {
        final response = request.response..bufferOutput = false;
        if (knownLength) response.contentLength = 20000;
        response.add(List<int>.filled(128, 7));
        await response.flush();
        await finish.future;
        response.add(List<int>.filled(20000 - 128, 7));
        await response.close();
      });
      final cacheFile = File(p.join(directory.path, 'byte-progress.mp3'));
      // ignore: experimental_member_use, reason: tests player-side lock-cache byte events.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: cacheFile,
      );
      addTearDown(source.cancelDownload);
      final received = Completer<int>();
      final published = Completer<void>();
      final subscription = source.downloadProgressStream.listen((progress) {
        if (source.downloadedBytes == 128 && !received.isCompleted) {
          expect(progress, 0);
          received.complete(source.downloadedBytes);
        }
        if (progress == 1 && !published.isCompleted) published.complete();
      });
      addTearDown(subscription.cancel);
      final response = await source.request();
      final drained = response.stream.drain<void>();
      expect(await received.future.timeout(const Duration(seconds: 2)), 128);
      expect(cacheFile.existsSync(), isFalse);
      finish.complete();
      await drained;
      await published.future.timeout(const Duration(seconds: 2));
      expect(source.downloadedBytes, 20000);
    });
  }

  test('proxy frames an unknown-length keep-alive response', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final body = List<int>.filled(1024, 7);
    server.listen((request) async {
      request.response.headers.contentType = ContentType('audio', 'ogg');
      request.response.add(body.sublist(0, 512));
      await request.response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      request.response.add(body.sublist(512));
      await request.response.close();
    });
    // ignore: experimental_member_use, reason: exercises the real lock-cache proxy response.
    final source = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:${server.port}/song'),
      cacheFile: File(p.join(directory.path, 'framing.ogg')),
    );
    final player = AudioPlayer(
      handleInterruptions: false,
      androidApplyAudioAttributes: false,
    );
    addTearDown(player.dispose);
    addTearDown(source.cancelDownload);
    await player.setAudioSource(source);
    final uri = native.player.proxyUri;
    final socket = await Socket.connect(uri.host, uri.port);
    addTearDown(socket.destroy);
    socket.write(
      'GET ${uri.path} HTTP/1.1\r\n'
      'Host: ${uri.host}:${uri.port}\r\n'
      'Connection: keep-alive\r\n\r\n',
    );
    await socket.flush();

    final received = StringBuffer();
    final response = await socket
        .cast<List<int>>()
        .transform(latin1.decoder)
        .map((chunk) {
          received.write(chunk);
          return received.toString();
        })
        .firstWhere((wire) {
          final headerEnd = wire.indexOf('\r\n\r\n');
          if (headerEnd < 0) return false;
          final headers = wire.substring(0, headerEnd).toLowerCase();
          if (headers.contains('\r\ntransfer-encoding: chunked')) {
            return wire.endsWith('\r\n0\r\n\r\n');
          }
          final length = RegExp(r'\r\ncontent-length: (\d+)')
              .firstMatch(headers);
          return length != null &&
              int.parse(length[1]!) == body.length &&
              wire.length - headerEnd - 4 == body.length;
        })
        .timeout(const Duration(seconds: 2));

    expect(response, startsWith('HTTP/1.1 200 OK\r\n'));
    expect(response, contains('\r\ncontent-type: audio/ogg\r\n'));
  });

  for (final knownLength in [false, true]) {
    for (final failure in _OriginFailure.values) {
      test(
        'proxy aborts an origin ${failure.name} and retries (known length: $knownLength)',
        () async {
          final prefix = List<int>.filled(1024, 7);
          final body = [...prefix, 8, 9, 10];
          final (server, downloads) = await _serve(
            body,
            ranges: false,
            firstFailure: failure,
            knownLength: knownLength,
          );
          addTearDown(() => server.close(force: true));
          final cacheFile = File(p.join(directory.path, 'interrupted.mp3'));
          // ignore: experimental_member_use, reason: exercises origin failures through the real proxy.
          final source = LockCachingAudioSource(
            Uri.parse('http://127.0.0.1:${server.port}/song'),
            cacheFile: cacheFile,
            bodyProgressTimeout: failure == _OriginFailure.stall
                ? const Duration(milliseconds: 300)
                : const Duration(seconds: 10),
          );
          final progress = <double>[];
          final progressSubscription = source.downloadProgressStream.listen(
            progress.add,
          );
          addTearDown(progressSubscription.cancel);
          final player = AudioPlayer(
            handleInterruptions: false,
            androidApplyAudioAttributes: false,
          );
          addTearDown(player.dispose);
          addTearDown(source.cancelDownload);
          await player.setAudioSource(source);
          final client = HttpClient();
          addTearDown(() => client.close(force: true));
          final request = await client.getUrl(native.player.proxyUri);
          final response = await request.close().timeout(
            const Duration(seconds: 2),
          );
          expect(response.statusCode, HttpStatus.ok);
          expect(response.contentLength, knownLength ? body.length : -1);
          final received = <int>[];
          final ended = Completer<void>();
          Object? responseError;
          final subscription = response.listen(
            received.addAll,
            onError: (Object error) => responseError = error,
            onDone: ended.complete,
          );
          addTearDown(subscription.cancel);

          await ended.future.timeout(const Duration(seconds: 2));

          expect(received, prefix);
          expect(responseError, isA<HttpException>());
          expect(cacheFile.existsSync(), isFalse);
          expect(File('${cacheFile.path}.part').existsSync(), isFalse);
          expect(progress, isNot(contains(1.0)));
          final retry = await client.getUrl(native.player.proxyUri);
          final retried = await retry.close();
          expect(
            await retried
                .expand((bytes) => bytes)
                .toList()
                .timeout(const Duration(seconds: 2)),
            body,
          );
          await source.downloadProgressStream
              .firstWhere((value) => value == 1)
              .timeout(const Duration(seconds: 2));
          expect(downloads, hasLength(2));
          expect(await cacheFile.readAsBytes(), body);
        },
      );
    }
  }

  for (final knownLength in [false, true]) {
    test(
      'header proxy aborts an origin disconnect (known length: $knownLength)',
      () async {
        final prefix = List<int>.filled(1024, 7);
        final body = [...prefix, 8, 9, 10];
        final (server, downloads) = await _serve(
          body,
          ranges: false,
          firstFailure: _OriginFailure.disconnect,
          knownLength: knownLength,
        );
        addTearDown(() => server.close(force: true));
        final player = AudioPlayer(
          handleInterruptions: false,
          androidApplyAudioAttributes: false,
        );
        addTearDown(player.dispose);
        await player.setAudioSource(
          AudioSource.uri(
            Uri.parse('http://127.0.0.1:${server.port}/song'),
            headers: const {'X-Fixture': 'proxy'},
          ),
        );
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final request = await client.getUrl(native.player.proxyUri);
        final response = await request.close().timeout(
          const Duration(seconds: 2),
        );
        expect(response.contentLength, knownLength ? body.length : -1);
        final received = <int>[];
        final ended = Completer<void>();
        Object? responseError;
        final subscription = response.listen(
          received.addAll,
          onError: (Object error) => responseError = error,
          onDone: ended.complete,
        );
        addTearDown(subscription.cancel);

        await ended.future.timeout(const Duration(seconds: 2));

        expect(received, prefix);
        expect(responseError, isA<HttpException>());
        expect(downloads, hasLength(1));
        final retry = await client.getUrl(native.player.proxyUri);
        final retried = await retry.close();
        expect(await retried.expand((bytes) => bytes).toList(), body);
        expect(downloads, hasLength(2));
      },
    );
  }

  test('header proxy keeps a live chunked body open until clean EOF', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final finish = Completer<void>();
    addTearDown(() {
      if (!finish.isCompleted) finish.complete();
    });
    server.listen((request) async {
      request.response.bufferOutput = false;
      request.response.add([1, 2, 3]);
      await request.response.flush();
      await finish.future;
      request.response.add([4, 5, 6]);
      await request.response.close();
    });
    final player = AudioPlayer(
      handleInterruptions: false,
      androidApplyAudioAttributes: false,
      userAgent: 'Navis fixture',
    );
    addTearDown(player.dispose);
    await player.setAudioSource(
      AudioSource.uri(
        Uri.parse('http://127.0.0.1:${server.port}/live'),
        options: const ProgressiveAudioSourceOptions(
          androidUseDefaultLoadErrorHandling: true,
        ),
      ),
    );
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(native.player.proxyUri);
    final response = await request.close().timeout(const Duration(seconds: 2));
    expect(response.contentLength, -1);
    final firstBytes = Completer<void>();
    final received = <int>[];
    final ended = Completer<void>();
    final subscription = response.listen((bytes) {
      received.addAll(bytes);
      if (!firstBytes.isCompleted) firstBytes.complete();
    }, onDone: ended.complete);
    addTearDown(subscription.cancel);

    await firstBytes.future.timeout(const Duration(seconds: 2));
    expect(received, [1, 2, 3]);
    expect(ended.isCompleted, isFalse);
    finish.complete();
    await ended.future.timeout(const Duration(seconds: 2));
    expect(received, [1, 2, 3, 4, 5, 6]);
  });

  for (final knownLength in [false, true]) {
    test('proxy closes an open-ended range (known length: $knownLength)', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final body = List<int>.generate(1024, (index) => index % 256);
      server.listen((request) async {
        final response = request.response;
        response.headers
          ..contentType = ContentType('audio', 'mpeg')
          ..set(HttpHeaders.acceptRangesHeader, 'bytes');
        if (knownLength) response.contentLength = body.length;
        response.add(body.sublist(0, 512));
        await response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        response.add(body.sublist(512));
        await response.close();
      });
      // ignore: experimental_member_use, reason: exercises the real lock-cache proxy response.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File(p.join(directory.path, 'proxy.mp3')),
      );
      final player = AudioPlayer(
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      addTearDown(player.dispose);
      addTearDown(source.cancelDownload);
      await player.setAudioSource(source);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(native.player.proxyUri);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');

      final response = await request.close().timeout(
        const Duration(seconds: 2),
      );

      expect(
        response.statusCode,
        knownLength
            ? HttpStatus.partialContent
            : HttpStatus.internalServerError,
      );
      expect(response.contentLength, knownLength ? body.length : 0);
      final received = await response.fold<List<int>>(
        [],
        (bytes, chunk) => bytes..addAll(chunk),
      );
      expect(received, knownLength ? body : isEmpty);
      await source.downloadProgressStream
          .firstWhere((progress) => progress == 1)
          .timeout(const Duration(seconds: 2));

      // A later request for the completed cache is still served by this proxy.
      final replay = await client.getUrl(native.player.proxyUri);
      replay.headers.set(HttpHeaders.rangeHeader, 'bytes=32-63');
      final cached = await replay.close();
      expect(cached.statusCode, HttpStatus.partialContent);
      expect(cached.contentLength, 32);
      expect(
        await cached.fold<List<int>>(
          [],
          (bytes, chunk) => bytes..addAll(chunk),
        ),
        body.sublist(32, 64),
      );
    });
  }

  for (final knownLength in [true, false]) {
    test(
      '100% means flushed and published (known length: $knownLength)',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final body = List<int>.filled(128 * 1024, 7);
        server.listen((request) async {
          if (knownLength) request.response.contentLength = body.length;
          request.response.add(body);
          await request.response.close();
        });
        final cacheFile = File('${directory.path}/published.mp3');
        // ignore: experimental_member_use, reason: tests publication ordering in the vendored source.
        final source = LockCachingAudioSource(
          Uri.parse('http://127.0.0.1:${server.port}/song'),
          cacheFile: cacheFile,
        );
        final published = Completer<bool>();
        final subscription = source.downloadProgressStream.listen((progress) {
          if (progress == 1 && !published.isCompleted) {
            published.complete(
              cacheFile.existsSync() && cacheFile.lengthSync() == body.length,
            );
          }
        });
        addTearDown(subscription.cancel);
        final response = await source.request();
        await response.stream.drain<void>();
        expect(
          await published.future.timeout(const Duration(seconds: 2)),
          isTrue,
        );
      },
    );
  }

  for (final ranges in [true, false]) {
    test('reports whether the origin supports ranges ($ranges)', () async {
      final (server, _) = await _serve(
        List<int>.filled(64 * 1024, 7),
        ranges: ranges,
      );
      addTearDown(() => server.close(force: true));
      // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File('${directory.path}/song.mp3'),
      );
      expect(source.originSupportsRangeRequests, isNull);
      final response = await source.request();
      expect(source.originSupportsRangeRequests, ranges);
      final drained = response.stream.drain<void>().catchError((_) {});
      await source.cancelDownload();
      await drained;
    });
  }

  test('a cancelled download discards its partial file and restarts', () async {
    final body = List<int>.filled(256 * 1024, 3);
    final (server, downloads) = await _serve(body, ranges: false);
    addTearDown(() => server.close(force: true));
    final cacheFile = File('${directory.path}/song.mp3');
    // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
    final source = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:${server.port}/song'),
      cacheFile: cacheFile,
    );
    final first = await source.request();
    final failed = Completer<void>();
    first.stream.listen(
      (_) {},
      onError: (Object _) {
        if (!failed.isCompleted) failed.complete();
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));

    await source.cancelDownload();

    await failed.future.timeout(const Duration(seconds: 2));
    expect(File('${cacheFile.path}.part').existsSync(), isFalse);
    expect(cacheFile.existsSync(), isFalse);

    final second = await source.request();
    final bytes = await second.stream.fold<int>(
      0,
      (n, chunk) => n + chunk.length,
    );
    expect(bytes, body.length);
    expect(downloads, hasLength(2));
    await until(() => cacheFile.existsSync());
    expect(cacheFile.lengthSync(), body.length);
  });
  group('terminal close (#720)', () {
    // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
    LockCachingAudioSource build(HttpServer server, String name) =>
        // ignore: experimental_member_use, reason: as above.
        LockCachingAudioSource(
          Uri.parse('http://127.0.0.1:${server.port}/$name'),
          cacheFile: File('${directory.path}/$name.mp3'),
        );

    List<String> files() =>
        directory.listSync().map((e) => p.basename(e.path)).toList()..sort();

    test('a request or prefetch after close fails without reaching the '
        'origin', () async {
      final (server, downloads) = await _serve([1, 2, 3], ranges: false);
      addTearDown(() => server.close(force: true));
      final source = build(server, 'closed');
      await source.close();
      await expectLater(source.request(), throwsA(isA<StateError>()));
      await expectLater(source.prefetch(), throwsA(isA<StateError>()));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(downloads, isEmpty);
      expect(files(), isEmpty);
    });

    test('close right after prefetch starts stops the fetch before it '
        'connects or writes', () async {
      final (server, downloads) = await _serve(
        List<int>.filled(256 * 1024, 1),
        ranges: false,
      );
      addTearDown(() => server.close(force: true));
      final source = build(server, 'starting');
      final prefetch = source.prefetch();
      final failed = expectLater(prefetch, throwsA(isA<StateError>()));
      await source.close().timeout(const Duration(seconds: 2));
      await failed;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(downloads, isEmpty);
      expect(files(), isEmpty);
    });

    test('close waits for a finishing download to publish its file', () async {
      final body = List<int>.generate(256 * 1024, (i) => i % 251);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response
          ..contentLength = body.length
          ..headers.contentType = ContentType('audio', 'mpeg')
          ..add(body);
        await request.response.close();
      });
      final file = File('${directory.path}/finishing.mp3');
      final source = build(server, 'finishing');
      await source.prefetch();
      for (var i = 0; i < 20000; i++) {
        if (source.downloadedBytes == body.length && !file.existsSync()) break;
        await Future<void>.delayed(Duration.zero);
      }
      expect(
        source.downloadedBytes == body.length && !file.existsSync(),
        isTrue,
        reason: 'the finishing window was missed',
      );
      await source.close().timeout(const Duration(seconds: 2));
      expect(file.existsSync(), isTrue);
      expect(File('${file.path}.part').existsSync(), isFalse);
      expect(file.lengthSync(), body.length);
    });

    test('closing twice, also at once, completes', () async {
      final (server, _) = await _serve(
        List<int>.filled(256 * 1024, 1),
        ranges: false,
      );
      addTearDown(() => server.close(force: true));
      final source = build(server, 'twice');
      await source.request();
      await Future.wait([source.close(), source.close()])
          .timeout(const Duration(seconds: 2));
      await source.close().timeout(const Duration(seconds: 2));
      expect(files(), isEmpty);
    });

    test('an ordinary cancel in the starting window leaves the source '
        'usable: one request, the file lands', () async {
      final body = List<int>.filled(8 * 1024, 4);
      final (server, downloads) = await _serve(body, ranges: false);
      addTearDown(() => server.close(force: true));
      final source = build(server, 'usable');
      final first = source.prefetch();
      await source.cancelDownload();
      await first;
      await source.prefetch();
      await until(() => File('${directory.path}/usable.mp3').existsSync());
      expect(downloads, hasLength(1));
    });

    test(
      'a cancelled download discards the mime file with its partial',
      () async {
        final (server, _) = await _serve(
          List<int>.filled(256 * 1024, 3),
          ranges: false,
        );
        addTearDown(() => server.close(force: true));
        final source = build(server, 'mime');
        final response = await source.request();
        response.stream.listen((_) {}, onError: (Object _) {});
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await source.cancelDownload();
        expect(files(), isEmpty);
      },
    );

    test('an abort landing during a pending flush still cleans up and '
        'fails the waiting request', () async {
      final body = List<int>.filled(16 * 1024 * 1024, 5);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response
          ..bufferOutput = false
          ..contentLength = body.length
          ..headers.contentType = ContentType('audio', 'mpeg');
        try {
          request.response.add(body);
          await request.response.close();
        } on Object {
          // The client went away.
        }
      });
      // A flush (or the whole download) that ends before the abort serves the
      // request: try again.
      var failed = false;
      for (var tries = 0; !failed && tries < 20; tries++) {
        final source = build(server, 'flush');
        await source.prefetch();
        while (source.downloadedBytes == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        // The request dispatches (and flushes the sink) synchronously; the
        // abort lands while that flush is still pending.
        final outcome = source.request().then(
          (_) => false,
          onError: (_) => true,
        );
        await Future<void>.delayed(Duration.zero);
        await source.cancelDownload().timeout(const Duration(seconds: 5));
        failed = await outcome.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (failed) {
          expect(files(), isEmpty);
          expect(source.downloadedBytes, 0);
        }
        await source.close().timeout(const Duration(seconds: 2));
        for (final name in files()) {
          File(p.join(directory.path, name)).deleteSync();
        }
      }
      expect(failed, isTrue);
    });
  });

  test(
    'the connection deadline cancels even an unresolved origin connection',
    () async {
      final client = _StalledConnection();
      await HttpOverrides.runZoned(() async {
        // ignore: experimental_member_use, reason: validates the vendored connection deadline.
        final source = LockCachingAudioSource(
          Uri.parse('https://fixture.invalid/song'),
          cacheFile: File(p.join(directory.path, 'connection.mp3')),
          connectionTimeout: const Duration(milliseconds: 100),
        );
        await expectLater(source.request(), throwsA(isA<TimeoutException>()));
        expect(client.closed, isTrue);
      }, createHttpClient: (_) => client);
    },
  );

  for (final bodyStall in [false, true]) {
    test(
      'a ${bodyStall ? 'body-progress' : 'header'} deadline cancels and permits a fresh fetch',
      () async {
        var attempts = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          attempts++;
          if (attempts == 1) {
            if (bodyStall) {
              request.response.add([1, 2, 3]);
              await request.response.flush();
            }
            return;
          }
          request.response.add([4, 5, 6]);
          await request.response.close();
        });
        final cacheFile = File(p.join(directory.path, 'deadline.mp3'));
        // ignore: experimental_member_use, reason: validates vendored cache deadlines.
        final source = LockCachingAudioSource(
          Uri.parse('http://127.0.0.1:${server.port}/song'),
          cacheFile: cacheFile,
          headerTimeout: const Duration(milliseconds: 100),
          bodyProgressTimeout: const Duration(milliseconds: 100),
        );
        Future<void> fetch() async {
          final response = await source.request();
          await response.stream.drain<void>();
        }

        await expectLater(fetch(), throwsA(isA<TimeoutException>()));
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(cacheFile.existsSync(), isFalse);
        expect(File('${cacheFile.path}.part').existsSync(), isFalse);
        final retried = await source.request();
        expect(await retried.stream.expand((bytes) => bytes).toList(), [
          4,
          5,
          6,
        ]);
        expect(attempts, 2);
        // The stream closes before the cache rename; finish it before teardown.
        await source.downloadProgressStream
            .firstWhere((progress) => progress == 1)
            .timeout(const Duration(seconds: 2));
      },
    );
  }

  // A request arriving after cancelDownload must not join the fetch that is
  // still unwinding (it would be failed with "Download cancelled" with it): it
  // starts a fresh one once the cancelled fetch has released its partial file.
  group('a request after cancelDownload', () {
    // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
    Future<List<int>> bytesOf(LockCachingAudioSource source) async {
      final response = await source.request();
      return response.stream.expand((bytes) => bytes).toList();
    }

    test(
      'starts a fresh fetch while the cancel unwinds after headers',
      () async {
        final body = List<int>.generate(32 * 1024, (i) => i % 251);
        final (server, downloads) = await _serve(body, ranges: true);
        addTearDown(() => server.close(force: true));
        for (var n = 0; n < 5; n++) {
          final cacheFile = File('${directory.path}/unwind$n.mp3');
          // ignore: experimental_member_use, reason: tests the Navis cancel contract of the vendored source.
          final source = LockCachingAudioSource(
            Uri.parse('http://127.0.0.1:${server.port}/song$n'),
            cacheFile: cacheFile,
          );
          unawaited(source.prefetch().then((_) {}, onError: (Object _) {}));
          // The headers are in; the fetch is writing its mime file.
          while (source.originSupportsRangeRequests == null) {
            await Future<void>.delayed(Duration.zero);
          }
          unawaited(source.cancelDownload());
          expect(await bytesOf(source), body, reason: 'attempt $n');
          await source.downloadProgressStream
              .firstWhere((progress) => progress == 1)
              .timeout(const Duration(seconds: 5));
          expect(cacheFile.readAsBytesSync(), body);
        }
        expect(downloads, hasLength(10));
      },
    );

    test(
      'mid-body: the cancelled fetch never publishes the cache file',
      () async {
        final body = List<int>.generate(32 * 1024, (i) => i % 251);
        final (server, downloads) = await _serve(body, ranges: false);
        addTearDown(() => server.close(force: true));
        final cacheFile = File('${directory.path}/midbody.mp3');
        // ignore: experimental_member_use, reason: as above.
        final source = LockCachingAudioSource(
          Uri.parse('http://127.0.0.1:${server.port}/song'),
          cacheFile: cacheFile,
        );
        unawaited(source.prefetch().then((_) {}, onError: (Object _) {}));
        await until(() => source.downloadedBytes > 0);
        unawaited(source.cancelDownload());
        // The fresh fetch must not lose its partial file to the cancelled one.
        expect(await bytesOf(source), body);
        await source.downloadProgressStream
            .firstWhere((progress) => progress == 1)
            .timeout(const Duration(seconds: 5));
        expect(cacheFile.readAsBytesSync(), body);
        expect(File('${cacheFile.path}.part').existsSync(), isFalse);
        expect(downloads, hasLength(2));
      },
    );

    test('a cancelled download leaves no cache file at all', () async {
      final body = List<int>.generate(32 * 1024, (i) => i % 251);
      final (server, _) = await _serve(body, ranges: false);
      addTearDown(() => server.close(force: true));
      final cacheFile = File('${directory.path}/cancelled.mp3');
      // ignore: experimental_member_use, reason: as above.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: cacheFile,
      );
      unawaited(source.prefetch().then((_) {}, onError: (Object _) {}));
      await until(() => source.downloadedBytes > 0);
      await source.cancelDownload();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(cacheFile.existsSync(), isFalse);
      expect(File('${cacheFile.path}.part').existsSync(), isFalse);
      expect(source.isDownloading, isFalse);
    });

    test('cancelDownload returns only after the header-phase unwind', () async {
      final body = List<int>.generate(32 * 1024, (i) => i % 251);
      final (server, _) = await _serve(body, ranges: true);
      addTearDown(() => server.close(force: true));
      final cacheFile = File('${directory.path}/unwindheader.mp3');
      // ignore: experimental_member_use, reason: as above.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: cacheFile,
      );
      unawaited(source.prefetch().then((_) {}, onError: (Object _) {}));
      while (source.originSupportsRangeRequests == null) {
        await Future<void>.delayed(Duration.zero);
      }
      await source.cancelDownload();
      expect(File('${cacheFile.path}.part').existsSync(), isFalse);
      expect(source.isDownloading, isFalse);
    });

    test('a second cancelDownload waits for the body-phase unwind', () async {
      final body = List<int>.generate(32 * 1024, (i) => i % 251);
      final (server, _) = await _serve(body, ranges: false);
      addTearDown(() => server.close(force: true));
      final cacheFile = File('${directory.path}/unwindtwice.mp3');
      // ignore: experimental_member_use, reason: as above.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: cacheFile,
      );
      unawaited(source.prefetch().then((_) {}, onError: (Object _) {}));
      await until(() => source.downloadedBytes > 0);
      unawaited(source.cancelDownload());
      await source.cancelDownload();
      expect(File('${cacheFile.path}.part').existsSync(), isFalse);
      expect(source.isDownloading, isFalse);
    });

    test(
      'a request cancelled while waiting for the unwind starts no fetch',
      () async {
        final body = List<int>.generate(32 * 1024, (i) => i % 251);
        final (server, downloads) = await _serve(body, ranges: false);
        addTearDown(() => server.close(force: true));
        // ignore: experimental_member_use, reason: as above.
        final source = LockCachingAudioSource(
          Uri.parse('http://127.0.0.1:${server.port}/song'),
          cacheFile: File('${directory.path}/gone.mp3'),
        );
        unawaited(source.prefetch().then((_) {}, onError: (Object _) {}));
        await until(() => source.downloadedBytes > 0);
        unawaited(source.cancelDownload());
        final gone = Completer<void>();
        final request = runZoned(
          source.request,
          zoneValues: {#proxyRequestCancellation: gone.future},
        );
        final failed = expectLater(
          request,
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'Range request cancelled',
            ),
          ),
        );
        gone.complete();
        await failed;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(downloads, hasLength(1));
        expect(source.isDownloading, isFalse);
      },
    );

    test('during the header wait starts a fresh fetch', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final entered = Completer<void>();
      var attempts = 0;
      server.listen((request) async {
        if (++attempts == 1) {
          entered.complete();
          return;
        }
        request.response.add([4, 5, 6]);
        await request.response.close();
      });
      // ignore: experimental_member_use, reason: as above.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File('${directory.path}/header.mp3'),
      );
      final first = expectLater(source.request(), throwsA(isA<StateError>()));
      await entered.future;
      unawaited(source.cancelDownload());
      expect(await bytesOf(source), [4, 5, 6]);
      await first;
      expect(attempts, 2);
      await source.downloadProgressStream
          .firstWhere((progress) => progress == 1)
          .timeout(const Duration(seconds: 5));
    });
  });

  test('cancellation before headers unblocks the pending request', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final entered = Completer<void>();
    server.listen((_) => entered.complete());
    // ignore: experimental_member_use, reason: validates pre-header cancellation.
    final source = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:${server.port}/song'),
      cacheFile: File(p.join(directory.path, 'cancel.mp3')),
    );
    final request = source.request();
    final failed = expectLater(request, throwsA(isA<StateError>()));
    await entered.future;
    await source.cancelDownload();
    await failed.timeout(const Duration(seconds: 1));
  });

  test(
    'prefetch downloads without a response and a request joins it',
    () async {
      final body = List<int>.filled(256 * 1024, 3);
      final (server, downloads) = await _serve(body, ranges: false);
      addTearDown(() => server.close(force: true));
      final cacheFile = File('${directory.path}/prefetch.mp3');
      // ignore: experimental_member_use, reason: tests the Navis additions to the vendored source.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: cacheFile,
      );
      await source.prefetch();
      final joined = await source.request();
      final bytes = await joined.stream.fold<int>(
        0,
        (n, chunk) => n + chunk.length,
      );
      expect(bytes, body.length);
      expect(downloads, hasLength(1));
      await until(() => cacheFile.existsSync() && !source.isDownloading);
    },
  );
  // #653: ExoPlayer gives up on a silent loopback request after 8 s and asks
  // again. While the origin is still answering, those retries must join the one
  // whole-file fetch, which only holds if its header deadline outlasts the
  // origin (the control shows the shorter deadline dropping it).
  for (final (headerTimeout, expectedHits) in [
    (const Duration(seconds: 5), 1),
    (const Duration(seconds: 1), 2),
  ]) {
    test('player retries during a slow origin answer make $expectedHits '
        'origin fetch(es) with a ${headerTimeout.inSeconds} s header '
        'deadline', () async {
      final body = List<int>.generate(32 * 1024, (i) => i % 251);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var hits = 0;
      server.listen((request) async {
        hits++;
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        try {
          request.response
            ..contentLength = body.length
            ..add(body);
          await request.response.close();
        } on Object {
          // The deadline already dropped this fetch.
        }
      });
      // ignore: experimental_member_use, reason: the header deadline is the behaviour under test.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File(p.join(directory.path, 'slow.mp3')),
        headerTimeout: headerTimeout,
      );
      addTearDown(source.cancelDownload);
      final player = AudioPlayer(
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      addTearDown(player.dispose);
      await player.setAudioSource(source);

      // The timeout shape: connect, wait, hang up, ask again.
      Future<void> abandonedRequest(Duration wait) async {
        final client = HttpClient();
        final request = await client.getUrl(native.player.proxyUri);
        final response = request.close();
        response.ignore();
        await Future<void>.delayed(wait);
        client.close(force: true);
      }

      await abandonedRequest(const Duration(milliseconds: 300));
      await abandonedRequest(const Duration(milliseconds: 300));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(native.player.proxyUri);
      final response = await request.close();
      final received = await response.fold<int>(
        0,
        (total, chunk) => total + chunk.length,
      );
      if (expectedHits == 1) expect(received, body.length);
      expect(hits, expectedHits);
    });
  }

  test(
    'prefetch resolves at the response headers, before the body ends',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      server.listen((request) async {
        final response = request.response..bufferOutput = false;
        try {
          response.contentLength = 4096;
          response.add(List<int>.filled(1024, 1));
          await response.flush();
          await release.future;
          response.add(List<int>.filled(3072, 1));
          await response.close();
        } on Object {
          // The test ended first.
        }
      });
      // ignore: experimental_member_use, reason: asserts the answer signal the next-song warm relies on.
      final source = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File(p.join(directory.path, 'headers.mp3')),
      );
      addTearDown(source.cancelDownload);
      await source.prefetch().timeout(const Duration(seconds: 2));
      expect(source.isDownloading, isTrue, reason: 'the body is still coming');
    },
  );

  test('a source keeps the user agent of the player it was attached to after '
      'that player is disposed (#653)', () async {
    final agents = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      agents.add(request.headers.value(HttpHeaders.userAgentHeader));
      request.response.contentLength = 2048;
      request.response.add(List<int>.filled(2048, 3));
      await request.response.close();
    });
    // ignore: experimental_member_use, reason: the writer behind a crossfade follower.
    final source = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:${server.port}/song'),
      cacheFile: File(p.join(directory.path, 'agent.mp3')),
    );
    addTearDown(source.cancelDownload);
    final player = AudioPlayer(
      userAgent: 'NavisTest/1',
      handleAudioSessionActivation: false,
      handleInterruptions: false,
      androidApplyAudioAttributes: false,
    );
    addTearDown(player.dispose);
    await player.setAudioSource(source);
    await player.dispose();
    await source.prefetch().timeout(const Duration(seconds: 2));
    expect(agents, ['NavisTest/1']);
  });

  /// A writer on player A read through a follower on player B, as the
  /// crossfade deck reads the other deck's download (#653).
  Future<
    ({
      // ignore: experimental_member_use, reason: the writer behind a follower.
      LockCachingAudioSource leader,
      AudioPlayer a,
      AudioPlayer b,
      List<int> bytes,
      List<Object> errors,
      Completer<void> done,
      Completer<void> release,
      List<String> hits,
      File file,
      List<int> body,
    })
  >
  followedWriter({required bool splice, required bool retain}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    final hits = <String>[];
    final body = List<int>.generate(32 * 1024, (i) => i % 251);
    server.listen((request) async {
      hits.add(request.headers.value(HttpHeaders.rangeHeader) ?? 'whole');
      final response = request.response..bufferOutput = false;
      try {
        response.add(body.sublist(0, 1024));
        await response.flush();
        await release.future;
        response.add(body.sublist(1024));
        await response.close();
      } on Object {
        // A regression may cancel the origin before the gate is released.
      }
    });
    final uri = Uri.parse('http://127.0.0.1:${server.port}/song');
    final file = File(p.join(directory.path, 'followed.mp3'));
    // ignore: experimental_member_use, reason: the writer behind a follower.
    final leader = LockCachingAudioSource(
      uri,
      cacheFile: file,
      continuationUri: splice ? (_) => uri : null,
    );
    addTearDown(leader.cancelDownload);
    leader.retainDownloadForFollowers = retain;
    AudioPlayer create() {
      final player = AudioPlayer(
        handleAudioSessionActivation: false,
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      addTearDown(player.dispose);
      return player;
    }

    // The fixture platform closes the newest player's events on any dispose.
    final b = create();
    final a = create();
    await a.setAudioSources([
      leader,
      AudioSource.uri(Uri.parse('https://example.com/other')),
    ]);
    await b.setAudioSource(LockCacheFollowerSource(leader));
    final response = await leader.request();
    final bytes = <int>[];
    final errors = <Object>[];
    final done = Completer<void>();
    response.stream.listen(
      bytes.addAll,
      onError: errors.add,
      onDone: done.complete,
    );
    await until(() => leader.downloadedBytes == 1024);
    return (
      leader: leader,
      a: a,
      b: b,
      bytes: bytes,
      errors: errors,
      done: done,
      release: release,
      hits: hits,
      file: file,
      body: body,
    );
  }

  for (final action in ['remove', 'dispose']) {
    test('a follower on another player keeps one origin fetch when the '
        'writer leaves its player by $action (#653)', () async {
      final f = await followedWriter(splice: false, retain: false);
      if (action == 'remove') {
        await f.a.removeAudioSourceAt(0);
      } else {
        await f.a.dispose();
      }
      f.release.complete();
      await f.done.future.timeout(const Duration(seconds: 2));
      expect(f.errors, isEmpty);
      expect(f.bytes, f.body);
      expect(f.hits, ['whole']);
    });
  }

  test('a writer re-attached to another player survives the first player\'s '
      'dispose (#674)', () async {
    // ignore: experimental_member_use, reason: the writer shared by two decks.
    final writer = LockCachingAudioSource(
      Uri.parse('http://127.0.0.1:9/song'),
      cacheFile: File(p.join(directory.path, 'reattached.mp3')),
    );
    addTearDown(writer.cancelDownload);
    AudioPlayer create() {
      final player = AudioPlayer(
        handleAudioSessionActivation: false,
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      addTearDown(player.dispose);
      return player;
    }

    // The fixture platform closes the newest player's events on any dispose.
    final active = create();
    final parked = create();
    await parked.setAudioSources([writer]);
    await active.setAudioSources([writer]);
    await parked.dispose();
    await active.stop();
    await active.load();
  });

  test('a writer re-attached to another player keeps downloading when the '
      'first player is disposed (#674)', () async {
    // The fixture platform closes the newest player's events on any dispose:
    // f.a is the newest, f.b the one that takes the writer over.
    final f = await followedWriter(splice: true, retain: false);
    await f.b.setAudioSources([f.leader]);
    await f.a.dispose();
    expect(f.leader.isDownloading, isTrue);
    f.release.complete();
    await f.done.future.timeout(const Duration(seconds: 2));
    expect(f.errors, isEmpty);
    expect(f.bytes, f.body);
    expect(f.hits, ['whole']);
  });

  test('a flagged Ogg-splice writer keeps downloading after its player is '
      'disposed (#653)', () async {
    final f = await followedWriter(splice: true, retain: true);
    await f.a.dispose();
    expect(
      f.leader.isDownloading,
      isTrue,
      reason: 'followers on another player still read this download',
    );
    f.release.complete();
    await f.done.future.timeout(const Duration(seconds: 2));
    expect(f.errors, isEmpty);
    expect(f.bytes, f.body);
    expect(f.hits, ['whole']);
  });

  for (final action in ['remove', 'dispose']) {
    test('a flagged writer keeps a follower\'s beyond-cache range fetch when '
        'it leaves its player by $action (#653)', () async {
      final closed = <int>[];
      final (server, _) = await _serve(
        List<int>.filled(256 * 1024, 7),
        ranges: true,
        closedRanges: closed,
      );
      addTearDown(() => server.close(force: true));
      // ignore: experimental_member_use, reason: the writer behind a follower.
      final leader = LockCachingAudioSource(
        Uri.parse('http://127.0.0.1:${server.port}/song'),
        cacheFile: File(p.join(directory.path, 'followed-range.mp3')),
      )..retainDownloadForFollowers = true;
      addTearDown(leader.cancelDownload);
      AudioPlayer create() {
        final player = AudioPlayer(
          handleAudioSessionActivation: false,
          handleInterruptions: false,
          androidApplyAudioAttributes: false,
        );
        addTearDown(player.dispose);
        return player;
      }

      final b = create();
      final a = create();
      await a.setAudioSources([
        leader,
        AudioSource.uri(Uri.parse('https://example.com/other')),
      ]);
      await b.setAudioSource(LockCacheFollowerSource(leader));
      await leader.prefetch().timeout(const Duration(seconds: 2));
      final response = await leader.request(131072);
      final received = Completer<void>();
      var failed = false;
      response.stream.listen((_) {
        if (!received.isCompleted) received.complete();
      }, onError: (Object _) => failed = true);
      await received.future.timeout(const Duration(seconds: 2));
      if (action == 'remove') {
        await a.removeAudioSourceAt(0);
      } else {
        await a.dispose();
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(failed, isFalse);
      expect(closed, isNot(contains(131072)));
    });
  }
}
