import 'package:upnp_client/upnp_client.dart' show ProtocolInfo;

/// What to put in front of a renderer for one track.
class FormatMatch {
  const new({required this.mime, this.dlnaProfile, this.transcode = false});

  /// The `contentFormat` for the DIDL `res`, spelled as the sink spells it.
  final String mime;

  /// `DLNA.ORG_PN` of the matched sink entry, when it has one.
  final String? dlnaProfile;

  /// The source is not in the sink: serve MP3 instead.
  final bool transcode;
}

// Normalised subtype (lowercase, no `x-` prefix) -> format family.
const _families = {
  'flac': 'flac',
  'mpeg': 'mp3',
  'mp3': 'mp3',
  'mp4': 'mp4',
  'm4a': 'mp4',
  'aac': 'mp4',
  'ogg': 'ogg',
  'vorbis': 'ogg',
  'opus': 'ogg',
  // L16 is raw PCM, not a RIFF wav file: it is not a family member.
  'wav': 'wav',
};

/// `audio/x-FLAC; rate=1` and `flac` both give `flac`.
String _subtype(String format) {
  var s = format.split(';').first.trim().toLowerCase();
  s = s.substring(s.indexOf('/') + 1);
  return s.startsWith('x-') ? s.substring(2) : s;
}

String? _dlnaProfile(ProtocolInfo entry) =>
    // The profile is echoed into an HTTP header: token characters only.
    RegExp(r'DLNA\.ORG_PN=([A-Za-z0-9_.\-]+)(?:;|$)')
        .firstMatch(entry.additionalInfo)?[1];

/// Picks how to present [source] (a suffix such as `flac` or a MIME type) to
/// a renderer whose ConnectionManager sink list is [sink]. A direct match
/// uses the sink's own spelling. A wildcard entry (`*`, `audio/*`) or a sink
/// without audio entries (the probe failed) admits MP3 only; anything else is transcoded to
/// MP3.
// ponytail: wildcard admits MP3 only (tunable T); widen per device flags.
FormatMatch matchFormat(List<ProtocolInfo> sink, String source) {
  final entries = sink.where(
    (e) =>
        (e.protocol == 'http-get' || e.protocol == '*') &&
        (e.contentFormat.toLowerCase().startsWith('audio/') ||
            e.contentFormat == '*'),
  );
  // No usable audio entry at all (probe failed or only other media) is as
  // good as a wildcard.
  final wildcard =
      entries.isEmpty ||
      entries.any(
        (e) =>
            e.contentFormat == '*' ||
            e.contentFormat.toLowerCase() == 'audio/*',
      );

  final subtype = _subtype(source);
  final family = _families[subtype];
  if (family != null) {
    final members = entries
        .where((e) => _families[_subtype(e.contentFormat)] == family)
        .toList();
    if (members.isNotEmpty) {
      // Same spelling as the source first: L16 is raw PCM, not a wav file.
      final best = members.firstWhere(
        (e) => _subtype(e.contentFormat) == subtype,
        orElse: () => members.first,
      );
      return FormatMatch(
        mime: best.contentFormat,
        dlnaProfile: _dlnaProfile(best),
      );
    }
    if (family == 'mp3' && wildcard) {
      return const FormatMatch(mime: 'audio/mpeg');
    }
  }

  final mp3 = entries
      .where((e) => _families[_subtype(e.contentFormat)] == 'mp3')
      .firstOrNull;
  return FormatMatch(
    mime: mp3?.contentFormat ?? 'audio/mpeg',
    dlnaProfile: mp3 == null ? null : _dlnaProfile(mp3),
    transcode: true,
  );
}
