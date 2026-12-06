import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/icy_stream.dart';

List<int> _block(String text) {
  final bytes = utf8.encode(text);
  final len = (bytes.length + 15) ~/ 16;
  return [len, ...bytes, ...List.filled(len * 16 - bytes.length, 0)];
}

void main() {
  const metaint = 16;
  final audio = List<int>.generate(16 * 4 + 5, (i) => 1 + i % 200);
  final wire = <int>[
    ...audio.sublist(0, 16),
    ..._block("StreamTitle='Artist - One';StreamUrl='';"),
    ...audio.sublist(16, 32),
    0, // no change
    ...audio.sublist(32, 48),
    ..._block("StreamTitle='';"), // empty: skipped
    ...audio.sublist(48, 64),
    ..._block("StreamTitle='Artist - One';"), // same: skipped
    ...audio.sublist(64),
  ];

  test(
    'strips metadata split at every byte offset, titles once per change',
    () async {
      for (var k = 0; k <= wire.length; k++) {
        final titles = <String>[];
        final out = <int>[];
        await stripIcyMetadata(
          Stream.fromIterable([wire.sublist(0, k), wire.sublist(k)]),
          metaint,
          titles.add,
        ).forEach(out.addAll);
        expect(out, audio, reason: 'split $k');
        expect(titles, ['Artist - One'], reason: 'split $k');
      }
    },
  );

  test('one byte at a time', () async {
    final titles = <String>[];
    final out = <int>[];
    await stripIcyMetadata(
      Stream.fromIterable(wire.map((b) => [b])),
      metaint,
      titles.add,
    ).forEach(out.addAll);
    expect(out, audio);
    expect(titles, ['Artist - One']);
  });

  group('parseIcyTitle', () {
    test('quotes inside, trailing fields', () {
      expect(
        parseIcyTitle(utf8.encode("StreamTitle='Don't Stop';StreamUrl='x';")),
        "Don't Stop",
      );
    });
    test('latin-1 fallback', () {
      expect(parseIcyTitle(latin1.encode("StreamTitle='Café';")), 'Café');
    });
    test('utf-8', () {
      expect(parseIcyTitle(utf8.encode("StreamTitle='Café';")), 'Café');
    });
    test('none', () {
      expect(parseIcyTitle(utf8.encode('StreamUrl=x;')), isNull);
      expect(parseIcyTitle(const []), isNull);
    });
  });
}
