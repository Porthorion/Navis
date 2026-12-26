import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:navis/src/utils/credential_redaction.dart';

part 'server_config.freezed.dart';
part 'server_config.g.dart';

/// Stable id of one server account (hash of its URL and username). Keys data
/// that belongs to the account, such as per-account caches and cast API keys.
String integrationAccountScopeFor(String url, String username) =>
    sha256.convert(utf8.encode(jsonEncode([url, username]))).toString();

/// [url] as the server row stores it: without user info and credential query
/// values. Throws [FormatException] for text that is no address.
String cleanServerUrl(String url) =>
    credentialFreeUri(Uri.parse(url))
        .toString()
        .replaceFirst(RegExp(r'\?(?=#|$)'), '');

/// Which account a library belongs to, stored on the server row and comparable
/// across installs. Unlike [integrationAccountScopeFor] it ignores case and
/// never covers user info.
String accountFingerprintFor(String url, String username) => sha256
    .convert(
      utf8.encode('${cleanServerUrl(url)}|$username'.trim().toLowerCase()),
    )
    .toString();

@freezed
abstract class ServerConfigModel with _$ServerConfigModel {
  const new _();

  const factory({
    int? id,
    String? name,
    required String url,
    String? alternateUrl,
    @Default(false) bool alternateIsInternal,
    required String username,
    required String password,
    required String apiVersion,
    @Default(false) bool useLegacyAuth,
    String? capabilitiesJson,
    DateTime? lastSynced,
    DateTime? lastFullSyncedAt,
  }) = _ServerConfigModel;

  /// The home address: [alternateUrl] when it is internal, else [url] when
  /// there is a second address. Null with a single address.
  String? get internalUrl =>
      alternateUrl == null ? null : (alternateIsInternal ? alternateUrl : url);

  /// The outside address; the mirror of [internalUrl].
  String? get externalUrl =>
      alternateUrl == null ? null : (alternateIsInternal ? url : alternateUrl);

  /// Every address of this server, identity first.
  List<String> get serverUrls => [url, ?alternateUrl];

  factory fromJson(Map<String, dynamic> json) =>
      _$ServerConfigModelFromJson(json);
}
