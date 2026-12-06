import 'dart:async';
import 'dart:io';

import 'package:navis/src/features/casting/data/cast_media_server.dart';

/// [CastMediaServerHost.open] was overtaken by [CastMediaServerHost.close] or
/// another open while binding; its session was closed.
class CastSessionCancelled implements Exception {
  const new();
}

/// [CastMediaServerHost.open] was refused: no account is signed in.
class CastSignedOut implements Exception {
  const new();
}

/// Called when a session opens and, exactly once for it, when it ends for any
/// reason (or the host gives up waiting for its close). The default does
/// nothing; `CastWifiLockKeepAlive` holds the Android Wi-Fi lock.
class CastSessionKeepAlive {
  const new();

  /// Whether a Wi-Fi lock is currently held for the session.
  bool get wifiLockHeld => false;
  void onSessionOpened() {}
  void onSessionClosed() {}
}

/// Owns at most one open [CastMediaSession]: a new one closes the old, and it
/// is closed by [close] (server switch, sign-out) or when the route to the
/// renderer changes ([onConnectivityChanged]).
class CastMediaServerHost {
  new({
    required this._keepAlive,
    required this._routeTo,
    required this._isSignedIn,
    this._closeTimeout = const Duration(seconds: 5),
    this._open = CastMediaServer.openSession,
  });

  final CastSessionKeepAlive _keepAlive;
  final Future<InternetAddress> Function(InternetAddress renderer, int port)
  _routeTo;
  final bool Function() _isSignedIn;
  final Duration _closeTimeout;
  final Future<CastMediaSession> Function({
    required InternetAddress renderer,
    required int rendererPort,
    InternetAddress? advertiseHost,
  })
  _open;

  CastMediaSession? _session;
  // Releases the keep-alive of [_session]; idempotent, so the close timeout and
  // `ended` can both call it.
  void Function()? _release;
  InternetAddress? _renderer;
  int _rendererPort = 0;
  // Bumped by every open and close: an open that finds it moved was overtaken.
  int _generation = 0;

  /// The open session, or null.
  CastMediaSession? get session => _session;

  /// Whether the keep-alive hook is held (a session is open).
  bool get keepAliveHeld => _session != null;

  /// Whether the keep-alive reports its Wi-Fi lock held.
  bool get wifiLockHeld => _keepAlive.wifiLockHeld;

  /// Opens a session to [renderer], closing the previous one first. Throws
  /// [CastServerException], or [CastSessionCancelled] when [close] or
  /// another open overtook this one while it was binding, or [CastSignedOut]
  /// when no account is signed in.
  Future<CastMediaSession> open({
    required InternetAddress renderer,
    required int rendererPort,
    InternetAddress? advertiseHost,
  }) async {
    if (!_isSignedIn()) throw const CastSignedOut();
    final generation = ++_generation;
    await _closeCurrent();
    // Overtaken while closing the old session: do not bind at all.
    if (generation != _generation) throw const CastSessionCancelled();
    final session = await _open(
      renderer: renderer,
      rendererPort: rendererPort,
      advertiseHost: advertiseHost,
    );
    if (generation != _generation) {
      await session.close();
      throw const CastSessionCancelled();
    }
    _session = session;
    _renderer = renderer;
    _rendererPort = rendererPort;
    var released = false;
    void release() {
      if (released) return;
      released = true;
      _keepAlive.onSessionClosed();
    }

    _release = release;
    _keepAlive.onSessionOpened();
    unawaited(
      session.ended.then((_) {
        if (identical(_session, session)) {
          _session = null;
          _release = null;
        }
        release();
      }),
    );
    return session;
  }

  /// Closes the open session and cancels one that is still opening.
  Future<void> close() {
    _generation++;
    return _closeCurrent();
  }

  /// Waits at most [_closeTimeout] for the old session: past it the reference
  /// is dropped and the keep-alive released, so the next open is not blocked.
  Future<void> _closeCurrent() async {
    final session = _session;
    if (session == null) return;
    final release = _release;
    try {
      await session.close().timeout(_closeTimeout);
    } on TimeoutException {
      if (identical(_session, session)) {
        _session = null;
        _release = null;
      }
      release?.call();
    }
  }

  /// The network changed: the session ends only when the route to the
  /// renderer now leaves through another address, or no private LAN address
  /// is left to bind (`publicBindAddress`). A probe that times out or is
  /// refused says nothing about the route: the session stays and the
  /// transport's three-failed-calls rule decides.
  Future<void> onConnectivityChanged() async {
    final session = _session;
    final renderer = _renderer;
    if (session == null || renderer == null) return;
    InternetAddress? local;
    try {
      local = await _routeTo(renderer, _rendererPort);
    } on CastServerException {
      // No private address routes to it any more: lost like a route change.
    } on Object {
      return;
    }
    if (!identical(_session, session)) return;
    if (local != null && local.address == session.address.address) return;
    await session.close(CastMediaSessionEnd.sessionLost);
  }
}
