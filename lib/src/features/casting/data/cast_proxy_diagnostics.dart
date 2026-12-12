import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';

/// Registers the current and next queue entries (and the cover, when its cache
/// file exists) on [session] and returns their URLs, or why one is unsupported.
Future<Map<String, Object?>> registerCastProxyQueue(
  CastMediaSession session, {
  required IndexedAudioSource current,
  IndexedAudioSource? next,
  MediaItem? currentItem,
}) async {
  Future<Map<String, Object?>> entry(IndexedAudioSource source) async =>
      switch (await session.registerQueueSource(source)) {
        CastSourceRegistered(:final url) => {'url': url.toString()},
        CastSourceUnsupported(:final reason) => {'unsupported': reason},
      };
  final art = currentItem?.extras?['artCacheFile'];
  final artFile = art is String && art.isNotEmpty ? File(art) : null;
  return {
    'current': await entry(current),
    'next': next == null ? null : await entry(next),
    // ignore: avoid_slow_async_io, a diagnostics route, off the UI path.
    'artUrl': artFile != null && await artFile.exists()
        ? session.registerArt(artFile).toString()
        : null,
  };
}

/// The `GET /v1/cast/proxy` body.
Map<String, Object?> castProxyStatusJson(CastMediaServerHost host) {
  final session = host.session;
  if (session == null) return {'open': false};
  final stats = session.stats;
  return {
    'open': true,
    'address': session.address.address,
    'port': session.port,
    'kindCounts': stats.kindCounts,
    'requests': stats.requests,
    'ranged': stats.ranged,
    'head': stats.head,
    'notFound': stats.notFound,
    'bytes': stats.bytes,
    'upstreamRequests': stats.upstreamRequests,
    'upstreamFailures': stats.upstreamFailures,
    'wrongPeerDrops': stats.wrongPeerDrops,
    'revocations': stats.revocations,
    'keepAlive': host.keepAliveHeld,
    'wifiLock': host.wifiLockHeld,
  };
}

/// The `/v1/cast/*` body: session, devices and, over UPnP, the transport
/// counters (null with the fake controller or when idle) and the recent
/// notices. No URLs, no keys.
Map<String, Object?> castStateJson(CastController controller) {
  final session = controller.session;
  final caps = session.capabilities;
  final group = session.device?.group;
  return {
    'session': {
      'status': session.status.name,
      'deviceId': session.device?.id,
      'streamMode': session.streamMode?.name,
      'volume': session.volume,
      'group': group == null
          ? null
          : {
              'id': group.id,
              'coordinatorId': group.coordinatorId,
              'members': [
                for (final m in session.members)
                  {
                    'id': m.deviceId,
                    'volume': m.volume,
                    'fixed': m.fixedVolume,
                  },
              ],
            },
      'capabilities': {
        'seek': caps.seek,
        'gapless': caps.gapless,
        'volume': caps.volume,
        'crossfade': caps.crossfade,
        'replayGain': caps.replayGain,
        'eq': caps.eq,
        'speed': caps.speed,
        'groups': caps.groups,
        'memberVolume': caps.memberVolume,
        'rendered': caps.rendered,
        'applyNow': caps.applyNow,
        'renderable': caps.renderable,
      },
    },
    'scanning': controller.discovery.scanning,
    'block': controller.discovery.block.name,
    'devices': [
      for (final d in controller.discovery.devices)
        {
          'id': d.id,
          'name': d.name,
          'kind': d.kind.name,
          'manual': d.manual,
          'alt': d.alt == null
              ? null
              : {
                  'id': d.alt!.id,
                  'name': d.alt!.name,
                  'kind': d.alt!.kind.name,
                },
          'group': d.group == null
              ? null
              : {
                  'coordinatorId': d.group!.coordinatorId,
                  'memberIds': d.group!.memberIds,
                },
          'issue': d.issue?.name,
        },
    ],
    'transport': controller is UpnpCastController
        ? controller.diagnostics
        : null,
    'notices': controller is UpnpCastController
        ? controller.debugNotices
        : const <String>[],
  };
}
