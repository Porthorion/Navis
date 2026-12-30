import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/providers/app_providers.dart';

class _Cast extends FakeCastController {
  new(this.onDisconnect);

  final Future<void> Function(bool signOut) onDisconnect;

  @override
  Future<void> disconnect({bool signOut = false}) => onDisconnect(signOut);
}

void main() {
  late List<String> calls;
  var built = 0;

  setUp(() {
    calls = [];
    built = 0;
  });

  ProviderContainer container(
    Future<void> Function(bool signOut) disconnect, {
    Future<void> Function()? save,
  }) {
    final container = ProviderContainer(
      overrides: [
        savePlaybackNowProvider.overrideWithValue(
          save ?? () async => calls.add('save'),
        ),
        castControllerProvider.overrideWith((ref) {
          built++;
          final cast = _Cast(disconnect);
          ref.onDispose(cast.dispose);
          return cast;
        }),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  /// Runs the exit step on a fake clock; true once it has returned.
  bool Function() start(FakeAsync async, ProviderContainer container) {
    var done = false;
    unawaited(container.read(beforeExitProvider)().then((_) => done = true));
    async.flushMicrotasks();
    return () => done;
  }

  test('saves first, then ends the session Stop first', () async {
    final saving = Completer<void>();
    final subject = container(
      (signOut) async => calls.add('disconnect signOut: $signOut'),
      save: () => saving.future,
    )..read(castControllerProvider);

    final done = subject.read(beforeExitProvider)();
    await pumpEventQueue();
    expect(calls, isEmpty, reason: 'the save reads the casting position');

    saving.complete();
    await done;
    expect(calls, ['disconnect signOut: true']);
  });

  test('a cast controller nobody built stays unbuilt', () async {
    final subject = container((_) async => calls.add('disconnect'));

    await subject.read(beforeExitProvider)();

    expect(calls, ['save']);
    expect(built, 0);
  });

  test('a session with nothing to end adds no wait', () {
    fakeAsync((async) {
      final subject = container((_) async {})..read(castControllerProvider);

      expect(start(async, subject)(), isTrue);
    });
  });

  test('a renderer that never answers holds the exit two seconds', () {
    fakeAsync((async) {
      final subject = container((_) => Completer<void>().future)
        ..read(castControllerProvider);
      final done = start(async, subject);

      async.elapse(const Duration(milliseconds: 1999));
      expect(done(), isFalse);
      async.elapse(const Duration(milliseconds: 1));
      expect(done(), isTrue);
    });
  });

  test('a second exit request joins the running one', () {
    fakeAsync((async) {
      var disconnects = 0;
      final subject = container((_) {
        disconnects++;
        return Completer<void>().future;
      })..read(castControllerProvider);
      final first = start(async, subject);
      async.elapse(const Duration(milliseconds: 1500));
      final second = start(async, subject);

      async.elapse(const Duration(milliseconds: 500));
      expect(first(), isTrue);
      expect(second(), isTrue, reason: 'one cap for both');
      expect(calls, ['save']);
      expect(disconnects, 1);
    });
  });

  // macOS: a window close runs the step, then terminate asks again.
  test('after the cap, a hand-back still running is not waited for again', () {
    fakeAsync((async) {
      var disconnects = 0;
      final handBack = Completer<void>();
      final subject = container((_) {
        disconnects++;
        return handBack.future;
      })..read(castControllerProvider);
      start(async, subject);
      async.elapse(const Duration(seconds: 2));

      expect(start(async, subject)(), isTrue);
      expect(calls, ['save', 'save']);
      expect(disconnects, 1);

      // It ended: an exit tried again later runs the whole step anew.
      handBack.complete();
      async.flushMicrotasks();
      expect(start(async, subject)(), isTrue);
      expect(disconnects, 2);
    });
  });

  test('called after its container is gone, it completes quietly', () async {
    final subject = container((_) async => calls.add('disconnect'));
    final exit = subject.read(beforeExitProvider);
    subject.dispose();

    await expectLater(exit(), completes);
    expect(calls, isEmpty);
  });

  for (final (name, disconnect) in [
    ('throws', (bool _) => throw StateError('no speaker')),
    ('fails later', (bool _) => Future<void>.error(StateError('no speaker'))),
  ]) {
    test('a hand-back that $name still lets the app exit', () async {
      final subject = container(disconnect)..read(castControllerProvider);

      await expectLater(subject.read(beforeExitProvider)(), completes);
    });
  }

  group('writes still waiting on their debounce', () {
    test('run beside the playback save and are awaited', () async {
      final playback = Completer<void>();
      final write = Completer<void>();
      var started = false;
      var done = false;
      final subject = container((_) async {}, save: () => playback.future);
      subject.read(pendingSavesProvider)['setting'] = () {
        started = true;
        return write.future;
      };

      final exit = subject.read(beforeExitProvider)().then((_) => done = true);
      await pumpEventQueue();
      expect(started, isTrue, reason: 'not after the playback save');
      playback.complete();
      await pumpEventQueue();
      expect(done, isFalse);
      write.complete();
      await exit;
    });

    test('one that throws or hangs does not stop the exit', () {
      fakeAsync((async) {
        final subject = container((_) async => calls.add('disconnect'))
          ..read(castControllerProvider);
        subject.read(pendingSavesProvider).addAll({
          'throws': () => throw StateError('disk'),
          'fails': () => Future<void>.error(StateError('disk')),
          'hangs': () => Completer<void>().future,
          'works': () async => calls.add('write'),
        });
        final done = start(async, subject);

        expect(calls, ['write', 'save']);
        async.elapse(const Duration(milliseconds: 1999));
        expect(done(), isFalse);
        async.elapse(const Duration(milliseconds: 1));
        expect(done(), isTrue);
        expect(calls, ['write', 'save', 'disconnect']);
      });
    });
  });
}
