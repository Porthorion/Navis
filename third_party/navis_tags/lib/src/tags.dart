import 'dart:typed_data';

/// What reading one file gave: [TrackTags] or [TagFailure].
sealed class TagResult {
  const TagResult(this.path);

  /// The path asked for, or the name given with a descriptor.
  final String path;
}

enum TagError {
  /// Missing, no permission, or the descriptor is not open.
  cannotOpen,

  /// A directory, a pipe, a socket: nothing that can be read and seeked.
  notAFile,

  /// Not audio TagLib knows, or too damaged.
  unreadable,

  /// A read that would hold over 128 MB, use over 10 s of processor time or
  /// read over 256 MB, a block over 64 MiB, over 16 MB of text, or a Vorbis
  /// comment of more than 50,000 fields. The same file gives the same answer,
  /// except near the processor time limit on a slower device; slow storage
  /// does not count.
  tooLarge,

  /// Anything else; [TagFailure.message] says what.
  internal,
}

final class TagFailure extends TagResult {
  const TagFailure(super.path, this.error, [this.message = '']);

  final TagError error;
  final String message;
}

/// Gains in dB relative to the ReplayGain 2 reference (-18 LUFS); peaks linear.
final class ReplayGain {
  const ReplayGain({
    this.trackGain,
    this.trackPeak,
    this.albumGain,
    this.albumPeak,
  });

  final double? trackGain;
  final double? trackPeak;
  final double? albumGain;
  final double? albumPeak;
}

final class TagCover {
  const TagCover(this.mimeType, this.bytes);

  /// As the file says; may be empty or wrong.
  final String mimeType;
  final Uint8List bytes;
}

/// The tags and audio properties of one file. Text fields are null or empty
/// when the file does not have them; several values of a field stay separate,
/// and one value like `A/B` is not split.
final class TrackTags extends TagResult {
  TrackTags(
    super.path, {
    required Map<String, List<String>> properties,
    Map<String, int> audio = const {},
    this.cover,
    this.coverTooLarge = false,
    this.fingerprint,
  }) : raw = Map.unmodifiable({
         for (final MapEntry(:key, :value) in properties.entries)
           key: List<String>.unmodifiable(value),
       }),
       duration = audio['durationMs'] == null
           ? null
           : Duration(milliseconds: audio['durationMs']!),
       sampleRate = audio['sampleRate'],
       bitDepth = audio['bitDepth'],
       channels = audio['channels'],
       bitrate = audio['bitrate'];

  /// Every text property under TagLib's upper-case names.
  final Map<String, List<String>> raw;

  String? get title => _first('TITLE');

  /// The `ARTISTS` list if the file has one, else `ARTIST`.
  List<String> get artists =>
      _list(raw['ARTISTS'] != null ? 'ARTISTS' : 'ARTIST');
  List<String> get albumArtists =>
      raw['ALBUMARTISTS'] ?? raw['ALBUMARTIST'] ?? _list('ALBUM ARTIST');
  String? get album => _first('ALBUM');
  int? get trackNumber => _number('TRACKNUMBER', 0);
  int? get trackTotal =>
      _number('TRACKTOTAL', 0) ??
      _number('TOTALTRACKS', 0) ??
      _number('TRACKNUMBER', 1);
  int? get discNumber => _number('DISCNUMBER', 0);
  int? get discTotal =>
      _number('DISCTOTAL', 0) ??
      _number('TOTALDISCS', 0) ??
      _number('DISCNUMBER', 1);

  /// As written: `1999`, `1999-04-02` or anything else.
  String? get date => _first('DATE');
  List<String> get genres => _list('GENRE');
  bool get compilation =>
      const {'1', 'true'}.contains(_first('COMPILATION')?.toLowerCase());
  String? get musicBrainzRecordingId => _first('MUSICBRAINZ_TRACKID');
  String? get musicBrainzReleaseId => _first('MUSICBRAINZ_ALBUMID');
  List<String> get musicBrainzArtistIds => _ids('MUSICBRAINZ_ARTISTID');
  List<String> get musicBrainzAlbumArtistIds =>
      _ids('MUSICBRAINZ_ALBUMARTISTID');
  String? get isrc => _first('ISRC');

  /// Null when the file has no gain or peak at all.
  ReplayGain? get replayGain {
    final gain = ReplayGain(
      trackGain: _gain('TRACK'),
      trackPeak: _peak('TRACK'),
      albumGain: _gain('ALBUM'),
      albumPeak: _peak('ALBUM'),
    );
    return [
          gain.trackGain,
          gain.trackPeak,
          gain.albumGain,
          gain.albumPeak,
        ].every((v) => v == null)
        ? null
        : gain;
  }

  /// Embedded unsynchronised or LRC text.
  String? get lyrics {
    for (final MapEntry(:key, :value) in raw.entries) {
      // ID3v2 lyrics with a description come as `LYRICS:description`.
      if (key == 'LYRICS' ||
          key == 'UNSYNCEDLYRICS' ||
          key.startsWith('LYRICS:')) {
        return value.firstOrNull;
      }
    }
    return null;
  }

  final Duration? duration;
  final int? sampleRate;

  /// Null for MP3, AAC, Vorbis, Opus and lossy WMA, which have none.
  final int? bitDepth;
  final int? channels;

  /// In kbit/s.
  final int? bitrate;

  /// Only when asked for.
  final TagCover? cover;

  /// There is a cover, but over the limit asked for.
  final bool coverTooLarge;

  /// Of the sound data, the same before and after retagging. Null when not
  /// asked for or not reliable for this file. A match is a strong hint, not
  /// proof: only parts are sampled, so a cut FLAC or one muted word can still
  /// match.
  final String? fingerprint;

  List<String> _list(String key) => raw[key] ?? const [];

  /// Ids, also where a tagger joined several into one value.
  List<String> _ids(String key) => List.unmodifiable([
    for (final value in _list(key))
      for (final id in value.split(RegExp('[/;]')))
        if (id.trim().isNotEmpty) id.trim(),
  ]);

  String? _first(String key) {
    final value = raw[key]?.firstOrNull;
    return value == null || value.isEmpty ? null : value;
  }

  /// Part [index] of `3` or `3/12`, if it is a positive number.
  int? _number(String key, int index) {
    final parts = _first(key)?.split('/') ?? const [];
    if (index >= parts.length) return null;
    final number = int.tryParse(parts[index].trim(), radix: 10);
    return number != null && number > 0 && number <= 99999 ? number : null;
  }

  double? _decimal(String key) {
    // Some taggers write the locale's decimal comma.
    final text = _first(key)
        ?.trim()
        .split(RegExp(r'\s|dB|db'))
        .first
        .replaceAll(',', '.');
    final number = text == null ? null : double.tryParse(text);
    return number != null && number.isFinite ? number : null;
  }

  /// ReplayGain, else Opus R128: q7.8 dB relative to -23 LUFS (RFC 7845).
  /// More than 60 dB either way is a broken tag.
  double? _gain(String scope) {
    double? sane(double? gain) => gain == null || gain.abs() > 60 ? null : gain;
    final r128 = int.tryParse(
      _first('R128_${scope}_GAIN')?.trim() ?? '',
      radix: 10,
    );
    return sane(_decimal('REPLAYGAIN_${scope}_GAIN')) ??
        sane(r128 == null ? null : r128 / 256 + 5);
  }

  double? _peak(String scope) {
    final peak = _decimal('REPLAYGAIN_${scope}_PEAK');
    return peak != null && peak > 0 ? peak : null;
  }
}
