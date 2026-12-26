import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';

/// One connected server, which owns every id.
SourceFor onlySource(SubsonicApiClient? Function() read) =>
    (id) => sourceOf(id, api: read());
