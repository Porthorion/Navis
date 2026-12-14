// ignore_for_file: type_annotate_public_apis, discarded_futures, the scripted fakes and fakeAsync bodies are test-local.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

import 'cast_transport_test.dart';

/// A baked T: the next track from frame 220500 (5 s at 44.1 kHz) on.
RemoteEntry baked(int token, {int seconds = 175}) {
  final e = entry(token, seconds: seconds);
  return RemoteEntry(
    token: token,
    source: e.source,
    media: e.media.copyWith(headTrim: 220500),
  );
}

void _t(
  String name,
  void Function(T t, DateTime Function() now, List<Duration> gaps) body, {
  bool? stored,
}) => test(
  name,
  () => fakeAsync((async) {
    final start = DateTime(2026, 12, 13);
    final gaps = <Duration>[];
    final t = T(
      async,
      stored: stored,
      onBakedGap: gaps.add,
      now: () => start.add(async.elapsed),
    );
    body(t, () => start.add(async.elapsed), gaps);
  }),
);

void main() {
  group('Cast crossfade (BE-31 E)', () {
    _t('queue items carry preloadTime, in the load and in the insert', (
      t,
      _,
      _,
    ) {
      t.load(entry(1), entry(2));
      final frame = t.fake.of('QUEUE_LOAD').single;
      for (final i in (frame['items'] as List).cast<Map<String, dynamic>>()) {
        expect(i['preloadTime'], defaultCrossfadeLead.inSeconds.toDouble());
      }
      t.run(t.transport.setNext(baked(3)));
      final item =
          (t.fake.of('QUEUE_INSERT').single['items'] as List).single
              as Map<String, dynamic>;
      expect(item['preloadTime'], defaultCrossfadeLead.inSeconds.toDouble());
    });

    _t('a mixed lock: QUEUE_INSERT of T, then REMOVE of the old next', (
      t,
      _,
      _,
    ) {
      t.load(entry(1), entry(2));
      t.run(t.transport.setNext(baked(3)));
      final types = t.fake.types;
      expect(
        types.indexOf('QUEUE_INSERT'),
        lessThan(types.indexOf('QUEUE_REMOVE')),
      );
      expect(t.fake.of('QUEUE_REMOVE').single['itemIds'], [2]);
      expect(t.fake.queue.map((q) => q['itemId']), [1, 3]);
    });

    _t('nextConfirmed: false before the load, true once the receiver named '
        'the next, still true after a T replaced it', (t, _, _) {
      expect(t.transport.nextConfirmed, isFalse);
      t.load(entry(1), entry(2));
      expect(t.transport.nextConfirmed, isTrue);
      t.run(t.transport.setNext(baked(3)));
      expect(t.transport.nextConfirmed, isTrue, reason: 'T is known too');
    });

    _t('nextConfirmed is false while the load reply (items) is missing', (
      t,
      _,
      _,
    ) {
      t.fake.lostReply = true; // statuses carry no items; the reply is gone
      t.load(entry(1), entry(2));
      expect(t.transport.nextConfirmed, isFalse);
    });

    _t('a refused queue: queuesGapless false and the callback fires once', (
      t,
      _,
      _,
    ) {
      expect(t.transport.queuesGapless, isTrue);
      t.load(entry(1), entry(2));
      t.fake.refuse['QUEUE_INSERT'] = 2;
      t.run(t.transport.setNext(entry(3)));
      expect(t.transport.queuesGapless, isFalse);
    });

    test('a stored supportsSetNext=false is per-track from the start', () {
      fakeAsync((async) {
        final t = T(async, stored: false);
        t.load(entry(1), entry(2));
        expect(t.transport.queuesGapless, isFalse);
        expect(t.fake.count('QUEUE_LOAD'), 0);
      });
    });

    test('onPerTrack fires when QUEUE_INSERT is refused', () {
      fakeAsync((async) {
        var fired = 0;
        final t = T(async, onPerTrack: () => fired++);
        t.load(entry(1), entry(2));
        t.fake.refuse['QUEUE_INSERT'] = 2;
        t.run(t.transport.setNext(entry(3)));
        expect(fired, 1);
      });
    });

    _t('a receiver that already moved to the replaced full next advances to '
        'it, not to T, and measures no gap', (t, _, gaps) {
      t.load(entry(1), entry(2));
      final fullId = t.fake.queue[1]['itemId'];
      t.run(t.transport.setNext(baked(3)));
      t.fake
        ..current = fullId as int
        ..state = 'PLAYING'
        ..time = 0
        ..broadcast();
      t.async.flushMicrotasks();
      expect(t.marks, contains('adv:2'));
      expect(t.marks, isNot(contains('adv:3')));
      expect(gaps, isEmpty);
    });

    List<Object?> tokens(T t) => [
      for (final i in t.fake.queue) (i['customData'] as Map?)?['navis'],
    ];

    _t('INSERT(T) applied but its reply lost, then the full next: the queue '
        'converges to [N, full next] (E review S1)', (t, _, _) {
      t.load(entry(1), entry(2));
      t.fake.dropInsertReply = true;
      t.run(t.transport.setNext(baked(3))); // the lock's setNext(T)
      t.elapse(const Duration(seconds: 30));
      expect(t.transport.nextConfirmed, isFalse, reason: 'T never named');
      t.fake.dropInsertReply = false;
      t.run(t.transport.setNext(entry(4))); // _untrimNext + setNext(full)
      t.elapse(const Duration(seconds: 30));
      expect(tokens(t), [1, 4]);
      expect(t.fake.queue.first['itemId'], t.fake.current, reason: 'N plays');
    });

    for (final delay in [3, 8, 20, 40]) {
      _t('a slow INSERT(T) ack (${delay}s), then the deck gives up and sends '
          'the full next: a plain tail and the full next, never T '
          '(E review S2)', (t, _, _) {
        t.load(entry(1), entry(2));
        t.fake.insertReplyDelay = Duration(seconds: delay);
        t.run(t.transport.setNext(baked(3))); // the lock, still waiting
        t.run(t.transport.setNext(entry(4))); // the deck's fallback, queued
        t.fake.insertReplyDelay = Duration.zero;
        t.elapse(const Duration(seconds: 90));
        expect(tokens(t), [1, 4]);
        expect(
          t.fake.queue.map((q) => (q['media'] as Map)['contentId']),
          isNot(contains(contains('t3'))),
          reason: 'T is gone',
        );
      });
    }

    _t('the INSERT reply names T: nextConfirmed holds and a later setNext '
        'removes T by its itemId (E review S5)', (t, _, _) {
      t.load(entry(1), entry(2));
      t.run(t.transport.setNext(baked(3)));
      final tId = t.fake.queue.firstWhere(
        (q) => (q['customData'] as Map)['navis'] == 3,
      )['itemId'];
      expect(t.transport.nextConfirmed, isTrue);
      t.run(t.transport.setNext(entry(4)));
      expect(t.fake.of('QUEUE_REMOVE').last['itemIds'], contains(tId));
    });

    group('onPerTrack fires at every queue refusal (E review S3-S4)', () {
      test('QUEUE_LOAD refused twice', () {
        fakeAsync((async) {
          var fired = 0;
          final t = T(async, onPerTrack: () => fired++);
          t.fake.refuse['QUEUE_LOAD'] = 2;
          t.load(entry(1), entry(2));
          t.elapse(const Duration(seconds: 10));
          expect(fired, 1);
        });
      });

      test('the surplus REMOVE refused', () {
        fakeAsync((async) {
          var fired = 0;
          final t = T(async, onPerTrack: () => fired++);
          t.load(entry(1), entry(2));
          t.fake.refuse['QUEUE_REMOVE'] = 2;
          t.run(t.transport.setNext(entry(3)));
          t.elapse(const Duration(seconds: 10));
          expect(t.fake.count('QUEUE_REMOVE'), 2);
          expect(fired, 1);
        });
      });

      test('the REMOVE of a dropped next refused', () {
        fakeAsync((async) {
          var fired = 0;
          final t = T(async, onPerTrack: () => fired++);
          t.load(entry(1), entry(2));
          t.fake.refuse['QUEUE_REMOVE'] = 2;
          t.run(t.transport.setNext(null));
          t.elapse(const Duration(seconds: 10));
          expect(t.fake.count('QUEUE_REMOVE'), 2);
          expect(fired, 1);
        });
      });
    });

    test('one status N to T (PLAYING) reports both the gap and the advance '
        'once (E review B1: the controller pairs them in either order)', () {
      fakeAsync((async) {
        final start = DateTime(2026, 12, 13);
        final log = <String>[];
        final t = T(
          async,
          onBakedGap: (_) => log.add('gap'),
          now: () => start.add(async.elapsed),
        );
        t.transport.events.listen((e) {
          if (e is RemoteAdvanced) log.add('adv:${e.token}');
        });
        t.load(entry(1), baked(2));
        t.fake
          ..time = 175
          ..broadcast();
        t.async.flushMicrotasks();
        t.elapse(const Duration(seconds: 5));
        t.fake.finishCurrent(); // one status: item 2, PLAYING, time 0
        t.async.flushMicrotasks();
        expect(log, unorderedEquals(['adv:2', 'gap']));
      });
    });

    test('a manual advance onto baked T is reported as one and measures no '
        'gap (a stale gap would judge the next landing, E review N6)', () {
      fakeAsync((async) {
        final start = DateTime(2026, 12, 13);
        final gaps = <Duration>[];
        var manual = 0;
        final t = T(
          async,
          onBakedGap: gaps.add,
          onBakedManualAdvance: () => manual++,
          now: () => start.add(async.elapsed),
        );
        t.load(entry(1), baked(2));
        t.fake
          ..time = 175
          ..broadcast();
        t.async.flushMicrotasks();
        t.elapse(const Duration(seconds: 5));
        t.fake.ignoreNext(); // N ends, the queued T is ignored
        t.async.flushMicrotasks();
        t.elapse(const Duration(seconds: 10)); // the manual LOAD of T plays
        t.fake
          ..state = 'PLAYING'
          ..time = 0
          ..broadcast();
        t.async.flushMicrotasks();
        t.elapse(const Duration(seconds: 6));
        expect(manual, 1);
        expect(gaps, isEmpty);
      });
    });

    group('the silence after a baked boundary', () {
      /// N plays from 170 s to its end at 180 s (the transport polls every
      /// 5 s, so its newest status is up to 5 s old), the receiver is silent
      /// for [gapMs], then T plays: its first status arrives after [tIn] of
      /// T's own audio.
      void landOn(T t, {int gapMs = 0, double tIn = 0, double rate = 1}) {
        t.fake
          ..time = 170
          ..broadcast(); // N's last status
        t.async.flushMicrotasks();
        while (t.fake.time < 180) {
          final dt = ((180 - t.fake.time) / rate).clamp(0, 1).toDouble();
          t.fake.time += dt * rate;
          t.elapse(Duration(microseconds: (dt * 1e6).round()));
        }
        t.fake.state = 'BUFFERING';
        t.elapse(Duration(milliseconds: gapMs + (tIn * 1000 / rate).round()));
        t.fake
          ..finishCurrent(broadcastIt: false)
          ..time = tIn
          ..broadcast(); // T playing
        t.async.flushMicrotasks();
      }

      _t('no gap: N ends exactly when T starts', (t, _, gaps) {
        t.load(entry(1), baked(2));
        landOn(t);
        expect(gaps.single.inMilliseconds.abs(), lessThan(50));
      });

      _t('a 2 s receiver gap is measured', (t, _, gaps) {
        t.load(entry(1), baked(2));
        landOn(t, gapMs: 2000);
        expect(gaps.single.inMilliseconds, closeTo(2000, 50));
      });

      _t('T already 0.5 s in when its first status comes', (t, _, gaps) {
        t.load(entry(1), baked(2));
        landOn(t, tIn: 0.5);
        expect(gaps.single.inMilliseconds.abs(), lessThan(50));
      });

      _t('a rate of 1.5: the sum is in wall time', (t, _, gaps) {
        t.load(entry(1), baked(2));
        t.fake.rate = 1.5;
        t.run(t.transport.setSpeed(1.5));
        landOn(t, gapMs: 2000, rate: 1.5);
        expect(gaps.single.inMilliseconds, closeTo(2000, 60));
      });

      /// The receiver plays N's last 6 s at 1x whatever was asked, with no
      /// poll answered in between (N's newest status stays 6 s old), then T
      /// starts with no silence at all.
      void landAtOneX(T t) {
        t.fake
          ..time = 174
          ..broadcast();
        t.async.flushMicrotasks();
        t.fake.hold = true;
        t.elapse(const Duration(seconds: 6));
        t.fake
          ..finishCurrent(broadcastIt: false)
          ..time = 0
          ..broadcast();
        t.async.flushMicrotasks();
      }

      _t('a receiver that ignores the rate plays at 1x: no false gap '
          '(E review S3)', (t, _, gaps) {
        t.load(entry(1), baked(2));
        t.fake.ignoreRate = true; // answered, never applied
        t.run(t.transport.setSpeed(1.5));
        landAtOneX(t);
        expect(gaps.single.inMilliseconds.abs(), lessThan(50));
      });

      _t('a receiver that refuses the rate plays at 1x: no false gap '
          '(E review S3)', (t, _, gaps) {
        t.load(entry(1), baked(2));
        t.fake.refuse['SET_PLAYBACK_RATE'] = 9;
        t.run(t.transport.setSpeed(1.5));
        landAtOneX(t);
        expect(gaps.single.inMilliseconds.abs(), lessThan(50));
      });

      _t('a receiver that reports rate 0 is read as 1x (E re-check)', (
        t,
        _,
        gaps,
      ) {
        t.load(entry(1), baked(2));
        t.fake.rate = 0;
        landAtOneX(t);
        expect(gaps.single.inMilliseconds.abs(), lessThan(50));
      });

      _t('a status before N does not feed the gap of N (E review N1)', (
        t,
        _,
        gaps,
      ) {
        t.load(entry(1), entry(2));
        t.fake
          ..time = 100
          ..broadcast(); // item 1's position, the only one ever seen
        t.async.flushMicrotasks();
        t.fake
          ..finishCurrent(broadcastIt: false)
          ..state = 'BUFFERING'
          ..broadcast(); // item 2 is current, but never reports a position
        t.async.flushMicrotasks();
        t.run(t.transport.setNext(baked(3)));
        t.fake.finishCurrent(); // straight on to T
        t.async.flushMicrotasks();
        expect(gaps, isEmpty);
      });

      _t('a plain (not baked) advance measures nothing', (t, _, gaps) {
        t.load(entry(1), entry(2));
        landOn(t, gapMs: 5000);
        expect(gaps, isEmpty);
      });

      _t('a refused T retried as a plain load is not measured', (t, _, gaps) {
        t.load(entry(1), baked(2));
        t.fake
          ..time = 170
          ..broadcast();
        t.async.flushMicrotasks();
        t.elapse(const Duration(seconds: 10));
        t.fake
          ..finishCurrent(broadcastIt: false)
          ..state = 'BUFFERING'
          ..broadcast(); // the receiver is on T but cannot play the slice
        t.async.flushMicrotasks();
        t.load(entry(3), null); // the deck's passthrough retry
        t.elapse(const Duration(seconds: 3));
        expect(t.fake.of('QUEUE_LOAD'), hasLength(2));
        t.fake
          ..state = 'PLAYING'
          ..time = 0
          ..broadcast();
        t.async.flushMicrotasks();
        expect(gaps, isEmpty);
      });

      _t('a pause between the statuses is not counted as silence', (
        t,
        _,
        gaps,
      ) {
        t.load(entry(1), baked(2));
        t.fake
          ..time = 100
          ..broadcast();
        t.fake.externalPause();
        t.elapse(const Duration(seconds: 30)); // paused: not a gap
        t.fake
          ..state = 'PLAYING'
          ..time = 170
          ..broadcast();
        t.async.flushMicrotasks();
        landOn(t);
        expect(gaps.single.inMilliseconds.abs(), lessThan(50));
      });
    });
  });
}
