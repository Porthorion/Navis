import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:navis_tags/navis_tags.dart';
import 'package:test/test.dart';

const fixtures = 'test/fixtures';
const formats = ['mp3', 'flac', 'ogg', 'opus', 'm4a', 'wav', 'aiff', 'wv'];
const recording = '11111111-2222-3333-4444-555555555555';

late Directory temp;

TrackTags ok(TagResult result) => switch (result) {
  TrackTags() => result,
  TagFailure() => fail('${result.path}: ${result.error}'),
};

TagError failed(TagResult result) => switch (result) {
  TagFailure() => result.error,
  TrackTags() => fail('${result.path} was read'),
};

String write(String name, List<int> bytes) =>
    (File('${temp.path}/$name')..writeAsBytesSync(bytes)).path;

Uint8List fixture(String name) => File('$fixtures/$name').readAsBytesSync();

/// A valid MP3 behind a 40 MiB tag of zeros (sparse), slow enough to read.
String slowFile(String name) {
  const size = 40 << 20;
  final path = write(name, [
    ...ascii.encode('ID3'), 4, 0, 0, //
    for (var shift = 21; shift >= 0; shift -= 7) (size >> shift) & 0x7f,
  ]);
  File(path).openSync(mode: FileMode.append)
    ..truncateSync(size + 10)
    ..writeFromSync(fixture('v1.mp3'))
    ..closeSync();
  return path;
}

/// An 8-bit mono WAV; [sound] follows [silence] bytes of silence.
List<int> wav(int silence, List<int> sound) {
  List<int> u32(int v) => [v, v >> 8, v >> 16, v >> 24];
  final data = silence + sound.length;
  return [
    ...ascii.encode('RIFF'), ...u32(36 + data), ...ascii.encode('WAVEfmt '), //
    ...u32(16), 1, 0, 1, 0, ...u32(8000), ...u32(8000), 1, 0, 8, 0,
    ...ascii.encode('data'), ...u32(data),
    ...List.filled(silence, 128), ...sound,
  ];
}

@Native<Int32 Function(Pointer<Utf8>, Int32)>(symbol: 'open')
external int _open(Pointer<Utf8> path, int flags);
@Native<Int32 Function(Pointer<Int32>)>(symbol: 'pipe')
external int _pipe(Pointer<Int32> fds);
@Native<Int32 Function(Int32)>(symbol: 'close')
external int _close(int fd);

int openFd(String path) {
  final native = path.toNativeUtf8();
  final fd = _open(native, 0);
  malloc.free(native);
  expect(fd, greaterThan(2));
  return fd;
}

void main() {
  setUpAll(() => temp = Directory.systemTemp.createTempSync('navis_tags'));
  tearDownAll(() => temp.deleteSync(recursive: true));

  group('fields', () {
    for (final format in formats) {
      test(format, () {
        final tags = ok(
          readTags('$fixtures/full.$format', maxCoverBytes: 4096),
        );
        expect(tags.title, 'Tïtle – 東京 Ωмега');
        expect(tags.artists, ['Artist Öne', 'アーティスト Two']);
        expect(tags.albumArtists, ['Album Artist', 'Группа']);
        expect(tags.album, 'Albüm 名');
        expect((tags.trackNumber, tags.trackTotal), (3, 12));
        expect((tags.discNumber, tags.discTotal), (1, 2));
        expect(tags.date, '1999-04-02');
        expect(tags.genres, ['Jazz', 'Électro']);
        expect(tags.compilation, isTrue);
        expect(tags.musicBrainzRecordingId, recording);
        expect(
          tags.musicBrainzReleaseId,
          '66666666-7777-8888-9999-000000000000',
        );
        expect(tags.musicBrainzArtistIds, hasLength(2));
        expect(tags.musicBrainzAlbumArtistIds, hasLength(1));
        expect(tags.isrc, 'GBAYE0000001');
        if (format == 'opus') {
          // R128 q7.8 relative to -23 LUFS, moved to ReplayGain's -18.
          expect(tags.replayGain?.trackGain, -384 / 256 + 5);
          expect(tags.replayGain?.albumGain, -512 / 256 + 5);
        } else {
          expect(tags.replayGain?.trackGain, -6.5);
          expect(tags.replayGain?.trackPeak, 0.988);
          expect(tags.replayGain?.albumGain, -7.1);
          expect(tags.replayGain?.albumPeak, 0.999);
        }
        expect(tags.lyrics, 'line one\nзвезда line two');
        expect(tags.duration!.inMilliseconds, inInclusiveRange(200, 450));
        expect(tags.sampleRate, format == 'opus' ? 48000 : 8000);
        expect(tags.channels, 1);
        expect(tags.bitrate, greaterThan(0));
        expect(
          tags.bitDepth,
          {'flac': 16, 'wav': 8, 'aiff': 8, 'wv': 16, 'm4a': 16}[format],
        );
        // APE tags carry no MIME type.
        expect(tags.cover!.mimeType, format == 'wv' ? '' : 'image/jpeg');
        expect(tags.cover!.bytes.sublist(0, 2), [0xff, 0xd8]);
        expect(tags.coverTooLarge, isFalse);
        expect(tags.raw['TITLE'], [tags.title]);
        expect(() => tags.raw['TITLE']!.add('x'), throwsUnsupportedError);
        expect(() => tags.artists.add('x'), throwsUnsupportedError);
        expect(tags.fingerprint, isNull);
      });
    }

    test('ID3v1 only and raw AAC', () {
      final old = ok(readTags('$fixtures/v1.mp3'));
      expect((old.title, old.artists.single), ('Old', 'V1 Artist'));
      expect(old.replayGain, isNull);
      expect(ok(readTags('$fixtures/full.aac')).sampleRate, 8000);
    });

    test('a path with non-Latin text', () {
      final path = write('песня 曲.flac', fixture('full.flac'));
      expect(ok(readTags(path)).trackNumber, 3);
    });
  });

  group('cover', () {
    test('is not read unless asked', () {
      final tags = ok(readTags('$fixtures/full.flac'));
      expect((tags.cover, tags.coverTooLarge), (null, false));
    });

    for (final format in formats) {
      test('over the limit is left out: $format', () {
        final tags = ok(readTags('$fixtures/full.$format', maxCoverBytes: 16));
        expect((tags.cover, tags.coverTooLarge), (null, true));
      });
    }

    test('a tag over 64 MiB is not loaded', () {
      // ID3v2.4 header declaring 70 MiB, in a sparse file that really has it.
      const size = 70 << 20;
      final path = write('huge.mp3', [
        ...ascii.encode('ID3'), 4, 0, 0, //
        for (var shift = 21; shift >= 0; shift -= 7) (size >> shift) & 0x7f,
      ]);
      File(path).openSync(mode: FileMode.append)
        ..truncateSync(size + 4096)
        ..closeSync();
      expect(failed(readTags(path)), TagError.tooLarge);
    });
  });

  group('damaged files', () {
    test('text, zeros, nothing, a directory and a missing file', () {
      for (final name in ['text.mp3', 'text.flac', 'text.bin']) {
        final path = write(name, utf8.encode('not a song\n' * 100));
        expect(failed(readTags(path)), TagError.unreadable, reason: name);
      }
      expect(
        failed(readTags(write('zero.ogg', Uint8List(4096)))),
        TagError.unreadable,
      );
      expect(failed(readTags(write('empty.mp3', []))), TagError.unreadable);
      expect(failed(readTags(temp.path)), TagError.notAFile);
      expect(failed(readTags('${temp.path}/missing.mp3')), TagError.cannotOpen);
      expect(failed(readTags('a\u0000b')), TagError.cannotOpen);
    });

    test('a FIFO is refused instead of waited on', () {
      final path = '${temp.path}/fifo.mp3';
      expect(Process.runSync('mkfifo', [path]).exitCode, 0);
      expect(failed(readTags(path)), TagError.notAFile);
    }, testOn: '!windows');

    test('every truncation and many flipped bytes give a result', () {
      var read = 0;
      for (final file in Directory(fixtures).listSync().whereType<File>()) {
        final bytes = file.readAsBytesSync();
        final name = 'damaged.${file.path.split('.').last}';
        final step = bytes.length ~/ 40 + 1;
        for (var at = 0; at < bytes.length; at += step) {
          final flipped = Uint8List.fromList(bytes)..[at] ^= 0xff;
          for (final damaged in [bytes.sublist(0, at), flipped]) {
            readTags(
              write(name, damaged),
              maxCoverBytes: 1 << 20,
              fingerprint: true,
            );
            read++;
          }
        }
      }
      expect(read, greaterThan(1500));
    });
  });

  group('batch', () {
    test('a bad file does not stop it and the journal is removed', () async {
      final journal = '${temp.path}/journal';
      final paths = [
        '$fixtures/full.mp3',
        write('bad.flac', utf8.encode('nope')),
        '${temp.path}/missing.mp3',
        '$fixtures/full.ogg',
      ];
      final results = await readTagsBatch(paths, journalPath: journal).toList();
      expect(results.map((r) => r.path), paths);
      expect(results.map((r) => r is TrackTags), [true, false, false, true]);
      expect(readTagJournal(journal), isNull);
    });

    test('passes options to the worker', () async {
      final [result] = await readTagsBatch(
        ['$fixtures/full.flac'],
        journalPath: '${temp.path}/journal',
        maxCoverBytes: 4096,
        fingerprint: true,
      ).toList();
      expect(ok(result).cover, isNotNull);
      expect(ok(result).fingerprint, startsWith('1:flac:'));
    });

    test('cancelling stops the worker and leaves no journal', () async {
      final journal = '${temp.path}/cancelled';
      final slow = slowFile('slow.mp3');
      final watch = Stopwatch()..start();
      // Read to the end this would take minutes, past the test timeout.
      await readTagsBatch(List.filled(20000, slow), journalPath: journal).first;
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(File(journal).existsSync(), isFalse);
    });

    test('a journal that cannot be written stops the batch', () async {
      await expectLater(
        readTagsBatch([
          '$fixtures/full.mp3',
        ], journalPath: '${temp.path}/no/such/dir'),
        emitsError(isA<StateError>()),
      );
    });

    test('a killed process leaves the path it was reading', () async {
      final journal = '${temp.path}/killed';
      // Slow to read, so that the kill lands inside a read.
      final paths = [for (var i = 0; i < 4; i++) slowFile('k$i.mp3')];
      final child = await Process.start(Platform.resolvedExecutable, [
        'run',
        'test/support/endless_batch.dart',
        journal,
        ...paths,
      ]);
      final line = await child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .firstWhere((line) => line.contains('reading '));
      // `dart run` may be a wrapper: kill the VM that is reading.
      Process.killPid(
        int.parse(line.split('reading ').last),
        ProcessSignal.sigkill,
      );
      await child.exitCode;
      expect(paths, contains(readTagJournal(journal)));
    });
  });

  group('descriptor', () {
    test('is read and stays open for the caller', () {
      final fd = openFd('$fixtures/full.flac');
      for (var i = 0; i < 2; i++) {
        final tags = ok(readTagsFd(fd, fingerprint: true));
        expect(tags.musicBrainzRecordingId, recording);
        expect(tags.fingerprint, startsWith('1:flac:'));
      }
      expect(_close(fd), 0);
    });

    test('without any name hint, by content', () {
      for (final format in [...formats, 'aac']) {
        final fd = openFd('$fixtures/full.$format');
        expect(ok(readTagsFd(fd)).sampleRate, isNotNull, reason: format);
        _close(fd);
      }
    });

    test('that cannot seek is refused without reading', () {
      final fds = calloc<Int32>(2);
      expect(_pipe(fds), 0);
      // Nothing is ever written: reading the pipe would hang.
      expect(failed(readTagsFd(fds[0])), TagError.notAFile);
      expect((_close(fds[0]), _close(fds[1])), (0, 0));
      calloc.free(fds);
    });

    test('that is not open', () {
      expect(failed(readTagsFd(987654)), TagError.cannotOpen);
    });
  }, testOn: 'linux || mac-os');

  group('fingerprint', () {
    String? print_(String path) =>
        ok(readTags(path, fingerprint: true)).fingerprint;

    for (final format in formats) {
      test('$format survives retagging and tells songs apart', () {
        final full = print_('$fixtures/full.$format');
        expect(full, startsWith('1:'));
        expect(print_('$fixtures/retag.$format'), full);
        expect(print_('$fixtures/other.$format'), isNot(full));
      });
    }

    test('ID3v1 and APE at the end of an MP3 are not sound', () {
      final full = fixture('full.mp3');
      final v1 = [...ascii.encode('TAG'), ...List.filled(125, 65)];
      final ape = [
        ...ascii.encode('APETAGEX'), 0xd0, 7, 0, 0, 32, 0, 0, 0, //
        ...List.filled(16, 0),
      ];
      expect(
        print_(write('trail.mp3', [...full, ...ape, ...v1])),
        print_('$fixtures/full.mp3'),
      );
    });

    test('tags around raw AAC are not sound', () {
      final plain = fixture('full.aac');
      final tagged = [
        ...ascii.encode('ID3'), 4, 0, 0, 0, 0, 1, 0, ...List.filled(128, 0), //
        ...plain,
        ...ascii.encode('TAG'), ...List.filled(125, 65),
      ];
      final own = print_('$fixtures/full.aac');
      expect(own, startsWith('1:aac:'));
      expect(print_(write('tagged.aac', tagged)), own);
    });

    test('songs with the same silent start and length differ', () {
      final a = List.generate(100000, (i) => i % 251);
      final b = List.generate(100000, (i) => i % 241);
      expect(
        print_(write('a.wav', wav(150000, a))),
        isNot(print_(write('b.wav', wav(150000, b)))),
      );
    });

    test('a FLAC without an audio MD5 is hashed from its frames', () {
      final bytes = fixture('full.flac')..fillRange(26, 42, 0);
      final retag = fixture('retag.flac')..fillRange(26, 42, 0);
      final own = print_(write('nomd5.flac', bytes));
      expect(own, startsWith('1:flac:'));
      expect(print_(write('nomd5r.flac', retag)), own);
    });

    test('is null for a truncated Ogg file', () {
      final bytes = fixture('full.ogg');
      final path = write('cut.ogg', bytes.sublist(0, bytes.length - 100));
      expect(print_(path), isNull);
    });
  });
}
