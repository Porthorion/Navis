import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/source_id.dart';

/// The client that owns an id, and the id as that server knows it.
typedef Source = ({SubsonicApiClient api, String rawId});

/// Null means no connected client owns the id: nothing may be sent for it.
typedef SourceFor = Source? Function(String id);

/// Resolves [id] against [api], the client of the profile with key [idKey].
/// Another profile's id and a device-only (`local:`) id have no source.
Source? sourceOf(
  String id, {
  required SubsonicApiClient? api,
  String idKey = '',
  Set<String> knownIdKeys = const {},
}) {
  if (api == null || id.startsWith('local:')) return null;
  final parsed = parseSourceId(id, knownIdKeys);
  return parsed.idKey == idKey ? (api: api, rawId: parsed.rawId) : null;
}
