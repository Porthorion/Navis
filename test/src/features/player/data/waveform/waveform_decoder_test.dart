import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/player/data/waveform/waveform_decoder.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';

const _channel = MethodChannel('com.navis.just_audio/render');
const _iosChannel = MethodChannel('com.navis.app/waveform');

/// A 16-bit mono PCM WAV of [seconds] of a 1 kHz sine at [rate].
Uint8List _wav(int rate, int seconds) {
  final n = rate * seconds;
  final out = ByteData(44 + n * 2);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      out.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  out.setUint32(4, 36 + n * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  out.setUint32(16, 16, Endian.little);
  out.setUint16(20, 1, Endian.little);
  out.setUint16(22, 1, Endian.little);
  out.setUint32(24, rate, Endian.little);
  out.setUint32(28, rate * 2, Endian.little);
  out.setUint16(32, 2, Endian.little);
  out.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  out.setUint32(40, n * 2, Endian.little);
  for (var i = 0; i < n; i++) {
    out.setInt16(
      44 + i * 2,
      (math.sin(2 * math.pi * 1000 * i / rate) * 0.4 * 32767).round(),
      Endian.little,
    );
  }
  return out.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(_channel, null);
    messenger.setMockMethodCallHandler(_iosChannel, null);
  });

  for (final (name, platform, channel) in [
    ('Android', TargetPlatform.android, _channel),
    ('iOS', TargetPlatform.iOS, _iosChannel),
  ]) {
    group(name, () {
      setUp(() => debugDefaultTargetPlatformOverride = platform);

      Uint8List pairs(int buckets) => Uint8List.fromList([
        for (var i = 0; i < buckets; i++) ...[i, 255 - i],
      ]);

      test('engine bytes become WaveformPeaks', () async {
        MethodCall? seen;
        messenger.setMockMethodCallHandler(channel, (call) async {
          seen = call;
          return {
            'code': 'ok',
            'peaks': pairs(10),
            'frames': 48000,
            'sampleRate': 48000,
          };
        });
        final peaks = await decodeWaveform(
          input: 'content://tree/doc',
          duration: const Duration(seconds: 1),
          cancel: Completer<void>().future,
        );
        expect(seen!.method, 'peaks');
        expect(seen!.arguments['input'], 'content://tree/doc');
        expect(peaks!.count, 10);
        expect(peaks.rms, [for (var i = 0; i < 10; i++) i]);
        expect(peaks.peak, [for (var i = 0; i < 10; i++) 255 - i]);
        expect(peaks.durationMs, 1000);
      });

      test('a decode far from the song duration is discarded', () async {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => {
            'code': 'ok',
            'peaks': pairs(10),
            'frames': 48000,
            'sampleRate': 48000,
          },
        );
        expect(
          await decodeWaveform(
            input: '/a.mp3',
            duration: const Duration(minutes: 3),
            cancel: Completer<void>().future,
          ),
          isNull,
        );
      });

      test('cancel sends cancel with the job id and returns null', () async {
        final calls = <MethodCall>[];
        final running = Completer<Map<String, Object?>>();
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'cancel') {
            running.complete({'code': 'cancelled'});
            return null;
          }
          return running.future;
        });
        final cancel = Completer<void>();
        final result = decodeWaveform(
          input: '/a.mp3',
          duration: const Duration(seconds: 1),
          cancel: cancel.future,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        cancel.complete();
        expect(await result, isNull);
        expect(calls.map((c) => c.method), ['peaks', 'cancel']);
        expect(calls[1].arguments['job'], calls[0].arguments['job']);
      });

      test('an engine error or a failure code is null', () async {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => throw PlatformException(code: 'boom'),
        );
        Future<Object?> run() => decodeWaveform(
          input: '/a.mp3',
          duration: const Duration(seconds: 1),
          cancel: Completer<void>().future,
        );
        expect(await run(), isNull);
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => {'code': 'thermal'},
        );
        expect(await run(), isNull);
      });

      test('unsupported and malformed answers are null', () async {
        for (final Object? reply in [
          {'code': 'unsupported'},
          null,
          'ok',
          {'code': 'ok'},
          {'code': 'ok', 'peaks': 'x', 'frames': 48000, 'sampleRate': 48000},
          {'code': 'ok', 'peaks': pairs(10), 'frames': 48000, 'sampleRate': 0},
          {'code': 'ok', 'peaks': pairs(10), 'sampleRate': 48000},
        ]) {
          messenger.setMockMethodCallHandler(channel, (call) async => reply);
          expect(
            await decodeWaveform(
              input: '/a.opus',
              duration: const Duration(seconds: 1),
              cancel: Completer<void>().future,
            ),
            isNull,
            reason: '$reply',
          );
        }
      });
    });
  }

  group('desktop', () {
    late Directory tmp;
    late List<int> rates;
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tmp = Directory.systemTemp.createTempSync('navis_wfd_');
      rates = [];
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<RenderedTrack> fakeRender({
      required String input,
      required File out,
      required RenderSpec spec,
      required Duration sourceDuration,
      required Future<void> cancel,
      int maxRate = renderMaxRate,
      Uint8List? bytes,
      Object? thenThrow,
    }) async {
      rates.add(maxRate);
      expect(spec.isIdentity, isTrue);
      await out.writeAsBytes(bytes ?? _wav(8000, 5));
      if (thenThrow != null) throw thenThrow;
      return (file: out, duration: sourceDuration, sampleRate: 8000);
    }

    Future<WaveformPeaks?> decode({
      WaveformRender? render,
      Future<void>? cancel,
      Duration duration = const Duration(seconds: 5),
    }) => decodeWaveform(
      input: '/music/a.flac',
      duration: duration,
      cancel: cancel ?? Completer<void>().future,
      render: render ?? fakeRender,
      tempDirectory: () async => tmp,
    );

    test('scans the low-rate WAV and removes the temp', () async {
      final peaks = (await decode())!;
      expect(rates, [8000]);
      expect(peaks.count, 50);
      expect(peaks.durationMs, 5000);
      expect(peaks.rms.first, closeTo(208, 2));
      expect(tmp.listSync(), isEmpty);
    });

    test('a failed render is null and leaves nothing', () async {
      final result = await decode(
        render:
            ({
              required input,
              required out,
              required spec,
              required sourceDuration,
              required cancel,
              int maxRate = renderMaxRate,
            }) => fakeRender(
              input: input,
              out: out,
              spec: spec,
              sourceDuration: sourceDuration,
              cancel: cancel,
              thenThrow: const RenderFailed('engine'),
            ),
      );
      expect(result, isNull);
      expect(tmp.listSync(), isEmpty);
    });

    test('a cancelled render is null and leaves nothing', () async {
      final cancel = Completer<void>();
      final result = decode(
        cancel: cancel.future,
        render:
            ({
              required input,
              required out,
              required spec,
              required sourceDuration,
              required cancel,
              int maxRate = renderMaxRate,
            }) async {
              await out.writeAsBytes(_wav(8000, 1));
              await cancel;
              throw RenderCancelled();
            },
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancel.complete();
      expect(await result, isNull);
      expect(tmp.listSync(), isEmpty);
    });

    test('a scan that is not a WAV or the wrong length is null', () async {
      expect(
        await decode(
          render:
              ({
                required input,
                required out,
                required spec,
                required sourceDuration,
                required cancel,
                int maxRate = renderMaxRate,
              }) => fakeRender(
                input: input,
                out: out,
                spec: spec,
                sourceDuration: sourceDuration,
                cancel: cancel,
                bytes: Uint8List(10),
              ),
        ),
        isNull,
      );
      expect(await decode(duration: const Duration(minutes: 4)), isNull);
      expect(tmp.listSync(), isEmpty);
    });
  });

  test('a content: input is only decodable on Android', () {
    CachedTracksTableData row(String kind, String path) =>
        CachedTracksTableData(
          songId: 's',
          filePath: path,
          storageKind: kind,
          fileSize: 1,
          format: 'mp3',
          bitRate: 128,
          lastAccessedAt: DateTime(2026),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        );
    final saf = row('androidSaf', 'content://tree/doc');
    final plain = row('filesystem', '/a.mp3');
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(waveformInputFor(saf), 'content://tree/doc');
    expect(waveformInputFor(plain), '/a.mp3');
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(waveformInputFor(saf), isNull);
    expect(waveformInputFor(plain), '/a.mp3');
    debugDefaultTargetPlatformOverride = null;
  });
}
