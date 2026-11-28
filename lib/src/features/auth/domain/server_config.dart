import 'package:freezed_annotation/freezed_annotation.dart';

part 'server_config.freezed.dart';
part 'server_config.g.dart';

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
