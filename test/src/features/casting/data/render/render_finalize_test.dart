import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';

import 'pcm_wav_test.dart' show extensibleWav;

/// libmpv's ao=pcm leaves placeholder sizes until it closes the file; the
/// render must wait for the real header instead of reading the placeholder.
void main() {
  late Directory dir;
  late File part;
  late File tmp;
  final data = List.filled(16, 1);
  final placeholder = extensibleWav(
    data,
    riffSize: 0x7ffff000,
    dataSize: 0x7ffff000,
  );
  setUp(() {
    dir = Directory.systemTemp.createTempSync('finalize');
    part = File('${dir.path}/a.part')..writeAsBytesSync(placeholder);
    tmp = File('${dir.path}/a.tmp');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> run({
    Duration bound = const Duration(seconds: 5),
    void Function()? checkCancelled,
  }) => canonicalizeWhenFinal(
    part,
    tmp,
    checkCancelled: checkCancelled ?? () {},
    poll: const Duration(milliseconds: 10),
    bound: bound,
  );

  test('returns only after the header is rewritten', () async {
    Timer(
      const Duration(milliseconds: 200),
      () => part.writeAsBytesSync(extensibleWav(data)),
    );
    final w = Stopwatch()..start();
    await run();
    expect(w.elapsedMilliseconds, greaterThanOrEqualTo(190));
    expect(tmp.lengthSync(), 44 + data.length);
  });

  test(
    'an empty file (header still in the stdio buffer) is waited for',
    () async {
      part.writeAsBytesSync([]);
      Timer(
        const Duration(milliseconds: 100),
        () => part.writeAsBytesSync(extensibleWav(data)),
      );
      await run();
      expect(tmp.lengthSync(), 44 + data.length);
    },
  );

  test('a header never finalised fails at the bound', () async {
    await expectLater(
      run(bound: const Duration(milliseconds: 300)),
      throwsA(
        isA<RenderFailed>().having(
          (e) => e.reason,
          'reason',
          'ao not finalised',
        ),
      ),
    );
    expect(tmp.existsSync(), isFalse);
  });

  test('cancel during the wait throws RenderCancelled', () async {
    var cancelled = false;
    Timer(const Duration(milliseconds: 100), () => cancelled = true);
    await expectLater(
      run(
        checkCancelled: () {
          if (cancelled) throw RenderCancelled();
        },
      ),
      throwsA(isA<RenderCancelled>()),
    );
  });

  test('a file that is not PCM fails at once, not at the bound', () async {
    part.writeAsBytesSync(extensibleWav(data, format: 3));
    await expectLater(run(), throwsA(isA<FormatException>()));
  });
}
