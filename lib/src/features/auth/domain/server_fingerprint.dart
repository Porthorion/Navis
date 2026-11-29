import 'dart:convert';

/// What a Subsonic server says about itself in every `subsonic-response`
/// envelope, authenticated or not. A second (LAN) address receives credentials
/// only when its envelope equals the one the primary address gave.
typedef ServerFingerprint = ({
  String? type,
  String? serverVersion,
  bool openSubsonic,
});

const _fingerprintKey = 'serverFingerprint';

ServerFingerprint serverFingerprintFromEnvelope(Map<Object?, Object?> json) {
  final type = json['type'];
  final version = json['serverVersion'];
  return (
    type: type is String ? type : null,
    serverVersion: version is String ? version : null,
    openSubsonic: json['openSubsonic'] == true,
  );
}

/// A server that names neither type nor version proves nothing about who
/// answered, so it cannot vouch for a second address.
bool canIdentifyServer(ServerFingerprint fingerprint) =>
    fingerprint.type != null || fingerprint.serverVersion != null;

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
  return jsonEncode(<String, dynamic>{
    ...root,
    _fingerprintKey: {
      'type': fingerprint.type,
      'serverVersion': fingerprint.serverVersion,
      'openSubsonic': fingerprint.openSubsonic,
    },
  });
}
