// Small generated files that made the reader slow or large, and large healthy
// ones it must still read. Nothing here is committed as bytes.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

List<int> le(int v, [int bytes = 4]) => [
  for (var i = 0; i < bytes; i++) (v >> (8 * i)) & 0xff,
];
List<int> be(int v, [int bytes = 4]) => le(v, bytes).reversed.toList();
List<int> syncsafe(int v) => [
  for (var shift = 21; shift >= 0; shift -= 7) (v >> shift) & 0x7f,
];
List<int> _ascii(String s) => ascii.encode(s);

Uint8List _fixture(String name) =>
    File('test/fixtures/$name').readAsBytesSync();

/// An ID3v2.4 frame.
List<int> frame(String id, List<int> data) => [
  ..._ascii(id),
  ...syncsafe(data.length),
  0,
  0,
  ...data,
];

/// An MP3 behind an ID3v2.4 tag of [frames].
List<int> _mp3(List<int> frames) => [
  ..._ascii('ID3'),
  4,
  0,
  0,
  ...syncsafe(frames.length),
  ...frames,
  ..._fixture('v1.mp3'),
];

/// [head], a hole, and [tail] at the end of a sparse file of [size] bytes.
void _sparse(String path, int size, List<int> head, List<int> tail) {
  File(path).openSync(mode: FileMode.write)
    ..writeFromSync(head)
    ..truncateSync(size)
    ..setPositionSync(size - tail.length)
    ..writeFromSync(tail)
    ..closeSync();
}

/// A Matroska file whose SeekHead points [entries] times at one Tags element.
List<int> _seekHead(int entries) {
  List<int> element(List<int> id, List<int> data) => [
    ...id,
    1,
    ...be(data.length, 7),
    ...data,
  ];
  final tags = element(
    [0x12, 0x54, 0xc3, 0x67],
    element(
      [0x73, 0x73],
      element(
        [0x67, 0xc8],
        [
          ...element([0x45, 0xa3], _ascii('TITLE')),
          ...element([0x44, 0x87], List.filled(200000, 65)),
        ],
      ),
    ),
  );
  List<int> seekHead(int position) => element(
    [0x11, 0x4d, 0x9b, 0x74],
    [
      for (var i = 0; i < entries; i++)
        ...element(
          [0x4d, 0xbb],
          [
            ...element([0x53, 0xab], [0x12, 0x54, 0xc3, 0x67]),
            ...element([0x53, 0xac], be(position, 8)),
          ],
        ),
    ],
  );
  final head = seekHead(seekHead(0).length);
  return [
    ...element([
      0x1a,
      0x45,
      0xdf,
      0xa3,
    ], element([0x42, 0x82], _ascii('matroska'))),
    ...element([0x18, 0x53, 0x80, 0x67], [...head, ...tags]),
  ];
}

/// A DSDIFF file of [chunks] ID3 chunks, each claiming a tag over all of those
/// behind it.
List<int> _dsdiff(int chunks) {
  final one = [
    ..._ascii('ID3 '), ...be(10, 8), //
    ..._ascii('ID3'), 4, 0, 0, ...syncsafe(chunks * 22),
  ];
  return [
    ..._ascii('FRM8'),
    ...be(4 + chunks * one.length, 8),
    ..._ascii('DSD '),
    for (var i = 0; i < chunks; i++) ...one,
  ];
}

/// An empty ID3v2 tag and sixteen "duplicates" of 256 MiB each, which add up to
/// 2^32: the sum of their sizes wraps to where it began.
void _duplicates(String path) {
  const each = 1 << 28;
  final file = File(path).openSync(mode: FileMode.write)
    ..writeFromSync([..._ascii('ID3'), 4, 0, 0, 0, 0, 0, 0]);
  for (var i = 0; i < 16; i++) {
    file
      ..setPositionSync(10 + i * each)
      ..writeFromSync([..._ascii('ID3'), 4, 0, 0, ...syncsafe(each - 10)]);
  }
  file
    ..truncateSync(10 + 16 * each + 1024)
    ..closeSync();
}

/// A WavPack block of unknown length followed by nothing but `wvpk`, each of
/// which is tried as the last block.
List<int> _wavpack(int size) {
  final block = _fixture('full.wv').sublist(0, 32)
    ..setRange(12, 16, const [255, 255, 255, 255]);
  return [
    ...block,
    for (var i = 0; i < size ~/ 4; i++) ..._ascii('wvpk'),
    // A match needs 32 bytes behind it, or the search stops.
    ...List.filled(32, 0),
  ];
}

/// The Vorbis identification header followed by a comment packet of [size]
/// bytes over many pages, sparse.
void _oggComment(String path, int size) {
  final id = _fixture('full.ogg');
  final first = id.sublist(0, 27 + id[26] + id[27]);
  final file = File(path).openSync(mode: FileMode.write)..writeFromSync(first);
  const page = 255 * 255;
  var at = first.length;
  for (var i = 0; i * page < size; i++) {
    file
      ..setPositionSync(at)
      ..writeFromSync([
        ..._ascii('OggS'), 0, i == 0 ? 0 : 1, ...le(0, 8), //
        ...id.sublist(14, 18), ...le(1 + i), ...le(0),
        255, ...List.filled(255, 255),
        if (i == 0) ...[3, ..._ascii('vorbis')],
      ]);
    at += 27 + 255 + page;
  }
  // The page that ends the packet.
  file
    ..setPositionSync(at)
    ..writeFromSync([
      ..._ascii('OggS'), 0, 5, ...le(0, 8), ...id.sublist(14, 18), //
      ...le(1 + size), ...le(0), 1, 0,
    ])
    ..truncateSync(at + 28)
    ..closeSync();
}

/// An ASF (WMA) file whose content description holds [count] genres of
/// [length] characters that differ only at the end.
List<int> _wma(int count, int length) {
  List<int> utf16(String s) => [
    for (final unit in '$s\u0000'.codeUnits) ...le(unit, 2),
  ];
  final name = utf16('WM/Genre');
  final body = BytesBuilder()..add(le(count, 2));
  for (var i = 0; i < count; i++) {
    final value = utf16('$i'.padLeft(length, 'a'));
    body
      ..add(le(name.length, 2))
      ..add(name)
      ..add(le(0, 2))
      ..add(le(value.length, 2))
      ..add(value);
  }
  List<int> object(List<int> guid, List<int> data) => [
    ...guid,
    ...le(24 + data.length, 8),
    ...data,
  ];
  // The file and stream properties (empty but for their size) a reader wants,
  // and the extended content description.
  final objects = [
    ...object(const [
      0xa1, 0xdc, 0xab, 0x8c, 0x47, 0xa9, 0xcf, 0x11, //
      0x8e, 0xe4, 0x00, 0xc0, 0x0c, 0x20, 0x53, 0x65,
    ], List.filled(80, 0)),
    ...object(const [
      0x91, 0x07, 0xdc, 0xb7, 0xb7, 0xa9, 0xcf, 0x11, //
      0x8e, 0xe6, 0x00, 0xc0, 0x0c, 0x20, 0x53, 0x65,
    ], List.filled(72, 0)),
    ...object(const [
      0x40, 0xa4, 0xd0, 0xd2, 0x07, 0xe3, 0xd2, 0x11, //
      0x97, 0xf0, 0x00, 0xa0, 0xc9, 0x5e, 0xa8, 0x50,
    ], body.takeBytes()),
  ];
  return [
    0x30, 0x26, 0xb2, 0x75, 0x8e, 0x66, 0xcf, 0x11, //
    0xa6, 0xd9, 0x00, 0xaa, 0x00, 0x62, 0xce, 0x6c,
    ...le(30 + objects.length, 8), ...le(3), 1, 2,
    ...objects,
  ];
}

/// An M4A whose title holds [count] `data` atoms.
List<int> _dataAtoms(int count) {
  List<int> atom(String name, List<int> data) => [
    ...be(8 + data.length),
    ...latin1.encode(name),
    ...data,
  ];
  final one = atom('data', [...be(1), ...be(0), 97]);
  final data = BytesBuilder();
  for (var i = 0; i < count; i++) {
    data.add(one);
  }
  return [
    ...atom('ftyp', _ascii('M4A \u0000\u0000\u0000\u0000')),
    ...atom(
      'moov',
      atom(
        'udta',
        atom('meta', [
          ...be(0),
          ...atom('ilst', atom('\u00a9nam', data.takeBytes())),
        ]),
      ),
    ),
  ];
}

/// An MP3 behind one frame: [head], then [entry] repeated to about [size].
List<int> _bigFrame(String id, List<int> head, List<int> entry, int size) {
  final data = BytesBuilder()..add(head);
  while (data.length < size) {
    data.add(entry);
  }
  return _mp3(frame(id, data.takeBytes()));
}

/// [name] made at [path].
final Map<String, void Function(String path)> hostile = {
  // One description, copied for every one of the values behind it.
  'description.mp3': (path) => File(path).writeAsBytesSync(
    _mp3(
      frame('TXXX', [
        0,
        ...List.filled(1000000, 65),
        0,
        for (var i = 0; i < 2000; i++) ...const [97, 0],
      ]),
    ),
  ),
  // Long runs of line breaks that do not end the value.
  'newlines.mp3': (path) => File(path).writeAsBytesSync(
    _mp3(frame('TIT2', [3, 97, ...List.filled(1000000, 10), 97])),
  ),
  'newline-values.mp3': (path) => File(path).writeAsBytesSync(
    _mp3(
      frame('TIT2', [
        3,
        for (var i = 0; i < 5; i++) ...[
          97,
          ...List.filled(200000, 10),
          97,
          0,
        ],
      ]),
    ),
  ),
  // Each genre is compared with all before it.
  'genres.wma': (path) => File(path).writeAsBytesSync(_wma(60000, 8)),
  'long-genres.wma': (path) => File(path).writeAsBytesSync(_wma(60000, 170)),
  'synced.mp3': (path) => File(path).writeAsBytesSync(
    _bigFrame(
      'SYLT',
      [0, ..._ascii('eng'), 2, 1, 0],
      [0, 0, 0, 0, 1],
      12 << 20,
    ),
  ),
  'events.mp3': (path) =>
      File(path)
          .writeAsBytesSync(_bigFrame('ETCO', [2], [3, 0, 0, 0, 1], 12 << 20)),
  'text.mp3': (path) => File(
    path,
  ).writeAsBytesSync(_bigFrame('TIT2', [0], List.filled(4096, 97), 60 << 20)),
  'text8.mp3': (path) => File(
    path,
  ).writeAsBytesSync(_bigFrame('TIT2', [3], List.filled(4096, 97), 60 << 20)),
  'atoms.m4a': (path) => File(path).writeAsBytesSync(_dataAtoms(900000)),
  'seek.mka': (path) => File(path).writeAsBytesSync(_seekHead(16000)),
  'chunks.dff': (path) => File(path).writeAsBytesSync(_dsdiff(200000)),
  'duplicates.mp3': _duplicates,
  'wvpk.wv': (path) => File(path).writeAsBytesSync(_wavpack(16 << 20)),
  'comment.ogg': (path) => _oggComment(path, 600 << 20),
  // As genre.mp3, but past the memory limit instead of the time limit.
  'big-genre.mp3': (path) => File(path).writeAsBytesSync(
    _mp3(frame('TCON', [0, ..._ascii('(1)'), ...List.filled(20 << 20, 97)])),
  ),
  'genre.mp3': (path) => File(
    path,
  ).writeAsBytesSync(_mp3(frame('TCON', [0, ..._ascii('${'(1)' * 400000}x')]))),
  // Two bytes of the file, one string each.
  'split.mp3': (path) => File(path).writeAsBytesSync(
    _mp3([
      for (var i = 0; i < 100; i++)
        ...frame('TXXX', [
          0,
          for (var j = 0; j < 50000; j++) ...const [97, 0],
        ]),
    ]),
  ),
  'chapters.mp3': (path) {
    final title = frame('TIT2', [0, 97]);
    final chapter = frame('CHAP', [
      0,
      ...List.filled(16, 0),
      for (var i = 0; i < 1000000; i++) ...title,
    ]);
    File(path).writeAsBytesSync(_mp3(chapter));
  },
};

/// Healthy files of [size] bytes, sparse, by name.
void healthy(String path, int size) {
  switch (path.split('.').last) {
    case 'flac':
      _sparse(path, size, _fixture('full.flac'), const []);
    case 'mp3':
      final mp3 = _fixture('full.mp3');
      _sparse(path, size, mp3, mp3.sublist(mp3.length - 1000));
    case 'wv':
      // The same block again at the end, where the length is looked for.
      final wv = _fixture('full.wv');
      _sparse(path, size, wv, wv.sublist(0, 2866 - 1718));
    case 'wav':
      _sparse(path, size, [
        ..._ascii('RIFF'), ...le(size - 8), ..._ascii('WAVEfmt '), //
        ...le(16), 1, 0, 1, 0, ...le(8000), ...le(8000), 1, 0, 8, 0,
        ..._ascii('data'), ...le(size - 44),
      ], const []);
    case 'aiff':
      final aiff = _fixture('full.aiff');
      _sparse(path, size, [
        ..._ascii('FORM'), ...be(size - 8), ...aiff.sublist(8, 38), //
        ..._ascii('SSND'), ...be(size - 46), ...List.filled(8, 0),
      ], const []);
    case 'm4a':
      final m4a = _fixture('full.m4a');
      final moov = m4a.sublist(342);
      _sparse(path, size, [
        ...m4a.sublist(0, 36),
        ...be(size - 36 - moov.length),
        ..._ascii('mdat'),
      ], moov);
    case 'ogg':
      final ogg = _fixture('full.ogg');
      final pages = <int>[];
      for (var at = 0; at < ogg.length;) {
        pages.add(at);
        final segments = ogg[at + 26];
        var length = 27 + segments;
        for (var i = 0; i < segments; i++) {
          length += ogg[at + 27 + i];
        }
        at += length;
      }
      // The header pages, then pages of holes, then the last page.
      final file = File(path).openSync(mode: FileMode.write)
        ..writeFromSync(ogg.sublist(0, pages[2]));
      final last = ogg.sublist(pages.last);
      const body = 255 * 255;
      var at = pages[2];
      for (var i = 2; at + 27 + 255 + body + last.length <= size; i++) {
        file
          ..setPositionSync(at)
          ..writeFromSync([
            ..._ascii('OggS'), 0, 0, ...le(i, 8), ...ogg.sublist(14, 18), //
            ...le(i), ...le(0), 255, ...List.filled(255, 255),
          ]);
        at += 27 + 255 + body;
      }
      file
        ..setPositionSync(at)
        ..writeFromSync(last)
        ..closeSync();
  }
}
