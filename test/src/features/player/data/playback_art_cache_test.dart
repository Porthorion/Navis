import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/features/integrations/data/integration_call_recorder.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/data/playback_art_cache.dart';
import 'package:navis/src/providers/app_providers.dart';

/// Points path_provider's temporary directory at a fresh folder.
Future<Directory> _tempCacheDir() async {
  final temp = await Directory.systemTemp.createTemp('navis-art-cache-');
  final support = await Directory.systemTemp.createTemp('navis-art-support-');
  addTearDown(() => support.delete(recursive: true));
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'getApplicationSupportDirectory'
            ? support.path
            : temp.path,
      );
  addTearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });
  return temp;
}

class _EmptyCacheManager implements CacheManager {
  @override
  Future<void> emptyCache() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingCacheManager implements CacheManager {
  @override
  Future<void> emptyCache() async => throw const FileSystemException('locked');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A server whose cover is a JPEG header and [mark]; it answers only once
/// [release] completes.
Future<Uri> _coverServer(int mark, [Completer<void>? release]) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    await release?.future;
    request.response
      ..headers.contentType = ContentType('image', 'jpeg')
      ..add(<int>[0xff, 0xd8, 0xff, mark]);
    await request.response.close();
  });
  return Uri.parse('http://127.0.0.1:${server.port}/art');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding replaces HttpClient with a mock that answers 400; this
  // test talks to a real loopback server.
  setUpAll(() => HttpOverrides.global = null);
  setUp(PlaybackArtCache.resetKeyForTesting);

  test('artwork HMAC persists, varies by secret, and matches Kotlin keys', () async {
    final directory = await _tempCacheDir();
    await PlaybackArtCache.initializeKey(supportDirectory: directory);
    final key = PlaybackArtCache.fileKey('al-1/x');
    expect(key, matches(RegExp(r'^[a-f0-9]{32}$')));
    expect(PlaybackArtCache.fileKey('al-1_x'), isNot(key));
    PlaybackArtCache.resetKeyForTesting();
    await PlaybackArtCache.initializeKey(supportDirectory: directory);
    expect(PlaybackArtCache.fileKey('al-1/x'), key);
    await File('${directory.path}/navis_art_key')
        .writeAsBytes(List<int>.filled(32, 7));
    PlaybackArtCache.resetKeyForTesting();
    await PlaybackArtCache.initializeKey(supportDirectory: directory);
    expect(PlaybackArtCache.fileKey('al-1/x'), isNot(key));
    expect(
      PlaybackArtCache.fileKey('al-1/x'),
      Hmac(
        sha256,
        List<int>.filled(32, 7),
      ).convert(utf8.encode('al-1/x')).toString().substring(0, 32),
    );
    final kotlin = await File(
      'android/app/src/main/kotlin/com/navis/app/navis/NavisArtworkProvider.kt',
    ).readAsString();
    final pattern = RegExp(r'COVER_KEY = Regex\("([^"\n]+)"\)')
        .firstMatch(kotlin)![1]!;
    expect(RegExp('^(?:$pattern)\$').hasMatch(key), isTrue);
    expect(RegExp('^(?:$pattern)\$').hasMatch('album-1'), isFalse);
    expect(RegExp('^(?:$pattern)\$').hasMatch('${key}a'), isFalse);
  });

  for (final allowed in [true, false]) {
    test('playback art uses the shared recorder (allowed=$allowed)', () async {
      await _tempCacheDir();
      final recorder = IntegrationCallRecorder(logCalls: false);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;
      server.listen((request) {
        requests++;
        request.response
          ..headers.contentType = ContentType('image', 'jpeg')
          ..add(<int>[0xff, 0xd8, 0xff, 1]);
        unawaited(request.response.close());
      });
      final cache = PlaybackArtCache(
        fileService: CoverArtHttpFileService(
          recorder: recorder,
          isServerUri: (_) => false,
          allowUri: (_) => allowed,
        ),
      );
      addTearDown(cache.dispose);
      final uri = Uri.parse(
        'http://127.0.0.1:${server.port}/cover.jpg?token=fixture-secret',
      );
      final path = await cache.getOrFetch('external', uri);
      expect(path, allowed ? isNotNull : isNull);
      expect(requests, allowed ? 1 : 0);
      final call = recorder.recentCalls().single;
      expect(call.service, IntegrationService.serverLinkedArtwork);
      expect(call.path, '/cover.jpg');
      expect(
        call.outcome,
        allowed ? IntegrationCallOutcome.ok : IntegrationCallOutcome.blocked,
      );
      if (allowed) {
        expect(await cache.getOrFetch('external', uri), path);
        expect(
          recorder.recentCalls(),
          hasLength(1),
          reason: 'memory cache hits do not record requests',
        );
      }
    });
  }

  for (final entry in <String, List<int>>{
    'avif': [0, 0, 0, 16, ...'ftypavif'.codeUnits, 0, 0, 0, 0],
    'heic': [0, 0, 0, 16, ...'ftypheic'.codeUnits, 0, 0, 0, 0],
    'tiff': [0x49, 0x49, 0x2a, 0],
  }.entries) {
    test('playback caches ${entry.key} server covers unchanged', () async {
      await _tempCacheDir();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response
          ..headers.contentType = ContentType('image', entry.key)
          ..add(entry.value);
        await request.response.close();
      });
      final cache = PlaybackArtCache();
      addTearDown(cache.dispose);
      final path = await cache.getOrFetch(
        'format-${entry.key}',
        Uri.parse('http://127.0.0.1:${server.port}/cover'),
      );
      expect(path, isNotNull);
      expect(await File(path!).readAsBytes(), entry.value);
    });
  }

  test('a cover file appears only once it is complete', () async {
    final temp = await _tempCacheDir();
    final firstChunkSent = Completer<void>();
    final release = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response
        ..headers.contentType = ContentType('image', 'jpeg')
        ..contentLength = 6
        ..add(<int>[0xff, 0xd8, 0xff]);
      await request.response.flush();
      firstChunkSent.complete();
      await release.future;
      request.response.add(<int>[4, 5, 6]);
      await request.response.close();
    });

    final cache = PlaybackArtCache();
    expect(cache.cachedPath('album-1'), isNull);
    final result = cache.getOrFetch(
      'album-1',
      Uri.parse('http://127.0.0.1:${server.port}/art'),
    );
    await firstChunkSent.future;
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Android's artwork provider serves this file to other apps by name, so
    // a half-written cover must never sit there.
    await PlaybackArtCache.initializeKey(supportDirectory: temp);
    final cover = File(
      '${temp.path}/navis_art_v2_${PlaybackArtCache.fileKey('album-1')}.jpg',
    );
    expect(cover.existsSync(), isFalse);
    expect(cache.cachedPath('album-1'), isNull);

    release.complete();
    expect(await result, cover.path);
    expect(await cover.length(), 6);
    expect(cache.cachedPath('album-1'), cover.path);
    expect(temp.listSync().map((entry) => entry.path), <String>[cover.path]);
  });

  test('an interrupted download leaves no cover behind', () async {
    final temp = await _tempCacheDir();
    // A raw socket, so the connection can drop mid-body.
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) {
      socket
        ..write(
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: image/jpeg\r\n'
          'Content-Length: 1000\r\n\r\n',
        )
        ..add(<int>[1, 2, 3]);
      unawaited(socket.flush().then((_) => socket.destroy()));
    });

    final cache = PlaybackArtCache();
    final result = await cache.getOrFetch(
      'album-2',
      Uri.parse('http://127.0.0.1:${server.port}/art'),
    );

    expect(result, isNull);
    expect(cache.cachedPath('album-2'), isNull);
    expect(temp.listSync(), isEmpty);
  });

  test('a stalled download is abandoned and can be retried', () async {
    final temp = await _tempCacheDir();
    var requests = 0;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final stalled = <Socket>[];
    addTearDown(() {
      for (final socket in stalled) {
        socket.destroy();
      }
    });
    server.listen((socket) {
      requests++;
      socket.write(
        'HTTP/1.1 200 OK\r\n'
        'Content-Type: image/jpeg\r\n'
        'Content-Length: 1000\r\n\r\n',
      );
      // Headers, then nothing more: the body never arrives.
      stalled.add(socket);
    });

    final cache = PlaybackArtCache(
      bodyIdleTimeout: const Duration(milliseconds: 200),
    );
    final uri = Uri.parse('http://127.0.0.1:${server.port}/art');

    expect(await cache.getOrFetch('album-3', uri), isNull);
    expect(temp.listSync(), isEmpty);
    // The cover is no longer pending, so the next request tries again.
    expect(await cache.getOrFetch('album-3', uri), isNull);
    expect(requests, 2);
  });

  test('consecutive art fetches reuse one keep-alive connection', () async {
    final temp = await Directory.systemTemp.createTemp('navis-art-cache-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => temp.path);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final clientPorts = <int>{};
    server.listen((request) {
      clientPorts.add(request.connectionInfo!.remotePort);
      request.response
        ..headers.contentType = ContentType('image', 'png')
        ..add(<int>[137, 80, 78, 71, 13, 10, 26, 10])
        ..close();
    });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await server.close(force: true);
      await temp.delete(recursive: true);
    });

    final cache = PlaybackArtCache();
    final base = 'http://127.0.0.1:${server.port}/art';
    final first = await cache.getOrFetch('album-1', Uri.parse('$base/1'));
    final second = await cache.getOrFetch('album-2', Uri.parse('$base/2'));

    expect(first, isNotNull);
    expect(second, isNotNull);
    expect(await File(second!).length(), 8);
    expect(clientPorts, hasLength(1));
  });

  test('a downloaded cover is used without any network fetch', () async {
    final temp = await Directory.systemTemp.createTemp('navis-art-cache-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => temp.path);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await temp.delete(recursive: true);
    });
    final stored = File('${temp.path}/stored-cover.jpg')
      ..writeAsBytesSync(<int>[0xFF, 0xD8, 0xFF, 1, 2]);
    final cache = PlaybackArtCache(
      readPermanentArtwork: (id) async => id == 'al-1' ? stored : null,
    );

    // Port 9 is closed: a network fetch would fail.
    final path = await cache.getOrFetch(
      'al-1',
      Uri.parse('http://127.0.0.1:9/art'),
    );

    expect(path, isNotNull);
    expect(
      path,
      endsWith('navis_art_v2_${PlaybackArtCache.fileKey('al-1')}.jpg'),
    );
    expect(File(path!).readAsBytesSync(), stored.readAsBytesSync());
    // Copied through a partial file that is renamed into place.
    expect(File('$path.part').existsSync(), isFalse);
    expect(cache.cachedPath('al-1'), path);
  });

  test('a cached entry whose file is gone is dropped and refetched', () async {
    final temp = await Directory.systemTemp.createTemp('navis-art-cache-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => temp.path);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await temp.delete(recursive: true);
    });
    final stored = File('${temp.path}/stored-cover.jpg')
      ..writeAsBytesSync(<int>[0xFF, 0xD8, 0xFF, 1, 2]);
    final cache = PlaybackArtCache(readPermanentArtwork: (id) async => stored);
    final path = (await cache.getOrFetch(
      'al-1',
      Uri.parse('http://127.0.0.1:9/art'),
    ))!;
    expect(cache.cachedPath('al-1'), path);

    // Android may clear the cache directory while the process lives.
    File(path).deleteSync();
    expect(cache.cachedPath('al-1'), isNull);
    expect(
      await cache.getOrFetch('al-1', Uri.parse('http://127.0.0.1:9/art')),
      path,
    );
    expect(File(path).existsSync(), isTrue);
    expect(cache.cachedPath('al-1'), path);
  });

  for (final entry in <String, List<int>>{
    'html': '<html>captive portal</html>'.codeUnits,
    'whitespace': '\n\n  \n'.codeUnits,
    'Forbidden': 'Forbidden'.codeUnits,
    'cloudflare 1010': 'error code: 1010'.codeUnits,
    'json array': '[1,2]'.codeUnits,
    'BOM and html': [0xEF, 0xBB, 0xBF, ...'<html>x</html>'.codeUnits],
  }.entries) {
    test('a ${entry.key} file at the cover path is downloaded again', () async {
      final temp = await _tempCacheDir();
      var requests = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        requests++;
        request.response.headers.contentType = ContentType('image', 'jpeg');
        request.response.add(<int>[0xff, 0xd8, 0xff, 1, 2, 3]);
        await request.response.close();
      });
      await PlaybackArtCache.initializeKey(supportDirectory: temp);
      final cover = File(
        '${temp.path}/navis_art_v2_${PlaybackArtCache.fileKey('al-1')}.jpg',
      )..writeAsBytesSync(entry.value);

      final path = await PlaybackArtCache().getOrFetch(
        'al-1',
        Uri.parse('http://127.0.0.1:${server.port}/art'),
      );

      expect(path, cover.path);
      expect(requests, 1);
      expect(PlaybackArtCache.isImageFile(cover.path), isTrue);
    });
  }

  test('an AVIF file at the cover path is reused', () async {
    final temp = await _tempCacheDir();
    await PlaybackArtCache.initializeKey(supportDirectory: temp);
    final avif = <int>[0, 0, 0, 16, ...'ftypavif'.codeUnits, 0, 0, 0, 0];
    final cover = File(
      '${temp.path}/navis_art_v2_${PlaybackArtCache.fileKey('al-1')}.jpg',
    )..writeAsBytesSync(avif);

    // Port 9 is closed: a download would fail.
    final path = await PlaybackArtCache().getOrFetch(
      'al-1',
      Uri.parse('http://127.0.0.1:9/art'),
    );

    expect(path, cover.path);
    expect(cover.readAsBytesSync(), avif);
  });

  test('isImageFile accepts JPEG, PNG and WebP headers only', () async {
    final dir = await Directory.systemTemp.createTemp('navis-art-magic-');
    addTearDown(() => dir.delete(recursive: true));
    String file(String name, List<int> bytes) =>
        (File('${dir.path}/$name')..writeAsBytesSync(bytes)).path;
    expect(
      PlaybackArtCache.isImageFile(file('a', [0xFF, 0xD8, 0xFF, 0])),
      isTrue,
    );
    expect(
      PlaybackArtCache.isImageFile(file('b', [0x89, 0x50, 0x4E, 0x47, 1])),
      isTrue,
    );
    expect(
      PlaybackArtCache.isImageFile(
        file('c', [...'RIFF'.codeUnits, 1, 2, 3, 4, ...'WEBP'.codeUnits]),
      ),
      isTrue,
    );
    expect(
      PlaybackArtCache.isImageFile(file('d', '<html>nope'.codeUnits)),
      isFalse,
    );
    expect(PlaybackArtCache.isImageFile(file('e', const [])), isFalse);
    expect(PlaybackArtCache.isImageFile('${dir.path}/missing'), isFalse);
    expect(PlaybackArtCache.isImageFile(dir.path), isFalse);
  });

  test('a durable cover that cannot be copied leaves nothing behind', () async {
    final temp = await _tempCacheDir();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response
        ..statusCode = HttpStatus.notFound
        ..close();
    });
    // The store names a file that is gone by the time it is copied.
    final missing = File('${temp.path}/stores/missing-cover.jpg');
    final cache = PlaybackArtCache(readPermanentArtwork: (_) async => missing);

    final path = await cache.getOrFetch(
      'al-2',
      Uri.parse('http://127.0.0.1:${server.port}/art'),
    );

    expect(path, isNull);
    expect(cache.cachedPath('al-2'), isNull);
    expect(temp.listSync(), isEmpty);
  });

  group('clear', () {
    test('the next server gets its own picture for the same id', () async {
      await _tempCacheDir();
      final cache = PlaybackArtCache();
      final first = await cache.getOrFetch('al-1', await _coverServer(1));
      expect(File(first!).readAsBytesSync().last, 1);

      await PlaybackArtCache.clear();

      expect(cache.cachedPath('al-1'), isNull);
      final second = await cache.getOrFetch('al-1', await _coverServer(2));
      expect(File(second!).readAsBytesSync().last, 2);
    });

    test('a fetch that ends afterwards stores and returns nothing', () async {
      final temp = await _tempCacheDir();
      final release = Completer<void>();
      final cache = PlaybackArtCache();
      final old = cache.getOrFetch('al-1', await _coverServer(1, release));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await PlaybackArtCache.clear();
      final next = await cache.getOrFetch('al-1', await _coverServer(2));
      release.complete();

      expect(await old, isNull);
      expect(File(next!).readAsBytesSync().last, 2);
      expect(cache.cachedPath('al-1'), next);
      expect(temp.listSync().map((entry) => entry.path), <String>[next]);
    });

    test('deletes its own files only, past one it cannot delete', () async {
      final temp = await _tempCacheDir();
      // A folder with content cannot be deleted as a file.
      final stuck = Directory('${temp.path}/navis_art_stuck.jpg')..createSync();
      File('${stuck.path}/inside').writeAsStringSync('x');
      final own = [
        'navis_art_v2_0123456789abcdef0123456789abcdef.jpg',
        'navis_art_v2_0123456789abcdef0123456789abcdef.jpg.part',
        'navis_art_v2_0123456789abcdef0123456789abcdef.jpg.3.part',
        'navis_art_0123456789abcdef0123456789abcdef.jpg',
        'navis_art_al-1_x.jpg',
      ];
      final foreign = [
        'navis_art_key',
        'my_navis_art_v2_0.jpg',
        'navis_art_notes.txt',
        'cover.jpg',
      ];
      for (final name in [...own, ...foreign]) {
        File('${temp.path}/$name').writeAsStringSync('x');
      }

      await PlaybackArtCache.clear();

      expect(
        temp
            .listSync()
            .map(
              (e) =>
                  e.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty),
            )
            .toSet(),
        {...foreign, 'navis_art_stuck.jpg'},
      );
    });

    for (final managerFails in [false, true]) {
      test('the app clear empties system covers and images in memory '
          '(cache manager fails=$managerFails)', () async {
        final temp = await _tempCacheDir();
        final cover = File('${temp.path}/navis_art_v2_0.jpg')
          ..writeAsStringSync('x');
        final images = PaintingBinding.instance.imageCache;
        images.putIfAbsent(
          'former-cover',
          () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
        );
        final container = ProviderContainer(
          overrides: [
            coverArtCacheManagerProvider.overrideWithValue(
              managerFails ? _FailingCacheManager() : _EmptyCacheManager(),
            ),
            systemArtworkCacheManagerProvider.overrideWithValue(
              _EmptyCacheManager(),
            ),
          ],
        );
        addTearDown(container.dispose);

        final clear = container.read(clearCoverArtCachesProvider)();
        await (managerFails
            ? expectLater(clear, throwsA(isA<FileSystemException>()))
            : clear);

        expect(cover.existsSync(), isFalse);
        expect(images.containsKey('former-cover'), isFalse);
        expect(images.liveImageCount, 0);
      });
    }
  });
}
