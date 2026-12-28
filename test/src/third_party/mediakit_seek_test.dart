import 'dart:async';
import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_media_kit/mediakit_player.dart';
import 'package:just_audio_media_kit/src/icy_metadata.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart';
import 'package:media_kit/media_kit.dart';
import 'package:mocktail/mocktail.dart';

class _Player extends Mock implements Player;

class _Streams extends Mock implements PlayerStream;

class _NativePlayer extends Mock implements NativePlayer;

class _Mpv extends Mock implements MPV;

class _Properties implements IcyPropertySource {
  String inputRate = '';
  int inputReads = 0;

  @override
  Future<String> read(String property) async {
    if (property != 'cache-speed') return '';
    inputReads++;
    return inputRate;
  }

  @override
  Future<void> observe(
    String property,
    Future<void> Function(String) listener,
  ) async {}

  @override
  Future<void> unobserve(String property) async {}
}

void main() {
  late _Player player;
  late MediaKitPlayer adapter;
  late _Properties properties;
  late StreamController<Duration> duration;
  late StreamController<bool> completed;
  late StreamController<String> errors;
  late StreamController<bool> buffering;
  late StreamController<Duration> position;
  late StreamController<Duration> buffer;
  late StreamController<Playlist> playlists;
  late PlayerState state;
  Duration? nativeAt;
  Duration? nativeLength;
  // mpv's ids of the queued entries and of the one it plays.
  late List<int> entryIds;
  int? playingEntry;
  int? nativeRow;
  // While set, mpv plays this entry, whatever row an edit gives it.
  Media? following;
  var idle = false;

  setUp(() async {
    nativeAt = null;
    nativeLength = null;
    entryIds = [1, 2];
    playingEntry = 1;
    nativeRow = null;
    following = null;
    idle = false;
    player = _Player();
    final streams = _Streams();
    duration = StreamController<Duration>.broadcast();
    completed = StreamController<bool>.broadcast();
    errors = StreamController<String>.broadcast();
    buffering = StreamController<bool>.broadcast();
    position = StreamController<Duration>.broadcast();
    buffer = StreamController<Duration>.broadcast();
    playlists = StreamController<Playlist>.broadcast();
    final playlist = Playlist([
      Media('https://stream.example.invalid/a'),
      Media('https://stream.example.invalid/b'),
    ]);
    state = PlayerState(
      playlist: playlist,
      duration: const Duration(minutes: 2),
    );
    registerFallbackValue(playlist);
    registerFallbackValue(Duration.zero);
    registerFallbackValue(playlist.medias.first);
    when(() => player.stream).thenReturn(streams);
    when(() => player.state).thenAnswer((_) => state);
    when(() => streams.audioParams).thenAnswer((_) => const Stream.empty());
    when(() => streams.duration).thenAnswer((_) => duration.stream);
    when(() => streams.position).thenAnswer((_) => position.stream);
    when(() => streams.buffering).thenAnswer((_) => buffering.stream);
    when(() => streams.buffer).thenAnswer((_) => buffer.stream);
    when(() => streams.volume).thenAnswer((_) => const Stream.empty());
    when(() => streams.completed).thenAnswer((_) => completed.stream);
    when(() => streams.error).thenAnswer((_) => errors.stream);
    when(() => streams.playlist).thenAnswer((_) => playlists.stream);
    when(() => streams.playlistMode).thenAnswer((_) => const Stream.empty());
    when(() => streams.pitch).thenAnswer((_) => const Stream.empty());
    when(() => streams.rate).thenAnswer((_) => const Stream.empty());
    when(() => streams.log).thenAnswer((_) => const Stream.empty());
    when(() => player.open(any(), play: any(named: 'play')))
        .thenAnswer((_) async {});
    when(() => player.jump(any())).thenAnswer((call) async {
      playingEntry = entryIds.elementAtOrNull(
        call.positionalArguments.single as int,
      );
      // media_kit may still expose the previous duration when jump returns.
      state = state.copyWith(
        playlist: state.playlist.copyWith(
          index: call.positionalArguments.single as int,
        ),
      );
    });
    when(player.pause).thenAnswer((_) async {});
    when(player.play).thenAnswer((_) async {});
    when(() => player.seek(any())).thenAnswer((_) async {});
    when(player.dispose).thenAnswer((_) async {});
    properties = _Properties();
    adapter = MediaKitPlayer(
      'test',
      player: player,
      icyPropertySource: properties,
      positionReader: (_) => nativeAt,
      durationReader: (_) => nativeLength,
      entryIdReader: (_, [row]) =>
          row == null ? playingEntry : entryIds.elementAtOrNull(row),
      playingRowReader: (_) {
        if (idle || following == null) return idle ? null : nativeRow;
        final row = state.playlist.medias.indexWhere(
          (media) => identical(media, following),
        );
        return row < 0 ? null : row;
      },
    );
    await adapter.load(
      LoadRequest(
        audioSourceMessage: ConcatenatingAudioSourceMessage(
          id: 'queue',
          children: [
            for (final media in playlist.medias)
              ProgressiveAudioSourceMessage(
                id: media.uri,
                uri: media.uri,
                headers: null,
              ),
          ],
          useLazyPreparation: false,
          shuffleOrder: [0, 1],
        ),
        initialIndex: 0,
        initialPosition: null,
      ),
    );
    duration.add(state.duration);
    await Future<void>.delayed(Duration.zero);
  });

  tearDown(() async {
    await adapter.release();
    await duration.close();
    await completed.close();
    await errors.close();
    await buffering.close();
    await position.close();
    await buffer.close();
    await playlists.close();
  });

  group('a local file that does not open', () {
    const line = "Cannot open file '/music/a.mp3': No such file or directory";
    late Future<String?> Function(String, bool Function()) findStandIn;
    late int created;
    late bool isOn;
    late List<PlaybackEventMessage> events;

    /// A second adapter, with a fake in place of the mpv client of the hook.
    Future<MediaKitPlayer> open({
      required bool standIn,
      int? Function(Player, [int? row])? entryIdReader,
    }) async {
      created = 0;
      JustAudioMediaKit.standInForFile = standIn ? (_, _) async => null : null;
      addTearDown(() => JustAudioMediaKit.standInForFile = null);
      final opened = MediaKitPlayer(
        'stand-in',
        player: player,
        icyPropertySource: properties,
        positionReader: (_) => null,
        playingRowReader: (_) => null,
        entryIdReader: entryIdReader,
        openFallback: (_, find, _) {
          created++;
          isOn = true;
          findStandIn = find;
          return (isOn: () => isOn, end: () => isOn = false);
        },
      );
      events = [];
      final subscription = opened.playbackEventMessageStream.listen(events.add);
      addTearDown(subscription.cancel);
      await opened.load(
        LoadRequest(
          audioSourceMessage: ProgressiveAudioSourceMessage(
            id: 'a',
            uri: 'file:///music/a.mp3',
            headers: null,
          ),
          initialIndex: 0,
          initialPosition: null,
        ),
      );
      duration.add(state.duration);
      await Future<void>.delayed(Duration.zero);
      events.clear();
      return opened;
    }

    Iterable<int?> codes() =>
        events.map((event) => event.errorCode).where((code) => code != null);

    test('off: no client, and the error line of mpv fails it', () async {
      final opened = await open(standIn: false);
      errors.add(line);
      await Future<void>.delayed(Duration.zero);

      expect(created, 0);
      expect(codes(), [MediaKitPlayer.kErrorCode]);
      await opened.release();
    });

    test('on: the error line is left to the client', () async {
      final opened = await open(standIn: true);
      errors.add(line);
      await Future<void>.delayed(Duration.zero);

      expect(created, 1);
      expect(events, isEmpty);
      await opened.release();
      expect(isOn, isFalse);
    });

    test('a failure during an edit is reported after it', () async {
      registerFallbackValue(Media('https://stream.example.invalid/x'));
      final opened = await open(standIn: true);
      final gate = Completer<void>();
      when(() => player.add(any())).thenAnswer((_) => gate.future);
      final insert = opened.concatenatingInsertAll(
        ConcatenatingInsertAllRequest(
          id: 'queue',
          index: state.playlist.medias.length,
          children: [
            ProgressiveAudioSourceMessage(
              id: 'c',
              uri: 'https://stream.example.invalid/c',
              headers: null,
            ),
          ],
          shuffleOrder: [0],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final answer = findStandIn('/music/a.mp3', () => true);
      await Future<void>.delayed(Duration.zero);
      expect(codes(), isEmpty);

      gate.complete();
      await insert;
      expect(await answer, isNull);
      await Future<void>.delayed(Duration.zero);
      expect(codes(), [MediaKitPlayer.kUnopenedFileErrorCode]);
      await opened.release();
    });

    test('a failed entry no longer waits for the row it left', () async {
      // Stopped, mpv names no entry: only the failure can end the leaving.
      int? playing = 7;
      final opened = await open(
        standIn: true,
        entryIdReader: (_, [row]) => row == null ? playing : 7 + row,
      );
      await opened.seek(SeekRequest(position: Duration.zero, index: 1));
      playing = null;
      expect(opened.debugTransportState['leavingEntry'], isTrue);
      expect(await findStandIn('/music/a.mp3', () => true), isNull);
      await Future<void>.delayed(Duration.zero);

      expect(codes(), [MediaKitPlayer.kUnopenedFileErrorCode]);
      expect(opened.debugTransportState['leavingEntry'], isFalse);
      await opened.release();
    });

    test('nothing is reported after release', () async {
      final opened = await open(standIn: true);
      // As the client: nobody waits once it has ended.
      final answer = findStandIn('/music/a.mp3', () => isOn);
      await opened.release();
      expect(await answer, isNull);
      errors.add(line);
      await Future<void>.delayed(Duration.zero);
      expect(codes(), isEmpty);
    });
  });

  group('playlist index change', () {
    const at = Duration(seconds: 90);
    const buffered = Duration(seconds: 100);
    late List<PlaybackEventMessage> events;

    Future<void> emit(Playlist playlist) async {
      state = state.copyWith(playlist: playlist);
      playlists.add(playlist);
      await Future<void>.delayed(Duration.zero);
    }

    Future<void> playTo90() async {
      position.add(at);
      buffer.add(buffered);
      await Future<void>.delayed(Duration.zero);
      events = [];
      final subscription = adapter.playbackEventMessageStream.listen(
        events.add,
      );
      addTearDown(subscription.cancel);
    }

    // The playing file moves to the second row.
    Playlist moved() =>
        Playlist(state.playlist.medias.reversed.toList(), index: 1);

    test('the same file on another row keeps its position', () async {
      await playTo90();
      nativeAt = at;
      await emit(moved());
      expect(events, isNotEmpty);
      expect(
        events.map((event) => event.updatePosition),
        isNot(contains(Duration.zero)),
      );
      expect(events.last.updatePosition, at);
      expect(events.last.bufferedPosition, buffered);
      expect(events.last.currentIndex, 1);
    });

    test('without a native position the new row starts at zero', () async {
      await playTo90();
      await emit(moved());
      expect(events.last.updatePosition, Duration.zero);
      expect(events.last.bufferedPosition, Duration.zero);
    });

    test('a finished queue does not take the removed song position', () async {
      // media_kit announces the new index when the playing last row is
      // removed, while mpv still has the removed file open.
      await playTo90();
      nativeAt = at;
      state = state.copyWith(completed: true);
      await emit(moved());
      expect(events.last.updatePosition, Duration.zero);
      expect(events.last.bufferedPosition, Duration.zero);
    });

    test('a different file without a native position resets both', () async {
      await playTo90();
      await emit(
        Playlist([
          Media('https://stream.example.invalid/other'),
          Media('https://stream.example.invalid/next'),
        ], index: 1),
      );
      expect(events.last.updatePosition, Duration.zero);
      expect(events.last.bufferedPosition, Duration.zero);
    });

    // media_kit's `remove`: the new playlist is published before mpv acts, and
    // removing the playing last row also reports the queue completed. mpv's own
    // later position events (and their timing) are not modelled.
    void fakeRemove() {
      when(() => player.remove(any())).thenAnswer((invocation) async {
        final removed = invocation.positionalArguments.single as int;
        if (removed < entryIds.length) entryIds.removeAt(removed);
        final medias = [...state.playlist.medias]..removeAt(removed);
        var index = state.playlist.index;
        if (index == removed && removed == medias.length) {
          index--;
          state = state.copyWith(completed: true);
        } else if (index > removed) {
          index--;
        }
        await emit(Playlist(medias, index: index));
      });
    }

    for (final (name, playing, start, end) in [
      ('the playing first row', 0, 0, 1),
      ('the playing middle row', 1, 1, 2),
      ('the playing last row', 3, 3, 4),
      ('a range up to the playing row', 2, 0, 3),
      ('a range around the playing row', 2, 1, 4),
      ('a range from the playing row to the end', 2, 2, 4),
    ]) {
      for (final isPlaying in [false, true]) {
        final mode = isPlaying ? 'playing' : 'paused';
        test('removing $name ($mode) starts the next at zero', () async {
          await emit(
            Playlist([
              for (final id in ['a', 'b', 'c', 'd'])
                Media('https://stream.example.invalid/$id'),
            ], index: playing),
          );
          entryIds = [1, 2, 3, 4];
          playingEntry = playing + 1;
          state = state.copyWith(playing: isPlaying);
          fakeRemove();
          await playTo90();
          // mpv still answers for the removed file.
          nativeAt = at;
          nativeLength = state.duration;
          await adapter.concatenatingRemoveRange(
            ConcatenatingRemoveRangeRequest(
              id: 'queue',
              startIndex: start,
              endIndex: end,
              shuffleOrder: [],
            ),
          );
          await Future<void>.delayed(Duration.zero);
          // Its last ticks may still arrive (and stay the last ones, when no
          // song follows).
          position.add(const Duration(seconds: 91));
          buffer.add(const Duration(seconds: 101));
          buffering.add(true);
          await Future<void>.delayed(Duration.zero);
          expect(
            events
                .map(
                  (event) => (
                    event.updatePosition,
                    event.bufferedPosition,
                    event.duration,
                  ),
                )
                .toSet(),
            {(Duration.zero, Duration.zero, null)},
          );
          // mpv opens the song that follows.
          playingEntry = 9;
          nativeAt = const Duration(seconds: 1);
          nativeLength = state.duration;
          position.add(const Duration(seconds: 1));
          buffer.add(const Duration(seconds: 5));
          buffering.add(false);
          await Future<void>.delayed(Duration.zero);
          expect(events.last.updatePosition, const Duration(seconds: 1));
          expect(events.last.bufferedPosition, const Duration(seconds: 5));
          // media_kit does not repeat a duration equal to the last song's.
          expect(events.last.duration, state.duration);
        });
      }
    }

    test('removing other rows keeps the position', () async {
      await emit(
        Playlist([
          for (final id in ['a', 'b', 'c'])
            Media('https://stream.example.invalid/$id'),
        ], index: 1),
      );
      entryIds = [1, 2, 3];
      playingEntry = 2;
      fakeRemove();
      await playTo90();
      nativeAt = at;
      for (final row in [2, 0]) {
        await adapter.concatenatingRemoveRange(
          ConcatenatingRemoveRangeRequest(
            id: 'queue',
            startIndex: row,
            endIndex: row + 1,
            shuffleOrder: [],
          ),
        );
      }
      await Future<void>.delayed(Duration.zero);
      expect(events.last.updatePosition, at);
      expect(events.last.bufferedPosition, buffered);
    });

    // media_kit's `add` and `move`: the list changes at once, the row only
    // with a later property event of mpv (here: one step behind).
    void fakeInsert() {
      when(() => player.add(any())).thenAnswer((invocation) async {
        final media = invocation.positionalArguments.single as Media;
        await emit(
          Playlist([
            ...state.playlist.medias,
            media,
          ], index: state.playlist.index),
        );
      });
      when(() => player.move(any(), any())).thenAnswer((invocation) async {
        final [from as int, to as int] = invocation.positionalArguments;
        final medias = [...state.playlist.medias];
        medias.insert(to > from ? to - 1 : to, medias.removeAt(from));
        await emit(Playlist(medias, index: nativeRow!));
        nativeRow = nativeRow! + 1;
        if (!idle) position.add(at);
        await Future<void>.delayed(Duration.zero);
      });
    }

    ConcatenatingInsertAllRequest front(int rows, {int index = 0}) =>
        ConcatenatingInsertAllRequest(
          id: 'queue',
          index: index,
          children: [
            for (var i = 0; i < rows; i++)
              ProgressiveAudioSourceMessage(
                id: '$i',
                uri: 'https://stream.example.invalid/$i',
                headers: null,
              ),
          ],
          shuffleOrder: [],
        );

    Future<void> insertInFront(int rows) =>
        adapter.concatenatingInsertAll(front(rows));

    test(
      'rows inserted in front send one event, with the row of mpv',
      () async {
        registerFallbackValue(Media('https://stream.example.invalid/x'));
        await playTo90();
        nativeAt = at;
        nativeRow = 0;
        fakeInsert();
        await insertInFront(3);
        await Future<void>.delayed(Duration.zero);
        expect(state.playlist.index, 2, reason: 'media_kit is one row short');
        expect([for (final event in events) event.currentIndex], [3]);
        expect(events.single.updatePosition, at);
      },
    );

    test('a song that ends during an insert is not the next one yet', () async {
      registerFallbackValue(Media('https://stream.example.invalid/x'));
      await playTo90();
      nativeRow = 0;
      fakeInsert();
      final add = insertInFront(3);
      nativeRow = 1; // mpv goes on to the next song
      position.add(Duration.zero);
      await add;
      await Future<void>.delayed(Duration.zero);
      expect(
        [
          for (final event in events)
            (event.currentIndex, event.updatePosition),
        ],
        [(4, Duration.zero)],
      );
    });

    test('the row of the event is the one libmpv names', () async {
      registerFallbackValue(Media('https://stream.example.invalid/x'));
      registerFallbackValue(Pointer<mpv_handle>.fromAddress(0));
      registerFallbackValue(Pointer<Int8>.fromAddress(0));
      registerFallbackValue(Pointer<Void>.fromAddress(0));
      final mpv = _Mpv();
      final native = _NativePlayer();
      when(() => native.mpv).thenReturn(mpv);
      when(() => native.ctx).thenReturn(Pointer.fromAddress(1));
      when(() => mpv.mpv_free(any())).thenAnswer(
        (call) => calloc.free(call.positionalArguments.single as Pointer),
      );
      when(() => mpv.mpv_get_property_string(any(), any())).thenAnswer((call) {
        final name = call.positionalArguments[1] as Pointer<Int8>;
        return name.cast<Utf8>().toDartString() == 'playlist-playing-pos'
            ? '4'.toNativeUtf8().cast<Int8>()
            : nullptr;
      });
      // As in the app: no reader is injected.
      final reading = MediaKitPlayer(
        'reading',
        player: player,
        icyPropertySource: properties,
      );
      final rows = <int?>[];
      final subscription = reading.playbackEventMessageStream.listen(
        (event) => rows.add(event.currentIndex),
      );
      addTearDown(subscription.cancel);
      nativeRow = 0;
      fakeInsert();
      when(() => player.platform).thenReturn(native);
      // The song ends meanwhile: row 3 is its own, mpv is on the next.
      await reading.concatenatingInsertAll(front(3));
      await Future<void>.delayed(Duration.zero);
      expect(rows, [4]);
    });

    test('the last song ending during an insert ends the queue', () async {
      registerFallbackValue(Media('https://stream.example.invalid/x'));
      await emit(
        Playlist([Media('https://stream.example.invalid/only')], index: 0),
      );
      await playTo90();
      nativeRow = 0;
      fakeInsert();
      final add = insertInFront(3);
      await Future<void>.delayed(Duration.zero);
      idle = true; // mpv names no row
      state = state.copyWith(completed: true);
      completed.add(true);
      await add;
      await Future<void>.delayed(Duration.zero);
      expect(state.playlist.index, 2);
      expect(events.last.currentIndex, 3);
      expect(events.last.updatePosition, at);
      expect(events.last.processingState, ProcessingStateMessage.completed);
    });

    test('a load hook for an entry already removed is left alone', () async {
      adapter.writeLoadChain(state.playlist.medias[0].uri, index: -1);
    });

    test(
      'a tap on the row above, right after an insert, jumps there',
      () async {
        registerFallbackValue(Media('https://stream.example.invalid/x'));
        await playTo90();
        nativeAt = at;
        nativeRow = 0;
        fakeInsert();
        await insertInFront(3);
        expect(state.playlist.index, 2, reason: 'one row short');
        await adapter.seek(SeekRequest(index: 2, position: Duration.zero));
        verify(() => player.jump(2)).called(1);
      },
    );

    test('a song ending while a row above goes is not the last one', () async {
      await emit(
        Playlist([
          for (final id in ['a', 'b', 'c', 'd'])
            Media('https://stream.example.invalid/$id'),
        ], index: 2),
      );
      await playTo90();
      fakeRemove();
      final removed = adapter.concatenatingRemoveRange(
        ConcatenatingRemoveRangeRequest(
          id: 'queue',
          startIndex: 0,
          endIndex: 1,
          shuffleOrder: [],
        ),
      );
      completed.add(true); // media_kit sends it at each end of a song
      nativeRow = 2; // mpv goes on to the last one
      await removed;
      await Future<void>.delayed(Duration.zero);
      expect(events.last.currentIndex, 2);
      expect(
        events.last.processingState,
        isNot(ProcessingStateMessage.completed),
      );
    });

    test('a moved row sends one event, with the row of mpv', () async {
      await playTo90();
      nativeAt = at;
      nativeRow = 0;
      fakeInsert();
      await adapter.concatenatingMove(
        ConcatenatingMoveRequest(
          id: 'queue',
          currentIndex: 1,
          newIndex: 0,
          shuffleOrder: [],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect([for (final event in events) event.currentIndex], [1]);
      expect(events.single.updatePosition, at);
    });

    test('the last song ending while rows above go ends the queue', () async {
      await emit(
        Playlist([
          for (final id in ['a', 'b', 'c', 'd'])
            Media('https://stream.example.invalid/$id'),
        ], index: 3),
      );
      await playTo90();
      fakeRemove();
      final removed = adapter.concatenatingRemoveRange(
        ConcatenatingRemoveRangeRequest(
          id: 'queue',
          startIndex: 0,
          endIndex: 3,
          shuffleOrder: [],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      state = state.copyWith(completed: true);
      completed.add(true);
      await removed;
      await Future<void>.delayed(Duration.zero);
      expect(events.last.currentIndex, 0);
      expect(events.last.processingState, ProcessingStateMessage.completed);
    });

    group('a song that fails to open during an edit', () {
      const url = 'https://stream.example.invalid';
      const line = 'Failed to open $url/bad.';

      /// Plays "a" of x, a, bad, c, d; [whileEditing] runs in the first step
      /// of each edit: after an added or moved row, before a removed one goes.
      Future<void> playing(Future<void> Function() whileEditing) async {
        registerFallbackValue(Media('$url/x'));
        await emit(
          Playlist([
            for (final id in ['x', 'a', 'bad', 'c', 'd']) Media('$url/$id'),
          ], index: 1),
        );
        nativeRow = 1;
        await playTo90();
        var step = 0;
        Future<void> apply(List<Media> medias) async {
          await emit(Playlist(medias, index: state.playlist.index));
          if (step++ == 0) await whileEditing();
        }

        when(() => player.add(any())).thenAnswer(
          (call) => apply([
            ...state.playlist.medias,
            call.positionalArguments.single as Media,
          ]),
        );
        when(() => player.move(any(), any())).thenAnswer((call) {
          final [from as int, to as int] = call.positionalArguments;
          final medias = [...state.playlist.medias];
          final media = medias.removeAt(from);
          return apply(medias..insert(to > from ? to - 1 : to, media));
        });
        when(() => player.remove(any())).thenAnswer((call) async {
          if (step++ == 0) await whileEditing();
          await apply(
            [...state.playlist.medias]
              ..removeAt(call.positionalArguments.single as int),
          );
        });
      }

      int rowOf(Media media) =>
          state.playlist.medias.indexWhere((entry) => identical(entry, media));

      /// "a" ends, "bad" does not open, "c" plays: as libmpv and media_kit
      /// tell it, the hook of "c" before the [lines] about "bad".
      Future<void> fail(List<String> lines, {bool playsNext = true}) async {
        final [_, _, bad, next, _] = [
          for (final id in ['x', 'a', 'bad', 'c', 'd'])
            state.playlist.medias.firstWhere(
              (media) => media.uri == '$url/$id',
            ),
        ];
        adapter.writeLoadChain(bad.uri, index: rowOf(bad));
        buffering.add(true);
        adapter.writeLoadChain(next.uri, index: rowOf(next));
        buffering.add(true);
        lines.forEach(errors.add);
        await Future<void>.delayed(Duration.zero);
        if (!playsNext) {
          idle = true;
          return;
        }
        nativeAt = const Duration(milliseconds: 40);
        position.add(nativeAt!);
        buffering.add(false);
        completed.add(true);
        await Future<void>.delayed(Duration.zero);
        following = next;
      }

      Future<void> move(int from, int to) => adapter.concatenatingMove(
        ConcatenatingMoveRequest(
          id: 'queue',
          currentIndex: from,
          newIndex: to,
          shuffleOrder: [],
        ),
      );
      Future<void> remove(int start, int end) =>
          adapter.concatenatingRemoveRange(
            ConcatenatingRemoveRangeRequest(
              id: 'queue',
              startIndex: start,
              endIndex: end,
              shuffleOrder: [],
            ),
          );

      Future<void> insert(int index) =>
          adapter.concatenatingInsertAll(front(3, index: index));

      List<(int?, int?)> reports() => [
        for (final event in events) (event.errorCode, event.currentIndex),
      ];

      final edits = <(String, Future<void> Function(), int)>[
        ('rows inserted in front', () => insert(0), 5),
        ('rows inserted before it', () => insert(2), 5),
        ('rows appended', () => insert(5), 2),
        ('a row removed above', () => remove(0, 1), 1),
        ('rows removed below', () => remove(3, 5), 2),
        ('a row moved below it', () => move(0, 4), 1),
        ('a row moved above it', () => move(4, 0), 3),
        ('it moved itself', () => move(2, 0), 0),
      ];
      for (final (kind, lines) in [
        ('a url', [line]),
        // Two lines for one missing file; the first names no file.
        ('a file', ["Cannot open file 'bad': No such file", line]),
        ('no file', ['Failed to recognize file format.']),
      ]) {
        for (final (name, edit, row) in edits) {
          test('$name, the line names $kind: one report, its row', () async {
            await playing(() => fail(lines, playsNext: false));
            await edit();
            await Future<void>.delayed(Duration.zero);
            expect(reports(), [(MediaKitPlayer.kErrorCode, row)]);
            expect(events.single.processingState, ProcessingStateMessage.idle);
            expect(events.single.errorMessage, lines.first);
            expect(events.single.updatePosition, Duration.zero);
            expect(events.single.duration, isNull);
          });
        }
      }

      for (final (name, edit, _) in edits) {
        if (name == 'rows removed below') continue; // The next song goes too.
        test('$name while the next song plays on: no report', () async {
          await playing(() => fail([line]));
          await edit();
          await Future<void>.delayed(Duration.zero);
          final next = state.playlist.medias.indexWhere(
            (media) => media.uri == '$url/c',
          );
          expect(reports(), [(null, next)]);
        });
      }

      test('the edit removes it: no report', () async {
        await playing(() => fail([line]));
        await remove(2, 3);
        await Future<void>.delayed(Duration.zero);
        expect(reports(), [(null, 2)]);
      });

      test('the edit removes it while it opens: the next one that fails is '
          'reported', () async {
        await playing(() async {
          adapter.writeLoadChain('$url/bad', index: 2);
        });
        await remove(2, 3);
        await emit(Playlist(state.playlist.medias, index: 2));
        events.clear();
        adapter.writeLoadChain('$url/c', index: 2);
        errors.add('Failed to open $url/c.');
        await Future<void>.delayed(Duration.zero);
        expect(reports(), [(MediaKitPlayer.kErrorCode, 2)]);
      });

      test('the edit removes it once it failed: the next one that fails is '
          'reported', () async {
        await playing(() async {
          adapter
            ..writeLoadChain('$url/bad', index: 2)
            ..writeLoadChain('$url/c', index: 3);
          errors.add(line);
          await Future<void>.delayed(Duration.zero);
        });
        await remove(2, 3);
        await emit(Playlist(state.playlist.medias, index: 2));
        events.clear();
        errors.add('Failed to open $url/c.');
        await Future<void>.delayed(Duration.zero);
        expect(reports(), [(MediaKitPlayer.kErrorCode, 2)]);
      });

      test('its other copy in the queue is not blamed', () async {
        await playing(() => fail([line]));
        await emit(
          Playlist([...state.playlist.medias, Media('$url/bad')], index: 1),
        );
        events.clear();
        await remove(2, 3);
        await Future<void>.delayed(Duration.zero);
        expect(reports(), [(null, 2)]);
      });

      test('nothing plays after it: still reported', () async {
        await playing(() => fail([line], playsNext: false));
        await insert(0);
        await Future<void>.delayed(Duration.zero);
        expect(reports(), [(MediaKitPlayer.kErrorCode, 5)]);
      });

      test('it opened before the edit began: still its row', () async {
        await playing(() async => errors.add(line));
        adapter.writeLoadChain('$url/bad', index: 2);
        nativeRow = 5;
        await insert(0);
        await Future<void>.delayed(Duration.zero);
        expect(reports(), [(MediaKitPlayer.kErrorCode, 5)]);
      });

      test('the line comes right after the edit: still its row', () async {
        await playing(() => fail([]));
        await insert(0);
        // mpv has "c" by now, and the line names no file.
        await emit(Playlist(state.playlist.medias, index: 6));
        nativeAt = null;
        events.clear();
        adapter.writeLoadChain('$url/bad', index: 5);
        errors.add('Failed to recognize file format.');
        await Future<void>.delayed(Duration.zero);
        expect(reports(), [(MediaKitPlayer.kErrorCode, 5)]);
      });

      test('it plays after all: no report', () async {
        await playing(() async {
          await fail([line]);
          following = state.playlist.medias.firstWhere(
            (media) => media.uri == '$url/bad',
          );
        });
        await insert(0);
        await Future<void>.delayed(Duration.zero);
        expect(reports(), [(null, 5)]);
      });

      test('a tap on another song during the edit: no report', () async {
        await playing(() async {
          await fail([line]);
          await adapter.seek(SeekRequest(index: 4, position: null));
        });
        await insert(5);
        await Future<void>.delayed(Duration.zero);
        expect(events.map((event) => event.errorCode).toSet(), {null});
      });

      Future<void> loadNew() => adapter.load(
        LoadRequest(
          audioSourceMessage: ProgressiveAudioSourceMessage(
            id: 'new',
            uri: '$url/new',
            headers: null,
          ),
          initialIndex: 0,
          initialPosition: null,
        ),
      );

      test('a new queue during the edit: no report', () async {
        await playing(() async {
          await fail([line]);
          unawaited(loadNew());
        });
        await insert(5);
        await Future<void>.delayed(Duration.zero);
        expect(events.map((event) => event.errorCode).toSet(), {null});
      });

      for (final (name, id, row, start) in [
        ('tapped', 'd', 4, () => adapter.seek(SeekRequest(index: 4))),
        ('of a new queue', 'new', 0, loadNew),
      ]) {
        test('a song $name that fails is the one reported', () async {
          await playing(() async {});
          adapter.writeLoadChain('$url/bad', index: 2);
          final started = start().then<void>((_) {}, onError: (_) {});
          if (id == 'new') await emit(Playlist([Media('$url/new')]));
          await Future<void>.delayed(Duration.zero);
          events.clear();
          adapter.writeLoadChain('$url/$id', index: row);
          errors.add('Failed to open $url/$id.');
          await started;
          await Future<void>.delayed(Duration.zero);
          expect(reports().last, (MediaKitPlayer.kErrorCode, row));
        });
      }

      for (final skew in [-1, 1]) {
        test('libmpv is one step behind ($skew): still its row', () async {
          await playing(() async {
            final row = state.playlist.medias.indexWhere(
              (media) => media.uri == '$url/bad',
            );
            adapter.writeLoadChain('$url/bad', index: row + skew);
            errors.add(line);
            await Future<void>.delayed(Duration.zero);
            idle = true;
          });
          await insert(0);
          await Future<void>.delayed(Duration.zero);
          expect(reports(), [(MediaKitPlayer.kErrorCode, 5)]);
        });
      }

      test('a song that plays is not blamed for a line', () async {
        await playing(() async {
          adapter.writeLoadChain('$url/a', index: 1);
          position.add(at);
          await Future<void>.delayed(Duration.zero);
          errors.add('Some other line.');
          nativeRow = 4;
        });
        await insert(0);
        await Future<void>.delayed(Duration.zero);
        expect(reports(), [(null, 4)]);
      });
    });

    for (final (name, from, to, row) in [
      ('from below to above', 3, 0, 2),
      ('from above to below', 0, 3, 0),
      ('of the playing row', 1, 3, 3),
      ('elsewhere', 2, 3, 1),
    ]) {
      test('a move $name keeps the entry mpv names no row for', () async {
        await emit(
          Playlist([
            for (final id in ['a', 'b', 'c', 'd'])
              Media('https://stream.example.invalid/$id'),
          ], index: 1),
        );
        await playTo90();
        idle = true;
        when(() => player.move(any(), any())).thenAnswer((_) async {});
        await adapter.concatenatingMove(
          ConcatenatingMoveRequest(
            id: 'queue',
            currentIndex: from,
            newIndex: to,
            shuffleOrder: [],
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(events.last.currentIndex, row);
        expect(events.last.updatePosition, at);
      });
    }

    test('a paused reorder or append keeps the duration', () async {
      duration.add(const Duration(minutes: 3));
      await playTo90();
      nativeAt = at;
      nativeLength = const Duration(minutes: 3);
      await emit(moved());
      expect(events.last.duration, const Duration(minutes: 3));
      await emit(
        Playlist([...state.playlist.medias, Media('memory://c')], index: 1),
      );
      expect(events.last.duration, const Duration(minutes: 3));
      expect(events.last.updatePosition, at);
    });

    test('an advance to a file without a duration drops the old one', () async {
      await playTo90();
      // The event reached Dart late: the next file already plays.
      nativeAt = const Duration(milliseconds: 40);
      await emit(state.playlist.copyWith(index: 1));
      expect(events.last.updatePosition, nativeAt);
      expect(events.last.duration, isNull);
      nativeAt = null;
      await emit(state.playlist.copyWith(index: 0));
      expect(events.last.updatePosition, Duration.zero);
      expect(events.last.duration, isNull);
    });

    test('an index past the end of a shrinking playlist is no error', () async {
      await playTo90();
      nativeAt = at;
      final medias = state.playlist.medias;
      // During bulk removals mpv's index can trail media_kit's list.
      await emit(Playlist([medias.last], index: 1));
      await emit(Playlist([medias.first], index: 0));
      expect(events.last.updatePosition, at);
      expect(events.last.bufferedPosition, buffered);
    });

    for (final target in [Duration.zero, const Duration(seconds: 30)]) {
      test('a jump to $target never shows the song it leaves', () async {
        await playTo90();
        nativeAt = at;
        // mpv accepts the jump, and media_kit reports the new index later.
        when(() => player.jump(any())).thenAnswer((_) async {
          position.add(const Duration(seconds: 91));
          await Future<void>.delayed(Duration.zero);
        });
        await adapter.play(PlayRequest());
        await adapter.seek(SeekRequest(index: 1, position: target));
        position.add(const Duration(seconds: 92));
        buffer.add(const Duration(seconds: 102));
        // The old file's own seek can still finish, or its duration grow.
        duration.add(const Duration(minutes: 3));
        await Future<void>.delayed(Duration.zero);
        verifyNever(() => player.seek(any()));
        playingEntry = 2;
        nativeAt = null;
        buffering.add(true);
        await emit(state.playlist.copyWith(index: 1));
        expect(events, isNotEmpty);
        expect(events.map((event) => event.updatePosition).toSet(), {target});
        expect(events.last.currentIndex, 1);
        expect(events.last.bufferedPosition, Duration.zero);
        expect(events.last.duration, isNull);

        position.add(target + const Duration(seconds: 1));
        buffer.add(const Duration(seconds: 40));
        duration.add(const Duration(minutes: 1));
        await Future<void>.delayed(Duration.zero);
        expect(events.last.updatePosition, target + const Duration(seconds: 1));
        expect(events.last.bufferedPosition, const Duration(seconds: 40));
        expect(events.last.duration, const Duration(minutes: 1));
        if (target > Duration.zero) {
          verify(() => player.seek(target)).called(1);
        } else {
          verifyNever(() => player.seek(any()));
        }
      });
    }

    test('a jump mpv had already made resumes its position', () async {
      // mpv advanced by itself; Dart still has the old index.
      await playTo90();
      playingEntry = 2;
      nativeAt = null;
      await adapter.seek(SeekRequest(index: 1, position: Duration.zero));
      position.add(const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);
      expect(events.last.updatePosition, const Duration(seconds: 1));
    });

    test('falling back to the song it left resumes its position', () async {
      // Repeat all, and the song jumped to does not open.
      await playTo90();
      await adapter.seek(SeekRequest(index: 1, position: Duration.zero));
      await emit(state.playlist.copyWith(index: 1));
      playingEntry = 1;
      await emit(state.playlist.copyWith(index: 0));
      position.add(const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);
      expect(events.last.updatePosition, const Duration(seconds: 1));
    });

    test('the same file queued twice starts over', () async {
      final twice = Media('https://stream.example.invalid/a');
      await emit(Playlist([twice, twice]));
      await playTo90();
      nativeAt = at;
      when(() => player.jump(any())).thenAnswer((_) async {});
      await adapter.seek(SeekRequest(index: 1, position: Duration.zero));
      position.add(const Duration(seconds: 91));
      await Future<void>.delayed(Duration.zero);
      expect(events.last.updatePosition, Duration.zero);
      playingEntry = 2;
      position.add(const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);
      expect(events.last.updatePosition, const Duration(seconds: 1));
    });

    test(
      'a song tapped at a position that fails keeps that position',
      () async {
        const target = Duration(seconds: 30);
        await playTo90();
        await adapter.seek(SeekRequest(index: 1, position: target));
        await emit(state.playlist.copyWith(index: 1));
        adapter.writeLoadChain(state.playlist.medias[1].uri, index: 1);
        errors.add('Failed to recognize file format.');
        await Future<void>.delayed(Duration.zero);
        expect(events.last.errorCode, MediaKitPlayer.kErrorCode);
        expect(events.last.currentIndex, 1);
        expect(events.last.updatePosition, target);
      },
    );

    test('a tap on the song that failed resumes its position', () async {
      await playTo90();
      // mpv went on to the second song; the report names the first.
      adapter.writeLoadChain(state.playlist.medias[0].uri, index: 0);
      playingEntry = 2;
      await emit(state.playlist.copyWith(index: 1));
      errors.add('Failed to recognize file format.');
      await Future<void>.delayed(Duration.zero);
      expect(events.last.currentIndex, 0);
      await adapter.seek(SeekRequest(index: 0, position: Duration.zero));
      position.add(const Duration(seconds: 1));
      await Future<void>.delayed(Duration.zero);
      expect(events.last.updatePosition, const Duration(seconds: 1));
    });

    test(
      'rows added in front, then the playing one goes: no old time',
      () async {
        registerFallbackValue(Media('https://stream.example.invalid/x'));
        await playTo90();
        nativeAt = at;
        nativeRow = 0;
        fakeInsert();
        await insertInFront(3);
        await Future<void>.delayed(Duration.zero);
        expect(state.playlist.index, 2, reason: 'media_kit is one row short');
        entryIds = [3, 4, 5, 1, 2];
        fakeRemove();
        events.clear();
        await adapter.concatenatingRemoveRange(
          ConcatenatingRemoveRangeRequest(
            id: 'queue',
            startIndex: 3,
            endIndex: 4,
            shuffleOrder: [],
          ),
        );
        position.add(const Duration(seconds: 91));
        await Future<void>.delayed(Duration.zero);
        expect(
          events
              .map((event) => (event.currentIndex, event.updatePosition))
              .toSet(),
          {(3, Duration.zero)},
        );
      },
    );

    test('a load ends the wait for the song after a removed one', () async {
      await playTo90();
      fakeRemove();
      await adapter.concatenatingRemoveRange(
        ConcatenatingRemoveRangeRequest(
          id: 'queue',
          startIndex: 0,
          endIndex: 1,
          shuffleOrder: [],
        ),
      );
      await adapter.load(
        LoadRequest(
          audioSourceMessage: ProgressiveAudioSourceMessage(
            id: 'next',
            uri: 'https://stream.example.invalid/a',
            headers: null,
          ),
          initialIndex: 0,
          initialPosition: null,
        ),
      );
      position.add(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      expect(events.last.updatePosition, const Duration(seconds: 2));
    });

    test('the same index changes nothing', () async {
      await playTo90();
      nativeAt = const Duration(seconds: 10);
      await emit(state.playlist);
      expect(events.last.updatePosition, at);
      expect(events.last.bufferedPosition, buffered);
    });

    for (final (name, native, expected) in [
      ('past its start', at, const Duration(seconds: 60)),
      ('before its start', const Duration(seconds: 10), Duration.zero),
    ]) {
      test('a clipped source $name reports the position in the clip', () async {
        await playTo90();
        nativeAt = native;
        await emit(
          Playlist([
            Media('https://stream.example.invalid/other'),
            Media(
              'https://stream.example.invalid/clip',
              start: const Duration(seconds: 30),
            ),
          ], index: 1),
        );
        expect(events.last.updatePosition, expected);
      });
    }

    test('an index change while the media is still opening resets', () async {
      nativeAt = at;
      final seen = <PlaybackEventMessage>[];
      final subscription = adapter.playbackEventMessageStream.listen(seen.add);
      addTearDown(subscription.cancel);
      // media_kit announces the playlist before it drops the old file.
      when(() => player.open(any(), play: any(named: 'play'))).thenAnswer((_) {
        return emit(moved());
      });
      await adapter.load(
        LoadRequest(
          audioSourceMessage: ProgressiveAudioSourceMessage(
            id: 'next',
            uri: 'https://stream.example.invalid/a',
            headers: null,
          ),
          initialIndex: 0,
          initialPosition: null,
        ),
      );
      expect(seen.map((event) => event.currentIndex), contains(1));
      expect(seen.map((event) => event.updatePosition).toSet(), {
        Duration.zero,
      });
    });
  });

  test(
    'buffering current-track seek uses native position with no input polling',
    () async {
      state = state.copyWith(buffering: true);
      properties.inputRate = '187496';
      const target = Duration(seconds: 30);
      await adapter.seek(SeekRequest(index: null, position: target));
      verify(() => player.seek(target)).called(1);
      expect(state.position, Duration.zero);
      expect(state.buffer, Duration.zero);
      expect(properties.inputReads, 0);
    },
  );

  test(
    'jump with zero position issues no native seek, even after ready',
    () async {
      await adapter.seek(SeekRequest(index: 1, position: Duration.zero));
      verify(() => player.jump(1)).called(1);
      verify(() => player.pause()).called(1);
      verifyNever(() => player.seek(any()));
      duration.add(state.duration);
      await Future<void>.delayed(Duration.zero);
      verifyNever(() => player.seek(any()));
      expect(adapter.debugTransportState['pendingPosition'], isFalse);
    },
  );

  test('jump with 30 seconds waits for the new entry to be ready', () async {
    const target = Duration(seconds: 30);
    await adapter.seek(SeekRequest(index: 1, position: target));
    verify(() => player.jump(1)).called(1);
    verifyNever(() => player.seek(any()));
    expect(adapter.debugTransportState['pendingPosition'], isTrue);
    state = state.copyWith(duration: Duration.zero);
    duration.add(state.duration);
    await Future<void>.delayed(Duration.zero);
    verifyNever(() => player.seek(any()));
    state = state.copyWith(duration: const Duration(minutes: 2));
    duration.add(state.duration);
    await Future<void>.delayed(Duration.zero);
    verify(() => player.seek(target)).called(1);
    expect(adapter.debugTransportState['pendingPosition'], isFalse);
  });

  test('a zero-position jump clears a previous deferred seek', () async {
    await adapter.seek(
      SeekRequest(index: 1, position: const Duration(seconds: 30)),
    );
    await adapter.seek(SeekRequest(index: 0, position: Duration.zero));
    duration.add(state.duration);
    await Future<void>.delayed(Duration.zero);
    verifyNever(() => player.seek(any()));
    expect(adapter.debugTransportState['pendingPosition'], isFalse);
  });

  for (final target in [Duration.zero, const Duration(seconds: 30)]) {
    test('current-track seek to $target still issues a native seek', () async {
      await adapter.seek(SeekRequest(index: null, position: target));
      verifyNever(() => player.jump(any()));
      verify(() => player.seek(target)).called(1);
      expect(adapter.debugTransportState['pendingPosition'], isFalse);
    });
  }

  for (final target in [Duration.zero, const Duration(seconds: 30)]) {
    test(
      'seeking the playing entry by index to $target is a plain seek',
      () async {
        // Previous restarts the current song with seek(0, index: current);
        // mpv ignores a jump to the entry already playing.
        await adapter.seek(SeekRequest(index: 0, position: target));
        verifyNever(() => player.jump(any()));
        verify(() => player.seek(target)).called(1);
        expect(adapter.debugTransportState['pendingPosition'], isFalse);
      },
    );
  }

  group('seek out of a finished queue', () {
    // A one-song queue whose only entry has played to the end. mpv keeps the
    // file open and paused at EOF, which media_kit reports as completed.
    Future<void> finishQueue({
      required bool playing,
      int count = 1,
      bool initialized = true,
    }) async {
      final queue = Playlist([
        for (var i = 0; i < count; i++)
          Media('https://stream.example.invalid/$i'),
      ], index: count - 1);
      state = state.copyWith(playlist: queue);
      await adapter.load(
        LoadRequest(
          audioSourceMessage: ConcatenatingAudioSourceMessage(
            id: 'queue',
            children: [
              for (final media in queue.medias)
                ProgressiveAudioSourceMessage(
                  id: media.uri,
                  uri: media.uri,
                  headers: null,
                ),
            ],
            useLazyPreparation: false,
            shuffleOrder: [for (var i = 0; i < count; i++) i],
          ),
          initialIndex: count - 1,
          initialPosition: null,
        ),
      );
      if (initialized) duration.add(state.duration);
      await Future<void>.delayed(Duration.zero);
      if (playing) await adapter.play(PlayRequest());
      state = state.copyWith(completed: true, playing: false);
      completed.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(adapter.debugTransportState['processingState'], 'completed');
      clearInteractions(player);
    }

    for (final (name, request) in [
      ('restart by index', SeekRequest(index: 0, position: Duration.zero)),
      (
        'seek bar',
        SeekRequest(index: null, position: const Duration(seconds: 5)),
      ),
    ]) {
      test('$name resumes the paused-at-EOF player', () async {
        await finishQueue(playing: true);
        await adapter.seek(request);
        verify(() => player.play()).called(1);
        verify(() => player.seek(any())).called(1);
        expect(
          adapter.debugTransportState['processingState'],
          isNot('completed'),
        );
      });
    }

    test('a paused queue leaves completed but stays silent', () async {
      await finishQueue(playing: false);
      await adapter.seek(SeekRequest(index: 0, position: Duration.zero));
      verifyNever(() => player.play());
      verify(() => player.seek(any())).called(1);
      expect(
        adapter.debugTransportState['processingState'],
        isNot('completed'),
      );
    });

    for (final (name, target) in [
      ('the end', const Duration(minutes: 2)),
      ('100 ms before the end', const Duration(minutes: 2, milliseconds: -100)),
    ]) {
      test('a seek to $name stays completed and does not resume', () async {
        // mpv never reports the end again after a seek this close to it.
        await finishQueue(playing: true);
        await adapter.seek(SeekRequest(index: null, position: target));
        verifyNever(() => player.play());
        expect(adapter.debugTransportState['processingState'], 'completed');
      });
    }

    test('a seek 1 s before the end resumes', () async {
      await finishQueue(playing: true);
      await adapter.seek(
        SeekRequest(
          index: null,
          position: const Duration(minutes: 2, seconds: -1),
        ),
      );
      verify(() => player.play()).called(1);
    });

    test('play, pause, then a seek stays silent', () async {
      await finishQueue(playing: true);
      await adapter.pause(PauseRequest());
      clearInteractions(player);
      await adapter.seek(SeekRequest(index: null, position: Duration.zero));
      verifyNever(() => player.play());
      verify(() => player.seek(any())).called(1);
    });

    test('an unapplied (deferred) seek does not call play', () async {
      await finishQueue(playing: true, initialized: false);
      await adapter.seek(SeekRequest(index: null, position: Duration.zero));
      expect(adapter.debugTransportState['pendingPosition'], isTrue);
      verifyNever(() => player.play());
    });

    test('mpv\'s own end wins over an overstated duration', () async {
      await finishQueue(playing: true);
      // Transcode durations can exceed the real file; mpv stopped at 2 min.
      state = state.copyWith(duration: const Duration(minutes: 3));
      duration.add(state.duration);
      await Future<void>.delayed(Duration.zero);
      nativeAt = const Duration(minutes: 2);
      clearInteractions(player);
      await adapter.seek(
        SeekRequest(
          index: null,
          position: const Duration(minutes: 2, seconds: 30),
        ),
      );
      verifyNever(() => player.play());
      expect(adapter.debugTransportState['processingState'], 'completed');
      await adapter.seek(
        SeekRequest(
          index: null,
          position: const Duration(minutes: 2, milliseconds: -300),
        ),
      );
      verifyNever(() => player.play());
      await adapter.seek(
        SeekRequest(
          index: null,
          position: const Duration(minutes: 2, seconds: -1),
        ),
      );
      verify(() => player.play()).called(1);
    });

    test(
      'an unknown duration without a native position stays completed',
      () async {
        await finishQueue(playing: true);
        state = state.copyWith(duration: Duration.zero);
        duration.add(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        clearInteractions(player);
        await adapter.seek(SeekRequest(index: null, position: Duration.zero));
        verifyNever(() => player.play());
        expect(adapter.debugTransportState['processingState'], 'completed');
      },
    );

    test('a seek-bar seek on a finished multi-song queue resumes', () async {
      await finishQueue(playing: true, count: 2);
      await adapter.seek(
        SeekRequest(index: null, position: const Duration(seconds: 5)),
      );
      verifyNever(() => player.jump(any()));
      verify(() => player.play()).called(1);
    });

    test('a buffering event during the seek still resumes mpv', () async {
      await finishQueue(playing: true);
      when(() => player.seek(any())).thenAnswer((_) async {
        state = state.copyWith(buffering: true);
        buffering.add(true);
        await Future<void>.delayed(Duration.zero);
      });
      await adapter.seek(SeekRequest(index: null, position: Duration.zero));
      verify(() => player.play()).called(1);
      expect(adapter.debugTransportState['processingState'], 'buffering');
    });

    test('a jump out of a finished multi-song queue is not touched', () async {
      await finishQueue(playing: true, count: 2);
      final events = <PlaybackEventMessage>[];
      final subscription = adapter.playbackEventMessageStream.listen(
        events.add,
      );
      await adapter.seek(SeekRequest(index: 0, position: Duration.zero));
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      verify(() => player.jump(0)).called(1);
      verifyNever(() => player.play());
      expect(
        events.map((event) => event.processingState),
        isNot(contains(ProcessingStateMessage.ready)),
      );
    });
  });
}
