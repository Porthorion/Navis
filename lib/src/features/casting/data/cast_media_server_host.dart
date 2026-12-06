import 'dart:async';
import 'dart:io';

import 'package:navis/src/features/casting/data/cast_media_server.dart';

/// [CastMediaServerHost.open] was overtaken by [CastMediaServerHost.close] or
/// another open while binding; its session was closed.
class CastSessionCancelled implements Exception {
  const new();
}

/// Where B4 attaches the Wi-Fi lock: called when a session opens and, exactly
/// once for it, when it ends for any reason. The default does nothing.
class CastSessionKeepAlive {
  const new();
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
    this._open = CastMediaServer.openSession,
  });

  final CastSessionKeepAlive _keepAlive;
  final Future<InternetAddress> Function(InternetAddress renderer, int port)
  _routeTo;
  final Future<CastMediaSession> Function({
    required InternetAddress renderer,
    required int rendererPort,
    InternetAddress? advertiseHost,
  })
  _open;

  CastMediaSession? _session;
  InternetAddress? _renderer;
  int _rendererPort = 0;
  // Bumped by every open and close: an open that finds it moved was overtaken.
  int _generation = 0;

  /// The open session, or null.
  CastMediaSession? get session => _session;

  /// Whether the keep-alive hook is held (a session is open).
  bool get keepAliveHeld => _session != null;

  /// Opens a session to [renderer], closing the previous one first. Throws
  /// [CastServerException], or [CastSessionCancelled] when [close] or
  /// another open overtook this one while it was binding.
  Future<CastMediaSession> open({
    required InternetAddress renderer,
    required int rendererPort,
    InternetAddress? advertiseHost,
  }) async {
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
    _keepAlive.onSessionOpened();
    unawaited(
      session.ended.then((_) {
        if (identical(_session, session)) _session = null;
        _keepAlive.onSessionClosed();
      }),
    );
    return session;
  }

  /// Closes the open session and cancels one that is still opening.
  Future<void> close() {
    _generation++;
    return _closeCurrent();
  }

  Future<void> _closeCurrent() async => await _session?.close();

  /// The network changed: keep the session only while the route to the
  /// renderer still leaves through the address it listens on.
  Future<void> onConnectivityChanged() async {
    final session = _session;
    final renderer = _renderer;
    if (session == null || renderer == null) return;
    InternetAddress? local;
    try {
      local = await _routeTo(renderer, _rendererPort);
    } on Object {
      // Unreachable now: the session is lost like any other route change.
    }
    if (!identical(_session, session)) return;
    if (local?.address == session.address.address) return;
    await session.close(CastMediaSessionEnd.sessionLost);
  }
}
