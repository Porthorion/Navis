import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/source_id.dart';

/// The client that owns an id. Null means no connected client does: nothing
/// may be sent for it.
typedef SourceFor = SubsonicApiClient? Function(String id);

/// Resolves [id] against [api]. Another profile's id and a device-only
/// (`local:`) id have no source. The keys come from [api] at each call.
SubsonicApiClient? sourceOf(String id, {required SubsonicApiClient? api}) {
  if (api == null || id.startsWith('local:')) return null;
  final parsed = parseSourceId(id, api.knownIdKeys);
  return parsed.idKey == api.idKey ? api : null;
}
