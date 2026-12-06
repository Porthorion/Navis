import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A station the relay cannot play: HLS, or a playlist with no http(s) entry.
class StationNotCastable implements Exception {
  const new(this.reason);
  final String reason;

  @override
  String toString() => 'StationNotCastable($reason)';
}

const _maxPlaylistBytes = 64 * 1024;

/// The first http(s) entry of a PLS (`FileN=`, lowest N) or M3U body.
Uri firstPlaylistEntry(String body, {required bool pls}) {
  Uri? http(String s) {
    final u = Uri.tryParse(s.trim());
    return u != null &&
            (u.scheme == 'http' || u.scheme == 'https') &&
            u.host.isNotEmpty
        ? u
        : null;
  }

  final lines = const LineSplitter().convert(body);
  if (pls) {
    int? bestN;
    Uri? best;
    for (final line in lines) {
      final m = RegExp(
        r'^\s*file(\d+)\s*=(.*)$',
        caseSensitive: false,
      ).firstMatch(line);
      final uri = m == null ? null : http(m[2]!);
      final n = m == null ? null : int.tryParse(m[1]!);
      if (uri != null && n != null && (bestN == null || n < bestN)) {
        bestN = n;
        best = uri;
      }
    }
    if (best != null) return best;
  } else {
    for (final line in lines) {
      final t = line.trim();
      if (t.isEmpty || t.startsWith('#')) continue;
      final uri = http(t);
      if (uri != null) return uri;
    }
  }
  throw const StationNotCastable('playlist has no http entry');
}

/// [uri] as a direct stream URL: a `.pls`/`.m3u` is fetched (5 s, 64 KB) and
/// its first http(s) entry returned (no nested playlists); `.m3u8` (HLS)
/// throws [StationNotCastable]; anything else is returned without a request.
Future<Uri> resolveStationStreamUrl(
  Uri uri, {
  required HttpClient client,
}) async {
  final path = uri.path.toLowerCase();
  if (path.endsWith('.m3u8')) throw const StationNotCastable('hls');
  final pls = path.endsWith('.pls');
  if (!pls && !path.endsWith('.m3u')) return uri;
  try {
    final body = await _read(uri, client).timeout(const Duration(seconds: 5));
    return firstPlaylistEntry(body, pls: pls);
  } on StationNotCastable {
    rethrow;
  } on Object {
    throw const StationNotCastable('playlist unavailable');
  }
}

Future<String> _read(Uri uri, HttpClient client) async {
  final response = await (await client.getUrl(uri)).close();
  if (response.statusCode != HttpStatus.ok) {
    await response.listen(null).cancel();
    throw const StationNotCastable('playlist unavailable');
  }
  final bytes = <int>[];
  await for (final chunk in response) {
    bytes.addAll(chunk);
    if (bytes.length >= _maxPlaylistBytes) break;
  }
  return utf8.decode(
    bytes.length > _maxPlaylistBytes
        ? bytes.sublist(0, _maxPlaylistBytes)
        : bytes,
    allowMalformed: true,
  );
}
