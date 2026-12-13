import 'dart:async';

import 'package:navis/src/features/player/data/remote_transport.dart';

/// A scriptable [RemoteTransport]: records every call, tracks what the
/// "renderer" holds as current and next, and can hang all calls.
class FakeRemoteTransport implements RemoteTransport {
  final _events = StreamController<RemoteTransportEvent>.broadcast();

  /// Call names in order: `load`, `setNext`, `play`, `pause`, `seek`, `stop`,
  /// `setVolume`, `dispose`.
  final calls = <String>[];
  final loads =
      <
        ({RemoteEntry current, RemoteEntry? next, Duration position, bool play})
      >[];
  final setNexts = <RemoteEntry?>[];
  final seeks = <Duration>[];

  RemoteEntry? current;
  RemoteEntry? next;

  /// While true every call starts but never completes.
  bool hung = false;

  /// Runs inside every `setNext`, before it completes.
  void Function(RemoteEntry? next)? onSetNext;

  /// The next call throws this once.
  Object? failNext;

  void emit(RemoteTransportEvent event) => _events.add(event);

  Future<void> _call(String name) {
    calls.add(name);
    if (hung) return Completer<void>().future;
    final error = failNext;
    if (error != null) {
      failNext = null;
      return Future<void>.error(error);
    }
    return Future<void>.value();
  }

  @override
  Stream<RemoteTransportEvent> get events => _events.stream;

  @override
  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) {
    loads.add((current: current, next: next, position: position, play: play));
    this.current = current;
    this.next = next;
    return _call('load');
  }

  @override
  Future<void> setNext(RemoteEntry? next) {
    setNexts.add(next);
    this.next = next;
    onSetNext?.call(next);
    return _call('setNext');
  }

  @override
  Future<void> play() => _call('play');

  @override
  Future<void> pause() => _call('pause');

  @override
  Future<void> seek(Duration position) {
    seeks.add(position);
    return _call('seek');
  }

  @override
  Future<void> stop() => _call('stop');

  @override
  Future<void> resume() => _call('resume');

  @override
  Future<void> setVolume(double volume) => _call('setVolume');

  @override
  Future<void> dispose() => _call('dispose');
}

/// A [FakeRemoteTransport] that can also change its rate (Cast).
class FakeRateTransport extends FakeRemoteTransport
    implements RemoteRateControl {
  final rates = <double>[];

  @override
  Future<void> setSpeed(double speed) {
    rates.add(speed);
    return _call('setSpeed');
  }
}
