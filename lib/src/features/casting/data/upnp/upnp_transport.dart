import 'dart:async';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/upnp/gena_subscriber.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:upnp_client/upnp_client.dart' show ProtocolInfo;

typedef UpnpPresentation = ({Uri url, String didl});
typedef UpnpPresenter = Future<UpnpPresentation> Function(RemoteEntry entry);

UpnpPresenter proxyPresenter(
  CastMediaSession session, {
  required List<ProtocolInfo> sink,
  bool plainProtocolInfo = false,
}) => throw UnimplementedError();

RemoteMedia proxyRemoteSourceMapper(AudioSource source) =>
    throw UnimplementedError();

class UpnpTransport implements RemoteTransport {
  new({
    required this._client,
    required this._present,
    required this._unregister,
    this._gena,
    this.gapless = true,
    this.supportsSetNext,
    this.flags = const {},
    this.persistSupportsSetNext,
    this.clock,
    @visibleForTesting this.timer = Timer.new,
  });

  final RendererClient _client;
  final UpnpPresenter _present;
  final void Function(Uri) _unregister;
  final GenaSubscriber? _gena;
  final bool gapless;
  final bool? supportsSetNext;
  final Set<String> flags;
  final FutureOr<void> Function(bool supported)? persistSupportsSetNext;
  final Duration Function()? clock;
  final Timer Function(Duration, void Function()) timer;

  @override
  Stream<RemoteTransportEvent> get events => throw UnimplementedError();
  @override
  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) => throw UnimplementedError();
  @override
  Future<void> setNext(RemoteEntry? next) => throw UnimplementedError();
  @override
  Future<void> play() => throw UnimplementedError();
  @override
  Future<void> pause() => throw UnimplementedError();
  @override
  Future<void> seek(Duration position) => throw UnimplementedError();
  @override
  Future<void> stop() => throw UnimplementedError();
  @override
  Future<void> setVolume(double volume) => throw UnimplementedError();
  @override
  Future<void> dispose() => throw UnimplementedError();
}
