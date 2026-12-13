import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:navis/src/features/casting/data/render/android_track_renderer.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';

const _channel = MethodChannel('com.navis.just_audio/render');

/// A canonical 44-byte 16-bit WAV like the engine writes.
Uint8List wav44(int frames, {int rate = 44100, int channels = 2}) {
  final data = frames * channels * 2;
  final b = ByteData(44 + data)
    ..setUint32(0, 0x46464952, Endian.little)
    ..setUint32(4, 36 + data, Endian.little)
    ..setUint32(8, 0x45564157, Endian.little)
    ..setUint32(12, 0x20746d66, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * channels * 2, Endian.little)
    ..setUint16(32, channels * 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, 0x61746164, Endian.little)
    ..setUint32(40, data, Endian.little);
  return b.buffer.asUint8List();
}

Map<String, Object?> _result(
  String code, {
  int frames = 0,
  int rate = 44100,
  int channels = 2,
}) => {
  'code': code,
  'sampleRate': rate,
  'channels': channels,
  'frames': frames,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  late File out;
  late List<MethodCall> calls;

  /// The engine fake: [onRender] gets the args and answers like the engine
  /// (writing the `part` file itself).
  void engine(Future<Object?> Function(Map<Object?, Object?> args) onRender) {
    messenger.setMockMethodCallHandler(_channel, (call) {
      calls.add(call);
      if (call.method == 'render') {
        return onRender(call.arguments as Map<Object?, Object?>);
      }
      return Future<Object?>.value();
    });
  }

  setUp(() {
    final tmp = Platform.environment['TMPDIR'] ?? Directory.systemTemp.path;
    dir = Directory(tmp).createTempSync('android_render_');
    out = File('${dir.path}/k-0.wav');
    calls = [];
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    dir.deleteSync(recursive: true);
  });

  Future<RenderedTrack> run({
    RenderSpec spec = const RenderSpec(rgDb: -6),
    Duration source = const Duration(seconds: 3),
    Future<void>? cancel,
    String input = 'content://media/1',
  }) => androidRenderTrack(
    input: input,
    out: out,
    spec: spec,
    sourceDuration: source,
    cancel: cancel ?? Completer<void>().future,
  );

  List<String> left() =>
      dir.listSync().map((e) => e.path.split('/').last).toList();

  test('success: renames the engine WAV, duration is frames / rate', () async {
    engine((a) async {
      File(a['part']! as String).writeAsBytesSync(wav44(44100 * 3));
      return _result('ok', frames: 44100 * 3);
    });
    final t = await run();
    expect(t.file.path, out.path);
    expect(t.sampleRate, 44100);
    expect(t.duration, const Duration(seconds: 3));
    expect(out.lengthSync(), 44 + 44100 * 3 * 4);
    expect(left(), ['k-0.wav'], reason: 'no .part or .tmp left');
  });

  test('sends the job, part, spec, speed and the Android user agent', () async {
    final eq = EqualizerConfigurationMessage(
      enabled: true,
      preampDb: -1,
      autoHeadroom: false,
      filters: const [
        EqualizerFilterMessage(
          type: 'peaking',
          frequencyHz: 1000,
          gainDb: 3,
          q: 1,
          enabled: true,
        ),
      ],
    );
    late Map<Object?, Object?> sent;
    engine((a) async {
      sent = a;
      File(a['part']! as String).writeAsBytesSync(wav44(44100 * 2));
      return _result('ok', frames: 44100 * 2);
    });
    await run(
      spec: RenderSpec(rgDb: -6.5, eq: eq, speed: 1.25),
      source: const Duration(milliseconds: 2500), // 2 s of output at 1.25x
    );
    expect(sent['job'], out.path);
    expect(sent['input'], 'content://media/1');
    expect(sent['part'], '${out.path}.part');
    expect(sent['rgDb'], -6.5);
    expect(sent['speed'], 1.25);
    expect(sent['ua'], AppConstants.userAgent);
    expect((sent['eq']! as Map)['preampDb'], -1);
    expect(calls.map((c) => c.method), ['render']);
  });

  test('no equalizer (or a disabled one): eq is left out', () async {
    for (final eq in <EqualizerConfigurationMessage?>[
      null,
      EqualizerConfigurationMessage(
        enabled: false,
        preampDb: 0,
        autoHeadroom: false,
        filters: const [],
      ),
    ]) {
      late Map<Object?, Object?> sent;
      engine((a) async {
        sent = a;
        File(a['part']! as String).writeAsBytesSync(wav44(44100 * 3));
        return _result('ok', frames: 44100 * 3);
      });
      await run(spec: RenderSpec(rgDb: -6, eq: eq));
      expect(sent.containsKey('eq'), isFalse);
      out.deleteSync();
    }
  });

  test(
    'cancel sends cancel for the job, ends RenderCancelled, no files',
    () async {
      final started = Completer<void>();
      final finish = Completer<Map<String, Object?>>();
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        if (call.method == 'render') {
          final part = File(
            (call.arguments as Map<Object?, Object?>)['part']! as String,
          )..writeAsBytesSync([1]);
          started.complete();
          final r = await finish.future;
          part.deleteSync(); // the engine deletes its part on cancel
          return r;
        }
        finish.complete(_result('cancelled'));
        return null;
      });
      final cancel = Completer<void>();
      final result = run(cancel: cancel.future);
      final failure = expectLater(result, throwsA(isA<RenderCancelled>()));
      await started.future;
      cancel.complete();
      await failure;
      expect(calls.map((c) => c.method), ['render', 'cancel']);
      expect(calls.last.arguments, {'job': out.path});
      expect(left(), isEmpty);
    },
  );

  test(
    'cancel after the engine answered ok: RenderCancelled, no files',
    () async {
      final cancel = Completer<void>();
      engine((a) async {
        File(a['part']! as String).writeAsBytesSync(wav44(44100 * 3));
        cancel.complete(); // lands while the ok reply is still in flight
        return _result('ok', frames: 44100 * 3);
      });
      await expectLater(
        run(cancel: cancel.future),
        throwsA(isA<RenderCancelled>()),
      );
      expect(calls.map((c) => c.method), ['render', 'cancel']);
      expect(calls.last.arguments, {'job': out.path});
      expect(left(), isEmpty);
    },
  );

  test('cancel during the copy: the part is never renamed', () async {
    final cancel = Completer<void>();
    final tmp = File('${out.path}.tmp');
    engine((a) async {
      // Three 1 MiB blocks, stereo-plus: the copy checks cancel between blocks;
      // without that check this WAV would end in RenderFailed('channels').
      File(a['part']! as String)
          .writeAsBytesSync(wav44(1 << 19, rate: 48000, channels: 3));
      return _result('ok', frames: 1 << 19, rate: 48000, channels: 3);
    });
    var finished = false;
    final watch = () async {
      while (!finished) {
        if (tmp.existsSync()) {
          cancel.complete();
          return;
        }
        await Future<void>.delayed(Duration.zero);
      }
    }();
    try {
      await expectLater(
        run(
          cancel: cancel.future,
          source: const Duration(microseconds: 10922667),
        ),
        throwsA(isA<RenderCancelled>()),
      );
    } finally {
      finished = true;
    }
    await watch;
    expect(left(), isEmpty);
  });

  test(
    'cancel after the copy, before the rename: RenderCancelled, no files',
    () async {
      final cancel = Completer<void>();
      final tmp = File('${out.path}.tmp');
      const frames = 1 << 19; // two 1 MiB blocks
      const fullLength = 44 + frames * 4;
      engine((a) async {
        File(a['part']! as String).writeAsBytesSync(wav44(frames));
        return _result('ok', frames: frames);
      });
      var finished = false;
      final watch = () async {
        while (!finished) {
          // The copy itself is done: only the pre-rename check can stop it.
          if (tmp.existsSync() && tmp.lengthSync() == fullLength) {
            cancel.complete();
            return;
          }
          await Future<void>.delayed(Duration.zero);
        }
      }();
      try {
        await expectLater(
          run(cancel: cancel.future, source: const Duration(seconds: 12)),
          throwsA(isA<RenderCancelled>()),
        );
      } finally {
        finished = true;
      }
      await watch;
      expect(left(), isEmpty);
    },
  );

  test('a stereo-plus WAV fails with RenderFailed', () async {
    engine((a) async {
      File(a['part']! as String)
          .writeAsBytesSync(wav44(44100 * 3, channels: 3));
      return _result('ok', frames: 44100 * 3, channels: 3);
    });
    await expectLater(
      run(),
      throwsA(
        isA<RenderFailed>().having((e) => e.reason, 'reason', 'channels'),
      ),
    );
    expect(left(), isEmpty);
  });

  test('duration is frames / the WAV rate, not a hard-coded 44100', () async {
    engine((a) async {
      File(a['part']! as String)
          .writeAsBytesSync(wav44(48000 * 4, rate: 48000));
      return _result('ok', frames: 48000 * 4, rate: 48000);
    });
    final t = await run(source: const Duration(seconds: 4));
    expect(t.sampleRate, 48000);
    expect(t.duration, const Duration(seconds: 4));
    expect(out.lengthSync(), 44 + 48000 * 4 * 4);
    expect(left(), ['k-0.wav']);
  });

  test('two concurrent jobs: cancelling one leaves the other intact', () async {
    final other = File('${dir.path}/k-1.wav');
    final started = Completer<void>();
    final gate = Completer<void>();
    final cancel = Completer<void>();
    var renders = 0;
    engine((a) async {
      File(a['part']! as String).writeAsBytesSync(wav44(44100 * 3));
      if (++renders == 2) started.complete();
      if (a['job'] == out.path) await gate.future; // the cancelled one
      return _result('ok', frames: 44100 * 3);
    });
    final cancelled = androidRenderTrack(
      input: 'content://media/1',
      out: out,
      spec: const RenderSpec(rgDb: -6),
      sourceDuration: const Duration(seconds: 3),
      cancel: cancel.future,
    );
    final kept = androidRenderTrack(
      input: 'content://media/2',
      out: other,
      spec: const RenderSpec(rgDb: -6),
      sourceDuration: const Duration(seconds: 3),
      cancel: Completer<void>().future,
    );
    await started.future;
    cancel.complete();
    gate.complete();
    await expectLater(cancelled, throwsA(isA<RenderCancelled>()));
    final t = await kept;
    expect(t.file.path, other.path);
    expect(other.existsSync(), isTrue);
    expect(left(), ['k-1.wav']);
    expect(
      calls
          .where((c) => c.method == 'cancel')
          .map((c) => (c.arguments as Map<Object?, Object?>)['job']),
      [out.path],
    );
  });

  test('already cancelled: the engine is never asked', () async {
    engine((_) async => fail('render must not start'));
    await expectLater(
      run(cancel: Future<void>.value()),
      throwsA(isA<RenderCancelled>()),
    );
    expect(calls, isEmpty);
  });

  test('every failure code is a RenderFailed carrying it', () async {
    for (final code in [
      'thermal',
      'rate',
      'channels',
      'empty',
      'format',
      'codec',
      'io',
      'stall',
      'surprise',
    ]) {
      engine((_) async => _result(code));
      await expectLater(
        run(),
        throwsA(
          isA<RenderFailed>().having((e) => e.reason, 'reason', contains(code)),
        ),
        reason: code,
      );
      expect(left(), isEmpty, reason: code);
    }
  });

  test('a channel error or a missing plugin is a RenderFailed', () async {
    engine((_) async => throw PlatformException(code: 'bad_args'));
    await expectLater(
      run(),
      throwsA(
        isA<RenderFailed>().having(
          (e) => e.reason,
          'reason',
          contains('bad_args'),
        ),
      ),
    );
    messenger.setMockMethodCallHandler(_channel, null);
    await expectLater(run(), throwsA(isA<RenderFailed>()));
    expect(left(), isEmpty);
  });

  test(
    'frames off by more than max(1 %, 1 s) fail and leave nothing',
    () async {
      engine((a) async {
        File(a['part']! as String).writeAsBytesSync(wav44(44100 * 6));
        return _result('ok', frames: 44100 * 6);
      });
      await expectLater(run(), throwsA(isA<RenderFailed>()));
      expect(left(), isEmpty);
    },
  );

  test('a bad header fails and leaves nothing', () async {
    engine((a) async {
      File(a['part']! as String).writeAsBytesSync(List.filled(200, 7));
      return _result('ok', frames: 44100 * 3);
    });
    await expectLater(run(), throwsA(isA<RenderFailed>()));
    expect(left(), isEmpty);
  });

  test('ok but no file written fails', () async {
    engine((_) async => _result('ok', frames: 44100 * 3));
    await expectLater(run(), throwsA(isA<RenderFailed>()));
    expect(left(), isEmpty);
  });
}
