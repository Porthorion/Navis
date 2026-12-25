import 'dart:convert';

import 'package:freezed_annotation/freezed_annotation.dart';

part 'server_capabilities.freezed.dart';
part 'server_capabilities.g.dart';

@freezed
abstract class OpenSubsonicExtension with _$OpenSubsonicExtension {
  const factory({
    required String name,
    @Default(<String>[]) List<String> versions,
  }) = _OpenSubsonicExtension;

  factory fromJson(Map<String, dynamic> json) =>
      _$OpenSubsonicExtensionFromJson(json);
}

@freezed
abstract class ServerCapabilities with _$ServerCapabilities {
  const factory({
    @Default(<OpenSubsonicExtension>[]) List<OpenSubsonicExtension> extensions,
  }) = _ServerCapabilities;

  const new _();

  factory fromJson(Map<String, dynamic> json) =>
      _$ServerCapabilitiesFromJson(json);

  /// Navidrome's OpenSubsonic `transcodeOffset`: `stream.view` accepts a
  /// `timeOffset` start second on a transcode.
  bool get supportsTranscodeOffset =>
      extensions.any((extension) => extension.name == 'transcodeOffset');

  /// OpenSubsonic `apiKeyAuthentication`: `apiKey` replaces `u`/`t`/`s`/`p`.
  bool get supportsApiKeyAuthentication =>
      extensions.any((extension) => extension.name == 'apiKeyAuthentication');

  /// OpenSubsonic `sonicSimilarity`: `getSonicSimilarTracks` (AudioMuse).
  bool get supportsSonicSimilarity =>
      extensions.any((extension) => extension.name == 'sonicSimilarity');

  /// OpenSubsonic `formPost`: parameters may come in a form-encoded POST body.
  bool get supportsFormPost =>
      extensions.any((extension) => extension.name == 'formPost');

  /// Reads the capability JSON stored in `server_config.capabilities`, which
  /// may be absent, empty or invalid legacy text.
  static bool supportsTranscodeOffsetIn(String? capabilitiesJson) =>
      _read(capabilitiesJson)?.supportsTranscodeOffset ?? false;

  static bool supportsApiKeyAuthenticationIn(String? capabilitiesJson) =>
      _read(capabilitiesJson)?.supportsApiKeyAuthentication ?? false;

  static bool supportsSonicSimilarityIn(String? capabilitiesJson) =>
      _read(capabilitiesJson)?.supportsSonicSimilarity ?? false;

  static bool supportsFormPostIn(String? capabilitiesJson) =>
      _read(capabilitiesJson)?.supportsFormPost ?? false;

  static ServerCapabilities? _read(String? capabilitiesJson) {
    if (capabilitiesJson == null || capabilitiesJson.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(capabilitiesJson);
      return decoded is Map<String, dynamic>
          ? ServerCapabilities.fromJson(decoded)
          : null;
    } on FormatException {
      return null;
    }
  }
}
