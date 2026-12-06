import 'package:navis/src/api/models/internet_radio_station.dart';

/// Whether [station] can be relayed to a renderer: an http(s) URL that is not
/// HLS (`.m3u8`, query ignored). URL-only, no I/O; PLS/M3U are resolved
/// later by `resolveStationStreamUrl`.
bool isCastableStation(InternetRadioStation station) {
  final uri = Uri.tryParse(station.streamUrl.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty &&
      !uri.path.toLowerCase().endsWith('.m3u8');
}
