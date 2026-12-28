// The song the user starts is the song that plays, with lossy streaming on
// desktop. A queue that starts above row 0 is filled in front of the playing
// song, and Navis reads an automatic advance as a cut transcode and reloads
// the queue there, so the players may not report one that did not happen.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;
import 'package:logging/logging.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/domain/streaming_quality.dart';

import '../../../third_party/fake_just_audio_platform.dart';
import 'navis_audio_handler_navigation_harness.dart';

const _lossy = StreamingQuality(label: 'opus', maxBitRate: 128, format: 'opus');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AudioServicePlatform.instance = NoOpAudioService();
    final previous = platform.JustAudioPlatform.instance;
    addTearDown(() => platform.JustAudioPlatform.instance = previous);
  });

  /// A desktop handler over the real just_audio, with [count] lossy songs of
  /// 150 s ([seconds]: other lengths) that stream from [server].
  Future<NavisAudioHandler> open(
    int count, {
    String server = 'https://example.com',
    int savedIndex = -1,
    Map<int, int> seconds = const {},
  }) async {
    final directory = await Directory.systemTemp.createTemp('started-song-');
    final api = SubsonicApiClient(
      idKey: '',
      baseUrl: server,
      authConfig: const SubsonicAuthConfig(
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
      enableLogging: false,
    );
    final (handler, _, database) = await createHandler(
      directory,
      count,
      savedQueueIndex: savedIndex,
      seed: (database) async {
        await database.customStatement('UPDATE songs SET duration = 150');
        for (final MapEntry(key: song, value: length) in seconds.entries) {
          await database.customStatement(
            "UPDATE songs SET duration = $length WHERE id = 'song-$song'",
          );
        }
      },
      sidecarStreams: true,
      supportsTranscodeOffset: true,
      streamingQuality: _lossy,
      readApiClient: () => api,
      nextSongPrefetchAllowed: false,
      desktopRuntimeOverride: true,
      deckFactory: () =>
          LocalNavisPlayer(activateAudioSession: (active) async => true),
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true).catchError((_) => directory);
    });
    return handler;
  }

  Future<void> start(NavisAudioHandler handler, int count, int row) async {
    await handler.replaceQueue(
      [for (var i = 0; i < count; i++) 'song-$i'],
      startIndex: row,
      expandMatchFlows: false,
    );
    await handler.play();
  }

  Future<void> filled(NavisAudioHandler handler, int count) => until(
    () => handler.debugActivePlayer.sequence.length == count,
    reason: 'the whole queue is in the player',
  );

  String? nativeSong(NavisPlayer player) {
    final tag = player.sequence.elementAtOrNull(player.currentIndex ?? -1)?.tag;
    return tag is MediaItem ? tag.id : null;
  }

  group('without libmpv', () {
    late FakeJustAudioPlatform native;
    late int row;

    setUp(() {
      platform.JustAudioPlatform.instance = native = FakeJustAudioPlatform();
    });

    /// Starts row 4 of 9 with [onEdit] as the player's side of each insert.
    Future<NavisAudioHandler> startFilling(
      Future<void> Function(int inserted) onEdit,
    ) async {
      final handler = await open(9);
      row = 0;
      native.onInit = (player) => player.onEdit = (request) async {
        if (request is! platform.ConcatenatingInsertAllRequest) return;
        final front = request.index <= row;
        await onEdit(front ? request.children.length : 0);
      };
      await start(handler, 9, 4);
      await filled(handler, 9);
      await pumpEventQueue();
      return handler;
    }

    test('player events during the fill reload nothing', () async {
      final handler = await startFilling((inserted) async {
        native.player.emit(position: const Duration(milliseconds: 200));
        await pumpEventQueue();
        row += inserted;
        native.player.emit(
          position: const Duration(milliseconds: 220),
          index: row,
        );
      });
      expect(native.player.loads, hasLength(1));
      expect(nativeSong(handler.debugActivePlayer), 'song-4');
      expect(handler.snapshot.currentSongId, 'song-4');
    });

    test('a start stream cut during the fill reloads no other song', () async {
      final handler = await startFilling((inserted) async {
        native.player.emit(position: const Duration(milliseconds: 200));
        await pumpEventQueue();
        row += inserted;
        // The stream of song-4 is over: the player is on the next song.
        if (inserted > 0) native.player.emit(index: ++row);
      });
      final request = native.player.loads.last;
      final sources =
          (request.audioSourceMessage
                  as platform.ConcatenatingAudioSourceMessage)
              .children;
      final loaded = sources[request.initialIndex ?? 0].toMap()['uri'];
      expect('$loaded', contains('id=song-4'));
      expect(handler.snapshot.currentSongId, anyOf('song-4', 'song-5'));
    });
  });

  final libmpv = [
    Platform.environment['NAVIS_LIBMPV'],
    '/usr/lib/libmpv.so.2',
    '/usr/lib/x86_64-linux-gnu/libmpv.so.2',
  ].nonNulls.where((path) => File(path).existsSync()).firstOrNull;
  const skipped =
      'libmpv not found: set NAVIS_LIBMPV to check which song really plays';
  if (libmpv == null) {
    // An annotation in GitHub Actions, a plain line elsewhere.
    // ignore: avoid_print
    print('::warning file=${Platform.script.path}::SKIPPED, $skipped');
  }

  group('with the real libmpv', skip: libmpv == null ? skipped : false, () {
    late String server;
    late Map<int, double> cut;
    late Map<int, double> short;
    late List<int> requests;

    // Every song has its own length, so the length mpv reports names it.
    double lengthOf(int song) => short[song] ?? 150 + song / 10;

    setUp(() async {
      cut = {};
      short = {};
      requests = [];
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      JustAudioMediaKit.ensureInitialized(linux: true, libmpv: libmpv);
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      server = 'http://127.0.0.1:${http.port}';
      http.listen((request) async {
        final agent = request.headers.value('user-agent') ?? '';
        final song = int.tryParse(
          request.uri.queryParameters['id']?.split('-').last ?? '',
        );
        // The sidecar download never gets a byte, so no song is cached.
        if (song == null || !agent.contains('mpv')) return;
        requests.add(song);
        final body = _silence(cut.remove(song) ?? lengthOf(song));
        request.response.contentLength = body.length;
        request.response.add(body);
        await request.response.close().catchError((_) {});
      });
    });

    int? heard() {
      final ms =
          JustAudioMediaKit.debugTransportStates()!.first['durationMs']! as int;
      for (final MapEntry(key: song, value: length) in short.entries) {
        if ((ms - length * 1000).abs() < 100) return song;
      }
      // mpv rounds down to a whole packet.
      return ms < 149900 ? null : ((ms - 150000) / 100).ceil();
    }

    /// What Navis shows and what mpv plays, once the queue has settled.
    Future<int?> playing(NavisAudioHandler handler) async {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final song = heard();
      expect(handler.snapshot.currentSongId, 'song-$song');
      expect(nativeSong(handler.debugActivePlayer), 'song-$song');
      return song;
    }

    for (final (count, row) in [(9, 4), (40, 20)]) {
      test('song $row of $count plays when it is started', () async {
        final handler = await open(count, server: server);
        await start(handler, count, row);
        await filled(handler, count);
        expect(await playing(handler), row);
        expect(requests, [row]);
      });
    }

    test('a restored queue goes on with its song', () async {
      final handler = await open(80, server: server, savedIndex: 40);
      unawaited(handler.play());
      await filled(handler, 80);
      expect(await playing(handler), 40);
      expect(requests, [40]);
    });

    for (final ms in [280, 300, 340]) {
      test('a start stream cut after $ms ms, during the fill, is repaired or '
          'skipped', () async {
        cut[40] = ms / 1000;
        final handler = await open(80, server: server);
        await start(handler, 80, 40);
        await filled(handler, 80);
        expect(await playing(handler), anyOf(40, 41));
      });
    }

    test('Play next as a song ends does not start it again', () async {
      short[0] = 12;
      final handler = await open(403, server: server, seconds: {0: 12});
      await start(handler, 3, 0);
      final player = handler.debugActivePlayer;
      await until(
        () => player.position > const Duration(milliseconds: 11580),
        cap: const Duration(seconds: 20),
        reason: 'the song is near its end',
      );
      await handler.playNext([for (var i = 3; i < 403; i++) 'song-$i']);
      // The old next song or the first new one: mpv may be on it already.
      expect(await playing(handler), anyOf(1, 3));
      expect(requests.where((song) => song == 0), hasLength(1));
    });

    test('a pause while a row above goes keeps song and place', () async {
      final handler = await open(20, server: server);
      await start(handler, 20, 8);
      await filled(handler, 20);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await handler.seek(const Duration(seconds: 40));
      await filled(handler, 20);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final player = handler.debugActivePlayer as LocalNavisPlayer;
      final paused = player.sequenceStream
          .firstWhere((sequence) => sequence.length == 19)
          .then((_) async {
            await handler.pause();
            await handler.play();
          });
      await handler.removeQueueItemAt(0);
      await paused;
      expect(await playing(handler), 8);
      expect(player.position, greaterThan(const Duration(seconds: 40)));
    });

    test('the last song ending while rows above go ends the queue', () async {
      final directory = await Directory.systemTemp.createTemp('started-song-');
      final player = AudioPlayer(activateAudioSession: (active) async => true);
      addTearDown(() async {
        await player.dispose();
        await directory.delete(recursive: true);
      });
      final file = File('${directory.path}/song.wav')
        ..writeAsBytesSync(_silence(1.2));
      await player.setVolume(0);
      await player.setAudioSources([
        for (var i = 0; i <= 1500; i++) AudioSource.uri(file.uri, tag: i),
      ], initialIndex: 1500);
      unawaited(player.play());
      await until(
        () => player.position > const Duration(milliseconds: 850),
        cap: const Duration(seconds: 20),
        reason: 'the song is near its end',
      );
      await player.removeAudioSourceRange(0, 1500);
      await until(
        () => player.processingState == ProcessingState.completed,
        reason: 'the end is reported',
      );
      expect(player.sequence[player.currentIndex!].tag, 1500);
    });

    group('a missing file that comes up during an edit is passed over, and '
        'reported once under its own row when nothing plays after it:', () {
      /// Plays "song", then the missing file, [above] rows below the top;
      /// [last]: with nothing below it.
      /// Returns what is reported when it fails during [edit], or null when it
      /// fails before or after.
      Future<List<String>?> reports(
        int above,
        _Edit edit, {
        required bool last,
        required Duration editAt,
      }) async {
        final directory = await Directory.systemTemp.createTemp('missing-');
        final player = AudioPlayer(activateAudioSession: (_) async => true);
        final song = File('${directory.path}/song.wav')
          ..writeAsBytesSync(_silence(1.2));
        final other = File('${directory.path}/other.wav')
          ..writeAsBytesSync(_silence(60));
        AudioSource row(String tag) => AudioSource.uri(switch (tag) {
          'song' => song.uri,
          'missing' => directory.uri.resolve('missing.wav'),
          _ => other.uri,
        }, tag: tag);
        var editing = false;
        bool? failedInEdit;
        // The adapter logs each error line of mpv as it comes in.
        final lines = Logger.root.onRecord.listen((record) {
          if (record.message.startsWith('ERROR OCCURRED')) {
            failedInEdit ??= editing;
          }
        });
        final reported = <String>[];
        final errors = player.errorStream.listen(
          (error) => reported.add('${player.sequence[error.index!].tag}'),
        );
        try {
          await player.setVolume(0);
          await player.setAudioSources([
            for (var i = 0; i < above; i++) row('above'),
            for (final tag in ['song', 'missing']) row(tag),
            if (!last)
              for (final tag in ['next', 'below']) row(tag),
          ], initialIndex: above);
          unawaited(player.play());
          await until(
            () => player.position > editAt,
            cap: const Duration(seconds: 20),
            reason: 'the song is near its end',
          );
          editing = true;
          await edit(player, row, () => failedInEdit != null);
          editing = false;
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (failedInEdit != true) return null;
          final now = player.sequence[player.currentIndex!].tag;
          if (reported.isEmpty) {
            expect(player.processingState, ProcessingState.ready);
            expect(now, 'next');
          } else {
            expect(player.processingState, ProcessingState.idle);
            expect(now, 'missing');
          }
          return reported;
        } finally {
          await errors.cancel();
          await lines.cancel();
          await player.dispose();
          await directory.delete(recursive: true);
        }
      }

      final cases = <(String, int, _Edit)>[
        (
          'rows inserted in front',
          0,
          (player, row, _) => player.insertAudioSources(0, [
            for (var i = 0; i < 2000; i++) row('new'),
          ]),
        ),
        (
          'rows appended',
          0,
          (player, row, _) => player.addAudioSources([
            for (var i = 0; i < 4000; i++) row('new'),
          ]),
        ),
        (
          'rows removed above',
          2000,
          (player, _, _) => player.removeAudioSourceRange(0, 2000),
        ),
        (
          // One move is too short to hit: a row goes down and up again.
          'a row moved past it',
          40,
          (player, _, failed) async {
            for (var down = true; !failed(); down = !down) {
              await player.moveAudioSource(down ? 0 : 43, down ? 43 : 0);
              await Future<void>.delayed(Duration.zero);
            }
          },
        ),
        (
          'the edit removes it',
          2000,
          (player, _, _) => player.removeAudioSourceRange(0, 2002),
        ),
      ];
      for (final (name, above, edit, last) in [
        for (final (name, above, edit) in cases) (name, above, edit, false),
        // Not an insert: its rows wait below the missing file for a moment, so
        // mpv can play one of them.
        for (final (name, above, edit) in cases.skip(2).take(1))
          ('$name, nothing after it', above, edit, true),
      ]) {
        test(name, () async {
          // How long an edit takes depends on the machine, so the song can end
          // before or after it: each try starts the edit at another moment.
          List<String>? reported;
          for (var tries = 0; reported == null && tries < 15; tries++) {
            reported = await reports(
              above,
              edit,
              last: last,
              editAt: Duration(milliseconds: 700 + (tries + 1) % 5 * 100),
            );
          }
          // A short edit can end while mpv is between the two files.
          expect(
            reported,
            last || (name == 'a row moved past it' && reported!.isNotEmpty)
                ? ['missing']
                : isEmpty,
          );
        });
      }
    });
  });
}

typedef _Edit = Future<void> Function(
  AudioPlayer player,
  AudioSource Function(String tag) row,
  bool Function() failed,
);

/// A WAV file with [seconds] of silence, 8 kHz mono 8-bit.
Uint8List _silence(double seconds) {
  final size = (seconds * 8000).round();
  final header = ByteData(44)
    ..setUint32(0, 0x52494646) // RIFF
    ..setUint32(4, 36 + size, Endian.little)
    ..setUint32(8, 0x57415645) // WAVE
    ..setUint32(12, 0x666d7420) // fmt
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 8000, Endian.little)
    ..setUint32(28, 8000, Endian.little)
    ..setUint16(32, 1, Endian.little)
    ..setUint16(34, 8, Endian.little)
    ..setUint32(36, 0x64617461) // data
    ..setUint32(40, size, Endian.little);
  return Uint8List(44 + size)
    ..setAll(0, header.buffer.asUint8List())
    ..fillRange(44, 44 + size, 128);
}
