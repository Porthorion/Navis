import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/downloads/data/permanent_download_media_identity.dart';

void main() {
  group('FLAC comment rewrite', () {
    late Directory directory;
    final identity = PermanentDownloadMediaIdentity();
    final old = DateTime(2000);

    setUp(
      () async => directory = await Directory.systemTemp.createTemp('navis_'),
    );
    tearDown(() => directory.delete(recursive: true));

    File store(List<int> bytes) => File('${directory.path}/a.flac')
      ..writeAsBytesSync(bytes)
      ..setLastModifiedSync(old);

    Future<void> tag(File file, [String songId = 'id']) =>
        identity.write(file: file, songId: songId, profileFingerprint: 'fp');

    Future<void> expectUntouched(List<int> bytes) async {
      final file = store(bytes);
      await tag(file);
      expect(file.lastModifiedSync(), old, reason: 'rewritten');
      expect(file.readAsBytesSync(), bytes);
      expect(directory.listSync(), hasLength(1));
    }

    test('keeps every other comment in its order and bytes', () async {
      final kept = <List<int>>[
        utf8.encode('TITLE=Song'),
        utf8.encode('ARTIST=Alice'),
        utf8.encode('ARTIST=Bob'),
        utf8.encode('artist=Carol'),
        utf8.encode('GENRE=Jazz'),
        utf8.encode('GENRE=Soul'),
        utf8.encode('no equals sign'),
        utf8.encode('=no name'),
        <int>[],
        <int>[...'COMMENT='.codeUnits, 0xff, 0xfe, 0x00, 0xc3],
        utf8.encode('NAVIS_SONG_ID_OLD=not ours'),
      ];
      final file = store(
        _flac(
          _comment([
            utf8.encode('navis_song_id=stale'),
            ...kept.take(3),
            utf8.encode('Navis_Profile_Fingerprint=stale'),
            ...kept.skip(3),
            utf8.encode('NAVIS_SONG_ID=stale twice'),
          ], vendor: 'reference libFLAC 1.4.3'),
        ),
      );

      await tag(file);

      expect(
        file.readAsBytesSync(),
        _flac(
          _comment([
            ...kept,
            ..._ours('id'),
          ], vendor: 'reference libFLAC 1.4.3'),
        ),
      );
    });

    test('adds to a comment block with no comments', () async {
      final file = store(_flac(_comment([], vendor: '')));
      await tag(file);
      expect(file.readAsBytesSync(), _flac(_comment(_ours('id'), vendor: '')));
    });

    test('repeated runs add nothing and a new id replaces the old', () async {
      final title = utf8.encode('TITLE=Song');
      final file = store(_flac(_comment([title])));
      await tag(file);
      final once = file.readAsBytesSync();
      file.setLastModifiedSync(old);
      await tag(file);
      expect(file.lastModifiedSync(), old);
      expect(file.readAsBytesSync(), once);

      await tag(file, 'other');
      expect(
        file.readAsBytesSync(),
        _flac(_comment([title, ..._ours('other')])),
      );
    });

    test('leaves pictures, padding and audio byte for byte', () async {
      final picture = List<int>.generate(70000, (i) => i % 251);
      final streamInfo = List<int>.filled(34, 7);
      final comment = _comment([utf8.encode('TITLE=Song')]);
      final tagged = _comment([utf8.encode('TITLE=Song'), ..._ours('id')]);
      final growth = tagged.length - comment.length;
      // Padding smaller than, equal to and absent for what is added.
      for (final padding in <int?>[null, 0, 4, growth]) {
        List<int> build(List<int> block) => _blocks([
          (0, streamInfo),
          (4, block),
          (6, picture),
          if (padding != null) (1, List<int>.filled(padding, 0)),
        ]);
        final file = store(build(comment));
        await tag(file);
        expect(file.readAsBytesSync(), build(tagged), reason: '$padding');
      }
    });

    test('leaves a file with a lying or truncated length alone', () async {
      final entry = utf8.encode('ARTIST=Alice');
      final good = _comment([entry, entry]);
      List<int> patch(int offset, int value) =>
          Uint8List.fromList(good)
            ..buffer.asByteData().setUint32(offset, value, Endian.little);
      const vendorAt = 0;
      const countAt = 4 + 5;
      const firstAt = countAt + 4;
      final bad = <String, List<int>>{
        'vendor too long': patch(vendorAt, 1000),
        'count too high': patch(countAt, 3),
        'count too low': patch(countAt, 1),
        'comment too long': patch(firstAt, 1000),
        'comment too short': patch(firstAt, entry.length - 1),
        'block too short': good.sublist(0, good.length - 1),
        'block too long': [...good, 0, 0, 0, 0],
        'block under 8 bytes': good.sublist(0, 7),
      };
      for (final MapEntry(:key, :value) in bad.entries) {
        await expectUntouched(_flac(value))
            .onError<TestFailure>((error, _) => fail('$key: ${error.message}'));
      }
      // The file ends inside the block it announces.
      final whole = _blocks([(4, good)]);
      await expectUntouched(whole.sublist(0, whole.length - 8));
    });

    test('reads its own tags behind more than 1 MB of comments', () async {
      final picture = [
        ...'METADATA_BLOCK_PICTURE='.codeUnits,
        ...List<int>.filled(700000, 65),
      ];
      final file = store(_flac(_comment([picture, picture])));
      await tag(file);
      expect(
        (await identity.read(file))[PermanentDownloadMediaIdentity.songIdKey],
        'id',
      );
      file.setLastModifiedSync(old);
      await tag(file);
      expect(file.lastModifiedSync(), old, reason: 'rewritten');
    });

    test('leaves a block that would pass 16 MB alone', () async {
      // FLAC block lengths are 24 bits: this one fits, the tagged one cannot.
      final filler = List<int>.filled(0xFFFFFF - 40, 0x61);
      await expectUntouched(_flac(_comment([filler])));
    });
  });

  test('FLAC identity tags preserve ordinary Vorbis comments', () async {
    final directory = await Directory.systemTemp.createTemp('navis_flac_tag_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/track.flac')
      ..writeAsBytesSync(
        _flacWithComments(<String, String>{
          'TITLE': 'Test Track',
          'ARTIST': 'Test Artist',
        }),
      );
    final identity = PermanentDownloadMediaIdentity();

    await identity.write(
      file: file,
      songId: 'server-song-id',
      profileFingerprint: 'profile-fingerprint',
    );

    final tags = await identity.read(file);
    expect(tags['TITLE'], 'Test Track');
    expect(tags['ARTIST'], 'Test Artist');
    expect(tags[PermanentDownloadMediaIdentity.songIdKey], 'server-song-id');
    expect(
      tags[PermanentDownloadMediaIdentity.profileFingerprintKey],
      'profile-fingerprint',
    );
  });
}

Uint8List _flacWithComments(Map<String, String> comments) {
  final data = BytesBuilder(copy: false)
    ..add('fLaC'.codeUnits)
    ..add(<int>[0, 0, 0, 0]);
  final payload = BytesBuilder(copy: false);
  _writeLe(payload, 5);
  payload.add('navis'.codeUnits);
  _writeLe(payload, comments.length);
  for (final entry in comments.entries) {
    final value = '${entry.key}=${entry.value}'.codeUnits;
    _writeLe(payload, value.length);
    payload.add(value);
  }
  final bytes = payload.toBytes();
  data.add(<int>[0x84, 0, 0, bytes.length]);
  data.add(bytes);
  data.add(<int>[0xff, 0xf8, 0, 0]);
  return data.toBytes();
}

void _writeLe(BytesBuilder target, int value) {
  target.add(<int>[value & 0xff, (value >> 8) & 0xff, 0, 0]);
}

List<List<int>> _ours(String songId) => [
  utf8.encode('NAVIS_SONG_ID=$songId'),
  utf8.encode('NAVIS_PROFILE_FINGERPRINT=fp'),
];

List<int> _comment(List<List<int>> entries, {String vendor = 'navis'}) {
  List<int> le(int value) => [for (var i = 0; i < 32; i += 8) value >> i & 255];
  return [
    ...le(vendor.length),
    ...vendor.codeUnits,
    ...le(entries.length),
    for (final entry in entries) ...[...le(entry.length), ...entry],
  ];
}

List<int> _blocks(List<(int, List<int>)> blocks) =>
    (BytesBuilder()
          ..add('fLaC'.codeUnits)
          ..add([
            for (final (index, (type, data)) in blocks.indexed) ...[
              type | (index == blocks.length - 1 ? 0x80 : 0),
              data.length >> 16 & 255,
              data.length >> 8 & 255,
              data.length & 255,
              ...data,
            ],
          ])
          ..add([0xff, 0xf8, 0, 0]))
        .takeBytes();

List<int> _flac(List<int> comment) => _blocks([(4, comment)]);
