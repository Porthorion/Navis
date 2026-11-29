import 'dart:convert';

/// What a Subsonic server says about itself in every `subsonic-response`
/// envelope, authenticated or not. A second (LAN) address receives credentials
/// only when its envelope equals the one the primary address gave.
///
/// A server that names neither [type] nor [serverVersion] (Octo-Fiesta answers
/// the anonymous ping with a bare 401 envelope) is identified by the envelope
/// [version] and [error] ("code:message") it gives instead. Both stay null for
/// servers that do name themselves. This is an accidental-collision guard that
/// tells software families apart, not proof against a deliberate spoofer.
typedef ServerFingerprint = ({
  String? type,
  String? serverVersion,
  bool openSubsonic,
  String? version,
  String? error,
});

const _fingerprintKey = 'serverFingerprint';
const _maxErrorMessage = 200;

ServerFingerprint serverFingerprintFromEnvelope(Map<Object?, Object?> json) {
  // An empty name names nothing.
  final type = _nonEmpty(json['type']);
  final serverVersion = _nonEmpty(json['serverVersion']);
  final named = type != null || serverVersion != null;
  final version = json['version'];
  return (
    type: type,
    serverVersion: serverVersion,
    openSubsonic: json['openSubsonic'] == true,
    version: !named && version is String && version.isNotEmpty ? version : null,
    error: named ? null : _foldError(json['error']),
  );
}

String? _nonEmpty(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

/// "code:message" of an envelope `error` map, compared exactly; null when the
/// code or message is unusable (no message, empty, over [_maxErrorMessage]).
String? _foldError(Object? error) {
  if (error is! Map) return null;
  final raw = error['code'];
  final code = raw is double && raw.isFinite && raw == raw.truncate()
      ? raw.toInt()
      : raw;
  final message = error['message'];
  if ((code is! int && code is! String) ||
      '$code'.isEmpty ||
      '$code'.contains(':') ||
      message is! String ||
      message.isEmpty ||
      message.length > _maxErrorMessage) {
    return null;
  }
  return '$code:$message';
}

/// A server that names neither type nor version, and gives no envelope
/// version with an error, proves nothing about who answered, so it cannot
/// vouch for a second address.
bool canIdentifyServer(ServerFingerprint fingerprint) =>
    fingerprint.type != null ||
    fingerprint.serverVersion != null ||
    (fingerprint.version != null && fingerprint.error != null);

/// The fingerprint kept in the `capabilities` JSON of the server row, or null
/// when absent, unreadable or too empty to identify anything.
ServerFingerprint? storedServerFingerprint(String? capabilitiesJson) {
  if (capabilitiesJson == null || capabilitiesJson.trim().isEmpty) return null;
  try {
    final root = jsonDecode(capabilitiesJson);
    final stored = root is Map ? root[_fingerprintKey] : null;
    if (stored is! Map) return null;
    final fingerprint = serverFingerprintFromEnvelope(stored);
    return canIdentifyServer(fingerprint) ? fingerprint : null;
  } on FormatException {
    return null;
  }
}

/// [capabilitiesJson] with [fingerprint] set; every other key is kept.
String withStoredServerFingerprint(
  String? capabilitiesJson,
  ServerFingerprint fingerprint,
) {
  var root = <String, dynamic>{};
  try {
    final decoded = jsonDecode(capabilitiesJson ?? '');
    if (decoded is Map<String, dynamic>) root = decoded;
  } on FormatException {
    // Invalid legacy text carries no capability evidence to keep.
  }
  final error = fingerprint.error;
  final split = error?.indexOf(':') ?? -1;
  return jsonEncode(<String, dynamic>{
    ...root,
    // Envelope shape, so storedServerFingerprint re-parses it unchanged.
    _fingerprintKey: {
      'type': fingerprint.type,
      'serverVersion': fingerprint.serverVersion,
      'openSubsonic': fingerprint.openSubsonic,
      if (fingerprint.version != null) 'version': fingerprint.version,
      if (error != null)
        'error': {
          'code': error.substring(0, split),
          'message': error.substring(split + 1),
        },
    },
  });
}
