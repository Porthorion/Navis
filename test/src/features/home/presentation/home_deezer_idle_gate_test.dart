import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/home/presentation/home_deezer_providers.dart';

class _Running extends Notifier<bool> {
  @override
  bool build() => false;

  set value(bool running) => state = running;
}

final _running = NotifierProvider<_Running, bool>(_Running.new);

const _delay = Duration(seconds: 3);

/// Runs [body] under fake time with a gate whose sync signal is [_running].
/// [elapse] advances the clock; [done] says whether the gate has completed.
void _gate(
  Duration delay,
  void Function(
    FakeAsync async,
    ProviderContainer container,
    bool Function() done,
  )
  body, {
  bool runningAtStart = false,
}) {
  fakeAsync((async) {
    final container = ProviderContainer(
      overrides: [
        homeDeezerStartupDelayProvider.overrideWithValue(delay),
        homeDeezerSyncRunningProvider.overrideWith(
          (ref) =>
              () => ref.read(_running),
        ),
      ],
    );
    container.read(_running.notifier).value = runningAtStart;
    var done = false;
    container.listen(homeDeezerIdleProvider, (_, next) {
      if (next is AsyncData) done = true;
    });
    container.read(homeDeezerIdleProvider);
    try {
      body(async, container, () => done);
    } finally {
      container.dispose();
    }
  });
}

void _setRunning(ProviderContainer c, bool v) =>
    c.read(_running.notifier).value = v;

void main() {
  test('a sync that starts after Home built holds the gate for the whole '
      'sync plus the delay', () {
    _gate(_delay, (async, c, done) {
      async.elapse(const Duration(seconds: 1));
      _setRunning(c, true);
      async.elapse(const Duration(seconds: 59, milliseconds: 900));
      expect(done(), isFalse);
      _setRunning(c, false);
      async.elapse(const Duration(milliseconds: 2900));
      expect(done(), isFalse);
      async.elapse(const Duration(milliseconds: 600));
      expect(done(), isTrue);
    });
  });

  test('a short not-running blip inside a sync does not open the gate', () {
    _gate(_delay, (async, c, done) {
      _setRunning(c, true);
      async.elapse(const Duration(seconds: 30));
      _setRunning(c, false);
      async.elapse(const Duration(milliseconds: 300));
      _setRunning(c, true);
      async.elapse(const Duration(seconds: 30));
      expect(done(), isFalse);
      _setRunning(c, false);
      async.elapse(const Duration(milliseconds: 2900));
      expect(done(), isFalse);
      async.elapse(const Duration(milliseconds: 600));
      expect(done(), isTrue);
    });
  });

  test('a sync restarting during the startup delay waits a full delay '
      'after the second sync', () {
    _gate(_delay, runningAtStart: true, (async, c, done) {
      async.elapse(const Duration(seconds: 2));
      _setRunning(c, false);
      async.elapse(const Duration(seconds: 1));
      _setRunning(c, true);
      async.elapse(const Duration(seconds: 5));
      expect(done(), isFalse);
      _setRunning(c, false);
      async.elapse(const Duration(milliseconds: 2900));
      expect(done(), isFalse);
      async.elapse(const Duration(milliseconds: 600));
      expect(done(), isTrue);
    });
  });

  test('without a sync the gate opens after the startup delay', () {
    _gate(_delay, (async, c, done) {
      async.elapse(const Duration(milliseconds: 2900));
      expect(done(), isFalse);
      async.elapse(const Duration(milliseconds: 200));
      expect(done(), isTrue);
    });
  });

  test('without a sync and a zero delay the gate opens at once', () {
    _gate(Duration.zero, (async, c, done) {
      async.flushMicrotasks();
      expect(done(), isTrue);
    });
  });
}
