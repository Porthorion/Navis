import 'package:dio/dio.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';

/// A client on the real Dio stack that gets [answers] in turn, then the last
/// one again. A status of 0 stands for a receive timeout. With [ping], every
/// ping gets that answer instead. [onRequest] runs while a request is in the
/// adapter.
(SubsonicApiClient, List<RequestOptions>) clientFor(
  List<(int, String)> answers, {
  String contentType = Headers.jsonContentType,
  (int, String)? ping,
  void Function(RequestOptions request)? onRequest,
  SourceFeatures Function()? readFeatures,
  void Function(SourceCall call)? onUnsupported,
  String idKey = '',
  Set<String> knownIdKeys = const {},
  bool formPost = false,
  Interceptor? interceptor,
  // Answers by the request instead of from [answers].
  (int, String) Function(RequestOptions request)? respond,
}) {
  final adapter = _Answers(answers, contentType, ping, onRequest, respond);
  final dio = Dio(BaseOptions(baseUrl: 'https://example.com'))
    ..httpClientAdapter = adapter;
  if (interceptor != null) dio.interceptors.add(interceptor);
  final client = SubsonicApiClient(
    baseUrl: 'https://example.com',
    authConfig: const SubsonicAuthConfig(
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
    ),
    dio: dio,
    idKey: idKey,
    readKnownIdKeys: () => knownIdKeys,
    readSupportsFormPost: () => formPost,
    readSupportsSonicSimilarity: () => false,
    enableLogging: false,
    readFeatures: readFeatures,
    onUnsupported: onUnsupported,
  );
  return (client, adapter.requests);
}

String ok(String payload) =>
    '{"subsonic-response":{"status":"ok","version":"1.16.1"$payload}}';

String failed(int code) =>
    '{"subsonic-response":{"status":"failed","version":"1.16.1",'
    '"error":{"code":$code,"message":"answer $code"}}}';

class _Answers implements HttpClientAdapter {
  new(this.answers, this.contentType, this.ping, this.onRequest, this.respond);

  final (int, String) Function(RequestOptions request)? respond;

  final void Function(RequestOptions request)? onRequest;

  final (int, String)? ping;
  final List<(int, String)> answers;
  final String contentType;
  final List<RequestOptions> requests = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    onRequest?.call(options);
    final (status, body) =
        respond?.call(options) ??
        (options.path.endsWith('/ping.view') ? ping : null) ??
        answers[(requests.length - 1).clamp(0, answers.length - 1)];
    if (status == 0) {
      throw DioException.receiveTimeout(
        timeout: const Duration(seconds: 30),
        requestOptions: options,
      );
    }
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [contentType],
      },
    );
  }
}
