import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_media_kit/mediakit_player.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';

import '../../../../helpers/test_database.dart';
import 'navis_audio_handler_navigation_harness.dart';

/// What the desktop player is told to play instead of a local file it could
/// not open. The real player is in `local_file_stand_in_native_test.dart`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late HttpServer server;
  late NavisAudioHandler handler;
  late ControllableAudioPlayer player;
  late NavisDatabase database;
  late SubsonicApiClient api;
  late bool online;
  late int status;
  late String type;
  late int requests;

  String path(int song) => '${directory.path}/song-$song.mp3';

  List<Object?> kinds() => [
    for (final item in handler.queue.value) item.extras?['sourceKind'],
  ];

  Future<({String url, void Function() onOpened})?> ask(
    int song, {
    bool Function()? isWanted,
  }) => JustAudioMediaKit.standInForFile!(path(song), isWanted ?? () => true);

  setUp(() async {
    HttpOverrides.global = null;
    online = true;
    status = 200;
    type = 'audio/mpeg';
    requests = 0;
    directory = await Directory.systemTemp.createTemp('navis_stand_in_');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      request.response.statusCode = status;
      request.response.headers.set('Content-Type', type);
      await request.response.close();
    });
    api = SubsonicApiClient(
      idKey: '',
      baseUrl: 'http://127.0.0.1:${server.port}',
      authConfig: const SubsonicAuthConfig(
        username: 'user',
        password: 'password',
        apiVersion: '1.16.1',
      ),
      enableLogging: false,
    );
    (handler, player, database) = await createHandler(
      directory,
      3,
      desktopRuntimeOverride: true,
      readApiClient: () => api,
      readCanStream: () => online,
      reconcileNetwork: () async =>
          (connected: online, serverReachable: online),
    );
    await handler.replaceQueue(['song-0', 'song-1', 'song-2', 'song-1']);
    await pumpEventQueue();
    expect(kinds(), ['file', 'file', 'file', 'file']);
  });

  tearDown(() async {
    await handler.disposeHandler();
    expect(JustAudioMediaKit.standInForFile, isNull);
    await database.close();
    await server.close(force: true);
    await directory.delete(recursive: true);
  });

  Future<void> expectKept() async {
    expect(kinds(), ['file', 'file', 'file', 'file']);
    expect(File(path(1)).existsSync(), isTrue);
    expect(
      (await database.cacheDao.getCachedTrack('song-1'))?.filePath,
      path(1),
    );
  }

  test('a phone does not look for stand-ins', () async {
    JustAudioMediaKit.standInForFile = null;
    final (phone, _, database) = await createHandler(
      directory,
      1,
      desktopRuntimeOverride: false,
    );
    expect(JustAudioMediaKit.standInForFile, isNull);
    await phone.disposeHandler();
    await database.close();
  }, skip: !sqliteAvailable);

  test('every entry of the song becomes a stream once it opened', () async {
    final found = await ask(1);
    expect(Uri.parse(found!.url).queryParameters['id'], 'song-1');
    await expectKept();

    found.onOpened();
    expect(kinds(), ['file', 'directStream', 'file', 'directStream']);
    expect(handler.snapshot.currentSongId, 'song-0');
    expect(File(path(1)).existsSync(), isTrue);
    expect(
      (await database.cacheDao.getCachedTrack('song-1'))?.filePath,
      path(1),
    );
  }, skip: !sqliteAvailable);

  test('a like given while the stream opens stays', () async {
    final found = await ask(1);
    await handler.syncSongLikedState('song-1', liked: true);
    found!.onOpened();
    expect(handler.queue.value[1].extras?['liked'], isTrue);
    expect(handler.queue.value[3].extras?['liked'], isTrue);
  }, skip: !sqliteAvailable);

  test('a file that no song in the queue plays has no stream', () async {
    expect(await ask(9), isNull);
    expect(requests, 0);
  }, skip: !sqliteAvailable);

  test('offline the file fails and nothing changes', () async {
    online = false;
    expect(await ask(1), isNull);
    expect(requests, 0);
    await expectKept();
  }, skip: !sqliteAvailable);

  test('a song that left the server has no stream', () async {
    await database.customStatement(
      "update songs set server_deleted_at = 1 where id = 'song-1'",
    );
    expect(await ask(1), isNull);
    expect(requests, 0);
    await expectKept();
  }, skip: !sqliteAvailable);

  test('a server that does not answer with audio keeps the file', () async {
    status = 500;
    expect(await ask(1), isNull);
    status = 200;
    type = 'application/json';
    expect(await ask(1), isNull);
    expect(requests, 2);
    await expectKept();
  }, skip: !sqliteAvailable);

  test('a lookup nobody waits for sends nothing', () async {
    expect(await ask(1, isWanted: () => false), isNull);
    expect(requests, 0);
    await expectKept();
  }, skip: !sqliteAvailable);

  group('the player reports that it could not play', () {
    /// The entry the player is on fails. Its error is gone with the next seek.
    Future<void> fail(int entry, {int? code}) async {
      player
        ..index = entry
        ..state = ProcessingState.loading;
      player.playbackEvents.add(player.playbackEvent);
      player
        ..state = ProcessingState.idle
        ..errorCode = code ?? MediaKitPlayer.kUnopenedFileErrorCode;
      player.playbackEvents.add(player.playbackEvent);
      player.errorCode = null;
      await pumpEventQueue();
    }

    void expectOn(int entry, {required bool playing}) {
      expect(player.index, entry);
      expect(handler.snapshot.currentIndex, entry);
      expect(player.isPlaying, playing);
      expect(handler.snapshot.queueSongIds, [
        'song-0', 'song-1', 'song-2', 'song-1', //
      ]);
    }

    test('a local file: the next song plays', () async {
      await fail(1);
      expectOn(2, playing: true);
      await expectKept();
    }, skip: !sqliteAvailable);

    test('a local file while paused: it moves on in silence', () async {
      await handler.pause();
      await fail(1);
      expectOn(2, playing: false);
    }, skip: !sqliteAvailable);

    test('anything else keeps the song', () async {
      await fail(1, code: MediaKitPlayer.kErrorCode);
      expectOn(1, playing: true);
    }, skip: !sqliteAvailable);

    test('a third file in a row stops it, and Play starts to count '
        'again', () async {
      for (final entry in [0, 1, 2]) {
        await fail(entry);
      }
      expectOn(2, playing: false);
      await handler.play();
      await pumpEventQueue();
      expectOn(2, playing: true);
      await fail(2);
      expectOn(3, playing: true);
    }, skip: !sqliteAvailable);

    test('the last song stops it, unless all repeat', () async {
      await fail(3);
      expectOn(3, playing: false);
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      await handler.play();
      await pumpEventQueue();
      await fail(3);
      expectOn(0, playing: true);
    }, skip: !sqliteAvailable);

    test('Play while it stops is not lost', () async {
      final gate = player.pauseGate = Completer<void>();
      await fail(3);
      await handler.play();
      expect(player.isPlaying, isFalse);
      gate.complete();
      await pumpEventQueue();
      expectOn(3, playing: true);
    }, skip: !sqliteAvailable);

    test('the song Next goes to, before Next is done', () async {
      final gate = player.seekGate = Completer<void>();
      await handler.skipToNext();
      await pumpEventQueue();
      await fail(1);
      expectOn(2, playing: true);
      gate.complete();
      await pumpEventQueue();
      expectOn(2, playing: true);
    }, skip: !sqliteAvailable);

    test('the song that Next leaves', () async {
      final gate = player.seekGate = Completer<void>();
      await handler.skipToNext();
      await pumpEventQueue();
      await fail(0);
      gate.complete();
      await pumpEventQueue();
      expectOn(1, playing: true);
    }, skip: !sqliteAvailable);
  });
}
