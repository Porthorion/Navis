// Vendored from dart_cast 0.8.1 (MIT, (c) AbdelazizMahdy), modified for
// Navis. See LICENSE-dart_cast in this folder.
import 'dart:convert';

/// Hands out the `requestId`s of one connection. Receiver and media channels
/// share it, so a reply map keyed by id never sees a collision.
class CastRequestIds {
  int _last = 0;

  /// The id of the most recent request built: read it right after a builder
  /// call to key the pending reply.
  int get last => _last;

  int next() => ++_last;
}

// Parsers face the network: a wrong-typed field reads as absent, never throws.
String? castString(Object? v) => v is String ? v : null;
// Non-finite numbers (`1e999` parses to Infinity) read as absent.
double? castDouble(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
int? castInt(Object? v) => v is num && v.isFinite ? v.toInt() : null;

/// One running receiver application of a RECEIVER_STATUS.
class CastApp {
  const new({
    required this.appId,
    required this.sessionId,
    required this.transportId,
    this.isIdleScreen = false,
    this.namespaces = const {},
  });

  /// The receiver's idle screen (e.g. Backdrop), not a user-launched app.
  final bool isIdleScreen;

  final String appId;
  final String sessionId;

  /// The destination of media commands and of the virtual connection.
  final String transportId;

  /// The namespaces the running app registered (a custom receiver lists its
  /// own once its page has started).
  final Set<String> namespaces;
}

/// The receiver's volume (device volume; `controlType` `fixed` means the
/// level cannot be changed).
class CastVolume {
  const new({
    required this.level,
    required this.muted,
    this.controlType,
    this.stepInterval,
  });

  final double level;
  final bool muted;
  final String? controlType;

  /// A 0-1 fraction of the full range.
  final double? stepInterval;
}

class ReceiverStatusInfo {
  const new({required this.applications, this.volume});

  /// Applications with all three ids; others are dropped.
  final List<CastApp> applications;
  final CastVolume? volume;

  CastApp? app(String appId) {
    for (final a in applications) {
      if (a.appId == appId) return a;
    }
    return null;
  }
}

/// Builds and parses messages of the connection, heartbeat and receiver
/// namespaces.
class CastReceiverChannel {
  /// [ids] is required: every channel of one connection must share one
  /// instance, or their request ids collide.
  const new({required this.ids});

  static const connectionNamespace = 'urn:x-cast:com.google.cast.tp.connection';
  static const heartbeatNamespace = 'urn:x-cast:com.google.cast.tp.heartbeat';
  static const receiverNamespace = 'urn:x-cast:com.google.cast.receiver';

  /// Default Media Receiver app ID.
  static const defaultMediaReceiverAppId = 'CC1AD845';

  /// The Navis receiver's custom message namespace.
  static const navisNamespace = 'urn:x-cast:com.porthorion.navis';

  final CastRequestIds ids;

  static String buildConnect() =>
      jsonEncode({'type': 'CONNECT', 'origin': <String, dynamic>{}});

  static String buildClose() => jsonEncode({'type': 'CLOSE'});

  static String buildPing() => jsonEncode({'type': 'PING'});

  static String buildPong() => jsonEncode({'type': 'PONG'});

  String buildLaunch([String appId = defaultMediaReceiverAppId]) =>
      jsonEncode({'type': 'LAUNCH', 'appId': appId, 'requestId': ids.next()});

  String buildGetStatus() =>
      jsonEncode({'type': 'GET_STATUS', 'requestId': ids.next()});

  String buildStop(String sessionId) => jsonEncode({
    'type': 'STOP',
    'sessionId': sessionId,
    'requestId': ids.next(),
  });

  /// Throws [ArgumentError] when neither [level] nor [muted] is given.
  String buildSetVolume({double? level, bool? muted}) {
    if (level == null && muted == null) {
      throw ArgumentError('SET_VOLUME needs a level or muted');
    }
    return jsonEncode({
      'type': 'SET_VOLUME',
      'volume': {
        if (level != null) 'level': clampVolumeLevel(level),
        'muted': ?muted,
      },
      'requestId': ids.next(),
    });
  }

  /// Parses a RECEIVER_STATUS payload; null when it carries no `status`. A
  /// status without `applications` means nothing runs (empty list). It is also
  /// broadcast unprompted (requestId 0), so look the app up by id.
  static ReceiverStatusInfo? parseReceiverStatus(Map<String, dynamic> json) {
    final status = json['status'];
    if (status is! Map) return null;
    final apps = status['applications'];
    final volume = status['volume'];
    return ReceiverStatusInfo(
      applications: [
        if (apps is List)
          for (final app in apps)
            if (app is Map &&
                app['appId'] is String &&
                app['sessionId'] is String &&
                app['transportId'] is String)
              CastApp(
                appId: app['appId'] as String,
                sessionId: app['sessionId'] as String,
                transportId: app['transportId'] as String,
                isIdleScreen: app['isIdleScreen'] == true,
                namespaces: {
                  if (app['namespaces'] case final List<Object?> list)
                    for (final n in list)
                      if (n is Map && n['name'] is String) n['name'] as String,
                },
              ),
      ],
      volume: switch (volume) {
        {'level': final num level} when level.isFinite => CastVolume(
          level: level.toDouble(),
          muted: volume['muted'] == true,
          controlType: castString(volume['controlType']),
          stepInterval: castDouble(volume['stepInterval']),
        ),
        _ => null,
      },
    );
  }

  /// Clamps a volume level to 0-1; NaN becomes 0.
  static double clampVolumeLevel(double level) =>
      level.isNaN ? 0.0 : level.clamp(0.0, 1.0);
}
