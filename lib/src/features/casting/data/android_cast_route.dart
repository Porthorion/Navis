import 'dart:async';

import 'package:flutter/services.dart';
import 'package:navis/src/utils/app_logger.dart';

/// What the system output switcher shows for a cast: the renderer's name and
/// the volume (0..100).
typedef CastRouteState = ({String name, int volume});

/// Android 11+: publishes the active cast as a system media route, so the
/// output chip reads the renderer's name. The native side
/// (a MediaRoute2ProviderService) creates, updates and releases the route
/// from [update]; the system's own volume slider and its Stop button come back
/// as [onSet] and [onReleased]. Calls run one after another, repeats are
/// dropped, and a missing native handler or a platform error never throws
/// (the chip then keeps its generic label).
class AndroidCastRoute {
  new() {
    channel.setMethodCallHandler(_onCall);
  }

  static const channel = MethodChannel('com.navis.app/cast_route');

  /// The system slider moved (volume 0..100).
  void Function(int volume)? onSet;

  /// The user stopped the cast in the system output dialog.
  void Function()? onReleased;

  CastRouteState? _last;

  /// False when [_last] may not match what native holds (a failed call, or
  /// native released the route), so the next update is always sent.
  bool _known = true;
  Future<void> _tail = Future<void>.value();

  /// Completes once every call made so far has finished.
  Future<void> get settled => _tail;

  /// Shows [state] (null removes the route). Repeats are dropped.
  void update(CastRouteState? state) {
    if (_known && state == _last) return;
    _last = state;
    _known = true;
    _invoke(
      state == null ? 'clear' : 'update',
      state == null ? null : {'name': state.name, 'volume': state.volume},
      state,
    );
  }

  void dispose() => channel.setMethodCallHandler(null);

  void _invoke(String method, Object? args, CastRouteState? sent) {
    // A failed call is not remembered as delivered, unless a newer state
    // has been sent since.
    void forget() {
      if (_last == sent) _known = false;
    }

    _tail = _tail.then((_) async {
      try {
        await channel.invokeMethod<void>(method, args);
      } on PlatformException catch (error) {
        forget();
        AppLogger.debug('Cast route $method failed: $error');
      } on MissingPluginException catch (error) {
        forget();
        AppLogger.debug('Cast route $method unavailable: $error');
      } on Object catch (error) {
        // Never let one unexpected error break the _tail chain.
        AppLogger.debug('Cast route $method failed unexpectedly: $error');
      }
    });
  }

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'setVolume':
        onSet?.call(call.arguments as int);
      case 'released':
        // The native route is gone, and an in-flight update may have
        // re-created one: the next update, even a clear, is always sent.
        _known = false;
        onReleased?.call();
      default:
        throw MissingPluginException(call.method);
    }
  }
}
