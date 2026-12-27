import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/source_id.dart';

/// The client that owns an id, and the id as that server knows it.
typedef Source = ({SubsonicApiClient api, String rawId});

/// Null means no connected client owns the id: nothing may be sent for it.
typedef SourceFor = Source? Function(String id);

/// Resolves [id] against [api]. Another profile's id and a device-only
/// (`local:`) id have no source. The keys come from [api] at each call.
Source? sourceOf(String id, {required SubsonicApiClient? api}) {
  if (api == null || id.startsWith('local:')) return null;
  final parsed = parseSourceId(id, api.knownIdKeys);
  return parsed.idKey == api.idKey ? (api: api, rawId: parsed.rawId) : null;
}
