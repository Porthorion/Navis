import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_media_kit/mediakit_player.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    show
        AudioPlayerPlatform,
        ConcatenatingInsertAllRequest,
        InitRequest,
        JustAudioPlatform,
        ProgressiveAudioSourceMessage;
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/domain/streaming_quality.dart';

import '../../../../helpers/test_database.dart';
import 'navis_audio_handler_navigation_harness.dart';

/// Desktop with a real libmpv and no sound: a local file that libmpv cannot
/// open. Give the library with `NAVIS_TEST_LIBMPV=<path>`; see
/// docs/development/development-workflow.md.
final String? _libmpv = Platform.environment['NAVIS_TEST_LIBMPV'];

String? get _skip {
  if (_libmpv == null) return 'NAVIS_TEST_LIBMPV does not name a libmpv.';
  try {
    DynamicLibrary.open(_libmpv!);
    // ignore: avoid_catching_errors, reason: how a missing library is reported.
  } on ArgumentError catch (error) {
    return 'libmpv cannot be loaded: ${error.message}';
  }
  return sqliteAvailable ? null : 'No SQLite.';
}

const _userAgent = 'Navis Desktop';
const _tick = Duration(milliseconds: 15);
const _nearEnd = Duration(milliseconds: 18500);
const _smallWindow = NavisQueueWindow(
  deferThreshold: 40,
  ahead: 8,
  lowWater: 2,
  page: 8,
  nearJump: 16,
  behind: 4,
  trimSlack: 2,
);

/// 20 seconds of silence.
final Uint8List _audio = () {
  const rate = 8000;
  const size = rate * 2 * 20;
  final wav = ByteData(44 + size);
  void text(int at, String value) {
    for (var i = 0; i < 4; i++) {
      wav.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  text(8, 'WAVE');
  text(12, 'fmt ');
  text(36, 'data');
  wav
    ..setUint32(4, 36 + size, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, size, Endian.little);
  return wav.buffer.asUint8List();
}();

final _damaged = Uint8List(_audio.length);

/// Keeps the player it made last, to take its audio output away.
class _Platform extends JustAudioMediaKit {
  late MediaKitPlayer player;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      player = await super.init(request) as MediaKitPlayer;
}

/// Runs [onLookup] while the song of the file is read.
class _LibraryDao extends LibraryDao {
  new(super.attachedDatabase, this.onLookup);
  final Future<void> Function() onLookup;

  @override
  Future<SongsTableData?> getSongById(String songId) async {
    await onLookup();
    return await super.getSongById(songId);
  }
}

class _Rig {
  new({
    this.downloads = false,
    this.window = _smallWindow,
    int length = 6,
    this.transcoded = false,
  }) : songs = [for (var i = 0; i < length; i++) 'song-$i'];

  final List<String> songs;
  final NavisQueueWindow window;

  /// Streams are transcoded, and the server starts one at an offset.
  final bool transcoded;

  /// The stream arrives at playing speed, without ranges, and the download of
  /// Navis never ends: a seek ahead of it needs the offset.
  bool slow = false;

  /// The offset of every stream request, as `song@seconds`.
  final requests = <String>[];

  late NavisAudioHandler handler;
  late NavisDatabase database;
  final scrobbles = NoopScrobbleService();
  late bool _crossfade;
  late Directory directory;
  late HttpServer server;
  bool online = true;

  /// How the server answers: `ok`, `500`, `hang` or `unknown` (it does not have
  /// the song); `drop` and `hold` answer Navis, but drop the connection of
  /// libmpv or leave it waiting.
  String answers = 'ok';

  /// What happens while the song is read, the network checked and the stream
  /// probed.
  Future<void> Function()? onLookup;
  Future<void> Function()? onReconcile;
  Future<void> Function()? onProbe;

  /// How libmpv named itself to the server: a proxy may refuse strangers.
  final libmpvAgents = <String>{};

  /// The songs that played, in order.
  final heard = <String>[];

  final _positions = <int, int>{};
  final _uris = <int, String>{};
  late final Timer _sampler;

  /// Downloads instead of files of the rolling cache.
  final bool downloads;

  /// A file of the rolling cache has the path Navis itself streams it to.
  File file(int song) => File(
    downloads
        ? '${directory.path}/Sigur Rós - #$song 100% (a b) ä.mp3'
        : '${directory.path}/audio/rolling/${sha1.convert(utf8.encode('song-$song::original::original::unknown'))}.bin',
  );

  Future<void> start({bool crossfade = false}) async {
    _crossfade = crossfade;
    directory = await Directory.systemTemp.createTemp('navis-stand-in-');
    Directory('${directory.path}/audio/rolling').createSync(recursive: true);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(_answer(request)));
    await _open();
    _sampler = Timer.periodic(_tick, (_) => _sample());
  }

  /// The app starts, on what [saved] holds if it ran before.
  Future<void> _open({NavisDatabase? saved}) async {
    final api = SubsonicApiClient(
      idKey: '',
      baseUrl: 'http://127.0.0.1:${server.port}',
      authConfig: const SubsonicAuthConfig(
        username: 'user',
        password: 'password',
        apiVersion: '1.16.1',
      ),
      enableLogging: false,
    );
    final (created, _, opened) = await createHandler(
      directory,
      songs.length,
      cacheSongs: false,
      streamingQuality: transcoded
          ? const StreamingQuality(
              label: 'low',
              format: 'opus',
              maxBitRate: 128,
            )
          : const StreamingQuality(label: 'original'),
      supportsTranscodeOffset: transcoded,
      desktopRuntimeOverride: true,
      sharedDatabase: saved,
      crossfade: _crossfade,
      sidecarStreams: true,
      queueWindow: window,
      rollingCacheBudgetBytes: 1 << 30,
      readApiClient: () => api,
      readCanStream: () => online,
      reconcileNetwork: () async {
        await onReconcile?.call();
        return (connected: online, serverReachable: online);
      },
      createLibraryDao: (database) =>
          _LibraryDao(database, () async => await onLookup?.call()),
      deckFactory: _deck,
      scrobbleService: scrobbles,
      crossfadeDeckFactory: _deck,
      seed: (database) async {
        if (saved != null) return;
        await database.customStatement('update songs set duration = 20');
        for (var i = 0; i < songs.length; i++) {
          file(i).writeAsBytesSync(_audio);
          await database.cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: 'song-$i',
              filePath: file(i).path,
              fileSize: _audio.length,
              format: 'mp3',
              cacheType: downloads ? CacheType.permanent : CacheType.rolling,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime.now(),
            ),
          );
        }
      },
    );
    handler = created;
    database = opened;
  }

  /// Both decks are real ones: a fake would "play" a file nobody opened.
  LocalNavisPlayer _deck() => LocalNavisPlayer(
    userAgent: _userAgent,
    handleInterruptions: false,
    useProxyForRequestHeaders: false,
    activateAudioSession: (_) async => true,
  );

  /// Closes the app and starts it again.
  Future<void> restart() async {
    await handler.savePlaybackNow();
    await handler.disposeHandler().timeout(const Duration(seconds: 5));
    await _open(saved: database);
  }

  /// [song] is on screen and saved with the whole queue, from [positionMs] on,
  /// and the app starts again on it.
  Future<void> expectRestartsOn(
    String song, {
    Object positionMs = 0,
    List<String>? ids,
  }) async {
    final queued = ids ?? songs;
    expect(current, song);
    // The save must not need the app to close: it can be killed.
    await rest(700);
    for (final closed in [false, true]) {
      if (closed) await restart();
      final state = await database.playQueueDao.getQueueState();
      final saved = await database.playQueueDao.getQueueSongIds();
      expect(saved, queued, reason: 'closed: $closed');
      expect(state?.currentIndex, queued.indexOf(song), reason: '$closed');
      expect(state?.positionMs, positionMs, reason: 'closed: $closed');
    }
    expect(await until(() => handler.snapshot.queueSongIds.isNotEmpty), isTrue);
    expectQueue(ids);
    expect(current, song);
    expect(handler.snapshot.position.inMilliseconds, positionMs);
    expect(handler.snapshot.playing, isFalse);
  }

  Future<void> _answer(HttpRequest request) async {
    final userAgent = request.headers.value('user-agent') ?? '';
    final byLibmpv = request.headers.value('range') != null;
    if (byLibmpv) libmpvAgents.add(userAgent);
    // The probe, or the download of the song.
    final byNavis = !byLibmpv;
    final response = request.response;
    if (answers == 'hang') return;
    try {
      if (byNavis) await onProbe?.call();
      if (answers == 'hold' && !byNavis) return;
      if (answers == 'drop' && !byNavis) {
        (await response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      final offset = int.parse(
        request.uri.queryParameters['timeOffset'] ?? '0',
      );
      requests.add('${request.uri.queryParameters['id']}@$offset');
      if (transcoded) {
        await _answerTranscoded(request, offset, byLibmpv: byLibmpv);
        return;
      }
      if (answers == '500') {
        response.statusCode = 500;
      } else if (answers == 'unknown') {
        response.headers.contentType = ContentType.json;
        response.write('{"subsonic-response":{"status":"failed"}}');
      } else {
        final range = request.headers.value('range');
        final from = range == null
            ? 0
            : int.parse(RegExp(r'\d+').firstMatch(range)![0]!);
        if (range != null) {
          response.statusCode = 206;
          response.headers.set(
            'Content-Range',
            'bytes $from-${_audio.length - 1}/${_audio.length}',
          );
        }
        response.headers.set('Accept-Ranges', 'bytes');
        response.headers.set('Content-Type', 'audio/wav');
        response.contentLength = _audio.length - from;
        response.add(Uint8List.sublistView(_audio, from));
      }
      await response.close();
    } on Object {
      // The client went away.
    }
  }

  Future<void> _answerTranscoded(
    HttpRequest request,
    int offset, {
    required bool byLibmpv,
  }) async {
    // 16000 bytes a second.
    final body = _audio.sublist(0, _audio.length - offset * 16000);
    ByteData.view(body.buffer)
      ..setUint32(4, body.length - 8, Endian.little)
      ..setUint32(40, body.length - 44, Endian.little);
    final response = request.response..bufferOutput = false;
    response.headers.set('Content-Type', 'audio/wav');
    if (!slow) {
      response.add(body);
    } else if (!byLibmpv) {
      response.add(Uint8List.sublistView(body, 0, 4096));
      await response.flush();
      return;
    } else {
      for (var at = 0; at < body.length; at += 1600) {
        response.add(
          Uint8List.sublistView(body, at, math.min(at + 1600, body.length)),
        );
        await response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    await response.close();
  }

  void _sample() {
    final states = JustAudioMediaKit.debugTransportStates() ?? const [];
    final uris = JustAudioMediaKit.debugCurrentMediaUris() ?? const [];
    for (var i = 0; i < states.length; i++) {
      final at = states[i]['positionMs']! as int;
      final before = _positions[i];
      _positions[i] = at;
      final uri = uris[i] ?? '';
      // The last tick of the song before can come after the entry changed.
      if (_uris[i] != uri) {
        _uris[i] = uri;
        continue;
      }
      // Not a seek: the clock of a playing song.
      if (before == null || at <= before || at - before > 400) continue;
      // A file is a plain path here.
      final song = uri.contains('://')
          ? Uri.parse(uri).queryParameters['id'] ?? uri
          : songs.firstWhere(
              (id) => file(songs.indexOf(id)).path == uri,
              orElse: () => uri,
            );
      if (states[i]['playing'] != true) continue;
      if (heard.lastOrNull != song) heard.add(song);
    }
  }

  String? get current => handler.snapshot.currentSongId;

  String? get kind => handler.mediaItem.value?.extras?['sourceKind'] as String?;

  Future<bool> until(
    bool Function() condition, [
    Duration limit = const Duration(seconds: 8),
  ]) async {
    final clock = Stopwatch()..start();
    while (!condition()) {
      if (clock.elapsed > limit) return false;
      await Future<void>.delayed(_tick);
    }
    return true;
  }

  Future<void> rest([int milliseconds = 1200]) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  /// [song] is what plays, and it plays on under its own title.
  Future<void> expectPlays(String song) async {
    expect(
      await until(() => heard.lastOrNull == song && current == song),
      isTrue,
      reason: 'heard $heard, title $current',
    );
    final count = heard.length;
    await rest();
    expect(heard.skip(count), isEmpty, reason: 'heard $heard');
    expect(current, song);
    expect(handler.mediaItem.value?.id, song);
    expect(await isAudible(), isTrue, reason: 'heard $heard');
  }

  /// A slow machine can take long to get there.
  Future<void> expectTitle(String song) async => expect(
    await until(() => current == song, const Duration(seconds: 30)),
    isTrue,
    reason: 'heard $heard, title $current',
  );

  /// Nothing plays and [song] keeps its title.
  Future<void> expectSilentOn(String song, {int after = 2500}) async {
    await expectTitle(song);
    await rest(after);
    expect(await isAudible(), isFalse, reason: 'heard $heard');
    expect(current, song, reason: 'heard $heard');
  }

  Future<bool> isAudible() async {
    int sum() => (JustAudioMediaKit.debugTransportStates() ?? const []).fold(
      0,
      (total, state) => total + (state['positionMs']! as int),
    );
    final before = sum();
    await rest(400);
    return sum() - before > 100;
  }

  /// Starts at [startIndex], and damages the files of [damaged] once queued.
  Future<void> queue({
    int startIndex = 0,
    List<int> damaged = const [],
    bool gone = false,
  }) async {
    for (final song in damaged) {
      if (!gone) file(song).writeAsBytesSync(_damaged);
    }
    await handler.replaceQueue(songs, startIndex: startIndex);
    await expectPlays('song-$startIndex');
    for (final song in damaged) {
      if (gone) file(song).deleteSync();
    }
  }

  /// The rest of the queue is as it was: no row lost, added or moved.
  void expectQueue([List<String>? ids]) =>
      expect(handler.snapshot.queueSongIds, ids ?? songs);

  Future<void> loseOutput(MediaKitPlayer player) =>
      player.setAudioDevice('alsa/navis-none');

  /// Puts a good copy of [song] at its path, as a download does.
  Future<void> download(int song) async {
    final part = File('${file(song).path}.part')..writeAsBytesSync(_audio);
    part.renameSync(file(song).path);
  }

  Future<void> expectIntact(int song, {required bool good}) async {
    expect(file(song).readAsBytesSync(), good ? _audio : _damaged);
    final row = await database.cacheDao.getCachedTrack('song-$song');
    expect(row?.filePath, file(song).path);
  }

  Future<void> stop() async {
    _sampler.cancel();
    await handler.disposeHandler().timeout(const Duration(seconds: 5));
    await database.close();
    await server.close(force: true);
    directory.deleteSync(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final skip = _skip;
  final platform = _Platform();
  late _Rig rig;

  setUpAll(() {
    HttpOverrides.global = null;
    AudioServicePlatform.instance = NoOpAudioService();
    if (skip != null) return;
    JustAudioMediaKit.audioDevice = 'null';
    JustAudioMediaKit.ensureInitialized(libmpv: _libmpv);
    JustAudioPlatform.instance = platform;
  });

  void run(
    String name,
    Future<void> Function() body, {
    bool crossfade = false,
    bool downloads = false,
    int length = 6,
    NavisQueueWindow window = _smallWindow,
    bool transcoded = false,
  }) => test(name, () async {
    rig = _Rig(
      downloads: downloads,
      length: length,
      window: window,
      transcoded: transcoded,
    );
    await rig.start(crossfade: crossfade);
    try {
      await body();
    } finally {
      await rig.stop();
    }
  }, skip: skip);

  /// Next while just_audio starts a player again leaves a volume write behind
  /// that fails. The app logs it; a test would fail.
  Future<void> ignoringInterruptions(Future<void> Function() body) {
    final done = Completer<void>();
    final outer = Zone.current;
    runZonedGuarded(() => done.complete(body()), (error, stack) {
      if (error is PlayerInterruptedException) return;
      if (done.isCompleted) return outer.handleUncaughtError(error, stack);
      done.completeError(error, stack);
    });
    return done.future;
  }

  /// Song 0 streams and now has a file, so a jump away swaps the file in
  /// behind it. Returns every title shown from here on.
  Future<List<String?>> streamingWithAFile() async {
    await rig.database.cacheDao.removeCachedTrack('song-0');
    if (rig.file(0).existsSync()) rig.file(0).deleteSync();
    await rig.handler.replaceQueue(rig.songs);
    expect(
      await rig.until(() => rig.file(0).existsSync() && rig.heard.isNotEmpty),
      isTrue,
    );
    expect(rig.kind, 'directStream');
    await rig.rest();
    final named = <String?>[];
    final items = rig.handler.mediaItem.listen((item) => named.add(item?.id));
    addTearDown(items.cancel);
    return named;
  }

  Future<List<String>> history() async => [
    for (final row
        in await rig.database.select(rig.database.playHistoryTable).get())
      row.songId,
  ]..sort();

  /// Exactly [songs] were written, sent as now playing and shown, once each.
  Future<void> expectListened(List<String?> named, List<String> songs) async =>
      expect(
        (await history(), rig.scrobbles.nowPlaying, named.toSet()).toString(),
        (songs, songs, songs.toSet()).toString(),
      );

  run('a jump while the song left becomes its file names no other song '
      '(#1898)', () async {
    final named = await streamingWithAFile();

    await rig.handler.playFromIndex(3);
    await rig.expectPlays('song-3');

    await expectListened(named, ['song-0', 'song-3']);
    rig.expectQueue();
  });

  run('the song jumped to ends right after the swap: the next one counts once '
      '(#1898)', () async {
    final named = await streamingWithAFile();

    await rig.handler.playFromIndex(3);
    await rig.handler.seek(_nearEnd);
    await rig.expectPlays('song-4');

    await expectListened(named, ['song-0', 'song-3', 'song-4']);
    rig.expectQueue();
  });

  for (final overtaking in [false, true]) {
    final name = overtaking ? 'one overtaking the other' : 'in a row';
    run('two quick jumps $name name no other song (#1898)', () async {
      final named = await streamingWithAFile();

      final first = rig.handler.playFromIndex(3);
      if (!overtaking) await first;
      await rig.handler.playFromIndex(5);
      await first;
      await rig.expectPlays('song-5');

      // Whether the song in between got as far as a listen depends on timing.
      final written = await history();
      expect(written, containsAll(['song-0', 'song-5']));
      for (final songs in [written, rig.scrobbles.nowPlaying]) {
        expect(songs.toSet(), hasLength(songs.length), reason: '$songs');
      }
      for (final songs in [written, rig.scrobbles.nowPlaying, named]) {
        expect(songs, everyElement(isIn(['song-0', 'song-3', 'song-5'])));
      }
      rig.expectQueue();
    });
  }

  final commands = <String, Future<void> Function()>{
    'a tap': () => rig.handler.playFromIndex(1),
    'Next': () => rig.handler.skipToNext(),
    'its natural turn': () => rig.handler.seek(_nearEnd),
  };

  for (final (gone, downloads) in [
    (false, false),
    (false, true),
    (true, false),
    (true, true),
  ]) {
    final file =
        '${gone ? 'a missing' : 'a damaged'} '
        '${downloads ? 'download' : 'cache file'}';
    for (final MapEntry(key: how, value: go) in commands.entries) {
      run('$file reached by $how plays as its stream', () async {
        await rig.queue(damaged: [1], gone: gone);
        unawaited(go());
        await rig.expectPlays('song-1');
        expect(rig.heard, ['song-0', 'song-1']);
        expect(rig.kind, 'directStream');
        expect(rig.libmpvAgents, {_userAgent});
        if (!gone) await rig.expectIntact(1, good: false);
        expect(await rig.database.cacheDao.getCachedTrack('song-1'), isNotNull);
      }, downloads: downloads);
    }

    run('a queue that starts on $file', () async {
      if (gone) {
        // The queue finds a file that is gone by itself.
        rig.file(1).deleteSync();
      } else {
        rig.file(1).writeAsBytesSync(_damaged);
      }
      unawaited(rig.handler.replaceQueue(rig.songs, startIndex: 1));
      await rig.expectPlays('song-1');
      expect(rig.heard, ['song-1']);
      expect(rig.kind, 'directStream');
      await rig.handler.skipToNext();
      await rig.expectPlays('song-2');
    }, downloads: downloads);
  }

  run('Repeat all onto a damaged last song', () async {
    await rig.queue(startIndex: 4, damaged: [5]);
    await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
    await rig.handler.skipToNext();
    await rig.expectPlays('song-5');
    expect(rig.heard, ['song-4', 'song-5']);
  });

  run('Next while the song before finishes its own cache file', () async {
    await rig.database.customStatement(
      "delete from cached_tracks where song_id = 'song-1'",
    );
    rig.file(1).deleteSync();
    rig.file(2).writeAsBytesSync(_damaged);
    await rig.handler.replaceQueue(rig.songs, startIndex: 1);
    await rig.expectPlays('song-1');
    await rig.handler.skipToNext();
    await rig.expectPlays('song-2');
    expect(rig.heard, ['song-1', 'song-2']);
    await rig.expectIntact(2, good: false);
  });

  run('a second tap while the first one waits', () async {
    await rig.queue(damaged: [1]);
    rig.onReconcile = () => rig.rest(500);
    unawaited(rig.handler.playFromIndex(1));
    await rig.rest(200);
    await rig.handler.playFromIndex(1);
    await rig.expectPlays('song-1');
    expect(rig.heard, ['song-0', 'song-1']);
  });

  run('offline the last song stays silent on its title, then Pause and Play '
      'stream it', () async {
    rig.online = false;
    await rig.queue(startIndex: 4, damaged: [5]);
    unawaited(rig.handler.playFromIndex(5));
    await rig.expectSilentOn('song-5');
    for (var i = 0; i < 2; i++) {
      await rig.handler.pause();
      await rig.handler.play();
      await rig.expectSilentOn('song-5');
    }
    rig.online = true;
    await rig.handler.pause();
    await rig.handler.play();
    await rig.expectPlays('song-5');
    rig.expectQueue();
    await rig.expectIntact(5, good: false);
  });

  run('a good file that lost its audio output resumes at its place', () async {
    await rig.queue(startIndex: 5);
    await rig.handler.seek(const Duration(seconds: 10));
    await rig.rest();
    await rig.loseOutput(platform.player);
    await rig.expectSilentOn('song-5');
    await rig.handler.pause();
    await rig.handler.play();
    await rig.expectPlays('song-5');
    expect(
      rig.handler.snapshot.position,
      greaterThan(const Duration(seconds: 10)),
    );
    expect(rig.kind, 'file');
  });

  for (final answers in ['500', 'hang', 'drop']) {
    run('a server that answers "$answers" keeps the last song', () async {
      await rig.queue(damaged: [5]);
      rig.answers = answers;
      unawaited(rig.handler.playFromIndex(5));
      await rig.expectSilentOn('song-5', after: 5000);
      await rig.expectIntact(5, good: false);
      await rig.handler.seek(const Duration(seconds: 5));
      rig.answers = 'ok';
      await rig.handler.playFromIndex(5);
      await rig.expectPlays('song-5');
    });
  }

  for (final answers in ['500', 'drop']) {
    run('a last song streamed once stays silent when the server then answers '
        '"$answers"', () async {
      await rig.queue(startIndex: 4, damaged: [5]);
      await rig.handler.skipToNext();
      await rig.expectPlays('song-5');
      await rig.handler.playFromIndex(4);
      await rig.expectPlays('song-4');
      rig.answers = answers;
      unawaited(rig.handler.skipToNext());
      await rig.expectSilentOn('song-5', after: 5000);
      rig.answers = 'ok';
      await rig.handler.pause();
      await rig.handler.play();
      await rig.expectPlays('song-5');
    });
  }

  // Streamed once, the song counts as a stream; now nothing opens it.
  for (final answers in ['offline', '500', 'hang', 'drop']) {
    for (final MapEntry(key: how, value: go) in commands.entries) {
      run('streamed once, then passed over by $how ($answers)', () async {
        await rig.queue(damaged: [1]);
        await rig.handler.playFromIndex(1);
        await rig.expectPlays('song-1');
        await rig.handler.playFromIndex(0);
        await rig.expectPlays('song-0');
        rig.online = answers != 'offline';
        rig.answers = answers;
        final clock = Stopwatch()..start();
        unawaited(go());
        expect(
          await rig.until(
            () => rig.heard.last == 'song-2',
            const Duration(seconds: 30),
          ),
          isTrue,
          reason: 'heard ${rig.heard}, title ${rig.current}',
        );
        // ignore: avoid_print
        print('TOOK $answers $how ${clock.elapsedMilliseconds}');
        await rig.expectPlays('song-2');
        expect(rig.heard, ['song-0', 'song-1', 'song-0', 'song-2']);
        rig.expectQueue();
      });
    }
  }

  final reasons = <String, Future<void> Function()>{
    'offline': () async => rig.online = false,
    'with a server error': () async => rig.answers = '500',
    'with a server that does not know the song': () async =>
        rig.answers = 'unknown',
    'with a song that left the server': () => rig.database.customStatement(
      "update songs set server_deleted_at = 1 where id = 'song-1'",
    ),
    'with a server that hangs': () async => rig.answers = 'hang',
    'with a stream that does not open': () async => rig.answers = 'drop',
    'with a lookup that throws': () async =>
        rig.onLookup = () async => throw StateError('no database'),
  };

  for (final MapEntry(key: reason, value: prepare) in reasons.entries) {
    for (final MapEntry(key: how, value: go) in commands.entries) {
      for (final (gone, downloads) in [
        (false, false),
        if (how == 'its natural turn') ...[(false, true), (true, false)],
      ]) {
        run('passed over $reason, reached by $how '
            '(gone: $gone, downloads: $downloads)', () async {
          await rig.queue(damaged: [1], gone: gone);
          await prepare();
          unawaited(go());
          await rig.expectPlays('song-2');
          expect(rig.heard, ['song-0', 'song-2']);
          expect(rig.kind, 'file');
          rig.expectQueue();
          if (!gone) await rig.expectIntact(1, good: false);
          expect(
            await rig.database.cacheDao.getCachedTrack('song-1'),
            isNotNull,
          );
        }, downloads: downloads);
      }
    }
  }

  run('Previous onto a song that is passed over', () async {
    rig.online = false;
    await rig.queue(startIndex: 2, damaged: [1]);
    unawaited(rig.handler.skipToPrevious());
    expect(await rig.until(() => rig.current == 'song-1'), isTrue);
    await rig.expectPlays('song-2');
    rig.expectQueue();
  });

  for (final MapEntry(key: how, value: go) in commands.entries) {
    run('two in a row are passed over, by $how', () async {
      rig.online = false;
      await rig.queue(damaged: [1, 2]);
      unawaited(go());
      await rig.expectPlays('song-3');
      expect(rig.heard, ['song-0', 'song-3']);
      rig.expectQueue();
    });

    run('after three in a row it stops, and Play goes on, by $how', () async {
      rig.online = false;
      await rig.queue(damaged: [1, 2, 3]);
      unawaited(go());
      expect(await rig.until(() => rig.current == 'song-3'), isTrue);
      await rig.expectSilentOn('song-3');
      expect(rig.handler.snapshot.playing, isFalse);
      await rig.handler.play();
      await rig.expectPlays('song-4');
      expect(rig.heard, ['song-0', 'song-4']);
      rig.expectQueue();
    });
  }

  for (final repeat in [false, true]) {
    run(
      'all songs bad: every Play gets further (repeat all: $repeat)',
      () async {
        rig.online = false;
        await rig.queue(damaged: [1, 2, 3, 4, 5]);
        if (repeat) {
          await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
        }
        rig.file(0).writeAsBytesSync(_damaged);
        var tries = 0;
        final ask = JustAudioMediaKit.standInForFile!;
        JustAudioMediaKit.standInForFile = (path, isWanted) {
          tries++;
          return ask(path, isWanted);
        };
        unawaited(rig.handler.skipToNext());
        expect(await rig.until(() => rig.current == 'song-3'), isTrue);
        await rig.expectSilentOn('song-3');
        expect(tries, 3);
        await rig.handler.play();
        expect(await rig.until(() => rig.current == 'song-5'), isTrue);
        await rig.expectSilentOn('song-5');
        expect(tries, 6);
        await rig.handler.play();
        final end = repeat ? 'song-1' : 'song-5';
        expect(await rig.until(() => rig.current == end), isTrue);
        await rig.expectSilentOn(end);
        expect(tries, repeat ? 9 : 7);
        expect(rig.heard, ['song-0']);
        expect(rig.handler.snapshot.playing, isFalse);
        rig.expectQueue();
        // One download later the queue plays again.
        final next = repeat ? 2 : 5;
        await rig.download(next);
        await rig.handler.play();
        await rig.expectPlays('song-$next');
        JustAudioMediaKit.standInForFile = null;
      },
    );
  }

  // The first song played of a new queue is bad.
  const fresh = ['song-5', 'song-6', 'song-7', 'song-3', 'song-4'];

  /// Taps [fresh] at [start] while another queue plays, with the files of
  /// [damaged] bad.
  Future<void> tapNewQueue(
    int start,
    List<int> damaged, {
    bool autoPlay = true,
  }) async {
    await rig.queue();
    for (final song in damaged) {
      rig.file(song).writeAsBytesSync(_damaged);
    }
    await expectLater(
      rig.handler.replaceQueue(fresh, startIndex: start, autoPlay: autoPlay),
      throwsA(isA<UnopenedFileException>()),
    );
  }

  /// [song] of [fresh] is on screen, and saved with the whole queue.
  Future<void> expectSavedOn(String song) async {
    await rig.handler.savePlaybackNow();
    final state = await rig.database.playQueueDao.getQueueState();
    expect(await rig.database.playQueueDao.getQueueSongIds(), fresh);
    expect(state?.currentIndex, fresh.indexOf(song));
    expect(rig.current, song);
    rig.expectQueue(fresh);
  }

  for (final answers in ['offline', '500', 'hang']) {
    for (final start in [0, 2]) {
      run('a new queue tapped on a damaged song at row $start plays the next '
          '($answers)', () async {
        if (answers == 'offline') {
          rig.online = false;
        } else {
          rig.answers = answers;
        }
        await tapNewQueue(start, [start == 0 ? 5 : 7]);
        await rig.expectPlays(fresh[start + 1]);
        await expectSavedOn(fresh[start + 1]);
      }, length: 8);
    }
  }

  run('a new queue prepared paused on a damaged song does not start', () async {
    rig.online = false;
    await tapNewQueue(0, [5], autoPlay: false);
    expect(await rig.until(() => rig.current == 'song-6'), isTrue);
    await rig.expectSilentOn('song-6');
    expect(rig.handler.snapshot.playing, isFalse);
    expect(rig.heard, ['song-0']);
    await expectSavedOn('song-6');
  }, length: 8);

  for (final (name, start, damaged, last) in [
    ('the damaged last song', 4, [4], 'song-4'),
    ('nothing but damaged songs', 0, [5, 6, 7, 3, 4], 'song-7'),
  ]) {
    run('a new queue tapped on $name stops and stays', () async {
      rig.online = false;
      await tapNewQueue(start, damaged);
      expect(await rig.until(() => rig.current == last), isTrue);
      await rig.expectSilentOn(last);
      expect(rig.handler.snapshot.playing, isFalse);
      expect(rig.heard, ['song-0']);
      await expectSavedOn(last);
    }, length: 8);
  }

  run('Repeat all passes over a last song and starts again', () async {
    rig.online = false;
    await rig.queue(startIndex: 4, damaged: [5]);
    await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
    unawaited(rig.handler.seek(_nearEnd));
    await rig.expectPlays('song-0');
    expect(rig.heard, ['song-4', 'song-0']);
    rig.expectQueue();
  });

  run('Repeat one keeps its song, and Next passes over', () async {
    rig.online = false;
    await rig.queue(damaged: [1]);
    await rig.handler.setRepeatMode(AudioServiceRepeatMode.one);
    await rig.handler.seek(_nearEnd);
    await rig.rest(3000);
    await rig.expectPlays('song-0');
    unawaited(rig.handler.skipToNext());
    await rig.expectPlays('song-2');
    await rig.handler.seek(_nearEnd);
    await rig.rest(3000);
    await rig.expectPlays('song-2');
    expect(rig.heard, ['song-0', 'song-2']);
    expect(rig.handler.snapshot.repeatMode, AudioServiceRepeatMode.one);
  });

  run('shuffle passes over in its own order', () async {
    rig.online = false;
    await rig.queue();
    await rig.handler.setShuffleMode(AudioServiceShuffleMode.all);
    final order = List.of(rig.handler.snapshot.queueSongIds);
    rig.file(rig.songs.indexOf(order[1])).writeAsBytesSync(_damaged);
    unawaited(rig.handler.seek(_nearEnd));
    await rig.expectPlays(order[2]);
    rig.expectQueue(order);
  });

  run(
    'shuffle with Repeat all passes over the last song into a new pass',
    () async {
      rig.online = false;
      await rig.queue();
      await rig.handler.setShuffleMode(AudioServiceShuffleMode.all);
      await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
      final order = List.of(rig.handler.snapshot.queueSongIds);
      await rig.handler.playFromIndex(4);
      await rig.expectPlays(order[4]);
      rig.file(rig.songs.indexOf(order[5])).writeAsBytesSync(_damaged);
      unawaited(rig.handler.seek(_nearEnd));
      expect(
        await rig.until(
          () => rig.heard.length > 2 && rig.current == rig.heard.last,
        ),
        isTrue,
        reason: 'heard ${rig.heard}, title ${rig.current}',
      );
      final first = rig.handler.snapshot.queueSongIds.first;
      expect(first, isNot(order[5]));
      await rig.expectPlays(first);
      expect(rig.handler.snapshot.queueSongIds.toSet(), rig.songs.toSet());
      expect(rig.handler.snapshot.queueSongIds, hasLength(6));
    },
  );

  run('paused, Next passes over without a sound', () async {
    rig.online = false;
    await rig.queue(damaged: [1]);
    await rig.handler.pause();
    unawaited(rig.handler.skipToNext());
    expect(await rig.until(() => rig.current == 'song-2'), isTrue);
    await rig.expectSilentOn('song-2');
    expect(rig.handler.snapshot.playing, isFalse);
    expect(rig.heard, ['song-0']);
    await rig.handler.play();
    await rig.expectPlays('song-2');
    rig.expectQueue();
  });

  // What is saved after a song was passed over.
  for (final (damaged, length) in [(1, 6), (1, 80), (50, 80), (5, 6)]) {
    run('$length songs, started again: song $damaged passed over before Play '
        'is saved', () async {
      rig.online = false;
      await rig.queue(damaged: [damaged]);
      await rig.handler.seek(const Duration(seconds: 7));
      await rig.handler.pause();
      await rig.expectRestartsOn(
        'song-0',
        positionMs: inInclusiveRange(7000, 9000),
      );
      unawaited(
        damaged == 1
            ? rig.handler.skipToNext()
            : rig.handler.playFromIndex(damaged),
      );
      final last = damaged == length - 1;
      final next = 'song-${last ? damaged : damaged + 1}';
      await rig.expectSilentOn(next);
      await rig.expectRestartsOn(next);
      if (last) return;
      await rig.handler.play();
      await rig.expectPlays(next);
      rig.expectQueue();
    }, length: length);
  }

  for (final (start, next) in [(0, 'song-2'), (4, 'song-0')]) {
    run('paused, a song passed over from $start is saved', () async {
      rig.online = false;
      await rig.queue(startIndex: start, damaged: [start + 1]);
      await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
      await rig.handler.seek(const Duration(seconds: 7));
      await rig.handler.pause();
      unawaited(rig.handler.skipToNext());
      await rig.expectSilentOn(next);
      await rig.expectRestartsOn(next);
    });
  }

  run('paused, the last shuffled song passed over is saved with the new '
      'pass', () async {
    rig.online = false;
    await rig.queue();
    await rig.handler.setShuffleMode(AudioServiceShuffleMode.all);
    await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
    final order = List.of(rig.handler.snapshot.queueSongIds);
    await rig.handler.playFromIndex(4);
    await rig.expectPlays(order[4]);
    rig.file(rig.songs.indexOf(order[5])).writeAsBytesSync(_damaged);
    await rig.handler.pause();
    unawaited(rig.handler.skipToNext());
    expect(
      await rig.until(
        () => !listEquals(rig.handler.snapshot.queueSongIds, order),
        const Duration(seconds: 30),
      ),
      isTrue,
    );
    await rig.rest(2500);
    final pass = List.of(rig.handler.snapshot.queueSongIds);
    expect(pass, isNot(order));
    await rig.expectSilentOn(pass.first);
    await rig.expectRestartsOn(pass.first, ids: pass);
  });

  for (final how in ['pause', 'stop']) {
    run(
      'a $how inside the new shuffle pass saves the song on the title',
      () async {
        rig.online = false;
        await rig.queue();
        await rig.handler.setShuffleMode(AudioServiceShuffleMode.all);
        await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
        final order = List.of(rig.handler.snapshot.queueSongIds);
        await rig.handler.playFromIndex(4);
        await rig.expectPlays(order[4]);
        rig.file(rig.songs.indexOf(order[5])).writeAsBytesSync(_damaged);
        // As soon as the new order shows, before the jump to its first song.
        Future<void>? pressed;
        final watch = rig.handler.snapshotStream.listen((snapshot) {
          if (listEquals(snapshot.queueSongIds, order)) return;
          pressed ??= how == 'pause' ? rig.handler.pause() : rig.handler.stop();
        });
        addTearDown(watch.cancel);
        unawaited(rig.handler.skipToNext());
        expect(await rig.until(() => pressed != null), isTrue);
        await pressed;
        await rig.rest(2500);
        final saved = await rig.database.playQueueDao.getQueueSongIds();
        final state = await rig.database.playQueueDao.getQueueState();
        expect(saved, rig.handler.snapshot.queueSongIds);
        expect(saved[state!.currentIndex!], rig.current);
      },
    );
  }

  // The restored queue holds no other song, so the new pass is a load of its
  // first one.
  for (final length in [6, 80]) {
    run('$length songs, shuffle with Repeat all, started again on a bad last '
        'song, Play starts again at the top', () async {
      await rig.queue();
      await rig.handler.setShuffleMode(AudioServiceShuffleMode.all);
      await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
      final order = List.of(rig.handler.snapshot.queueSongIds);
      await rig.handler.playFromIndex(length - 1);
      await rig.expectPlays(order.last);
      await rig.handler.pause();
      await rig.rest(700);
      rig.file(rig.songs.indexOf(order.last)).writeAsBytesSync(_damaged);
      await rig.restart();
      expect(rig.current, order.last);
      rig
        ..online = false
        ..heard.clear();
      unawaited(rig.handler.play());
      await rig.expectPlays(order.first);
      rig.expectQueue(order);
      await rig.rest(700);
      expect(await rig.database.playQueueDao.getQueueSongIds(), order);
      final saved = await rig.database.playQueueDao.getQueueState();
      expect(saved?.currentIndex, 0);
    }, length: length);
  }

  run(
    'offline Play with only a damaged song left keeps the saved place',
    () async {
      await rig.queue(startIndex: 4);
      await rig.handler.seek(const Duration(seconds: 7));
      await rig.handler.pause();
      await rig.rest(700);
      rig.file(4).deleteSync();
      await rig.database.customStatement(
        "delete from cached_tracks where song_id = 'song-4'",
      );
      rig.file(5).writeAsBytesSync(_damaged);
      await rig.restart();
      rig
        ..online = false
        ..heard.clear();
      final place = await rig.database.playQueueDao.getQueueState();
      unawaited(rig.handler.play());
      await rig.rest(2500);
      expect(rig.heard, isEmpty);
      expect(rig.current, 'song-4');
      final saved = await rig.database.playQueueDao.getQueueState();
      expect(saved?.currentIndex, 4);
      expect(saved?.positionMs, place?.positionMs);
    },
  );

  run('offline Play on a song not on the device, then a damaged one', () async {
    await rig.queue(startIndex: 1);
    await rig.handler.seek(const Duration(seconds: 7));
    await rig.handler.pause();
    await rig.rest(700);
    rig.file(1).deleteSync();
    await rig.database.customStatement(
      "delete from cached_tracks where song_id = 'song-1'",
    );
    rig.file(2).writeAsBytesSync(_damaged);
    await rig.restart();
    rig
      ..online = false
      ..heard.clear();
    // The place saved for song-1 does not stay on another song. (The title
    // moves on while that song still loads.)
    final places = <Duration>[];
    final watch = rig.handler.snapshotStream.listen((snapshot) {
      if (rig.current != 'song-1' && !snapshot.isLoading) {
        places.add(snapshot.position);
      }
    });
    addTearDown(watch.cancel);
    unawaited(rig.handler.play());
    await rig.expectPlays('song-3');
    rig.expectQueue();
    expect(
      places.where((place) => place >= const Duration(seconds: 6)),
      isEmpty,
    );
  });

  for (final offline in [true, false]) {
    run('the third bad song it stopped on is saved '
        '(${offline ? 'offline' : 'the server hangs'})', () async {
      rig.online = !offline;
      rig.answers = 'hang';
      await rig.queue(damaged: [1, 2, 3, 4]);
      await rig.handler.seek(const Duration(seconds: 7));
      unawaited(rig.handler.skipToNext());
      expect(
        await rig.until(
          () => rig.current == 'song-3',
          const Duration(seconds: 20),
        ),
        isTrue,
      );
      await rig.expectSilentOn('song-3', after: 6000);
      await rig.expectRestartsOn('song-3');
    });
  }

  run('the bad last song it stopped on is saved', () async {
    rig.online = false;
    await rig.queue(startIndex: 4, damaged: [5]);
    unawaited(rig.handler.seek(_nearEnd));
    expect(await rig.until(() => rig.current == 'song-5'), isTrue);
    await rig.expectSilentOn('song-5');
    await rig.expectRestartsOn('song-5');
  });

  run('a song passed over onto one that plays is saved', () async {
    rig.online = false;
    await rig.queue(damaged: [1]);
    unawaited(rig.handler.skipToNext());
    await rig.expectPlays('song-2');
    await rig.expectRestartsOn('song-2', positionMs: inInclusiveRange(0, 6000));
  });

  for (final paused in [false, true]) {
    run('a new queue passed over while it loads is saved'
        '${paused ? ', paused' : ''}', () async {
      await rig.queue(damaged: [20, 21]);
      await rig.handler.replaceQueue(rig.songs.sublist(0, 10));
      await rig.expectPlays('song-0');
      await rig.handler.seek(const Duration(seconds: 9));
      rig.answers = 'hang';
      final ids = ['song-20', 'song-21', 'song-22', 'song-23'];
      unawaited(rig.handler.replaceQueue(ids));
      expect(await rig.until(() => rig.current == 'song-20'), isTrue);
      await rig.rest(500);
      if (paused) await rig.handler.pause();
      unawaited(rig.handler.skipToNext());
      expect(await rig.until(() => rig.current == 'song-22'), isTrue);
      await (paused
          ? rig.expectSilentOn('song-22')
          : rig.expectPlays('song-22'));
      await rig.expectRestartsOn(
        'song-22',
        positionMs: paused ? 0 : inInclusiveRange(0, 6000),
        ids: ids,
      );
    }, length: 30);
  }

  for (final (length, next, gap) in [
    (8, 3, 1),
    (80, 3, 1),
    (8, 1, 1),
    (8, 3, 2),
    (80, 3, 2),
    (80, 40, 2),
  ]) {
    run('$length songs, offline with songs missing: the whole queue stays '
        'saved when song $next is passed over before Play, +$gap', () async {
      await rig.queue(startIndex: next - 1);
      await rig.handler.pause();
      rig
        ..online = false
        ..file(next).writeAsBytesSync(_damaged);
      for (final missing in [next + gap, next + gap + 2]) {
        rig.file(missing).deleteSync();
        await rig.database.customStatement(
          "delete from cached_tracks where song_id = 'song-$missing'",
        );
      }
      await rig.restart();
      unawaited(rig.handler.skipToNext());
      // Past a missing song too: on to the next one that can play.
      final on = 'song-${gap == 1 ? next + 2 : next + 1}';
      await rig.expectTitle(on);
      await rig.rest(3000);
      expect(rig.current, on);
      final state = await rig.database.playQueueDao.getQueueState();
      final saved = await rig.database.playQueueDao.getQueueSongIds();
      expect(saved, rig.songs);
      expect(saved[state!.currentIndex!], rig.current);
      expect(state.positionMs, 0);
    }, length: length);
  }

  for (final (length, target) in [(8, 4), (80, 4), (80, 60)]) {
    run('$length songs, offline and started again: a missing song $target '
        'keeps the saved place', () async {
      await rig.queue(startIndex: 3);
      await rig.handler.seek(const Duration(seconds: 7));
      await rig.handler.pause();
      rig
        ..online = false
        ..file(target).deleteSync();
      await rig.database.customStatement(
        "delete from cached_tracks where song_id = 'song-$target'",
      );
      await rig.restart();
      unawaited(rig.handler.playFromIndex(target).catchError((Object _) {}));
      await rig.rest(2500);
      await rig.expectRestartsOn(
        'song-3',
        positionMs: inInclusiveRange(7000, 9000),
      );
    }, length: length);
  }

  // Play loads the saved queue then, and a failed restore would clear it and
  // start recently played songs.
  for (final (length, song, answers) in [
    (6, 1, 'offline'),
    (6, 1, 'hang'),
    (80, 40, 'offline'),
  ]) {
    run('$length songs, started again on a song that is passed over by Play '
        '($answers)', () async {
      await rig.queue(startIndex: song);
      await rig.handler.pause();
      await rig.rest(700);
      rig.file(song).writeAsBytesSync(_damaged);
      await rig.restart();
      rig
        ..online = answers == 'hang'
        ..answers = answers
        ..heard.clear();
      // What Play starts when there is no saved queue.
      await rig.database.historyDao.addPlayHistory('song-5');
      unawaited(rig.handler.play());
      await rig.expectPlays('song-${song + 1}');
      rig.expectQueue();
      expect(rig.heard, ['song-${song + 1}']);
      await rig.rest(700);
      expect(await rig.database.playQueueDao.getQueueSongIds(), rig.songs);
    }, length: length);
  }

  for (final length in [6, 80]) {
    run(
      '$length songs, started again on a bad last song, Play keeps the queue',
      () async {
        final last = length - 1;
        await rig.queue(startIndex: last);
        await rig.handler.pause();
        await rig.rest(700);
        rig.file(last).writeAsBytesSync(_damaged);
        await rig.restart();
        rig
          ..online = false
          ..heard.clear();
        await rig.database.historyDao.addPlayHistory('song-3');
        final place = await rig.database.playQueueDao.getQueueState();
        for (var press = 0; press < 2; press++) {
          unawaited(rig.handler.play());
          await rig.rest(1500);
          expect(rig.current, 'song-$last');
          expect(rig.handler.snapshot.playing, isFalse);
          rig.expectQueue();
        }
        expect(rig.heard, isEmpty);
        final saved = await rig.database.playQueueDao.getQueueState();
        expect(saved?.currentIndex, last);
        expect(saved?.positionMs, place?.positionMs);
        expect(await rig.database.playQueueDao.getQueueSongIds(), rig.songs);
        await rig.handler.playFromIndex(0);
        await rig.expectPlays('song-0');
      },
      length: length,
    );
  }

  for (final (length, song) in [(6, 1), (80, 40)]) {
    run('$length songs, started again on a bad song: a queue edit before Play '
        'keeps queue and place', () async {
      await rig.queue(startIndex: song);
      await rig.handler.pause();
      await rig.rest(700);
      rig.file(song).writeAsBytesSync(_damaged);
      await rig.restart();
      rig
        ..online = false
        ..heard.clear();
      await rig.handler.addToQueue(['song-0']);
      await rig.rest(1200);
      final ids = [...rig.songs, 'song-0'];
      expect(rig.current, 'song-$song');
      rig.expectQueue(ids);
      expect(await rig.database.playQueueDao.getQueueSongIds(), ids);
      final saved = await rig.database.playQueueDao.getQueueState();
      expect(saved?.currentIndex, song);
      unawaited(rig.handler.play());
      await rig.expectPlays('song-${song + 1}');
      rig.expectQueue(ids);
    }, length: length);
  }

  for (final mode in [AudioServiceRepeatMode.one, AudioServiceRepeatMode.all]) {
    run('started again on a bad last song, Play keeps ${mode.name}', () async {
      await rig.queue(startIndex: 5);
      await rig.handler.setRepeatMode(mode);
      await rig.handler.pause();
      await rig.rest(700);
      rig.file(5).writeAsBytesSync(_damaged);
      await rig.restart();
      rig
        ..online = false
        ..heard.clear();
      unawaited(rig.handler.play());
      if (mode == AudioServiceRepeatMode.one) {
        await rig.rest(1500);
        expect(rig.current, 'song-5');
        await rig.handler.playFromIndex(0);
      }
      await rig.expectPlays('song-0');
      await rig.handler.seek(_nearEnd);
      if (mode == AudioServiceRepeatMode.one) {
        await rig.rest(4000);
        expect(rig.heard, ['song-0']);
        expect(rig.current, 'song-0');
        expect(rig.handler.snapshot.playing, isTrue);
      } else {
        await rig.expectPlays('song-1');
        await rig.handler.playFromIndex(4);
        await rig.expectPlays('song-4');
        await rig.handler.seek(_nearEnd);
        await rig.expectPlays('song-0');
      }
      rig.expectQueue();
    });
  }

  for (final downloads in [false, true]) {
    run('a seek in the stream of a bad '
        '${downloads ? 'download' : 'cache file'} stays in it', () async {
      await rig.queue(damaged: [1]);
      await rig.handler.skipToNext();
      await rig.expectPlays('song-1');
      for (final target in [10, 3, 15]) {
        await rig.rest(1500);
        await rig.handler.seek(Duration(seconds: target));
        await rig.rest(1000);
        expect(rig.handler.snapshot.playing, isTrue);
        expect(
          rig.handler.snapshot.position.inSeconds,
          inInclusiveRange(target, target + 2),
        );
        // Beside a bad download, the stream may by now be a cache file.
        if (!downloads) expect(rig.kind, 'directStream');
      }
      if (!downloads) expect(rig.heard, ['song-0', 'song-1']);
      expect(rig.current, 'song-1');
      rig.expectQueue();
    }, downloads: downloads);
  }

  // The adapter reports nothing while it edits mpv's list, so a failure in the
  // middle of an edit has to wait for its end.
  for (final streamed in [false, true]) {
    run('a song fails while rows enter the player '
        '(${streamed ? 'its stream' : 'its file'})', () async {
      await rig.queue(damaged: [1]);
      var edited = false;
      JustAudioMediaKit.standInForFile = (path, isWanted) async {
        final edit = platform.player
            .concatenatingInsertAll(
              ConcatenatingInsertAllRequest(
                id: '',
                index: 6,
                children: [
                  for (var i = 0; i < 300; i++)
                    ProgressiveAudioSourceMessage(
                      id: 'more-$i',
                      uri: Uri.file(rig.file(4).path).toString(),
                    ),
                ],
                shuffleOrder: const [],
              ),
            )
            .whenComplete(() => edited = true);
        unawaited(edit);
        await Future<void>.delayed(const Duration(milliseconds: 1));
        expect(edited, isFalse);
        return streamed
            ? (url: 'http://127.0.0.1:9/none', onOpened: () {})
            : null;
      };
      unawaited(rig.handler.skipToNext());
      await rig.expectPlays('song-2');
      expect(rig.heard, ['song-0', 'song-2']);
      rig.expectQueue();
    });
  }

  for (final milliseconds in [0, 1, 2, 4, 8, 16]) {
    run('songs queued in front $milliseconds ms before a song fails', () async {
      rig.online = false;
      await rig.queue(startIndex: 1, damaged: [2]);
      final song = (await rig.database.libraryDao.getSongById('song-5'))!;
      final ask = JustAudioMediaKit.standInForFile!;
      JustAudioMediaKit.standInForFile = (path, isWanted) async {
        unawaited(
          rig.handler.insertQueueRuns([
            QueueInsertRun(0, [for (var i = 0; i < 30; i++) song]),
          ]),
        );
        await rig.rest(milliseconds);
        return ask(path, isWanted);
      };
      unawaited(rig.handler.skipToNext());
      await rig.expectPlays('song-3');
      expect(rig.heard, ['song-1', 'song-3']);
      rig.expectQueue([for (var i = 0; i < 30; i++) 'song-5', ...rig.songs]);
    });
  }

  run('Pause while the server is waited for', () async {
    await rig.queue(damaged: [1]);
    rig.answers = 'hang';
    unawaited(rig.handler.skipToNext());
    await rig.rest(1000);
    await rig.handler.pause();
    expect(await rig.until(() => rig.current == 'song-2'), isTrue);
    await rig.expectSilentOn('song-2');
    expect(rig.handler.snapshot.playing, isFalse);
    await rig.handler.play();
    await rig.expectPlays('song-2');
  });

  run('a server that comes back during the wait streams the song', () async {
    await rig.queue(damaged: [1]);
    rig.answers = '500';
    rig.onProbe = () async {
      await rig.rest(1000);
      rig.answers = 'ok';
    };
    unawaited(rig.handler.seek(_nearEnd));
    await rig.expectPlays('song-1');
    expect(rig.heard, ['song-0', 'song-1']);
    expect(rig.kind, 'directStream');
  });

  run('a crossfade cannot start into a song that is passed over', () async {
    rig.online = false;
    await rig.queue(damaged: [1]);
    await rig.handler.seek(const Duration(seconds: 13));
    expect(
      await rig.until(
        () => rig.heard.last == 'song-2',
        const Duration(seconds: 20),
      ),
      isTrue,
      reason: 'heard ${rig.heard}, title ${rig.current}',
    );
    await rig.expectPlays('song-2');
    expect(rig.heard, ['song-0', 'song-2']);
    rig.expectQueue();
    // The next one fades as always.
    await rig.handler.seek(const Duration(seconds: 13));
    expect(
      await rig.until(
        () => rig.heard.last == 'song-3' && rig.current == 'song-3',
        const Duration(seconds: 12),
      ),
      isTrue,
    );
  }, crossfade: true);

  for (final (at, name) in [(8, 'last'), (9, 'first deferred')]) {
    run('80 songs, passed over at the $name row of the player', () async {
      rig.online = false;
      await rig.queue(damaged: [at]);
      await rig.handler.playFromIndex(at - 1);
      await rig.expectPlays('song-${at - 1}');
      unawaited(rig.handler.seek(_nearEnd));
      await rig.expectPlays('song-${at + 1}');
      expect(rig.heard, ['song-0', 'song-${at - 1}', 'song-${at + 1}']);
      rig.expectQueue();
    }, length: 80);
  }

  run('80 songs, the last ones bad with Repeat all', () async {
    rig.online = false;
    await rig.queue(startIndex: 77, damaged: [78, 79]);
    await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
    unawaited(rig.handler.seek(_nearEnd));
    await rig.expectPlays('song-0');
    expect(rig.heard, ['song-77', 'song-0']);
    rig.expectQueue();
  }, length: 80);

  // Played songs leave the player, and deferred ones enter it, at that turn.
  for (final (at, length, window) in [
    (7, 80, _smallWindow),
    (48, 300, const NavisQueueWindow()),
  ]) {
    run(
      '$length songs, passed over while played songs leave',
      () async {
        rig.online = false;
        await rig.queue(damaged: [at]);
        await rig.handler.playFromIndex(at - 1);
        await rig.expectPlays('song-${at - 1}');
        unawaited(rig.handler.seek(_nearEnd));
        await rig.expectPlays('song-${at + 1}');
        unawaited(rig.handler.seek(_nearEnd));
        await rig.expectPlays('song-${at + 2}');
        expect(rig.heard, [
          for (final song in [0, at - 1, at + 1, at + 2]) 'song-$song',
        ]);
        rig.expectQueue();
      },
      length: length,
      window: window,
    );
  }

  run('41 songs, passed over while deferred songs enter', () async {
    rig.online = false;
    await rig.queue(damaged: [6]);
    await rig.handler.playFromIndex(5);
    await rig.expectPlays('song-5');
    unawaited(rig.handler.seek(_nearEnd));
    await rig.expectPlays('song-7');
    // They are there before the last loaded song ends.
    expect(rig.handler.queue.value.length, greaterThan(9));
    for (final song in [16, 24, 32, 40]) {
      await rig.handler.playFromIndex(song);
      await rig.expectPlays('song-$song');
    }
    await rig.handler.seek(_nearEnd);
    await rig.expectSilentOn('song-40', after: 4000);
    rig.expectQueue();
  }, length: 41);

  for (final (how, go) in [
    ('Next', () => rig.handler.skipToNext()),
    ('its natural turn', () => rig.handler.seek(_nearEnd)),
  ]) {
    for (final (start, damaged, length, window) in [
      (79, [0], 80, _smallWindow),
      (78, [79, 0], 80, _smallWindow),
      (299, [0], 300, const NavisQueueWindow()),
    ]) {
      run(
        '$length songs with Repeat all, $damaged passed over from $start, '
        'by $how',
        () async {
          rig.online = false;
          await rig.queue(startIndex: start, damaged: damaged);
          await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
          unawaited(go());
          await rig.expectPlays('song-1');
          expect(rig.heard, ['song-$start', 'song-1']);
          rig.expectQueue();
          await rig.handler.skipToNext();
          await rig.expectPlays('song-2');
        },
        length: length,
        window: window,
      );
    }

    run('80 songs with Repeat all, it stops on the third bad one, and Play '
        'goes on, by $how', () async {
      rig.online = false;
      await rig.queue(startIndex: 79, damaged: [0, 1, 2]);
      await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
      unawaited(go());
      expect(await rig.until(() => rig.current == 'song-2'), isTrue);
      await rig.expectSilentOn('song-2');
      rig.expectQueue();
      await rig.handler.play();
      await rig.expectPlays('song-3');
      expect(rig.heard, ['song-79', 'song-3']);
      rig.expectQueue();
    }, length: 80);
  }

  for (final answers in ['500', 'hang', 'drop']) {
    run('80 songs with Repeat all, the first one passed over when the server '
        'answers "$answers"', () async {
      await rig.queue(startIndex: 79, damaged: [0]);
      rig.answers = answers;
      await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
      unawaited(rig.handler.skipToNext());
      await rig.expectPlays('song-1');
      expect(rig.heard, ['song-79', 'song-1']);
      rig.expectQueue();
    }, length: 80);
  }

  for (final (name, length) in [('a far jump', 80), ('a new queue', 6)]) {
    run('Next onto a bad song while $name waits on one', () async {
      final far = length == 80;
      if (far) {
        await rig.queue(startIndex: 79, damaged: [0, 1]);
        await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
      } else {
        await rig.queue(startIndex: 5, damaged: [0, 1]);
      }
      rig.answers = 'hang';
      unawaited(
        far ? rig.handler.skipToNext() : rig.handler.replaceQueue(rig.songs),
      );
      expect(await rig.until(() => rig.current == 'song-0'), isTrue);
      await rig.rest(500);
      unawaited(rig.handler.skipToNext());
      expect(await rig.until(() => rig.current == 'song-2'), isTrue);
      await rig.expectPlays('song-2');
      rig.expectQueue();
    }, length: length);
  }

  run('80 songs, paused, Next passes over the first one silently', () async {
    rig.online = false;
    await rig.queue(startIndex: 79, damaged: [0]);
    await rig.handler.setRepeatMode(AudioServiceRepeatMode.all);
    await rig.handler.pause();
    unawaited(rig.handler.skipToNext());
    expect(await rig.until(() => rig.current == 'song-1'), isTrue);
    await rig.expectSilentOn('song-1');
    await rig.handler.play();
    await rig.expectPlays('song-1');
    expect(rig.heard, ['song-79', 'song-1']);
    rig.expectQueue();
  }, length: 80);

  run('80 songs, a tap on a far one passes over it', () async {
    rig.online = false;
    await rig.queue(damaged: [50]);
    unawaited(rig.handler.playFromIndex(50));
    await rig.expectPlays('song-51');
    expect(rig.heard, ['song-0', 'song-51']);
    rig.expectQueue();
    await rig.handler.playFromIndex(49);
    await rig.expectPlays('song-49');
  }, length: 80);

  for (final milliseconds in [0, 5]) {
    run('a seek $milliseconds ms after a song was passed over', () async {
      rig.online = false;
      await rig.queue(damaged: [1]);
      unawaited(rig.handler.skipToNext());
      expect(await rig.until(() => rig.current == 'song-1'), isTrue);
      while (rig.current == 'song-1') {
        await Future<void>.delayed(Duration.zero);
      }
      await rig.rest(milliseconds);
      unawaited(rig.handler.seek(const Duration(seconds: 5)));
      await rig.expectPlays('song-2');
      expect(rig.heard, ['song-0', 'song-2']);
      rig.expectQueue();
    });
  }

  test('Next again and again over bad songs', () {
    return ignoringInterruptions(() async {
      rig = _Rig();
      await rig.start();
      rig.online = false;
      await rig.queue(damaged: [1, 2, 3, 4]);
      for (var i = 0; i < 4; i++) {
        unawaited(rig.handler.skipToNext());
        await rig.rest(30 * i);
      }
      await rig.expectPlays('song-5');
      rig.expectQueue();
      await rig.stop();
    });
  }, skip: skip);

  // The player is loading then, and Next loads the queue again.
  for (final milliseconds in [0, 10, 30, 60, 90]) {
    test('Next onto a bad song $milliseconds ms into passing one over', () {
      return ignoringInterruptions(() async {
        rig = _Rig();
        await rig.start();
        rig.online = false;
        await rig.queue(damaged: [1, 2, 3, 4]);
        final failures = <PlaybackLoadFailure>[];
        final listening = rig.handler.loadFailureStream.listen(failures.add);
        unawaited(rig.handler.skipToNext());
        expect(await rig.until(() => rig.current == 'song-2'), isTrue);
        await rig.rest(milliseconds);
        unawaited(rig.handler.skipToNext());
        await rig.expectPlays('song-5');
        expect(failures, isEmpty);
        rig.expectQueue();
        await listening.cancel();
        await rig.stop();
      });
    }, skip: skip);
  }

  run('a lost audio output after a song was passed over', () async {
    rig.online = false;
    await rig.queue(startIndex: 3, damaged: [4]);
    unawaited(rig.handler.skipToNext());
    await rig.expectPlays('song-5');
    await rig.handler.seek(const Duration(seconds: 10));
    await rig.rest();
    await rig.loseOutput(platform.player);
    await rig.expectSilentOn('song-5');
    await rig.handler.pause();
    await rig.handler.play();
    await rig.expectPlays('song-5');
    expect(
      rig.handler.snapshot.position,
      greaterThan(const Duration(seconds: 10)),
    );
    expect(rig.heard, ['song-3', 'song-5']);
  });

  run('a lost audio output on a good copy of a song left while it was '
      'waited for', () async {
    await rig.queue(damaged: [1]);
    rig.answers = 'hang';
    unawaited(rig.handler.playFromIndex(1));
    await rig.rest(500);
    await rig.handler.playFromIndex(4);
    await rig.expectPlays('song-4');
    await rig.download(1);
    await rig.handler.playFromIndex(1);
    await rig.expectPlays('song-1');
    await rig.loseOutput(platform.player);
    await rig.rest(2500);
    expect(await rig.isAudible(), isFalse);
    // libmpv itself often goes to the next entry, which fails too; Navis goes
    // no further.
    expect(rig.current, isIn(['song-1', 'song-2']));
    expect(rig.heard, ['song-0', 'song-4', 'song-1']);
    expect(rig.handler.snapshot.playing, isTrue);
  });

  // A good copy lands on the path while libmpv waits: it is never touched.
  for (final (moment, how, downloads) in [
    for (final moment in ['callback', 'lookup', 'reconcile', 'probe'])
      for (final how in commands.keys)
        for (final downloads in [false, true]) (moment, how, downloads),
  ]) {
    run('a good ${downloads ? 'download' : 'cache file'} that lands at the '
        '$moment, by $how', () async {
      await rig.queue(damaged: [1]);
      var landed = false;
      Future<void> land() async {
        if (landed) return;
        landed = true;
        await rig.download(1);
      }

      switch (moment) {
        case 'callback':
          final original = JustAudioMediaKit.standInForFile!;
          JustAudioMediaKit.standInForFile = (path, isWanted) async {
            await land();
            return await original(path, isWanted);
          };
        case 'lookup':
          rig.onLookup = land;
        case 'reconcile':
          rig.onReconcile = land;
        default:
          rig.onProbe = land;
      }
      unawaited(commands[how]!());
      await rig.expectPlays('song-1');
      expect(rig.heard, ['song-0', 'song-1']);
      expect(landed, isTrue);
      await rig.expectIntact(1, good: true);
      JustAudioMediaKit.standInForFile = null;

      // From the next load on the good file plays.
      await rig.handler.replaceQueue(rig.songs, startIndex: 1);
      await rig.expectPlays('song-1');
      expect(rig.kind, 'file');
    }, downloads: downloads);
  }

  for (final answers in ['hang', 'hold']) {
    run('a command elsewhere does not wait for a server that hangs '
        '(${answers == 'hang' ? 'at the probe' : 'at the stream'})', () async {
      await rig.queue(damaged: [1]);
      rig.answers = answers;
      for (final (song, go) in [
        ('song-4', () => rig.handler.playFromIndex(4)),
        ('song-2', () => rig.handler.skipToNext()),
        ('song-0', () => rig.handler.skipToPrevious()),
        ('song-3', () => rig.handler.replaceQueue(['song-3', 'song-4'])),
      ]) {
        await rig.handler.playFromIndex(1);
        await rig.rest(500);
        final clock = Stopwatch()..start();
        unawaited(go());
        expect(await rig.until(() => rig.heard.last == song), isTrue);
        expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
        // The lookup that nobody waits for any more changes nothing.
        await rig.rest(4000);
        await rig.expectPlays(song);
        if (song != 'song-3') {
          expect(rig.handler.queue.value[1].extras?['sourceKind'], 'file');
        }
      }
      expect(rig.heard.where((song) => song != 'song-1'), [
        'song-0', 'song-4', 'song-2', 'song-0', 'song-3', //
      ]);
    });
  }

  test('20 players end while libmpv waits', () async {
    for (var i = 0; i < 20; i++) {
      rig = _Rig();
      await rig.start(crossfade: i.isOdd);
      rig.answers = 'hang';
      rig.file(1).writeAsBytesSync(_damaged);
      unawaited(
        rig.handler
            .replaceQueue(rig.songs, startIndex: 1)
            .then<void>((_) {}, onError: (_) {}),
      );
      await rig.rest(10 + 25 * i);
      // Throws when the player does not end.
      await rig.stop();
      expect(rig.heard, isEmpty);
    }
  }, skip: skip);

  run('a crossfade into a damaged file', () async {
    await rig.queue(damaged: [1]);
    await rig.handler.seek(const Duration(seconds: 13));
    expect(
      await rig.until(
        () => rig.current == 'song-1' && rig.heard.contains('song-1'),
        const Duration(seconds: 12),
      ),
      isTrue,
      reason: 'heard ${rig.heard}, title ${rig.current}',
    );
    await rig.rest(5000);
    await rig.expectPlays('song-1');
    expect(rig.heard, isNot(contains('song-2')));
    await rig.expectIntact(1, good: false);
  }, crossfade: true);

  /// The position passes [seconds] on [song].
  Future<void> expectPast(String song, double seconds) async {
    final target = Duration(milliseconds: (seconds * 1000).round());
    expect(
      await rig.until(
        () => rig.current == song && rig.handler.snapshot.position > target,
        const Duration(seconds: 30),
      ),
      isTrue,
      reason:
          'at ${rig.handler.snapshot.position} of ${rig.current}, '
          'asked ${rig.requests}',
    );
  }

  for (final downloads in [false, true]) {
    run(
      'a seek ahead of a stream that stands in for a damaged '
      '${downloads ? 'download' : 'cache file'} asks for its offset',
      () async {
        rig.slow = true;
        await rig.queue(damaged: [1]);
        unawaited(rig.handler.skipToNext());
        await rig.expectPlays('song-1');
        unawaited(rig.handler.seek(const Duration(seconds: 12)));
        await expectPast('song-1', 12.6);
        expect(rig.requests, contains('song-1@12'));
        expect(rig.kind, 'directStream');
        await rig.expectIntact(1, good: false);
      },
      transcoded: true,
      downloads: downloads,
    );
  }

  for (final crossfade in [false, true]) {
    run(
      'the next song is a second damaged file (crossfade: $crossfade)',
      () async {
        rig.slow = true;
        await rig.queue(damaged: [1, 2]);
        unawaited(rig.handler.skipToNext());
        await rig.expectPlays('song-1');
        unawaited(rig.handler.seek(_nearEnd));
        // Too late for a crossfade: the stream starts when the song ends.
        await rig.until(
          () => rig.heard.lastOrNull == 'song-2',
          const Duration(seconds: 30),
        );
        await rig.expectPlays('song-2');
        unawaited(rig.handler.seek(const Duration(seconds: 12)));
        await expectPast('song-2', 12.6);
        expect(rig.requests, containsAll(['song-1@18', 'song-2@12']));
        await rig.expectIntact(2, good: false);
      },
      transcoded: true,
      crossfade: crossfade,
    );
  }

  run('a seek inside what has arrived sends no request', () async {
    await rig.queue(damaged: [1]);
    unawaited(rig.handler.skipToNext());
    await rig.expectPlays('song-1');
    final asked = List.of(rig.requests);
    await rig.handler.seek(const Duration(seconds: 12));
    await expectPast('song-1', 12.6);
    expect(rig.requests, asked);
  }, transcoded: true);

  run('a finished download at the path is used by a seek, and by the next '
      'queue from 0:00', () async {
    rig.slow = true;
    await rig.queue(damaged: [1]);
    unawaited(rig.handler.skipToNext());
    await rig.expectPlays('song-1');
    await rig.download(1);
    unawaited(rig.handler.seek(const Duration(seconds: 12)));
    await expectPast('song-1', 12.6);
    expect(rig.kind, 'file');
    await rig.handler.replaceQueue(rig.songs, startIndex: 1);
    await rig.expectPlays('song-1');
    expect(rig.kind, 'file');
    await rig.handler.seek(const Duration(seconds: 12));
    await expectPast('song-1', 12.6);
    expect(rig.kind, 'file');
    expect(rig.requests.where((r) => !r.endsWith('@0')), isEmpty);
  }, transcoded: true);
}
