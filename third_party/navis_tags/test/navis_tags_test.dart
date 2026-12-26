import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:navis_tags/navis_tags.dart';
import 'package:test/test.dart';

import 'support/files.dart';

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

/// An 8-bit mono WAV; [sound] follows [silence] bytes of silence.
List<int> wav(int silence, List<int> sound) {
  final data = silence + sound.length;
  return [
    ...ascii.encode('RIFF'), ...u32(36 + data), ...ascii.encode('WAVEfmt '), //
    ...u32(16), 1, 0, 1, 0, ...u32(8000), ...u32(8000), 1, 0, 8, 0,
    ...ascii.encode('data'), ...u32(data),
    ...List.filled(silence, 128), ...sound,
  ];
}

List<int> u32(int v) => le(v);
List<int> be32(int v) => be(v);

/// An ID3v2.4 tag with only the text frames given.
List<int> id3(Map<String, String> frames) {
  final body = [
    for (final MapEntry(:key, :value) in frames.entries) ...[
      ...ascii.encode(key), ...syncsafe(utf8.encode(value).length + 1), //
      0, 0, 3, ...utf8.encode(value),
    ],
  ];
  return [...ascii.encode('ID3'), 4, 0, 0, ...syncsafe(body.length), ...body];
}

/// An APEv2 tag, footer only.
List<int> ape(Map<String, String> items) {
  final body = [
    for (final MapEntry(:key, :value) in items.entries) ...[
      ...u32(utf8.encode(value).length), ...u32(0), //
      ...ascii.encode(key), 0, ...utf8.encode(value),
    ],
  ];
  return [
    ...body, ...ascii.encode('APETAGEX'), ...u32(2000), //
    ...u32(body.length + 32), ...u32(items.length), ...u32(0),
    ...List.filled(8, 0),
  ];
}

typedef OggPage = ({int flags, List<int> lacing, List<int> body});

List<OggPage> oggPages(Uint8List file) {
  final pages = <OggPage>[];
  for (var at = 0; at < file.length;) {
    final lacing = file.sublist(at + 27, at + 27 + file[at + 26]);
    final start = at + 27 + lacing.length;
    at = start + lacing.fold(0, (a, b) => a + b);
    pages.add((
      flags: file[start - lacing.length - 22],
      lacing: lacing,
      body: file.sublist(start, at),
    ));
  }
  return pages;
}

/// The headers of the Vorbis fixture followed by [sound] as audio pages of
/// [pageSize] bytes. CRCs are left zero: nothing here checks them.
List<int> ogg(
  List<int> sound, {
  int pageSize = 4000,
  int sequence = 0,
  bool splitHeaders = false,
  List<int>? id,
  List<int>? comment,
}) {
  final file = fixture('full.ogg');
  final serial = file.sublist(14, 18);
  final headers = oggPages(file).sublist(0, 2);
  if (splitHeaders || comment != null) {
    // Comment and setup packet on their own pages.
    final (:flags, :lacing, :body) = headers.removeLast();
    final cut = lacing.indexWhere((v) => v < 255) + 1;
    final bytes = lacing.sublist(0, cut).fold(0, (a, b) => a + b);
    headers.addAll([
      (
        flags: flags,
        lacing: lacing.sublist(0, cut),
        body: body.sublist(0, bytes),
      ),
      (flags: 0, lacing: lacing.sublist(cut), body: body.sublist(bytes)),
    ]);
  }
  if (comment != null) {
    // Replace the comment packet, over as many pages as it needs.
    const full = 255 * 255;
    headers.replaceRange(1, 2, [
      for (var at = 0; at <= comment.length; at += full)
        () {
          final body = comment.sublist(
            at,
            (at + full).clamp(0, comment.length),
          );
          return (
            flags: at == 0 ? 0 : 1,
            lacing: [
              ...List.filled(body.length ~/ 255, 255),
              if (body.length < full) body.length % 255,
            ],
            body: body,
          );
        }(),
    ]);
  }
  if (id != null) {
    headers[0] = (flags: 2, lacing: [id.length], body: id);
  }
  final pages = [
    ...headers,
    for (var at = 0; at < sound.length; at += pageSize)
      () {
        final body = sound.sublist(at, (at + pageSize).clamp(0, sound.length));
        return (
          flags: at + pageSize >= sound.length ? 4 : 0,
          lacing: [...List.filled(body.length ~/ 255, 255), body.length % 255],
          body: body,
        );
      }(),
  ];
  return [
    for (final (i, page) in pages.indexed) ...[
      ...ascii.encode('OggS'), 0, page.flags, ...u32(8000), ...u32(0), //
      ...serial, ...u32(sequence + i), ...u32(0),
      page.lacing.length, ...page.lacing, ...page.body,
    ],
  ];
}

/// [bytes] with 1000 bytes at [at] changed.
List<int> changed(List<int> bytes, int at) => [
  for (var i = 0; i < bytes.length; i++)
    i >= at && i < at + 1000 ? bytes[i] ^ 0x55 : bytes[i],
];

/// The reader of test/support/read_one.dart, compiled: under `dart run` the VM
/// alone holds more than a hostile file may cost.
String compileReader() {
  final out = '${temp.path}/read_one';
  final built = Process.runSync(Platform.resolvedExecutable, [
    'build',
    'cli',
    '-t',
    'test/support/read_one.dart',
    '-o',
    out,
  ]);
  if (built.exitCode != 0) fail('${built.stdout}${built.stderr}');
  return '$out/bundle/bin/read_one';
}

/// Reads [path] in a child process: what came out, the CPU time it took and the
/// most memory the process held.
Future<({String? error, int ms, int peakKb})> costOfReading(
  String reader,
  String path,
) async {
  final child = await Process.start(reader, [path]);
  // Wall clock, far above the CPU limit, for a child that hangs.
  final timer = Timer(
    const Duration(seconds: 90),
    () => child.kill(ProcessSignal.sigkill),
  );
  final lines = await child.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .toList();
  await child.exitCode;
  timer.cancel();
  final line = lines.where((line) => line.startsWith('{')).firstOrNull;
  if (line == null) fail('$path: no result within 90 s, or a crash');
  final json = jsonDecode(line) as Map<String, dynamic>;
  return (
    error: json['error'] as String?,
    ms: json['ms'] as int,
    peakKb: json['peakKb'] as int,
  );
}

@Native<Int32 Function(Pointer<Utf8>, Int32)>(symbol: 'open')
external int _open(Pointer<Utf8> path, int flags);
@Native<Int32 Function(Pointer<Int32>)>(symbol: 'pipe')
external int _pipe(Pointer<Int32> fds);
@Native<Int64 Function(Int32, Int64, Int32)>(symbol: 'lseek')
external int _lseek(int fd, int offset, int whence);
@Native<Int32 Function(Int32)>(symbol: 'close')
external int _close(int fd);

@Native<Int Function()>(
  symbol: 'navis_tags_test_guard',
  assetId: 'package:navis_tags/src/reader.dart',
)
external int _guard();
@Native<Void Function(Int64, Int64, Int64, Int32)>(
  symbol: 'navis_tags_test_limits',
  assetId: 'package:navis_tags/src/reader.dart',
)
external void _limits(int heap, int cpuMillis, int failAt, int once);

@Native<Void Function(Pointer<Int64>, Pointer<Int64>, Pointer<Int64>)>(
  symbol: 'navis_tags_test_last',
  assetId: 'package:navis_tags/src/reader.dart',
)
external void _last(
  Pointer<Int64> allocations,
  Pointer<Int64> used,
  Pointer<Int64> lowest,
);

/// Of the last read on this thread: its allocations and the bytes it still held.
(int, int) lastRead() {
  final values = calloc<Int64>(3);
  _last(values, values + 1, values + 2);
  final last = (values[0], values[1]);
  calloc.free(values);
  return last;
}

/// Files of about 1 MB whose parts TagLib builds before a list has them.
Map<String, List<int>> pictureHeavy() {
  const size = 1 << 20;
  List<int> tag(List<int> frames) => [
    ...ascii.encode('ID3'), 4, 0, 0, ...syncsafe(frames.length), ...frames, //
    ...fixture('v1.mp3'),
  ];
  final title = frame('TIT2', [0, ...List.filled(100000, 97)]);
  final picture = [
    ...be32(3), ...be32(9), ...ascii.encode('image/png'), ...be32(0), //
    ...List.filled(16, 0), ...be32(size), ...List.filled(size, 7),
  ];
  final field = [
    ...ascii.encode('METADATA_BLOCK_PICTURE='),
    ...ascii.encode(base64.encode(picture)),
  ];
  return {
    'apic.mp3': tag(
      frame('APIC', [
        0, ...ascii.encode('image/png'), 0, 3, 0, ...List.filled(size, 7), //
      ]),
    ),
    'chap.mp3': tag(frame('CHAP', [0, ...List.filled(16, 0), ...title])),
    'ctoc.mp3': tag(frame('CTOC', [0, 0, 0, ...title])),
    'tcon.mp3': tag(
      frame('TCON', [0, ...ascii.encode('(1)'), ...List.filled(100000, 97)]),
    ),
    'held.flac': [
      ...fixture('full.flac').sublist(0, 42),
      0x86, ...be32(picture.length).sublist(1), ...picture, //
    ],
    'held.ogg': ogg(
      List.filled(100, 0),
      comment: [
        3, ...ascii.encode('vorbis'), ...u32(0), ...u32(1), //
        ...u32(field.length), ...field, 1,
      ],
    ),
  };
}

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

  // Zero only if strings, vectors, lists and maps of the C++ library are
  // counted, and forgotten again. Each bit is one of them.
  test('the guard is active', () => expect(_guard(), 0));

  test('a read out of CPU time is too large, and the next one is not', () {
    addTearDown(() => _limits(-1, -1, 0, 0));
    _limits(-1, 0, 0, 0);
    expect(failed(readTags('$fixtures/full.mp3')), TagError.tooLarge);
    _limits(-1, -1, 0, 0);
    ok(readTags('$fixtures/full.mp3'));
  });

  // What vendor/taglib-navis.patch is for.
  test('a read that fails an allocation keeps next to nothing', () {
    addTearDown(() => _limits(-1, -1, 0, 0));
    final paths = [
      for (final format in ['mp3', 'flac', 'ogg']) '$fixtures/full.$format',
      for (final MapEntry(:key, :value) in pictureHeavy().entries)
        write(key, value),
    ];
    final kept = <String, int>{};
    for (final path in paths) {
      _limits(-1, -1, 0, 0);
      ok(readTags(path));
      final (allocations, _) = lastRead();
      var worst = 0;
      // Once, and from then on.
      for (final once in [1, 0]) {
        for (var at = 1; at <= allocations; at++) {
          _limits(-1, -1, at, once);
          // What a read that succeeds holds is its result.
          if (readTags(path) is TrackTags) continue;
          final (_, held) = lastRead();
          if (held > worst) worst = held;
        }
      }
      kept[path.split('/').last] = worst;
    }
    expect(kept.values, everyElement(lessThan(64 * 1024)), reason: '$kept');
  });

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
          {'flac': 16, 'wav': 8, 'aiff': 8, 'wv': 16}[format],
        );
        // APE tags carry no MIME type.
        expect(tags.cover!.mimeType, format == 'wv' ? '' : 'image/jpeg');
        expect(tags.cover!.bytes.sublist(0, 2), [0xff, 0xd8]);
        expect(() => tags.cover!.bytes[0] = 0, throwsUnsupportedError);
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

    test('a zeroed ID3v1 behind ID3v2 does not add a genre', () {
      final old = fixture('v1.mp3');
      final path = write('zeroed.mp3', [
        ...ascii.encode('ID3'), 4, 0, 0, 0, 0, 0, 14, //
        ...ascii.encode('TIT2'), 0, 0, 0, 4, 0, 0, 3, ...ascii.encode('New'),
        ...old.sublist(0, old.length - 128),
        ...ascii.encode('TAG'), ...List.filled(125, 0), //
      ]);
      final tags = ok(readTags(path));
      expect(tags.title, 'New');
      expect(tags.genres, isEmpty);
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

  group('cover choice', () {
    test('the front cover wins over an earlier picture', () {
      List<int> picture(int type, int mark) => frame('APIC', [
        0, ...ascii.encode('image/png'), 0, type, 0, mark, mark, //
      ]);
      final frames = [...picture(0, 1), ...picture(3, 2)];
      final path = write('two-covers.mp3', [
        ...ascii.encode('ID3'), 4, 0, 0, ...syncsafe(frames.length), //
        ...frames, ...fixture('v1.mp3'),
      ]);
      expect(ok(readTags(path, maxCoverBytes: 100)).cover!.bytes, [2, 2]);
    });
  });

  group('values', () {
    TrackTags of(Map<String, String> tags) => TrackTags(
      'x',
      properties: {
        for (final MapEntry(:key, :value) in tags.entries) key: [value],
      },
    );

    test('ALBUM ARTIST names album artists', () {
      expect(of({'ALBUM ARTIST': 'a'}).albumArtists, ['a']);
    });

    test('lyrics with a description', () {
      expect(of({'LYRICS:desc': 'a'}).lyrics, 'a');
    });

    test('unsynchronised lyrics', () {
      expect(of({'UNSYNCEDLYRICS': 'b'}).lyrics, 'b');
    });

    test('compilation written as true', () {
      expect(of({'COMPILATION': 'True'}).compilation, isTrue);
    });

    test('TOTALTRACKS', () {
      expect(of({'TOTALTRACKS': '7'}).trackTotal, 7);
    });

    test('ReplayGain wins over R128', () {
      final tags = of({
        'REPLAYGAIN_TRACK_GAIN': '-3 dB',
        'R128_TRACK_GAIN': '256',
      });
      expect(tags.replayGain?.trackGain, -3);
    });

    test('broken numbers are left out', () {
      for (final gain in ['61', '-60.5 dB', 'NaN', 'Infinity']) {
        expect(of({'REPLAYGAIN_TRACK_GAIN': gain}).replayGain, isNull);
      }
      expect(of({'REPLAYGAIN_ALBUM_GAIN': '-60'}).replayGain?.albumGain, -60);
      for (final peak in ['0', '-1', 'NaN']) {
        expect(of({'REPLAYGAIN_TRACK_PEAK': peak}).replayGain, isNull);
      }
      expect(of({'R128_TRACK_GAIN': '20000'}).replayGain, isNull);
      expect(of({'R128_TRACK_GAIN': '0x100'}).replayGain, isNull);
      final tags = of({'TRACKNUMBER': '100000/0x7f', 'DISCNUMBER': '0x7f'});
      expect((tags.trackNumber, tags.trackTotal), (null, null));
      expect(tags.discNumber, isNull);
      expect(of({'DISCTOTAL': '99999'}).discTotal, 99999);
    });

    test('control and bidi characters are dropped, long values cut', () {
      final tags = ok(
        readTags(
          write('dirty.mp3', [
            ...fixture('v1.mp3'),
            ...ape({
              'TITLE': 'a\x1b[1m\u202eb\u2066c\x7f\u0085\nd\u200de',
              'ALBUM': '\x01\u202e',
              'ARTIST': 'é' * 600000,
              'LYRICS': 'one\r\n\ttwo\x1b',
              'GENRE': '\nRock\r\nand\troll\n',
            }),
          ]),
        ),
      );
      expect(tags.title, 'a[1mbc d\u200de');
      expect(tags.raw.containsKey('ALBUM'), isFalse);
      expect(tags.artists.single, 'é' * (1 << 19));
      expect(tags.lyrics, 'one\r\n\ttwo');
      expect(tags.genres, ['Rock and roll']);
    });
  });

  group('wrong extension', () {
    for (final format in ['flac', 'm4a', 'ogg', 'opus', 'aiff', 'wv']) {
      test('$format is read by content', () {
        for (final wrong in ['mp3', 'aac', 'wav']) {
          final path = write('$format.$wrong', fixture('full.$format'));
          expect(ok(readTags(path)).title, startsWith('Tïtle'), reason: wrong);
        }
      });
    }

    test('MP3 and AAC still read', () {
      final mp3 = fixture('full.mp3');
      expect(ok(readTags(write('r.flac', mp3))).title, startsWith('Tïtle'));
      final junk = [...List.filled(500, 7), ...fixture('v1.mp3')];
      expect(ok(readTags(write('junk.mp3', junk))).title, 'Old');
      // Words that another format is recognised by.
      final words = [
        ...id3({'TIT2': 'Words'}),
        ...ascii.encode('TTA MAC wvpk fLaC'),
        ...fixture('v1.mp3'),
      ];
      final tags = ok(readTags(write('words.mp3', words)));
      expect((tags.title, tags.sampleRate), ('Words', 8000));
      final aac = ok(readTags('$fixtures/full.aac'));
      final other = ok(readTags(write('aac.mp3', fixture('full.aac'))));
      expect(
        (other.sampleRate, other.channels, other.duration),
        (aac.sampleRate, aac.channels, aac.duration),
      );
    });

    test('tracker modules are not audio here', () {
      final mod = Uint8List(2108)
        ..setAll(0, ascii.encode('A song'))
        ..setAll(1080, ascii.encode('M.K.'));
      expect(failed(readTags(write('song.mod', mod))), TagError.unreadable);
    });
  });

  group('containers', () {
    // Small files as ffmpeg writes them. Its title is the segment's, and the
    // first 1,024 bytes of both FLAC ones hold the FLAC magic.
    for (final name in ['flac.mka', 'flac.mp4', 'title.webm']) {
      test(name, () {
        for (final path in [
          '$fixtures/$name',
          write('no-extension', fixture(name)),
          write('wrong.mp3', fixture(name)),
        ]) {
          final tags = ok(readTags(path));
          expect(tags.title, 'Sine title', reason: path);
          expect(tags.artists, ['Sine artist'], reason: path);
          if (name == 'flac.mka') expect(tags.bitDepth, 16, reason: path);
        }
      });
    }
  });

  group('tag blocks', () {
    test('ReplayGain in APEv2 is added to an ID3v2 MP3', () {
      final audio = fixture('v1.mp3');
      final tags = ok(
        readTags(
          write('two.mp3', [
            ...id3({'TIT2': 'From ID3'}),
            ...audio.sublist(0, audio.length - 128),
            ...ape({'Title': 'From APE', 'REPLAYGAIN_TRACK_GAIN': '-3.25 dB'}),
          ]),
        ),
      );
      expect(tags.raw['TITLE'], ['From ID3']);
      expect(tags.replayGain?.trackGain, -3.25);
    });

    test('RIFF INFO fills what the ID3v2 tag of a WAV lacks', () {
      List<int> chunk(String id, List<int> data) => [
        ...ascii.encode(id), ...u32(data.length), ...data, //
        if (data.length.isOdd) 0,
      ];
      final body = [
        ...wav(0, List.filled(800, 1)).sublist(8),
        ...chunk('LIST', [
          ...ascii.encode('INFO'),
          ...chunk('INAM', ascii.encode('Info title\u0000')),
          ...chunk('IART', ascii.encode('Info artist\u0000')),
          ...chunk('IPRD', ascii.encode('Info album\u0000')),
        ]),
        ...chunk('id3 ', id3({'TIT2': 'From ID3'})),
      ];
      final tags = ok(readTags(write('info.wav', chunk('RIFF', body))));
      expect(tags.raw['TITLE'], ['From ID3']);
      expect(tags.artists, ['Info artist']);
      expect(tags.album, 'Info album');
    });

    test('a decimal comma, and several ids in one value', () {
      final tags = ok(
        readTags(
          write('comma.mp3', [
            ...fixture('v1.mp3'),
            ...ape({
              'REPLAYGAIN_TRACK_GAIN': '-6,50 dB',
              'REPLAYGAIN_TRACK_PEAK': '0,988',
              'MUSICBRAINZ_ARTISTID': 'a/b; c',
              'MUSICBRAINZ_ALBUMARTISTID': 'd;e',
              'ARTIST': 'AC/DC; x',
            }),
          ]),
        ),
      );
      expect(tags.replayGain?.trackGain, -6.5);
      expect(tags.replayGain?.trackPeak, 0.988);
      expect(tags.musicBrainzArtistIds, ['a', 'b', 'c']);
      expect(tags.musicBrainzAlbumArtistIds, ['d', 'e']);
      // Only id fields are split.
      expect(tags.artists, ['AC/DC; x']);
    });

    test('an old block does not replace a newer name or total', () {
      final audio = fixture('v1.mp3');
      final tags = ok(
        readTags(
          write('stale.mp3', [
            ...id3({
              'TPE1': 'New',
              'TPE2': 'New album artist',
              'TRCK': '3/12',
              'TPOS': '1/2',
            }),
            ...audio.sublist(0, audio.length - 128),
            ...ape({
              'ARTISTS': 'Old',
              'ALBUMARTISTS': 'Old album artist',
              'TRACKTOTAL': '99',
              'TOTALDISCS': '9',
            }),
          ]),
        ),
      );
      expect(tags.artists, ['New']);
      expect(tags.albumArtists, ['New album artist']);
      expect((tags.trackTotal, tags.discTotal), (12, 2));
    });

    test('old lyrics do not stand in for newer ones under another name', () {
      final audio = fixture('v1.mp3');
      final uslt = frame('USLT', [
        0, ...ascii.encode('eng'), ...ascii.encode('desc'), 0, //
        ...ascii.encode('new words'),
      ]);
      final tags = ok(
        readTags(
          write('lyrics.mp3', [
            ...ascii.encode('ID3'), 4, 0, 0, ...syncsafe(uslt.length), //
            ...uslt,
            ...audio.sublist(0, audio.length - 128),
            ...ape({'LYRICS': 'old words'}),
          ]),
        ),
      );
      expect(tags.lyrics, 'new words');
    });

    test('both spellings of one later block arrive', () {
      final tags = ok(
        readTags(
          write('both.mp3', [
            ...fixture('v1.mp3').sublist(0, fixture('v1.mp3').length - 128),
            ...ape({'ARTIST': 'A & B', 'ARTISTS': 'A'}),
          ]),
        ),
      );
      expect(tags.raw['ARTIST'], ['A & B']);
      expect(tags.artists, ['A']);
    });

    test('a comment over 50,000 fields is a failure, not an empty success', () {
      List<int> fields(int count) => [
        ...u32(0), ...u32(count), //
        for (var i = 0; i < count; i++) ...[
          ...u32(7),
          ...ascii.encode('TITLE=x'),
        ],
      ];
      final flac = fixture('full.flac').sublist(0, 42); // fLaC and STREAMINFO
      // The first packet of a Speex and of an Ogg FLAC stream.
      final speex = [...ascii.encode('Speex   '), ...List.filled(72, 0)];
      final oggFlac = [
        0x7f, ...ascii.encode('FLAC'), 1, 0, 0, 1, ...flac, //
      ];
      for (final (count, fails) in [(200000, true), (40000, false)]) {
        final block = fields(count);
        final flacBlock = [0x84, ...be32(block.length).sublist(1), ...block];
        List<int> stream(List<int> comment, [List<int>? id]) =>
            ogg(List.filled(100, 0), id: id, comment: comment);
        for (final path in [
          write('many.flac', [...flac, ...flacBlock]),
          write(
            'many.ogg',
            stream([3, ...ascii.encode('vorbis'), ...block, 1]),
          ),
          write('many.opus', [
            ...stream(
              [...ascii.encode('OpusTags'), ...block],
              [...ascii.encode('OpusHead'), 1, 1, 0, 0, ...u32(48000), 0, 0, 0],
            ),
          ]),
          write('many.spx', stream(block, speex)),
          write('many.oga', stream(flacBlock, oggFlac)),
        ]) {
          final result = readTags(path);
          if (fails) {
            expect(failed(result), TagError.tooLarge, reason: path);
          } else {
            expect(ok(result).raw['TITLE'], hasLength(count), reason: path);
          }
        }
      }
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

  group('hostile files', timeout: const Timeout(Duration(minutes: 2)), () {
    late final String reader;
    late final int emptyKb; // what the reader holds for an ordinary file
    setUpAll(() async {
      if (Platform.isWindows) return;
      reader = compileReader();
      emptyKb = (await costOfReading(reader, '$fixtures/full.mp3')).peakKb;
    });

    // Each in its own process, so that one peak cannot hide another. 200 MB
    // over an ordinary file is 128 MB of heap and what the allocator adds.
    for (final (name, error) in [
      ('seek.mka', 'tooLarge'),
      ('chunks.dff', 'tooLarge'),
      ('duplicates.mp3', 'tooLarge'),
      ('wvpk.wv', 'tooLarge'),
      ('comment.ogg', 'tooLarge'),
      ('genre.mp3', 'tooLarge'),
      ('big-genre.mp3', 'tooLarge'),
      ('split.mp3', 'tooLarge'),
      ('chapters.mp3', 'tooLarge'),
      ('description.mp3', 'tooLarge'),
      // Just under the CPU limit on a fast machine, just over on a slow one.
      ('genres.wma', 'either'),
      ('long-genres.wma', 'tooLarge'),
      ('synced.mp3', 'tooLarge'),
      ('events.mp3', null),
      ('text.mp3', 'tooLarge'),
      ('text8.mp3', 'tooLarge'),
      ('atoms.m4a', 'tooLarge'),
      // Healthy, but once quadratic to clean up.
      ('newlines.mp3', null),
      ('newline-values.mp3', null),
    ]) {
      test(name, () async {
        final path = '${temp.path}/$name';
        hostile[name]!(path);
        final cost = await costOfReading(reader, path);
        expect(
          cost.error,
          error == 'either' ? anyOf(isNull, 'tooLarge') : error,
        );
        expect(cost.ms, lessThan(15000));
        if (Platform.isLinux) {
          expect(cost.peakKb, lessThan(emptyKb + 200 * 1024));
          expect(cost.peakKb, lessThan(300 * 1024));
        }
        File(path).deleteSync();
      }, testOn: '!windows');
    }

    test('a 40 MB cover is returned, and the fingerprint with it', () {
      final picture = frame('APIC', [
        0, ...ascii.encode('image/jpeg'), 0, 3, 0, //
        ...List.filled(40000000, 7),
      ]);
      final path = write('large-cover.mp3', [
        ...ascii.encode('ID3'), 4, 0, 0, ...syncsafe(picture.length), //
        ...picture, ...fixture('full.mp3'),
      ]);
      final tags = ok(
        readTags(path, maxCoverBytes: 50 << 20, fingerprint: true),
      );
      expect(tags.cover!.bytes, hasLength(40000000));
      expect(tags.fingerprint, isNotNull);
      File(path).deleteSync();
    });

    test('large healthy files stay within the limits', () {
      for (final (format, size) in [
        for (final format in ['flac', 'mp3', 'wv', 'wav', 'aiff', 'm4a'])
          (format, 2000000000),
        // The fingerprint of an Ogg file reads all of it: over the 256 MB of
        // the tags, and at 2 GB a slow disk may not finish it in time.
        ('ogg', 350000000),
        ('ogg', 2000000000),
      ]) {
        final path = '${temp.path}/healthy.$format';
        healthy(path, size);
        final tags = ok(readTags(path, fingerprint: true));
        if (format != 'ogg' || size < 1000000000) {
          expect(tags.fingerprint, isNotNull, reason: format);
        }
        File(path).deleteSync();
      }
    }, testOn: '!windows');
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
      final journal = File('${temp.path}/cancelled');
      // Far more than are read in the time below.
      final paths = List.filled(200000, '$fixtures/full.mp3');
      final watch = Stopwatch()..start();
      await readTagsBatch(paths, journalPath: journal.path).first;
      // Without the kill it would wait for every read.
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      // A worker still running would write the journal again.
      for (var i = 0; i < 100; i++) {
        expect(journal.existsSync(), isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });

    test(
      'cancelling returns only when the worker has let the file go',
      () async {
        final slow = '${temp.path}/held.mka';
        hostile['seek.mka']!(slow);
        bool open() => Directory('/proc/self/fd').listSync().any((entry) {
          try {
            return Link(entry.path).targetSync() == slow;
          } on FileSystemException {
            return false;
          }
        });
        final results = StreamIterator(
          readTagsBatch([
            '$fixtures/full.mp3',
            slow,
          ], journalPath: '${temp.path}/held'),
        );
        await results.moveNext();
        while (!open()) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        await results.cancel();
        expect(open(), isFalse);
      },
      testOn: 'linux',
    );

    test('a journal that cannot be written is reported once', () async {
      final errors = <Object>[];
      final results = await readTagsBatch(
        ['$fixtures/full.mp3', '$fixtures/full.ogg'],
        journalPath: '${temp.path}/no/such/dir',
        onJournalError: errors.add,
      ).toList();
      expect(results.map((r) => r is TrackTags), [true, true]);
      expect(errors, hasLength(1));
    });

    test(
      'a journal that cannot be written is reported once on cancel',
      () async {
        final errors = <Object>[];
        // Neither the write nor the clean-up can succeed.
        final journal = File('${temp.path}/locked/journal')
          ..createSync(recursive: true);
        Process.runSync('chmod', ['444', journal.path]);
        Process.runSync('chmod', ['555', journal.parent.path]);
        addTearDown(
          () => Process.runSync('chmod', ['755', journal.parent.path]),
        );
        await readTagsBatch(
          List.filled(100, '$fixtures/full.mp3'),
          journalPath: journal.path,
          onJournalError: errors.add,
        ).first;
        expect(errors, hasLength(1));
      },
    );

    test('a journal names a path only after it died on it twice', () {
      String? named(List<int> bytes) =>
          readTagJournal(write('some.journal', bytes));
      expect(named(utf8.encode('/a/b\u00002')), '/a/b');
      expect(named(utf8.encode('/a/b\u00001')), isNull);
      // The one line an earlier version wrote, and one cut in a character.
      expect(named(utf8.encode('/a/b')), isNull);
      expect(named([...utf8.encode('/a/'), 0xe3, 0x81]), isNull);
    });

    test('a journal of two records names the one that died twice', () {
      String? named(String records) =>
          readTagJournal(write('two.journal', utf8.encode(records)));
      expect(named('/c\u00001\u0000/a/b\u00002'), '/a/b');
      expect(named('/a/b\u00002\u0000/c\u00001'), '/a/b');
      expect(named('/c\u00001\u0000/a/b\u00001'), isNull);
    });

    test('an unreadable journal names nothing', () {
      final path = write('closed.journal', utf8.encode('/a\u00002'));
      Process.runSync('chmod', ['000', path]);
      addTearDown(() => Process.runSync('chmod', ['644', path]));
      expect(readTagJournal(path), isNull);
    }, testOn: '!windows');

    test('a path not reached keeps its record', () async {
      const other = '/not/in/these\u00002';
      final journal = write('kept.journal', utf8.encode(other));
      String left() => File(journal).readAsStringSync();
      final paths = List.filled(100, '$fixtures/full.mp3');

      await readTagsBatch([], journalPath: journal).drain<void>();
      expect(left(), other);
      await readTagsBatch(paths, journalPath: journal).drain<void>();
      expect(left(), other);
      await readTagsBatch(paths, journalPath: journal).first;
      expect(left(), other);
    });

    test('an empty list leaves two records as they were', () async {
      const records = '/a\u00001\u0000/b\u00001';
      final journal = write('both.journal', utf8.encode(records));
      await readTagsBatch([], journalPath: journal).drain<void>();
      expect(File(journal).readAsStringSync(), records);
    });

    test('a path with a NUL fails and is not journaled', () async {
      // It cannot be written, so an attempt would be reported.
      final [result] = await readTagsBatch(
        ['a\u0000b'],
        journalPath: '${temp.path}/no/such/dir',
        onJournalError: (error) => fail('journaled: $error'),
      ).toList();
      expect(failed(result), TagError.cannotOpen);
    });

    test('a cancel forgets a path that was read since it died', () async {
      final path = '$fixtures/full.mp3';
      final journal = write('twice.journal', utf8.encode('$path\u00001'));
      final results = readTagsBatch(
        List.filled(1000, path),
        journalPath: journal,
      );
      expect(await results.take(3).length, 3);
      expect(File(journal).existsSync(), isFalse);
    });

    test('an error thrown by onJournalError ends the stream', () {
      expect(
        readTagsBatch(
          ['$fixtures/full.mp3'],
          journalPath: '${temp.path}/no/such/dir',
          onJournalError: (_) => throw StateError('no'),
        ).drain<void>(),
        throwsStateError,
      );
    });

    test('a process killed twice on a file leaves its path', () async {
      final journal = '${temp.path}/killed';
      // Over a second to read, so that the kill lands inside that read.
      final slow = '${temp.path}/killed.mka';
      hostile['seek.mka']!(slow);
      // The file is in the second of the child's two batches.
      Future<void> die(int deaths) async {
        final child = await Process.start(Platform.resolvedExecutable, [
          'run',
          'test/support/endless_batch.dart',
          journal,
          '$fixtures/full.mp3',
          '$fixtures/full.mp3',
          slow,
        ]);
        final line = await child.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .firstWhere((line) => line.contains('reading '));
        // The first result can arrive before the worker is on to the next file.
        String journaled() {
          try {
            return File(journal).readAsStringSync();
          } on FileSystemException {
            return '';
          }
        }

        while (journaled() != '$slow\u0000$deaths') {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        // `dart run` may be a wrapper: kill the VM that is reading.
        Process.killPid(
          int.parse(line.split('reading ').last),
          ProcessSignal.sigkill,
        );
        await child.exitCode;
      }

      await die(1);
      expect(readTagJournal(journal), isNull);
      await die(2);
      expect(readTagJournal(journal), slow);
      // Reading it to the end clears it.
      await readTagsBatch([slow], journalPath: journal).drain<void>();
      expect(File(journal).existsSync(), isFalse);
    }, timeout: const Timeout(Duration(minutes: 2)));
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

    test('keeps the file offset of the caller', () {
      final fd = openFd('$fixtures/full.flac');
      expect(_lseek(fd, 100, 0), 100);
      ok(readTagsFd(fd, fingerprint: true));
      expect(_lseek(fd, 0, 1), 100);
      _close(fd);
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

    test('a change in the middle or at the end of a long file shows', () {
      final sound = List.generate(200000, (i) => i % 251);
      final own = print_(write('long.wav', wav(0, sound)));
      for (final at in [99500, 199000]) {
        expect(
          print_(write('long$at.wav', wav(0, changed(sound, at)))),
          isNot(own),
        );
      }
      // Not sampled: a match is a hint, not proof.
      expect(print_(write('gap.wav', wav(0, changed(sound, 50000)))), own);
    });

    test('Ogg: page breaks, numbering and header pages do not count', () {
      final sound = List.generate(200000, (i) => i % 251);
      final own = print_(write('p.ogg', ogg(sound)));
      expect(own, startsWith('1:ogg:'));
      for (final other in [
        ogg(sound, pageSize: 1000),
        ogg(sound, sequence: 7),
        ogg(sound, splitHeaders: true),
      ]) {
        expect(print_(write('q.ogg', other)), own);
      }
    });

    test('Ogg: the length and the middle count', () {
      final sound = List.generate(200000, (i) => i % 251);
      final own = print_(write('m.ogg', ogg(sound)));
      expect(print_(write('mid.ogg', ogg(changed(sound, 99500)))), isNot(own));
      // One byte longer, in a part that is not sampled.
      final longer = [...sound.sublist(0, 50000), 0, ...sound.sublist(50000)];
      expect(print_(write('long.ogg', ogg(longer))), isNot(own));
    });

    test('is null for an MP4 with more atoms than are looked at', () {
      final path = write('atoms.m4a', [
        ...fixture('full.m4a'),
        for (var i = 0; i < 1100; i++) ...[0, 0, 0, 8, ...ascii.encode('free')],
      ]);
      expect(ok(readTags(path)).title, startsWith('Tïtle'));
      expect(print_(path), isNull);
    });

    test('is null for a truncated Ogg file', () {
      final bytes = fixture('full.ogg');
      final path = write('cut.ogg', bytes.sublist(0, bytes.length - 100));
      expect(print_(path), isNull);
    });
  });
}
