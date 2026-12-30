// Sign-out invalidates the scrobble and ListenBrainz services; the audio
// handler outlives them and must use the new ones (#1856).
import 'dart:convert';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;
import 'package:navis/src/api/listenbrainz_api_client.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../helpers/test_database.dart';
import '../third_party/fake_just_audio_platform.dart';

class _ListenBrainz extends Fake implements ListenBrainzApiClient {
  final scores = <int>[];

  @override
  Future<void> submitRecordingFeedback({
    required String userToken,
    String? recordingMbid,
    String? recordingMsid,
    required int score,
  }) async => scores.add(score);
}

class _NotReconciling extends NetworkReconcilingController {
  @override
  bool build() => false;
}

/// Waits for [done], at most five seconds: the assertion after it reports.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 250 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

typedef _Player = ({
  NavisPlaybackHandler handler,
  ProviderContainer container,
  NavisDatabase database,
  List<String> got,
  _ListenBrainz listenBrainz,
  List<FakeNativePlayer> players,
});

/// The app's own audio handler, started as alice and then signed out and in
/// again as bob.
Future<_Player> _signedInAgain() async {
  // The test binding answers every request with 400; this server is local.
  HttpOverrides.global = null;
  final got = <String>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    final query = {
      ...request.uri.queryParameters,
      ...Uri.splitQueryString(await utf8.decodeStream(request)),
    };
    if (request.uri.path.contains('scrobble')) {
      got.add('${query['u']}:${query['id']}:${query['submission']}');
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      '{"subsonic-response":{"status":"ok","version":"1.16.1"}}',
    );
    await request.response.close();
  });
  SubsonicApiClient client(String user) => SubsonicApiClient(
    baseUrl: 'http://127.0.0.1:${server.port}',
    authConfig: SubsonicAuthConfig(
      username: user,
      password: 'pw',
      apiVersion: '1.16.1',
    ),
    enableLogging: false,
  );

  final natives = FakeJustAudioPlatform();
  final players = <FakeNativePlayer>[];
  natives.onInit = players.add;
  final original = platform.JustAudioPlatform.instance;
  platform.JustAudioPlatform.instance = natives;
  addTearDown(() => platform.JustAudioPlatform.instance = original);
  AudioServicePlatform.instance = NoOpAudioService();

  final directory = await Directory.systemTemp.createTemp('navis-signout-');
  addTearDown(() => directory.delete(recursive: true));
  final database = createTestDatabase();
  addTearDown(database.close);
  await database.libraryDao.upsertSongs([
    SongsTableCompanion.insert(
      id: 's1',
      title: 'Song',
      artistName: const Value('Artist'),
      duration: const Value(180),
      recordingMbid: const Value('mbid-1'),
    ),
  ]);
  final file = await File('${directory.path}/s1.mp3').writeAsBytes([1, 2, 3]);
  await database.cacheDao.upsertCachedTrack(
    CachedTracksTableCompanion.insert(
      songId: 's1',
      filePath: file.path,
      fileSize: 3,
      format: 'mp3',
      cacheType: CacheType.permanent,
      downloadStatus: DownloadStatus.complete,
      lastAccessedAt: DateTime.now(),
    ),
  );

  var user = client('alice');
  final listenBrainz = _ListenBrainz();
  final token = CloneDiagnosticsExternalScrobbleCredentialStore();
  await token.saveListenBrainzToken('token');
  final container = ProviderContainer(
    overrides: [
      navisDatabaseProvider.overrideWithValue(database),
      subsonicApiProvider.overrideWith((ref) => user),
      connectivityProvider.overrideWith((_) => const Stream.empty()),
      networkTypeProvider.overrideWithValue(NetworkType.wifi),
      networkReconcilingProvider.overrideWith(_NotReconciling.new),
      externalScrobbleCredentialStoreProvider.overrideWithValue(token),
      integrationPolicyProvider.overrideWithValue(
        const IntegrationPolicy(listenBrainzVerified: true),
      ),
      listenBrainzApiClientProvider.overrideWithValue(listenBrainz),
    ],
  );
  addTearDown(container.dispose);
  final handler = await container.read(audioHandlerInitializerProvider)();
  // Runs before the container goes: the handler cache is process-wide.
  addTearDown(() => disposeNavisPlaybackHandler(handler));

  // Sign-out's last steps, then the next sign-in.
  container
    ..invalidate(scrobbleServiceProvider)
    ..invalidate(listenBrainzFeedbackServiceProvider)
    ..invalidate(subsonicApiProvider);
  user = client('bob');
  // The app resolves both again, which disposes the old ones. Without these
  // reads the old services stay alive and the tests pass without the fix.
  container
    ..read(scrobbleServiceProvider)
    ..read(listenBrainzFeedbackServiceProvider);
  return (
    handler: handler,
    container: container,
    database: database,
    got: got,
    listenBrainz: listenBrainz,
    players: players,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a play after signing in again is counted', () async {
    final (:handler, :container, :database, :got, listenBrainz: _, :players) =
        await _signedInAgain();
    await handler.replaceQueue(['s1'], expandMatchFlows: false);
    await handler.play();
    final native = players.firstWhere((player) => player.loads.isNotEmpty);
    native.emit(
      position: const Duration(seconds: 100),
      duration: const Duration(seconds: 180),
    );
    final queue = database.select(database.scrobbleQueueTable);
    var queued = false;
    for (var i = 0; i < 250 && !queued; i++) {
      queued = (await queue.get()).any((row) => row.submission);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(queued, isTrue, reason: 'the play is queued');
    await container.read(scrobbleServiceProvider).flushDue();
    await _until(() => got.contains('bob:s1:true'));
    expect(got, contains('bob:s1:true'));
  });

  test('a like after signing in again reaches ListenBrainz', () async {
    final (
      :handler,
      container: _,
      database: _,
      got: _,
      :listenBrainz,
      players: _,
    ) = await _signedInAgain();
    await handler.replaceQueue(['s1'], expandMatchFlows: false);
    await handler.toggleLike();
    await _until(() => listenBrainz.scores.isNotEmpty);
    expect(listenBrainz.scores, [1]);
  });
}
