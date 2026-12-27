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

  for (final (name, disconnect) in [
    ('throws', (bool _) => throw StateError('no speaker')),
    ('fails later', (bool _) => Future<void>.error(StateError('no speaker'))),
  ]) {
    test('a hand-back that $name still lets the app exit', () async {
      final subject = container(disconnect)..read(castControllerProvider);

      await expectLater(subject.read(beforeExitProvider)(), completes);
    });
  }
}
