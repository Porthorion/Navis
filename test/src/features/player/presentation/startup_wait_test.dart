import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/radio_playback.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/fake_playback_handler.dart';
import '../../../../helpers/test_database.dart';

/// A play tap during startup waits for the bootstrap attempt (at most its
/// deadline) instead of failing with a recovery sheet at once.

class _Handler extends InertPlaybackHandler {
  final List<List<String>> replaced = <List<String>>[];
  final List<List<String>> added = <List<String>>[];
  final List<List<String>> playedNext = <List<String>>[];
  final List<String> radio = <String>[];

  @override
  Future<void> replaceQueue(
    List<String> songIds, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) async => replaced.add(songIds);

  @override
  Future<void> replaceQueueWithData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) async => replaced.add(songs.map((s) => s.id).toList());

  @override
  Future<void> addToQueue(
    List<String> songIds, {
    bool expandMatchFlows = true,
    void Function()? onQueueEditStart,
  }) async => added.add(songIds);

  @override
  Future<void> playNext(
    List<String> songIds, {
    bool expandMatchFlows = true,
  }) async => playedNext.add(songIds);

  @override
  Future<void> playRadioStream({
    required String stationId,
    required String stationName,
    required String streamUrl,
    String? homePageUrl,
  }) async => radio.add(stationId);
}

SongsTableData _row(String id) => SongsTableData(
  id: id,
  title: id,
  artistName: 'A',
  albumName: 'B',
  duration: 1,
  isProvisional: false,
  isExternal: false,
);

Matcher _unavailable(PlaybackUnavailableReason reason) =>
    isA<PlaybackUnavailableException>().having(
      (e) => e.reason,
      'reason',
      reason,
    );

void main() {
  late Completer<NavisPlaybackHandler> initializer;
  late _Handler handler;
  late NavisDatabase database;

  ProviderContainer makeContainer({
    Duration timeout = const Duration(seconds: 5),
    FutureOr<NavisPlaybackHandler> Function()? initialize,
    bool start = true,
  }) {
    final container = ProviderContainer(
      overrides: [
        ...withTestDatabase(database),
        lyricsPrewarmProvider.overrideWithValue((_) async {}),
        audioBootstrapTimeoutProvider.overrideWithValue(timeout),
        audioBootstrapRetryDelayProvider.overrideWithValue(
          const Duration(hours: 1),
        ),
        audioHandlerInitializerProvider.overrideWithValue(
          () async => await (initialize?.call() ?? initializer.future),
        ),
      ],
    );
    addTearDown(container.dispose);
    // `main` starts bootstrap at launch, before any tap.
    if (start) {
      container
          .read(audioBootstrapControllerProvider.notifier)
          .ensureInitialized();
    }
    return container;
  }

  setUp(() {
    initializer = Completer<NavisPlaybackHandler>();
    handler = _Handler();
    database = createTestDatabase();
    addTearDown(database.close);
  });

  group('queue entry points during bootstrap', () {
    test('replace waits for the handler and then plays once', () async {
      final container = makeContainer();
      container.listen(queueProvider, (_, _) {});
      final play = container.read(queueProvider.notifier).replace(['a', 'b']);
      await Future<void>.delayed(Duration.zero);
      expect(handler.replaced, isEmpty);

      initializer.complete(handler);
      await play;

      expect(handler.replaced, [
        ['a', 'b'],
      ]);
    });

    test('replaceWithTableData waits for the handler', () async {
      final container = makeContainer();
      container.listen(queueProvider, (_, _) {});
      final play = container.read(queueProvider.notifier).replaceWithTableData([
        _row('a'),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(handler.replaced, isEmpty);

      initializer.complete(handler);
      await play;

      expect(handler.replaced, [
        ['a'],
      ]);
    });

    test('add, addTableData and playNext wait for the handler', () async {
      final container = makeContainer();
      container.listen(queueProvider, (_, _) {});
      final queue = container.read(queueProvider.notifier);
      final all = Future.wait([
        queue.add('a'),
        queue.addTableData([_row('b')]),
        queue.playNext('c'),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(handler.added, isEmpty);
      expect(handler.playedNext, isEmpty);

      initializer.complete(handler);
      await all;

      expect(handler.added, [
        ['a'],
        ['b'],
      ]);
      expect(handler.playedNext, [
        ['c'],
      ]);
    });

    test('two replaces during the wait: only the second plays', () async {
      final container = makeContainer();
      container.listen(queueProvider, (_, _) {});
      final queue = container.read(queueProvider.notifier);
      final first = queue.replace(['first']);
      final second = queue.replace(['second']);
      await Future<void>.delayed(Duration.zero);

      initializer.complete(handler);
      await Future.wait([first, second]);

      expect(handler.replaced, [
        ['second'],
      ]);
    });

    test('a replace that outlives the deadline throws startupFailed', () async {
      final container = makeContainer(
        timeout: const Duration(milliseconds: 40),
      );
      container.listen(queueProvider, (_, _) {});

      await expectLater(
        container.read(queueProvider.notifier).replace(['a']),
        throwsA(_unavailable(PlaybackUnavailableReason.startupFailed)),
      );
      expect(handler.replaced, isEmpty);
    });

    test('an already failed bootstrap throws startupFailed at once', () async {
      final container = makeContainer(
        initialize: () => throw StateError('no audio'),
      );
      container.listen(queueProvider, (_, _) {});
      await container.read(audioBootstrapControllerProvider.notifier).retry();
      expect(
        container.read(audioBootstrapControllerProvider).status,
        AudioBootstrapStatus.failed,
      );

      await expectLater(
        container.read(queueProvider.notifier).replace(['a']),
        throwsA(_unavailable(PlaybackUnavailableReason.startupFailed)),
      );
    });

    test('session teardown during the wait ends in startupFailed', () async {
      final container = makeContainer();
      container.listen(queueProvider, (_, _) {});
      final play = container.read(queueProvider.notifier).replace(['a']);
      final outcome = expectLater(
        play,
        throwsA(_unavailable(PlaybackUnavailableReason.startupFailed)),
      );
      await Future<void>.delayed(Duration.zero);

      await container
          .read(audioBootstrapControllerProvider.notifier)
          .abortForSessionTeardown();
      await outcome;

      expect(handler.replaced, isEmpty);
      // Let the retired construction finish so nothing is left pending.
      initializer.complete(handler);
      await Future<void>.delayed(Duration.zero);
    });

    test('ready after the deadline: the next tap works', () async {
      final container = makeContainer(
        timeout: const Duration(milliseconds: 40),
      );
      container.listen(queueProvider, (_, _) {});
      final queue = container.read(queueProvider.notifier);
      await expectLater(
        queue.replace(['late']),
        throwsA(_unavailable(PlaybackUnavailableReason.startupFailed)),
      );

      initializer.complete(handler);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(
        container.read(audioBootstrapControllerProvider).recoveredFromTimeout,
        isTrue,
      );
      await queue.replace(['again']);

      expect(handler.replaced, [
        ['again'],
      ]);
    });

    test('a bootstrap nobody started is not started by the tap', () async {
      var initializations = 0;
      final container = makeContainer(
        start: false,
        initialize: () {
          initializations++;
          return handler;
        },
      );
      container.listen(queueProvider, (_, _) {});

      await expectLater(
        container.read(queueProvider.notifier).replace(['a']),
        throwsA(_unavailable(PlaybackUnavailableReason.initializing)),
      );
      expect(initializations, 0);
    });
  });

  group('radio tap during bootstrap', () {
    const station = InternetRadioStation(
      id: 'r1',
      name: 'Radio One',
      streamUrl: 'https://radio.example/stream',
    );

    Future<AppNoticeController> pumpTap(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) =>
                AppNoticeScope(notifier: notices, child: child!),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => toggleRadioStation(
                    context,
                    ref,
                    station,
                    isPlaying: false,
                  ),
                  child: const Text('Tap'),
                ),
              ),
            ),
          ),
        ),
      );
      return notices;
    }

    testWidgets('waits for bootstrap and then starts the station', (
      tester,
    ) async {
      final container = makeContainer();
      await pumpTap(tester, container);

      await tester.tap(find.text('Tap'));
      await tester.pump();
      expect(handler.radio, isEmpty);

      await tester.runAsync(() async {
        initializer.complete(handler);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();

      expect(handler.radio, ['r1']);
    });

    testWidgets(
      'radio tap then song tap during the wait: only the song plays',
      (tester) async {
        final container = makeContainer();
        container.listen(queueProvider, (_, _) {});
        await pumpTap(tester, container);

        await tester.tap(find.text('Tap'));
        await tester.pump();
        final song = container.read(queueProvider.notifier).replace(['song']);
        await tester.pump();

        await tester.runAsync(() async {
          initializer.complete(handler);
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();
        await song;
        await tester.pump(const Duration(milliseconds: 1));

        expect(handler.radio, isEmpty);
        expect(handler.replaced, [
          ['song'],
        ]);
      },
    );

    testWidgets('song tap then radio tap during the wait: only the radio '
        'plays', (tester) async {
      final container = makeContainer();
      container.listen(queueProvider, (_, _) {});
      await pumpTap(tester, container);

      final song = container.read(queueProvider.notifier).replace(['song']);
      await tester.pump();
      await tester.tap(find.text('Tap'));
      await tester.pump();

      await tester.runAsync(() async {
        initializer.complete(handler);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      await song;
      await tester.pump(const Duration(milliseconds: 1));

      expect(handler.replaced, isEmpty);
      expect(handler.radio, ['r1']);
    });

    testWidgets('still unavailable after the deadline shows the radio error', (
      tester,
    ) async {
      final container = makeContainer(
        timeout: const Duration(milliseconds: 40),
      );
      final notices = await pumpTap(tester, container);

      await tester.tap(find.text('Tap'));
      await tester.pump();
      expect(notices.notice, isNull);
      await tester.pump(const Duration(milliseconds: 100));

      expect(handler.radio, isEmpty);
      expect(
        notices.notice?.message,
        AppLocalizations.of(tester.element(find.text('Tap')))!
            .radioPlaybackError,
      );
      initializer.complete(handler);
      await tester.pump();
    });
  });
}
