// Vendored from dart_cast 0.8.1 (MIT, (c) AbdelazizMahdy), modified for
// Navis (audio only, queue commands, resumeState, playback rate). See
// LICENSE-dart_cast in this folder.
import 'dart:convert';

import 'package:navis/src/features/casting/data/googlecast/cast_receiver_channel.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

/// One entry of a receiver queue as MEDIA_STATUS reports it.
class CastQueueItemInfo {
  const new({required this.itemId, this.customData, this.contentId});

  final int itemId;

  /// The item's `customData`, echoed back by the receiver (some strip it).
  final Map<String, dynamic>? customData;

  /// `media.contentId` of the item, the fallback for "is this ours".
  final String? contentId;
}

/// One media session of a MEDIA_STATUS message.
class MediaStatusInfo {
  const new({
    required this.mediaSessionId,
    required this.playerState,
    this.currentTime = 0,
    this.duration,
    this.idleReason,
    this.currentItemId,
    this.preloadedItemId,
    this.loadingItemId,
    this.contentId,
    this.items,
    this.playbackRate = 1,
    this.supportedMediaCommands = 0,
  });

  /// Receivers may mint a new id per item or after another sender's command;
  /// media commands use the latest one seen.
  final int mediaSessionId;

  /// IDLE, BUFFERING, PLAYING, PAUSED, LOADING (anything else verbatim).
  final String playerState;
  final double currentTime;

  /// Null for live streams.
  final double? duration;

  /// FINISHED, CANCELLED, INTERRUPTED or ERROR while IDLE.
  final String? idleReason;
  final int? currentItemId;
  final int? preloadedItemId;
  final int? loadingItemId;

  /// `media.contentId` of the current item, when the status carries `media`.
  final String? contentId;

  /// The whole queue; receivers send it after queue operations only.
  final List<CastQueueItemInfo>? items;
  final double playbackRate;

  /// CAF `supportedMediaCommands` bit mask (PLAYBACK_RATE is 8192).
  final int supportedMediaCommands;

  /// The receiver accepts SET_PLAYBACK_RATE (bit 8192); a receiver that
  /// reports no mask at all is given the benefit of the doubt.
  bool get canSetRate =>
      supportedMediaCommands == 0 || supportedMediaCommands & 8192 != 0;
}

/// A receiver-reported failure (media namespace or receiver namespace).
class CastError {
  const new({
    required this.type,
    this.requestId,
    this.itemId,
    this.detailedErrorCode,
    this.reason,
  });

  /// LOAD_FAILED, INVALID_REQUEST, LOAD_CANCELLED or LAUNCH_ERROR.
  final String type;
  final int? requestId;
  final int? itemId;
  final int? detailedErrorCode;

  /// `reason` of INVALID_REQUEST and LAUNCH_ERROR.
  final String? reason;
}

/// Builds and parses messages of the media namespace.
class CastMediaChannel {
  /// [ids] is required: every channel of one connection must share one
  /// instance, or their request ids collide.
  new({required this.ids});

  static const mediaNamespace = 'urn:x-cast:com.google.cast.media';

  final CastRequestIds ids;

  /// The latest `mediaSessionId` seen in any status; every command that
  /// names a session uses it. Set it from each parsed status.
  int? mediaSessionId;

  int get _session =>
      mediaSessionId ?? (throw StateError('No media session yet'));

  /// The Navis receiver's live now-playing message (custom namespace, no
  /// request id: the page never answers). [contentId] must equal the served id
  /// of the loaded item, or the receiver ignores it. Null fields are omitted.
  static String buildNowPlaying({
    required String contentId,
    String? title,
    String? artist,
    String? imageUrl,
  }) => jsonEncode({
    'v': 1,
    'type': 'NOW_PLAYING',
    'contentId': contentId,
    'title': ?title,
    'artist': ?artist,
    'imageUrl': ?imageUrl,
  });

  /// `MediaInformation` for one audio track (`MusicTrackMetadata`).
  static Map<String, dynamic> buildMediaInformation({
    required String contentId,
    required String contentType,
    String? title,
    String? artist,
    String? albumName,
    String? albumArtist,
    int? trackNumber,
    int? discNumber,
    String? releaseDate,
    String? imageUrl,
    double? duration,
    String streamType = 'BUFFERED',
  }) => {
    'contentId': contentId,
    'contentType': contentType,
    'streamType': streamType,
    'duration': ?duration,
    'metadata': {
      'metadataType': 3,
      'title': ?title,
      'artist': ?artist,
      'albumName': ?albumName,
      'albumArtist': ?albumArtist,
      'trackNumber': ?trackNumber,
      'discNumber': ?discNumber,
      'releaseDate': ?releaseDate,
      if (imageUrl != null)
        'images': [
          {'url': imageUrl},
        ],
    },
  };

  /// A queue item. `autoplay` takes effect when the item becomes current.
  static Map<String, dynamic> buildQueueItem({
    required Map<String, dynamic> media,
    bool autoplay = true,
    double? startTime,
    double? preloadTime,
    Map<String, dynamic>? customData,
  }) => {
    'media': media,
    'autoplay': autoplay,
    'startTime': ?startTime,
    'preloadTime': ?preloadTime,
    'customData': ?customData,
  };

  /// LOAD of one item. Omit [startPosition] for live content (live edge).
  String buildLoad({
    required Map<String, dynamic> media,
    bool autoplay = true,
    double? startPosition,
    Map<String, dynamic>? customData,
  }) => jsonEncode({
    'type': 'LOAD',
    'requestId': ids.next(),
    'media': media,
    'autoplay': autoplay,
    'currentTime': ?startPosition,
    'customData': ?customData,
  });

  /// QUEUE_LOAD. Autoplay is per item; a top-level `autoplay` is not sent.
  String buildQueueLoad({
    required List<Map<String, dynamic>> items,
    int startIndex = 0,
    double? currentTime,
  }) => jsonEncode({
    'type': 'QUEUE_LOAD',
    'requestId': ids.next(),
    'items': items,
    'startIndex': startIndex,
    // Always OFF: the deck owns looping (loop-one re-queues the current
    // track), so a receiver REPEAT_* would loop on top of it and replay a
    // stale two-item window once the phone leaves.
    'repeatMode': 'REPEAT_OFF',
    'currentTime': ?currentTime,
  });

  /// QUEUE_INSERT before [insertBefore], or at the end.
  String buildQueueInsert({
    required List<Map<String, dynamic>> items,
    int? insertBefore,
  }) => jsonEncode({
    'type': 'QUEUE_INSERT',
    'requestId': ids.next(),
    'mediaSessionId': _session,
    'items': items,
    'insertBefore': ?insertBefore,
  });

  String buildQueueRemove(List<int> itemIds) => jsonEncode({
    'type': 'QUEUE_REMOVE',
    'requestId': ids.next(),
    'mediaSessionId': _session,
    'itemIds': itemIds,
  });

  String buildQueueGetItems(List<int> itemIds) => jsonEncode({
    'type': 'QUEUE_GET_ITEMS',
    'requestId': ids.next(),
    'mediaSessionId': _session,
    'itemIds': itemIds,
  });

  /// QUEUE_UPDATE jumping [jump] items (1 = next, -1 = previous).
  String buildQueueJump(int jump) => jsonEncode({
    'type': 'QUEUE_UPDATE',
    'requestId': ids.next(),
    'mediaSessionId': _session,
    'jump': jump,
  });

  String buildPlay() => _simple('PLAY');

  String buildPause() => _simple('PAUSE');

  /// Stops the media, not the app.
  String buildStop() => _simple('STOP');

  String _simple(String type) => jsonEncode({
    'type': type,
    'mediaSessionId': _session,
    'requestId': ids.next(),
  });

  /// [resumeState] `PLAYBACK_START` or `PLAYBACK_PAUSE`: without it a receiver
  /// may pause on seek.
  ///
  /// Throws [ArgumentError] for a NaN or infinite [position].
  String buildSeek(double position, {String? resumeState}) {
    if (!position.isFinite) {
      throw ArgumentError.value(position, 'position', 'must be finite');
    }
    return jsonEncode({
      'type': 'SEEK',
      'mediaSessionId': _session,
      'currentTime': position,
      'resumeState': ?resumeState,
      'requestId': ids.next(),
    });
  }

  /// Clamped to 0.5-2.0. Pitch is never sent.
  String buildSetPlaybackRate(double rate) => jsonEncode({
    'type': 'SET_PLAYBACK_RATE',
    'mediaSessionId': _session,
    'playbackRate': RemoteRateControl.clamp(rate),
    'requestId': ids.next(),
  });

  /// With the latest session id when one is known (all sessions otherwise).
  String buildGetStatus() => jsonEncode({
    'type': 'GET_STATUS',
    'requestId': ids.next(),
    'mediaSessionId': ?mediaSessionId,
  });

  /// Every media session of a MEDIA_STATUS payload; entries without an integer
  /// `mediaSessionId` are dropped. Empty for anything else.
  static List<MediaStatusInfo> parseMediaStatuses(Map<String, dynamic> json) {
    final list = json['status'];
    if (list is! List) return const [];
    return [
      for (final entry in list)
        if (entry is Map && castInt(entry['mediaSessionId']) != null)
          _parseEntry(entry),
    ];
  }

  /// The session [mediaSessionId] when given (null when the status has none
  /// of that id: it may have flipped, see [parseMediaStatuses]), else the first.
  static MediaStatusInfo? parseMediaStatus(
    Map<String, dynamic> json, {
    int? mediaSessionId,
  }) {
    for (final s in parseMediaStatuses(json)) {
      if (mediaSessionId == null || s.mediaSessionId == mediaSessionId) {
        return s;
      }
    }
    return null;
  }

  /// The `items` of a QUEUE_GET_ITEMS reply (type `ITEMS`), null for any other
  /// message. Items without an integer `itemId` are dropped.
  static List<CastQueueItemInfo>? parseItems(Map<String, dynamic> json) =>
      json['type'] == 'ITEMS' ? _items(json['items']) : null;

  static List<CastQueueItemInfo> _items(Object? raw) => [
    if (raw is List)
      for (final item in raw)
        if (item is Map && castInt(item['itemId']) != null)
          CastQueueItemInfo(
            itemId: castInt(item['itemId'])!,
            customData: item['customData'] is Map
                ? Map<String, dynamic>.from(item['customData'] as Map)
                : null,
            contentId: item['media'] is Map
                ? castString((item['media'] as Map)['contentId'])
                : null,
          ),
  ];

  static MediaStatusInfo _parseEntry(Map<dynamic, dynamic> entry) {
    final media = entry['media'];
    final items = entry['items'];
    return MediaStatusInfo(
      mediaSessionId: castInt(entry['mediaSessionId'])!,
      playerState: castString(entry['playerState']) ?? 'UNKNOWN',
      currentTime: castDouble(entry['currentTime']) ?? 0,
      duration: media is Map ? castDouble(media['duration']) : null,
      idleReason: castString(entry['idleReason']),
      currentItemId: castInt(entry['currentItemId']),
      preloadedItemId: castInt(entry['preloadedItemId']),
      loadingItemId: castInt(entry['loadingItemId']),
      contentId: media is Map ? castString(media['contentId']) : null,
      items: items is List ? _items(items) : null,
      playbackRate: castDouble(entry['playbackRate']) ?? 1,
      supportedMediaCommands: castInt(entry['supportedMediaCommands']) ?? 0,
    );
  }

  /// LOAD_FAILED, INVALID_REQUEST, LOAD_CANCELLED and LAUNCH_ERROR payloads
  /// (either namespace); null for any other type.
  static CastError? parseError(Map<String, dynamic> json) {
    final type = json['type'];
    if (type is! String ||
        !const {
          'LOAD_FAILED',
          'INVALID_REQUEST',
          'LOAD_CANCELLED',
          'LAUNCH_ERROR',
        }.contains(type)) {
      return null;
    }
    return CastError(
      type: type,
      requestId: castInt(json['requestId']),
      itemId: castInt(json['itemId']),
      detailedErrorCode: castInt(json['detailedErrorCode']),
      reason: castString(json['reason']),
    );
  }
}
