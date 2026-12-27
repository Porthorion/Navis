import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:path/path.dart' as p;

class _MockDio extends Mock implements Dio;

void main() {
  late Directory support;
  late _MockDio dio;
  late List<int> body;
  final api = SubsonicApiClient(
    idKey: '',
    baseUrl: 'http://127.0.0.1:9',
    authConfig: const SubsonicAuthConfig(
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
    ),
    enableLogging: false,
  );

  setUpAll(() {
    registerFallbackValue(Uri.parse('http://127.0.0.1:9/'));
    registerFallbackValue(Options());
  });

  setUp(() async {
    support = await Directory.systemTemp.createTemp('navis_artwork_');
    dio = _MockDio();
    body = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1];
    when(() => dio.getUri<List<int>>(any(), options: any(named: 'options')))
        .thenAnswer(
          (invocation) async => Response<List<int>>(
            requestOptions: RequestOptions(path: 'cover'),
            statusCode: 200,
            data: body,
          ),
        );
  });

  tearDown(() => support.delete(recursive: true));

  PermanentArtworkStore store() => PermanentArtworkStore(
    readApplicationSupportDirectory: () async => support,
    dio: dio,
  );

  test(
    'on iOS the artwork root is excluded from backup when created',
    () async {
      final excluded = <String>[];
      final artwork = PermanentArtworkStore(
        readApplicationSupportDirectory: () async => support,
        dio: dio,
        isIOS: true,
        excludeFromBackup: (path) async {
          excluded.add(path);
          return true;
        },
      );
      final root = p.join(support.path, 'artwork', 'permanent');
      expect(await artwork.storeBytes('album', body), isTrue);
      expect(await artwork.storeBytes('album-2', body), isTrue);
      expect(excluded, [root]);
      await Directory(root).delete(recursive: true);
      expect(await artwork.storeBytes('album-3', body), isTrue);
      expect(excluded, [root, root]);
    },
  );

  test(
    'stores validated external bytes under server key and prunes by that key',
    () async {
      final artwork = store();
      expect(await artwork.storeBytes('album', [1, 2, 3]), isFalse);
      expect(await artwork.storeBytes('album', body), isTrue);
      await artwork.prune(['album']);
      expect(await store().fileFor('album'), isNotNull);
      verifyNever(
        () => dio.getUri<List<int>>(any(), options: any(named: 'options')),
      );
    },
  );

  test('only a missing response permits external fallback', () async {
    final artwork = store();
    body = [];
    expect(
      await artwork.ensureWithResult('empty', (api: api, rawId: 'empty')),
      ArtworkEnsureResult.failed,
    );
    when(() => dio.getUri<List<int>>(any(), options: any(named: 'options')))
        .thenThrow(
          DioException(
            requestOptions: RequestOptions(),
            response: Response<void>(
              requestOptions: RequestOptions(),
              statusCode: 503,
            ),
          ),
        );
    expect(
      await artwork.ensureWithResult('transient', (
        api: api,
        rawId: 'transient',
      )),
      ArtworkEnsureResult.failed,
    );
    when(() => dio.getUri<List<int>>(any(), options: any(named: 'options')))
        .thenThrow(
          DioException(
            requestOptions: RequestOptions(),
            response: Response<void>(
              requestOptions: RequestOptions(),
              statusCode: 404,
            ),
          ),
        );
    expect(
      await artwork.ensureWithResult('absent', (api: api, rawId: 'absent')),
      ArtworkEnsureResult.serverMissing,
    );
  });

  test(
    'Subsonic missing-cover envelopes allow fallback but auth errors do not',
    () async {
      final artwork = store();
      body = '{"subsonic-response":{"status":"failed","error":{"code":70}}}'
          .codeUnits;
      expect(
        await artwork.ensureWithResult('missing-envelope', (
          api: api,
          rawId: 'missing-envelope',
        )),
        ArtworkEnsureResult.serverMissing,
      );
      body = '<subsonic-response status="failed"><error code="40"/></subsonic-response>'
          .codeUnits;
      expect(
        await artwork.ensureWithResult('auth-envelope', (
          api: api,
          rawId: 'auth-envelope',
        )),
        ArtworkEnsureResult.failed,
      );
    },
  );

  test(
    'probed Navidrome placeholder permits fallback without storing it',
    () async {
      body = await File('test/fixtures/navidrome_missing_cover.webp')
          .readAsBytes();
      final artwork = store();
      expect(
        await artwork.ensureWithResult('placeholder', (
          api: api,
          rawId: 'placeholder',
        )),
        ArtworkEnsureResult.serverMissing,
      );
      expect(await artwork.fileFor('placeholder'), isNull);
    },
  );

  for (final status in [401, 403, 404, 410, 500, 503]) {
    test(
      'HTTP $status classifies absence separately from access failures',
      () async {
        when(() => dio.getUri<List<int>>(any(), options: any(named: 'options')))
            .thenThrow(
              DioException(
                requestOptions: RequestOptions(),
                response: Response<List<int>>(
                  requestOptions: RequestOptions(),
                  statusCode: status,
                  data: 'error code: 1010'.codeUnits,
                ),
              ),
            );
        expect(
          await store().ensureWithResult('cover', (api: api, rawId: 'cover')),
          status == 404 || status == 410
              ? ArtworkEnsureResult.serverMissing
              : ArtworkEnsureResult.failed,
        );
      },
    );
  }

  for (final document in [
    '<subsonic-response status="failed"><error code="70"/></subsonic-response>',
    '{"subsonic-response":{"status":"failed","error":{"code":70}}}',
  ]) {
    test(
      'missing-cover protocol document is a definitive miss: $document',
      () async {
        body = document.codeUnits;
        expect(
          await store().ensureWithResult('missing', (
            api: api,
            rawId: 'missing',
          )),
          ArtworkEnsureResult.serverMissing,
        );
      },
    );
  }

  test(
    'rejects oversized external bytes even for an already stored key',
    () async {
      final artwork = store();
      expect(await artwork.storeBytes('existing', body), isTrue);
      final oversized = Uint8List(kMaxArtworkResponseBytes + 1)
        ..setAll(0, body);
      expect(await artwork.storeBytes('oversized', oversized), isFalse);
      expect(await artwork.storeBytes('existing', oversized), isFalse);
      expect(await artwork.fileFor('oversized'), isNull);
      expect(await (await artwork.fileFor('existing'))!.readAsBytes(), body);
    },
  );

  test('a suffixed cover is asked raw and stored under the full id', () async {
    final artwork = store();
    expect(await artwork.ensure('al-1~key', (api: api, rawId: 'al-1')), isTrue);
    expect(await artwork.fileFor('al-1~key'), isNotNull);
    expect(await artwork.fileFor('al-1'), isNull);
    final url =
        verify(
              () => dio.getUri<List<int>>(
                captureAny(),
                options: any(named: 'options'),
              ),
            ).captured.single
            as Uri;
    expect(url.queryParameters['id'], 'al-1');
  });

  test('server writes enforce the shared artwork byte cap', () async {
    body = Uint8List(kMaxArtworkResponseBytes + 1)..setAll(0, body);
    final artwork = store();
    expect(
      await artwork.ensureWithResult('oversized', (
        api: api,
        rawId: 'oversized',
      )),
      ArtworkEnsureResult.failed,
    );
    expect(await artwork.fileFor('oversized'), isNull);
  });

  test(
    'server artwork requests use the app identity from the live probe',
    () async {
      await store().ensureWithResult('cover', (api: api, rawId: 'cover'));
      final options =
          verify(
                () => dio.getUri<List<int>>(
                  any(),
                  options: captureAny(named: 'options'),
                ),
              ).captured.single
              as Options;
      expect(options.headers?['User-Agent'], AppConstants.userAgent);
    },
  );

  test('stores a cover once, named for its image type', () async {
    final artwork = store();
    expect(await artwork.ensure('al-1/x', (api: api, rawId: 'al-1/x')), isTrue);
    expect(await artwork.ensure('al-1/x', (api: api, rawId: 'al-1/x')), isTrue);

    final file = (await artwork.fileFor('al-1/x'))!;
    expect(p.basename(file.path), 'al-1_x.png');
    expect(file.readAsBytesSync(), body);
    final request =
        verify(
              () => dio.getUri<List<int>>(
                captureAny(),
                options: any(named: 'options'),
              ),
            ).captured.single
            as Uri;
    expect(
      request.queryParameters['size'],
      '${PermanentArtworkStore.artworkSize}',
    );
  });

  test('never stores a payload without an image signature', () async {
    body = '<subsonic-response status="failed"/>'.codeUnits;
    final artwork = store();
    expect(await artwork.ensure('al-2', (api: api, rawId: 'al-2')), isFalse);
    expect(await artwork.fileFor('al-2'), isNull);
    expect(
      Directory(p.join(support.path, 'artwork', 'permanent')).existsSync() &&
          Directory(p.join(support.path, 'artwork', 'permanent'))
              .listSync()
              .isNotEmpty,
      isFalse,
    );
  });

  test(
    'a new store finds covers saved earlier and prunes unused ones',
    () async {
      final first = store();
      await first.ensure('keep', (api: api, rawId: 'keep'));
      await first.ensure('drop', (api: api, rawId: 'drop'));

      final reopened = store();
      expect(await reopened.count(), 2);
      await reopened.prune(<String>['keep']);
      expect(await reopened.fileFor('keep'), isNotNull);
      expect(await reopened.fileFor('drop'), isNull);
      expect(
        Directory(p.join(support.path, 'artwork', 'permanent'))
            .listSync()
            .map((e) => p.basename(e.path)),
        <String>['keep.png'],
      );

      await reopened.clear();
      expect(await reopened.count(), 0);
    },
  );

  test('an unreadable support directory only means no stored covers', () async {
    final artwork = PermanentArtworkStore(
      readApplicationSupportDirectory: () async =>
          throw const FileSystemException('denied'),
      dio: dio,
    );
    expect(await artwork.fileFor('al-1'), isNull);
    expect(await artwork.count(), 0);
  });

  test('default cover transport bounds connect and receive waits', () {
    final artwork = PermanentArtworkStore(
      readApplicationSupportDirectory: () async => support,
    );
    expect(artwork.dio.options.connectTimeout, const Duration(seconds: 15));
    expect(artwork.dio.options.receiveTimeout, const Duration(seconds: 30));
  });

  test(
    'a cover server that accepts but never answers fails at the timeout',
    () async {
      final previousHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousHttp);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <Uri>[];
      final subscription = server.listen((request) {
        requests.add(request.uri);
        // Accept the request and never respond.
      });
      addTearDown(() async {
        await subscription.cancel();
        await server.close(force: true);
      });
      final stalledApi = SubsonicApiClient(
        idKey: '',
        baseUrl: 'http://127.0.0.1:${server.port}',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      );
      final artwork = PermanentArtworkStore(
        readApplicationSupportDirectory: () async => support,
        connectTimeout: const Duration(milliseconds: 300),
        receiveTimeout: const Duration(milliseconds: 300),
      );
      addTearDown(() => artwork.dio.close(force: true));
      final result = await artwork
          .ensureWithResult('stalled', (api: stalledApi, rawId: 'stalled'))
          .timeout(const Duration(seconds: 5));
      expect(result, ArtworkEnsureResult.failed);
      expect(requests, hasLength(1));
    },
  );
}
