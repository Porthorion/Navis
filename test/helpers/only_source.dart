import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';

/// One connected server, which owns every id. It does not ask the client for
/// profile keys, so any Mock or Fake works.
SourceFor onlySource(SubsonicApiClient? Function() read) => (id) {
  final api = read();
  return api == null || id.startsWith('local:') ? null : (api: api, rawId: id);
};
