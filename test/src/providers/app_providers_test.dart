import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/equalizer/data/eq_repository.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/library/data/annotation_sync_dispatcher.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/player/data/lyrics_resolver.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/data/update_check_store.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/night_schedule.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/providers/provider_retry.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../helpers/fake_playback_handler.dart';
import '../../helpers/library_sync_fakes.dart';
import '../../helpers/profile_keys.dart';
import '../../helpers/test_database.dart';

class _MockSettingsRepository extends Mock implements SettingsRepository;
class _MockEqRepository extends Mock implements EqRepository;
class _MockAnnotationSyncDispatcher extends Mock
    implements AnnotationSyncDispatcher;

class _MockServerConfigRepository extends Mock
    implements ServerConfigRepository;

class _MockLrclibClient extends Mock implements LrclibClient {
  @override
  bool get isRateLimited => false;
}

class _MockSubsonicApiClient extends Mock
    with ProfileKeys
    implements SubsonicApiClient;

class _MutableServerConfigState
    extends Notifier<AsyncValue<ServerConfigModel?>> {
  @override
  AsyncValue<ServerConfigModel?> build() => const AsyncData(null);

  void set(ServerConfigModel? value) {
    state = AsyncData(value);
  }
}

class _FakePlaybackHandler extends InertPlaybackHandler {
  final StreamController<PlaybackSnapshot> _controller =
      StreamController<PlaybackSnapshot>.broadcast();
  final StreamController<PlaybackBufferState> _bufferController =
      StreamController<PlaybackBufferState>.broadcast();
  final List<List<String>> addToQueueCalls = <List<String>>[];
  final List<List<String>> playNextCalls = <List<String>>[];
  final List<String> retainCurrentSongCalls = <String>[];
  final List<bool> addToQueueExpandFlags = <bool>[];
  final List<bool> playNextExpandFlags = <bool>[];
  final List<bool> replaceQueueExpandFlags = <bool>[];
  Future<void>? volumeGate;
  final List<double> volumeCalls = <double>[];
  int resetSessionCalls = 0;
  final List<void Function()> runtimeSettingsObservers = <void Function()>[];
  int applyRuntimeSettingsCalls = 0;
  double volume = 1;
  PlaybackSnapshot _snapshot = const PlaybackSnapshot.idle();
  PlaybackBufferState _bufferState = const PlaybackBufferState.idle();

  @override
  PlaybackSnapshot get snapshot => _snapshot;

  @override
  Stream<PlaybackSnapshot> get snapshotStream => _controller.stream;

  @override
  PlaybackBufferState get bufferState => _bufferState;

  @override
  Stream<PlaybackBufferState> get bufferStateStream => _bufferController.stream;

  void emitBufferState(PlaybackBufferState value) {
    _bufferState = value;
    _bufferController.add(value);
  }

  int retryDeferredQueueRestoreCalls = 0;

  @override
  Future<void> addToQueue(
    List<String> songIds, {
    bool expandMatchFlows = true,
    void Function()? onQueueEditStart,
  }) async {
    addToQueueCalls.add(List<String>.from(songIds));
    addToQueueExpandFlags.add(expandMatchFlows);
    _snapshot = _snapshot.copyWith(
      queueSongIds: <String>[..._snapshot.queueSongIds, ...songIds],
    );
    _controller.add(_snapshot);
  }

  @override
  Future<void> clearQueue() async {
    _snapshot = const PlaybackSnapshot.idle();
    _controller.add(_snapshot);
  }

  @override
  Future<void> applyRuntimeSettings() async {
    applyRuntimeSettingsCalls++;
    for (final observer in runtimeSettingsObservers) {
      observer();
    }
  }

  @override
  Future<void> resetSession() async {
    resetSessionCalls++;
    await clearQueue();
  }

  @override
  Future<void> pause() async {
    _snapshot = _snapshot.copyWith(playing: false);
    _controller.add(_snapshot);
  }

  @override
  Future<void> stop() async {
    await pause();
  }

  @override
  Future<void> playNext(
    List<String> songIds, {
    bool expandMatchFlows = true,
  }) async {
    playNextCalls.add(List<String>.from(songIds));
    playNextExpandFlags.add(expandMatchFlows);
    if (songIds.isEmpty) {
      return;
    }
    final queue = <String>[..._snapshot.queueSongIds];
    final currentIndex = (_snapshot.currentIndex ?? -1).clamp(-1, queue.length);
    final insertAt = currentIndex + 1;
    queue.insertAll(insertAt, songIds);
    _snapshot = _snapshot.copyWith(queueSongIds: queue);
    _controller.add(_snapshot);
  }

  @override
  Future<void> retainCurrentSongAsQueue(String songId) async {
    retainCurrentSongCalls.add(songId);
    _snapshot = _snapshot.copyWith(
      queueSongIds: <String>[songId],
      currentSongId: songId,
      currentIndex: 0,
    );
    _controller.add(_snapshot);
  }

  @override
  Future<void> play() async {
    _snapshot = _snapshot.copyWith(playing: true);
    _controller.add(_snapshot);
  }

  @override
  Future<void> playFromIndex(int index) async {
    final currentSongId = index >= 0 && index < _snapshot.queueSongIds.length
        ? _snapshot.queueSongIds[index]
        : null;
    _snapshot = _snapshot.copyWith(
      currentIndex: index,
      currentSongId: currentSongId,
    );
    _controller.add(_snapshot);
  }

  @override
  Future<void> removeAt(int index) async {
    final queue = <String>[..._snapshot.queueSongIds];
    if (index < 0 || index >= queue.length) {
      return;
    }
    queue.removeAt(index);
    _snapshot = _snapshot.copyWith(queueSongIds: queue);
    _controller.add(_snapshot);
  }

  @override
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    final queue = <String>[..._snapshot.queueSongIds];
    if (oldIndex < 0 || oldIndex >= queue.length) {
      return;
    }
    if (newIndex < 0 || newIndex >= queue.length) {
      return;
    }
    if (oldIndex == newIndex) {
      return;
    }
    final moved = queue.removeAt(oldIndex);
    final adjusted = oldIndex < newIndex ? newIndex - 1 : newIndex;
    queue.insert(adjusted, moved);
    _snapshot = _snapshot.copyWith(queueSongIds: queue);
    _controller.add(_snapshot);
  }

  @override
  Future<void> replaceQueue(
    List<String> songIds, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) async {
    replaceQueueExpandFlags.add(expandMatchFlows);
    final current = songIds.isEmpty
        ? null
        : songIds[startIndex.clamp(0, songIds.length - 1)];
    _snapshot = PlaybackSnapshot(
      queueSongIds: List<String>.unmodifiable(songIds),
      currentSongId: current,
      currentIndex: songIds.isEmpty ? null : startIndex,
      playing: autoPlay && songIds.isNotEmpty,
      processingState: AudioProcessingState.ready,
      position: Duration.zero,
      duration: Duration.zero,
      bufferedPosition: Duration.zero,
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );
    _controller.add(_snapshot);
  }

  @override
  Future<void> replaceQueueWithData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) async {
    final ids = songs.map((s) => s.id).toList(growable: false);
    await replaceQueue(
      ids,
      startIndex: startIndex,
      autoPlay: autoPlay,
      expandMatchFlows: expandMatchFlows,
    );
  }

  @override
  Future<void> seek(Duration position) async {
    _snapshot = _snapshot.copyWith(position: position);
    _controller.add(_snapshot);
  }

  @override
  Future<void> skipToNext() async {
    final idx = (_snapshot.currentIndex ?? -1) + 1;
    if (idx < _snapshot.queueSongIds.length) {
      await playFromIndex(idx);
    }
  }

  @override
  Future<void> skipToPrevious() async {
    final idx = (_snapshot.currentIndex ?? 1) - 1;
    if (idx >= 0) {
      await playFromIndex(idx);
    }
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    _snapshot = _snapshot.copyWith(shuffleMode: shuffleMode);
    _controller.add(_snapshot);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _snapshot = _snapshot.copyWith(repeatMode: repeatMode);
    _controller.add(_snapshot);
  }

  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
    volumeCalls.add(volume);
    await volumeGate;
  }

  @override
  Future<void> toggleLike() async {
    final liked = !_snapshot.isCurrentSongLiked;
    _snapshot = _snapshot.copyWith(isCurrentSongLiked: liked);
    _controller.add(_snapshot);
  }

  @override
  Future<void> syncSongLikedState(String songId, {required bool liked}) async {
    _snapshot = _snapshot.copyWith(isCurrentSongLiked: liked);
    _controller.add(_snapshot);
  }

  Future<void> dispose() async {
    await _controller.close();
    await _bufferController.close();
  }
}

class _SnapshotHolder extends Notifier<PlaybackSnapshot> {
  @override
  PlaybackSnapshot build() => const PlaybackSnapshot.idle();

  // A named method reads better at the call sites than a getter-less setter.
  // ignore: use_setters_to_change_properties
  void set(PlaybackSnapshot value) => state = value;
}

final _snapshotHolder = NotifierProvider<_SnapshotHolder, PlaybackSnapshot>(
  _SnapshotHolder.new,
);

void main() {
  test('data usage totals are dropped with their last listener', () async {
    final database = NavisDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [navisDatabaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);
    // Their start day is computed once, so a kept provider counts from the
    // day it was first read.
    final total = networkUsageTotalProvider(1);
    final categories = networkUsageCategoryTotalsProvider(7);
    final subscriptions = [
      container.listen(total, (_, _) {}),
      container.listen(categories, (_, _) {}),
    ];
    await container.read(total.future);
    await container.read(categories.future);

    for (final subscription in subscriptions) {
      subscription.close();
    }
    await container.pump();

    // The suggested replacement, provider.exist, does not exist in this version.
    // ignore: deprecated_member_use
    expect(container.exists(total), isFalse);
    // As above.
    // ignore: deprecated_member_use
    expect(container.exists(categories), isFalse);
  });

  test('a radio notice is not missed after the handler is replaced', () async {
    final first = StreamController<void>.broadcast();
    final second = StreamController<void>.broadcast();
    addTearDown(first.close);
    addTearDown(second.close);
    final container = ProviderContainer(
      overrides: [
        audioHandlerProvider.overrideWithValue(_RadioErrorHandler(first)),
      ],
    );
    addTearDown(container.dispose);
    // The condition AppShell uses to show the notice.
    var notices = 0;
    container.listen(radioStreamErrorProvider, (prev, next) {
      if (next.hasValue && next.value != prev?.value) notices++;
    });
    await pumpEventQueue();
    first.add(null);
    await pumpEventQueue();
    container.updateOverrides([
      audioHandlerProvider.overrideWithValue(_RadioErrorHandler(second)),
    ]);
    await pumpEventQueue();
    second.add(null);
    await pumpEventQueue();
    expect(notices, 2);
  });

  test('every radio stream failure reaches the notice listener', () async {
    final errors = StreamController<void>.broadcast();
    addTearDown(errors.close);
    final container = ProviderContainer(
      overrides: [
        audioHandlerProvider.overrideWithValue(_RadioErrorHandler(errors)),
      ],
    );
    addTearDown(container.dispose);
    final notified = <AsyncValue<Object?>>[];
    container.listen(radioStreamErrorProvider, (_, next) => notified.add(next));
    await pumpEventQueue();
    errors.add(null);
    await pumpEventQueue();
    errors.add(null);
    await pumpEventQueue();
    expect(notified.where((value) => value.hasValue), hasLength(2));
  });

  group('network type retention', () {
    test('unknown initial connectivity is conservative, not offline', () {
      final container = ProviderContainer(
        overrides: [
          connectivityProvider.overrideWith((_) => const Stream.empty()),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(networkTypeProvider), NetworkType.other);
    });

    for (final (platform, onError) in [
      (TargetPlatform.linux, NetworkType.wifi),
      (TargetPlatform.windows, NetworkType.wifi),
      (TargetPlatform.macOS, NetworkType.wifi),
      (TargetPlatform.android, NetworkType.other),
      (TargetPlatform.iOS, NetworkType.other),
    ]) {
      test('${platform.name}: no answer about the network is ${onError.name}, '
          'an unnamed network stays other', () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final streams = <StreamController<List<ConnectivityResult>>>[];
        final container = ProviderContainer(
          retry: (_, _) => null,
          overrides: [
            connectivityProvider.overrideWith((_) {
              final stream = StreamController<List<ConnectivityResult>>();
              streams.add(stream);
              return stream.stream;
            }),
          ],
        );
        addTearDown(() async {
          container.dispose();
          for (final stream in streams) {
            await stream.close();
          }
        });
        container.listen(networkTypeProvider, (_, _) {});
        expect(container.read(networkTypeProvider), NetworkType.other);
        streams.last.addError(StateError('no NetworkManager'));
        await pumpEventQueue();
        expect(container.read(networkTypeProvider), onError);

        // A reload that has not answered yet keeps the error's meaning.
        container.invalidate(connectivityProvider);
        expect(container.read(networkTypeProvider), onError);

        // A mobile modem reads as an unnamed type on Linux and Windows.
        streams.last.add([ConnectivityResult.other]);
        await pumpEventQueue();
        expect(container.read(networkTypeProvider), NetworkType.other);
        streams.last.addError(StateError('briefly gone'));
        await pumpEventQueue();
        expect(container.read(networkTypeProvider), NetworkType.other);
        streams.last.add([ConnectivityResult.none]);
        await pumpEventQueue();
        expect(container.read(networkTypeProvider), NetworkType.offline);
      });
    }

    test(
      'uses retained connectivity during a dependency-driven reload',
      () async {
        final reload = Provider((_) => Object());
        final streams = <StreamController<List<ConnectivityResult>>>[];
        final container = ProviderContainer(
          overrides: [
            connectivityProvider.overrideWith((ref) {
              ref.watch(reload);
              final stream = StreamController<List<ConnectivityResult>>();
              streams.add(stream);
              return stream.stream;
            }),
          ],
        );
        addTearDown(() async {
          container.dispose();
          for (final stream in streams) {
            await stream.close();
          }
        });
        container.listen(networkTypeProvider, (_, _) {});
        streams.last.add([ConnectivityResult.wifi]);
        await pumpEventQueue();
        container.invalidate(reload);
        expect(container.read(connectivityProvider).isLoading, isTrue);
        expect(container.read(connectivityProvider).asData, isNull);
        expect(container.read(networkTypeProvider), NetworkType.wifi);
        streams.last.add([ConnectivityResult.mobile]);
        await pumpEventQueue();
        expect(container.read(networkTypeProvider), NetworkType.cellular);
      },
    );

    for (final (result, expected) in [
      (ConnectivityResult.wifi, NetworkType.wifi),
      (ConnectivityResult.mobile, NetworkType.cellular),
      (ConnectivityResult.none, NetworkType.offline),
    ]) {
      test(
        'retains $expected during connectivity reload, then resolves changes',
        () async {
          final streams = <StreamController<List<ConnectivityResult>>>[];
          final container = ProviderContainer(
            overrides: [
              connectivityProvider.overrideWith((_) {
                final stream = StreamController<List<ConnectivityResult>>();
                streams.add(stream);
                return stream.stream;
              }),
            ],
          );
          addTearDown(() async {
            container.dispose();
            for (final stream in streams) {
              await stream.close();
            }
          });
          container.listen(networkTypeProvider, (_, _) {});
          streams.last.add([result]);
          await pumpEventQueue();
          expect(container.read(networkTypeProvider), expected);
          container.invalidate(connectivityProvider);
          expect(container.read(connectivityProvider).isLoading, isTrue);
          expect(container.read(networkTypeProvider), expected);
          streams.last.add([ConnectivityResult.ethernet]);
          await pumpEventQueue();
          expect(container.read(networkTypeProvider), NetworkType.wifi);
        },
      );
    }

    for (final stored in [true, false]) {
      test('the API client reads formPost from the stored capabilities '
          '($stored)', () async {
        final config = ServerConfigModel(
          url: 'https://fixture.invalid',
          username: 'fixture',
          password: 'synthetic',
          apiVersion: '1.16.1',
          capabilitiesJson: jsonEncode(
            ServerCapabilities(
              extensions: [
                OpenSubsonicExtension(
                  name: stored ? 'formPost' : 'songLyrics',
                  versions: const ['1'],
                ),
              ],
            ).toJson(),
          ),
        );
        final database = createTestDatabase();
        final container = ProviderContainer(
          overrides: withTestDatabase(
            database,
            overrides: [
              serverConfigProvider.overrideWithBuild((_, _) async => config),
              networkTypeProvider.overrideWithValue(NetworkType.wifi),
            ],
          ),
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });
        container.listen(subsonicApiProvider, (_, _) {});
        await container.read(serverConfigProvider.future);
        final client = container.read(subsonicApiProvider)!;
        expect(client.readSupportsFormPost!(), stored);
      }, skip: !sqliteAvailable);
    }

    test(
      'resume reconciliation keeps the same API client on unchanged wifi',
      () async {
        final database = createTestDatabase();
        final streams = <StreamController<List<ConnectivityResult>>>[];
        final container = ProviderContainer(
          overrides: withTestDatabase(
            database,
            overrides: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(
                  ServerConfigModel(
                    url: 'https://fixture.invalid',
                    username: 'fixture',
                    password: 'synthetic',
                    apiVersion: '1.16.1',
                  ),
                ),
              ),
              connectivityProvider.overrideWith((_) {
                final stream = StreamController<List<ConnectivityResult>>();
                streams.add(stream);
                return stream.stream;
              }),
              nativeNetworkMeteredProvider.overrideWith((_) async => false),
              pingServerProvider.overrideWithValue(() async => 'ready'),
            ],
          ),
        );
        addTearDown(() async {
          container.dispose();
          for (final stream in streams) {
            await stream.close();
          }
          await database.close();
        });
        container.listen(subsonicApiProvider, (_, _) {});
        streams.last.add([ConnectivityResult.wifi]);
        await pumpEventQueue();
        final client = container.read(subsonicApiProvider);
        expect(client, isNotNull);
        final replacements = <SubsonicApiClient?>[];
        container.listen(
          subsonicApiProvider,
          (_, next) => replacements.add(next),
        );
        final reconcile = container.read(networkReconciliationProvider)();
        expect(container.read(connectivityProvider).isLoading, isTrue);
        expect(container.read(networkTypeProvider), NetworkType.wifi);
        expect(container.read(subsonicApiProvider), same(client));
        streams.last.add([ConnectivityResult.wifi]);
        expect(await reconcile, (connected: true, serverReachable: true));
        expect(container.read(subsonicApiProvider), same(client));
        expect(replacements, isEmpty);
      },
      skip: !sqliteAvailable,
    );
  });

  group('the client knows the profile keys', () {
    ServerConfigTableCompanion profile(String idKey, {bool removed = false}) =>
        ServerConfigTableCompanion.insert(
          url: 'https://fixture.invalid',
          username: 'user$idKey',
          apiVersion: '1.16.1',
          idKey: Value(idKey),
          isAuthenticated: Value(!removed),
          removedAt: Value(removed ? DateTime(2026) : null),
        );

    /// The real chain from the stored rows to the client. [clients] gets
    /// every client, [asMade] what `12~removedk` resolved to at that moment.
    Future<(NavisDatabase, ProviderContainer)> start(
      List<ServerConfigTableCompanion> rows, {
      required List<SubsonicApiClient> clients,
      required List<SubsonicApiClient?> asMade,
      KeyReads? reads,
    }) async {
      final database = createTestDatabase(interceptor: reads);
      for (final row in rows) {
        await database.into(database.serverConfigTable).insert(row);
      }
      final credentials = FakeSyncCredentialStore();
      await credentials.savePassword('synthetic');
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            secureCredentialStoreProvider.overrideWithValue(credentials),
            networkTypeProvider.overrideWithValue(NetworkType.wifi),
          ],
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      container.listen(subsonicApiProvider, (_, client) {
        if (client == null) return;
        clients.add(client);
        asMade.add(sourceOf('12~removedk', api: client));
      }, fireImmediately: true);
      await container.read(serverConfigProvider.future);
      await pumpEventQueue();
      return (database, container);
    }

    test('the first client of a bare profile has no source for a removed '
        "profile's id", () async {
      final clients = <SubsonicApiClient>[];
      final asMade = <SubsonicApiClient?>[];
      final (_, container) = await start(
        [profile(''), profile('removedk', removed: true)],
        clients: clients,
        asMade: asMade,
      );

      expect(clients.single.idKey, '');
      expect(asMade, [null]);
      expect(container.read(sourceForProvider)('12'), same(clients.single));
    }, skip: !sqliteAvailable);

    test('a keyed profile owns its ids and no bare id', () async {
      final (_, container) = await start(
        [profile('bbbbbbbb')],
        clients: [],
        asMade: [],
      );
      final sourceFor = container.read(sourceForProvider);

      expect(sourceFor('12~bbbbbbbb'), isNotNull);
      expect(sourceFor('12'), isNull);
    }, skip: !sqliteAvailable);

    test('a new key does not replace the client', () async {
      final clients = <SubsonicApiClient>[];
      final (database, container) = await start(
        [profile('bbbbbbbb')],
        clients: clients,
        asMade: [],
      );
      expect(clients.single.knownIdKeys, {'bbbbbbbb'});

      await database.serverDao.saveServer(profile('cccccccc', removed: true));
      await pumpEventQueue();

      expect(clients.single.knownIdKeys, {'bbbbbbbb', 'cccccccc'});
      expect(container.read(subsonicApiProvider), same(clients.single));
      expect(clients, hasLength(1));
    }, skip: !sqliteAvailable);

    test('a key read that would fail later keeps the session', () async {
      final clients = <SubsonicApiClient>[];
      final reads = KeyReads();
      final (database, container) = await start(
        [profile('')],
        clients: clients,
        asMade: [],
        reads: reads,
      );
      final id = container.read(serverConfigProvider).value!.id!;
      final synced = DateTime(2026, 2, 3);

      reads.fail = true;
      await database.serverDao.updateLastSynced(id, synced);
      await pumpEventQueue();

      final state = container.read(serverConfigProvider);
      expect(state.hasError, isFalse);
      expect(state.value?.lastSynced, synced);
      expect(container.read(subsonicApiProvider), same(clients.single));
    }, skip: !sqliteAvailable);

    test('a sign-in beside a removed profile still learns its key', () async {
      final asMade = <SubsonicApiClient?>[];
      final (database, _) = await start(
        [profile('removedk', removed: true)],
        clients: [],
        asMade: asMade,
      );
      expect(asMade, isEmpty);

      await database.serverDao.saveServer(profile(''));
      await pumpEventQueue();

      expect(asMade, [null]);
    }, skip: !sqliteAvailable);
  });

  group('network reconciliation gate', () {
    test(
      'a stuck reconciliation releases downloads and scrobbles after the bound',
      () {
        fakeAsync((async) {
          var kicks = 0;
          final container = ProviderContainer(
            overrides: [
              networkTypeProvider.overrideWithValue(NetworkType.wifi),
            ],
          );
          addTearDown(container.dispose);
          final probe = Provider<void>(
            (ref) => kickAfterReconciliation(ref, () => kicks++),
          );
          container.read(probe);
          final controller = container.read(networkReconcilingProvider.notifier)
            ..begin();
          expect(container.read(networkReconcilingProvider), isTrue);
          async.elapse(
            NetworkReconcilingController.maxHold -
                const Duration(milliseconds: 1),
          );
          expect(container.read(networkReconcilingProvider), isTrue);
          expect(kicks, 0);
          async.elapse(const Duration(milliseconds: 1));
          expect(container.read(networkReconcilingProvider), isFalse);
          expect(kicks, 1);
          controller.end();
          expect(kicks, 1);
        });
      },
    );

    group('with a gated connectivity check', () {
      late NavisDatabase database;
      late StreamController<List<ConnectivityResult>> connectivity;
      late ProviderContainer container;
      var kicks = 0;

      setUp(() {
        kicks = 0;
        database = createTestDatabase();
        connectivity = StreamController<List<ConnectivityResult>>();
        container = ProviderContainer(
          overrides: withTestDatabase(
            database,
            overrides: [
              serverConfigStateProvider.overrideWithValue(
                const AsyncData(
                  ServerConfigModel(
                    id: 1,
                    url: 'https://fixture.invalid',
                    username: 'fixture',
                    password: 'synthetic',
                    apiVersion: '1.16.1',
                  ),
                ),
              ),
              networkTypeProvider.overrideWith((_) => NetworkType.wifi),
              connectivityProvider.overrideWith((_) => connectivity.stream),
              nativeNetworkMeteredProvider.overrideWith((_) async => false),
              pingServerProvider.overrideWithValue(() async => 'fixture'),
            ],
          ),
        );
      });

      tearDown(() async {
        container.dispose();
        unawaited(connectivity.close());
        await database.close();
      });

      test(
        'reconciliation holds new work and kicks exactly once when it ends',
        () async {
          final settled = Provider<bool Function()>(
            (ref) =>
                () => networkSettled(ref),
          );
          final probe = Provider<void>(
            (ref) => kickAfterReconciliation(ref, () => kicks++),
          );
          container.read(probe);
          final downloads = container.read(downloadServiceProvider);
          expect(container.read(settled)(), isTrue);
          expect(downloads.effectiveConcurrency, greaterThan(0));

          final reconciling = container.read(networkReconciliationProvider)();
          expect(container.read(settled)(), isFalse);
          expect(downloads.effectiveConcurrency, 0);
          expect(kicks, 0);

          connectivity.add([ConnectivityResult.wifi]);
          await reconciling;
          await pumpEventQueue();
          expect(container.read(settled)(), isTrue);
          expect(downloads.effectiveConcurrency, greaterThan(0));
          expect(kicks, 1);
        },
        skip: !sqliteAvailable,
      );

      test('a resume joining a single-flight reconciliation does not re-begin '
          'the hold', () async {
        final probe = Provider<void>(
          (ref) => kickAfterReconciliation(ref, () => kicks++),
        );
        container.read(probe);
        final first = container.read(networkReconciliationProvider)();
        expect(container.read(networkReconcilingProvider), isTrue);
        final second = container.read(networkReconciliationProvider)();
        expect(identical(first, second), isTrue);
        connectivity.add([ConnectivityResult.wifi]);
        await second;
        expect(container.read(networkReconcilingProvider), isFalse);
        await pumpEventQueue();
        expect(kicks, 1);
      }, skip: !sqliteAvailable);

      test('a throwing reconciliation still clears the hold', () async {
        final reconciling = container.read(networkReconciliationProvider)();
        expect(container.read(networkReconcilingProvider), isTrue);
        connectivity.addError(StateError('connectivity unavailable'));
        await reconciling;
        expect(container.read(networkReconcilingProvider), isFalse);
        await pumpEventQueue();
      }, skip: !sqliteAvailable);
    });
  });

  group('downloads yield to playback loading', () {
    test('radio buffering never holds downloads', () async {
      final database = createTestDatabase();
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            networkTypeProvider.overrideWith((_) => NetworkType.wifi),
            playerStateProvider.overrideWith(
              (ref) => ref.watch(_snapshotHolder),
            ),
          ],
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      final song = const PlaybackSnapshot.idle().copyWith(
        currentSongId: 'song-1',
        processingState: AudioProcessingState.buffering,
      );
      container.listen(downloadServiceProvider, (_, _) {});
      final downloads = container.read(downloadServiceProvider);
      final holder = container.read(_snapshotHolder.notifier);
      holder.set(
        song.copyWith(
          radioStation: const RadioStationMetadata(
            stationId: 'station-1',
            stationName: 'Test Station',
            streamUrl: 'https://example.com/stream',
          ),
        ),
      );
      await pumpEventQueue();
      expect(downloads.holdingForPlayback, isFalse);
      holder.set(song);
      await pumpEventQueue();
      expect(downloads.holdingForPlayback, isTrue);
    }, skip: !sqliteAvailable);

    test(
      'a service built while a network track is loading holds new downloads',
      () async {
        final database = createTestDatabase();
        final container = ProviderContainer(
          overrides: withTestDatabase(
            database,
            overrides: [
              networkTypeProvider.overrideWith((_) => NetworkType.wifi),
              playerStateProvider.overrideWith(
                (ref) => ref.watch(_snapshotHolder),
              ),
            ],
          ),
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });
        final holder = container.read(_snapshotHolder.notifier);
        holder.set(
          const PlaybackSnapshot.idle().copyWith(
            currentSongId: 'song-1',
            processingState: AudioProcessingState.buffering,
            queueSongIds: ['song-1', 'song-2'],
          ),
        );
        await pumpEventQueue();
        container.listen(downloadServiceProvider, (_, _) {});
        final downloads = container.read(downloadServiceProvider);
        await pumpEventQueue();
        expect(downloads.holdingForPlayback, isTrue);
        // Files of queued songs are kept through a quality change.
        expect(downloads.playerQueue, ['song-1', 'song-2']);
        holder.set(const PlaybackSnapshot.idle());
        await pumpEventQueue();
        expect(downloads.holdingForPlayback, isFalse);
      },
      skip: !sqliteAvailable,
    );
  });

  group('appearance providers', () {
    test('expose persisted preferences and defaults while loading', () async {
      final settings = StreamController<AppSettingsModel>();
      final container = ProviderContainer(
        overrides: [appSettingsProvider.overrideWith((ref) => settings.stream)],
      );
      addTearDown(() async {
        container.dispose();
        await settings.close();
      });
      container.listen(oledForAutoProvider, (_, _) {});
      container.listen(flatSurfacesProvider, (_, _) {});
      container.listen(nightScheduleProvider, (_, _) {});
      container.listen(colorStyleProvider, (_, _) {});
      expect(container.read(oledForAutoProvider), isFalse);
      expect(container.read(flatSurfacesProvider), isFalse);
      expect(
        container.read(nightScheduleProvider),
        const NightSchedule(
          enabled: false,
          startMinutes: 1320,
          endMinutes: 420,
        ),
      );
      expect(container.read(colorStyleProvider), NavisColorStyle.neutral);

      settings.add(
        const AppSettingsModel.defaults().copyWith(
          oledForAuto: true,
          flatSurfaces: true,
          nightScheduleEnabled: true,
          nightScheduleStartMinutes: 1200,
          nightScheduleEndMinutes: 480,
          colorStyle: 'immersive',
        ),
      );
      await container.pump();
      expect(container.read(oledForAutoProvider), isTrue);
      expect(container.read(flatSurfacesProvider), isTrue);
      expect(
        container.read(nightScheduleProvider),
        const NightSchedule(enabled: true, startMinutes: 1200, endMinutes: 480),
      );
      expect(container.read(colorStyleProvider), NavisColorStyle.immersive);
    });
  });

  group('effectiveDarkProvider', () {
    // 20:00 to 07:00, crossing midnight.
    const window = NightSchedule(
      enabled: true,
      startMinutes: 1200,
      endMinutes: 420,
    );

    ProviderContainer build({
      String mode = 'system',
      String source = 'schedule',
      NightSchedule dark = window,
      Brightness brightness = Brightness.light,
      required DateTime Function() now,
    }) {
      final container = ProviderContainer(
        overrides: [
          themeModeProvider.overrideWithValue(mode),
          autoThemeSourceProvider.overrideWithValue(source),
          autoDarkScheduleProvider.overrideWithValue(dark),
          nowProvider.overrideWithValue(now),
        ],
      );
      addTearDown(container.dispose);
      container
        ..read(platformBrightnessProvider.notifier).set(brightness)
        ..listen(effectiveDarkProvider, (_, _) {});
      return container;
    }

    test('the auto settings default to following the device', () async {
      final settings = StreamController<AppSettingsModel>();
      final container = ProviderContainer(
        overrides: [appSettingsProvider.overrideWith((ref) => settings.stream)],
      );
      addTearDown(() async {
        container.dispose();
        await settings.close();
      });
      container
        ..listen(autoThemeSourceProvider, (_, _) {})
        ..listen(autoDarkScheduleProvider, (_, _) {});
      expect(container.read(autoThemeSourceProvider), 'device');
      expect(
        container.read(autoDarkScheduleProvider),
        const NightSchedule(enabled: true, startMinutes: 1200, endMinutes: 420),
      );
      settings.add(
        const AppSettingsModel.defaults().copyWith(
          autoThemeSource: 'schedule',
          autoDarkStartMinutes: 1260,
          autoDarkEndMinutes: 360,
        ),
      );
      await container.pump();
      expect(container.read(autoThemeSourceProvider), 'schedule');
      expect(
        container.read(autoDarkScheduleProvider),
        const NightSchedule(enabled: true, startMinutes: 1260, endMinutes: 360),
      );
    });

    test('the platform brightness is seeded from the platform', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        container.read(platformBrightnessProvider),
        PlatformDispatcher.instance.platformBrightness,
      );
    });

    test('is null unless the theme mode is Auto', () {
      for (final mode in ['light', 'dark', 'oled']) {
        final container = build(
          mode: mode,
          now: () => DateTime(2026, 10, 8, 23),
        );
        expect(container.read(effectiveDarkProvider), isNull, reason: mode);
      }
    });

    test('device source follows the platform brightness', () {
      final container = build(
        source: 'device',
        now: () => DateTime(2026, 10, 8, 23),
      );
      expect(container.read(effectiveDarkProvider), isFalse);
      container.read(platformBrightnessProvider.notifier).set(Brightness.dark);
      expect(container.read(effectiveDarkProvider), isTrue);
    });

    test('schedule source ignores the platform brightness', () {
      final container = build(
        brightness: Brightness.dark,
        now: () => DateTime(2026, 10, 8, 12),
      );
      expect(container.read(effectiveDarkProvider), isFalse);
    });

    for (final (hour, minute, dark) in <(int, int, bool)>[
      (12, 0, false),
      (19, 59, false),
      (20, 0, true),
      (23, 30, true),
      (3, 0, true),
      (6, 59, true),
      (7, 0, false),
    ]) {
      test('a window across midnight at $hour:$minute is dark: $dark', () {
        final container = build(now: () => DateTime(2026, 10, 8, hour, minute));
        expect(container.read(effectiveDarkProvider), dark);
      });
    }

    test('equal start and end times are never dark', () {
      final container = build(
        dark: const NightSchedule(
          enabled: true,
          startMinutes: 600,
          endMinutes: 600,
        ),
        now: () => DateTime(2026, 10, 8, 10),
      );
      expect(container.read(effectiveDarkProvider), isFalse);
    });

    test('a same-day window is dark only inside it', () {
      const day = NightSchedule(
        enabled: true,
        startMinutes: 480,
        endMinutes: 1020,
      );
      expect(
        build(
          dark: day,
          now: () => DateTime(2026, 10, 8, 12),
        ).read(effectiveDarkProvider),
        isTrue,
      );
      expect(
        build(
          dark: day,
          now: () => DateTime(2026, 10, 8, 18),
        ).read(effectiveDarkProvider),
        isFalse,
      );
    });

    test('switches exactly at the boundaries and cancels its timer', () {
      fakeAsync((async) {
        final initial = DateTime(2026, 10, 8, 19, 59, 59);
        final container = build(now: () => initial.add(async.elapsed));
        final values = <bool?>[];
        container.listen(effectiveDarkProvider, (_, next) => values.add(next));
        expect(container.read(effectiveDarkProvider), isFalse);
        expect(async.nonPeriodicTimerCount, 1);
        async.elapse(const Duration(seconds: 1));
        expect(values, [true]);
        expect(async.nonPeriodicTimerCount, 1);
        // The recheck cap keeps the timer within fifteen minutes.
        async.elapse(const Duration(hours: 11));
        expect(values, [true, false]);
        container.dispose();
        expect(async.nonPeriodicTimerCount, 0);
      });
    });

    test('device source and non-Auto modes arm no timer', () {
      fakeAsync((async) {
        build(source: 'device', now: () => DateTime(2026, 10, 8, 12));
        build(mode: 'dark', now: () => DateTime(2026, 10, 8, 12));
        expect(async.nonPeriodicTimerCount, 0);
      });
    });

    test('re-evaluates the wall clock when invalidated on resume', () {
      var now = DateTime(2026, 10, 8, 12);
      final container = build(now: () => now);
      expect(container.read(effectiveDarkProvider), isFalse);
      now = DateTime(2026, 10, 8, 22);
      expect(container.read(effectiveDarkProvider), isFalse);
      container.invalidate(effectiveDarkProvider);
      expect(container.read(effectiveDarkProvider), isTrue);
    });
  });

  group('effectiveColorStyleProvider', () {
    const schedule = NightSchedule(
      enabled: true,
      startMinutes: 1320,
      endMinutes: 420,
    );

    for (final hour in [3, 7, 12, 22]) {
      test('resolves the colour style at hour $hour', () {
        final container = ProviderContainer(
          overrides: [
            colorStyleProvider.overrideWithValue(NavisColorStyle.pastel),
            nightScheduleProvider.overrideWithValue(schedule),
            nowProvider.overrideWithValue(() => DateTime(2026, 10, 8, hour)),
          ],
        );
        addTearDown(container.dispose);
        container.listen(effectiveColorStyleProvider, (_, _) {});
        expect(
          container.read(effectiveColorStyleProvider),
          hour == 3 || hour == 22
              ? NavisColorStyle.night
              : NavisColorStyle.pastel,
        );
      });
    }

    test('follows the user style and cancels timers on recomputation', () {
      fakeAsync((async) {
        final container = ProviderContainer(
          overrides: [
            colorStyleProvider.overrideWithValue(NavisColorStyle.pastel),
            nightScheduleProvider.overrideWithValue(schedule),
            nowProvider.overrideWithValue(() => DateTime(2026, 10, 8, 12)),
          ],
        );
        addTearDown(container.dispose);
        container.listen(effectiveColorStyleProvider, (_, _) {});
        expect(
          container.read(effectiveColorStyleProvider),
          NavisColorStyle.pastel,
        );
        expect(async.nonPeriodicTimerCount, 1);
        container.updateOverrides([
          colorStyleProvider.overrideWithValue(NavisColorStyle.immersive),
          nightScheduleProvider.overrideWithValue(schedule),
          nowProvider.overrideWithValue(() => DateTime(2026, 10, 8, 12)),
        ]);
        // Drain Riverpod's zero-delay scheduler before counting boundary timers.
        async.elapse(Duration.zero);
        async.flushMicrotasks();
        expect(
          container.read(effectiveColorStyleProvider),
          NavisColorStyle.immersive,
        );
        expect(async.nonPeriodicTimerCount, 1);
        container.dispose();
        expect(async.nonPeriodicTimerCount, 0);
      });
    });

    test('switches exactly at start and end and rearms the timer', () {
      fakeAsync((async) {
        final initial = DateTime(2026, 10, 8, 21, 59, 59);
        final container = ProviderContainer(
          overrides: [
            colorStyleProvider.overrideWithValue(NavisColorStyle.pastel),
            nightScheduleProvider.overrideWithValue(schedule),
            nowProvider.overrideWithValue(() => initial.add(async.elapsed)),
          ],
        );
        addTearDown(container.dispose);
        final styles = <NavisColorStyle>[];
        container.listen(
          effectiveColorStyleProvider,
          (_, next) => styles.add(next),
        );
        expect(
          container.read(effectiveColorStyleProvider),
          NavisColorStyle.pastel,
        );
        async.elapse(const Duration(milliseconds: 999));
        expect(styles, isEmpty);
        async.elapse(const Duration(milliseconds: 1));
        async.flushMicrotasks();
        expect(styles, [NavisColorStyle.night]);
        expect(async.nonPeriodicTimerCount, 1);
        async.elapse(
          const Duration(hours: 9) - const Duration(milliseconds: 1),
        );
        expect(styles, [NavisColorStyle.night]);
        async.elapse(const Duration(milliseconds: 1));
        async.flushMicrotasks();
        expect(styles, [NavisColorStyle.night, NavisColorStyle.pastel]);
        expect(async.nonPeriodicTimerCount, 1);
        container.dispose();
        expect(async.nonPeriodicTimerCount, 0);
      });
    });

    test(
      'detects a suspended wall-clock jump within fifteen timer minutes',
      () {
        fakeAsync((async) {
          var wallClock = DateTime(2026, 10, 8, 12);
          final container = ProviderContainer(
            overrides: [
              colorStyleProvider.overrideWithValue(NavisColorStyle.pastel),
              nightScheduleProvider.overrideWithValue(schedule),
              nowProvider.overrideWithValue(() => wallClock),
            ],
          );
          container.listen(effectiveColorStyleProvider, (_, _) {});
          expect(
            container.read(effectiveColorStyleProvider),
            NavisColorStyle.pastel,
          );
          wallClock = DateTime(2026, 10, 8, 23);
          async.elapse(const Duration(minutes: 15));
          async.flushMicrotasks();
          expect(
            container.read(effectiveColorStyleProvider),
            NavisColorStyle.night,
          );
          wallClock = DateTime(2026, 10, 9, 8);
          async.elapse(const Duration(minutes: 15));
          async.flushMicrotasks();
          expect(
            container.read(effectiveColorStyleProvider),
            NavisColorStyle.pastel,
          );
          container.dispose();
          expect(async.nonPeriodicTimerCount, 0);
        });
      },
    );

    test('disabled schedule uses the user style without a timer', () {
      fakeAsync((async) {
        final container = ProviderContainer(
          overrides: [
            colorStyleProvider.overrideWithValue(NavisColorStyle.immersive),
            nightScheduleProvider.overrideWithValue(
              const NightSchedule(
                enabled: false,
                startMinutes: 1320,
                endMinutes: 420,
              ),
            ),
            nowProvider.overrideWithValue(() => DateTime(2026, 10, 8, 22)),
          ],
        );
        addTearDown(container.dispose);
        container.listen(effectiveColorStyleProvider, (_, _) {});
        expect(
          container.read(effectiveColorStyleProvider),
          NavisColorStyle.immersive,
        );
        expect(async.nonPeriodicTimerCount, 0);
      });
    });
  });

  setUpAll(() {
    registerFallbackValue(const AppSettingsModel.defaults());
  });

  group('app providers', () {
    test(
      'the playback fake records the expandMatchFlows it is given',
      () async {
        final handler = _FakePlaybackHandler();
        addTearDown(handler.dispose);

        await handler.replaceQueue(<String>['a']);
        await handler.replaceQueue(<String>['a'], expandMatchFlows: false);
        await handler.replaceQueueWithData(<SongsTableData>[
          const SongsTableData(
            id: 'b',
            title: 'B',
            isProvisional: false,
            isExternal: false,
          ),
        ], expandMatchFlows: false);

        expect(handler.replaceQueueExpandFlags, <bool>[true, false, false]);
      },
    );

    test(
      'desktop volume hydrates, persists mute, and restores audible level',
      () async {
        final handler = _FakePlaybackHandler();
        final repository = _MockSettingsRepository();
        when(
          () => repository.saveDesktopPlaybackVolume(
            volume: any(named: 'volume'),
            lastAudibleVolume: any(named: 'lastAudibleVolume'),
          ),
        ).thenAnswer((_) async {});
        final container = ProviderContainer(
          overrides: [
            audioHandlerProvider.overrideWithValue(handler),
            settingsRepositoryProvider.overrideWithValue(repository),
            desktopVolumePersistenceEnabledProvider.overrideWithValue(true),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await handler.dispose();
        });

        final controller = container.read(playbackVolumeProvider.notifier);
        controller.hydrate(volume: 0, lastAudibleVolume: 0.37);
        expect(container.read(playbackVolumeProvider), 0);
        expect(controller.hydrated, isTrue);

        expect(await controller.toggleMute(), 0.37);
        expect(handler.volume, 0.37);
        verify(
          () => repository.saveDesktopPlaybackVolume(
            volume: 0.37,
            lastAudibleVolume: 0.37,
          ),
        ).called(1);

        expect(await controller.setVolume(0, persistImmediately: true), 0);
        expect(controller.lastAudibleVolume, 0.37);
        verify(
          () => repository.saveDesktopPlaybackVolume(
            volume: 0,
            lastAudibleVolume: 0.37,
          ),
        ).called(1);
      },
    );

    test('a volume changed right before the exit is saved', () async {
      final handler = _FakePlaybackHandler();
      final repository = _MockSettingsRepository();
      final saved = <double>[];
      final firstWrite = Completer<void>();
      final olderWrite = Completer<void>();
      when(
        () => repository.saveDesktopPlaybackVolume(
          volume: any(named: 'volume'),
          lastAudibleVolume: any(named: 'lastAudibleVolume'),
        ),
      ).thenAnswer((call) async {
        saved.add(call.namedArguments[#volume] as double);
        if (saved.length == 1) await firstWrite.future;
        if (saved.last == 0.7) await olderWrite.future;
      });
      final container = ProviderContainer(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsRepositoryProvider.overrideWithValue(repository),
          desktopVolumePersistenceEnabledProvider.overrideWithValue(true),
          savePlaybackNowProvider.overrideWithValue(() async {}),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });
      final controller = container.read(playbackVolumeProvider.notifier);
      final exit = container.read(beforeExitProvider);

      // An older write still runs while the newer value waits on its timer.
      final older = controller.setVolume(0.6, persistImmediately: true);
      await pumpEventQueue();
      await controller.setVolume(0.3);
      firstWrite.complete();
      await older;
      await exit();
      expect(saved, [0.6, 0.3]);

      await exit();
      expect(saved, [0.6, 0.3], reason: 'nothing left to save');

      final applying = controller.setVolume(0.2);
      await exit();
      expect(saved.last, 0.2, reason: 'the player still applied it');
      await applying;

      // An older write that ends meanwhile must not take the entry out.
      final writing = controller.setVolume(0.7, persistImmediately: true);
      await pumpEventQueue();
      final taken = Completer<void>();
      handler.volumeGate = taken.future;
      final later = controller.setVolume(0.1);
      olderWrite.complete();
      await writing;
      await pumpEventQueue();
      await exit();
      expect(saved.last, 0.1);
      taken.complete();
      await later;
    });

    test('mobile volume remains session-only', () async {
      final handler = _FakePlaybackHandler();
      final repository = _MockSettingsRepository();
      final container = ProviderContainer(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          settingsRepositoryProvider.overrideWithValue(repository),
          desktopVolumePersistenceEnabledProvider.overrideWithValue(false),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });

      final controller = container.read(playbackVolumeProvider.notifier);
      controller.hydrate(volume: 0.25, lastAudibleVolume: 0.25);
      expect(container.read(playbackVolumeProvider), 1);
      expect(controller.hydrated, isFalse);

      await controller.setVolume(0.42, persistImmediately: true);
      expect(handler.volume, 0.42);
      verifyNever(
        () => repository.saveDesktopPlaybackVolume(
          volume: any(named: 'volume'),
          lastAudibleVolume: any(named: 'lastAudibleVolume'),
        ),
      );
    });

    test(
      'desktop volume coalesces drag persistence to the latest value',
      () async {
        final handler = _FakePlaybackHandler();
        final repository = _MockSettingsRepository();
        when(
          () => repository.saveDesktopPlaybackVolume(
            volume: any(named: 'volume'),
            lastAudibleVolume: any(named: 'lastAudibleVolume'),
          ),
        ).thenAnswer((_) async {});
        final container = ProviderContainer(
          overrides: [
            audioHandlerProvider.overrideWithValue(handler),
            settingsRepositoryProvider.overrideWithValue(repository),
            desktopVolumePersistenceEnabledProvider.overrideWithValue(true),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await handler.dispose();
        });

        final controller = container.read(playbackVolumeProvider.notifier);
        controller.hydrate(volume: 1, lastAudibleVolume: 1);
        await controller.setVolume(0.2);
        await controller.setVolume(0.4);
        await controller.setVolume(0.6);
        await Future<void>.delayed(const Duration(milliseconds: 300));

        verify(
          () => repository.saveDesktopPlaybackVolume(
            volume: 0.6,
            lastAudibleVolume: 0.6,
          ),
        ).called(1);
        verifyNoMoreInteractions(repository);
      },
    );

    test(
      'desktop volume can surface persistence failures to diagnostics',
      () async {
        final handler = _FakePlaybackHandler();
        final repository = _MockSettingsRepository();
        when(
          () => repository.saveDesktopPlaybackVolume(
            volume: any(named: 'volume'),
            lastAudibleVolume: any(named: 'lastAudibleVolume'),
          ),
        ).thenThrow(StateError('write failed'));
        final container = ProviderContainer(
          overrides: [
            audioHandlerProvider.overrideWithValue(handler),
            settingsRepositoryProvider.overrideWithValue(repository),
            desktopVolumePersistenceEnabledProvider.overrideWithValue(true),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await handler.dispose();
        });

        final controller = container.read(playbackVolumeProvider.notifier);
        controller.hydrate(volume: 1, lastAudibleVolume: 1);

        await expectLater(
          controller.setVolume(
            0.37,
            persistImmediately: true,
            throwOnPersistenceFailure: true,
          ),
          throwsStateError,
        );
        expect(handler.volume, 0.37);
        expect(container.read(playbackVolumeProvider), 0.37);
      },
    );

    test('playbackBufferStateProvider yields current and live state', () async {
      final handler = _FakePlaybackHandler();
      final container = ProviderContainer(
        overrides: [audioHandlerProvider.overrideWithValue(handler)],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });

      final nextState = Completer<PlaybackBufferState>();
      final subscription = container.listen(playbackBufferStateProvider, (
        _,
        next,
      ) {
        final value = next.asData?.value;
        if (value?.songId == 'song-1' && !nextState.isCompleted) {
          nextState.complete(value);
        }
      });
      addTearDown(subscription.close);

      expect(
        await container.read(playbackBufferStateProvider.future),
        isA<PlaybackBufferState>()
            .having((state) => state.songId, 'songId', isNull)
            .having(
              (state) => state.bufferedPosition,
              'bufferedPosition',
              Duration.zero,
            ),
      );

      handler.emitBufferState(
        const PlaybackBufferState(
          songId: 'song-1',
          bufferedPosition: Duration(seconds: 45),
        ),
      );

      expect(
        await nextState.future,
        isA<PlaybackBufferState>()
            .having((state) => state.songId, 'songId', 'song-1')
            .having(
              (state) => state.bufferedPosition,
              'bufferedPosition',
              const Duration(seconds: 45),
            ),
      );
    });

    test('subsonicApiProvider returns null when server config missing', () {
      final container = ProviderContainer(
        overrides: [
          serverConfigStateProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(subsonicApiProvider), isNull);
    });

    test('subsonicApiProvider returns null when password is unavailable', () {
      final container = ProviderContainer(
        overrides: [
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(
              ServerConfigModel(
                url: 'https://example.com',
                username: 'alice',
                password: '',
                apiVersion: '1.16.1',
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(subsonicApiProvider), isNull);
    });

    test(
      'network and streaming quality providers use persisted settings profiles',
      () async {
        final container = ProviderContainer(
          overrides: [
            networkTypeProvider.overrideWith((_) => NetworkType.cellular),
            appSettingsProvider.overrideWithValue(
              const AsyncData(
                AppSettingsModel(
                  wifiMaxBitRate: null,
                  wifiFormat: null,
                  cellularMaxBitRate: 128,
                  cellularFormat: 'aac',
                  scrobbleEnabled: true,
                  gaplessEnabled: true,
                  skipSilenceEnabled: false,
                  showAlbumsPage: true,
                  showRadioPage: true,
                  showPlaylistsPage: true,
                  showArtistsPage: true,
                  showLikedPage: true,

                  wifiOnlyDownloads: false,
                  autoDownloadStarredOnWifi: false,
                  customDownloadFolderEnabled: false,
                  customDownloadFolderPath: null,
                  themeMode: 'dark',
                  colorStyle: 'neutral',
                  oledForAuto: false,
                  nightScheduleEnabled: false,
                  nightScheduleStartMinutes: 1320,
                  nightScheduleEndMinutes: 420,
                  flatSurfaces: false,
                  colorSchemeSeed: null,
                  appLocale: null,
                  crossfadeEnabled: false,
                  crossfadeDurationSeconds: 5,
                  crossfadeType: 'normal',
                  dynamicAlbumColorEnabled: false,
                  updateCheckEnabled: true,
                  updateChannel: 'stable',
                  syncIntervalMinutes: 60,
                  useLrclib: true,
                  legacyInstantMixEnabled: false,
                  replayGainMode: 'off',
                  replayGainPreamp: 0,
                  playbackSpeed: 1,
                  albumGridDensity: null,
                  coverArtShape: 'rounded',
                  nowPlayingArtShape: 'rounded',
                  miniPlayerArtShape: 'rounded',
                  artistCardShape: 'circle',
                  artistViewMode: 'grid',
                  homeSectionOrder: null,
                  homeSectionsHidden: null,
                  libraryPageOrder: null,
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(networkTypeProvider), NetworkType.cellular);
        final quality = container.read(activeStreamingQualityProvider);
        expect(quality.maxBitRate, 128);
        expect(quality.format, 'aac');
      },
    );

    test('activeStreamingQualityProvider falls back to defaults when settings unavailable', () async {
      final container = ProviderContainer(
        overrides: [
          networkTypeProvider.overrideWith((_) => NetworkType.cellular),
          appSettingsProvider.overrideWithValue(
            const AsyncLoading<AppSettingsModel>(),
          ),
        ],
      );
      addTearDown(container.dispose);

      final quality = container.read(activeStreamingQualityProvider);
      expect(quality.maxBitRate, 192);
      expect(quality.format, 'opus');
    });

    test(
      'visibleLibrarySectionsProvider applies custom order and visibility',
      () {
        final container = ProviderContainer(
          overrides: [
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(
                  showAlbumsPage: false,
                  showArtistsPage: false,
                  showGenresPage: false,
                  showPlaylistsPage: false,
                  libraryPageOrder: <String>[
                    'liked',
                    'albums',
                    'liked',
                    'unknown',
                  ],
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(libraryPageOrderProvider), <LibrarySection>[
          LibrarySection.liked,
          LibrarySection.albums,
          LibrarySection.artists,
          LibrarySection.genres,
          LibrarySection.playlists,
          LibrarySection.radio,
          LibrarySection.downloaded,
        ]);
        expect(container.read(visibleLibrarySectionsProvider), <LibrarySection>[
          LibrarySection.liked,
          LibrarySection.radio,
          LibrarySection.downloaded,
        ]);
      },
    );

    test('the hidden marker switches the Downloaded page off', () {
      final container = ProviderContainer(
        overrides: [
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                libraryPageOrder: <String>[
                  'downloaded',
                  'albums',
                  hiddenDownloadedPageMarker,
                ],
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(showDownloadedPageProvider), isFalse);
      expect(
        container.read(visibleLibrarySectionsProvider),
        isNot(contains(LibrarySection.downloaded)),
      );
      // Still ordered, so switching it back on restores its slot.
      expect(
        container.read(libraryPageOrderProvider).first,
        LibrarySection.downloaded,
      );
    });

    test('artistsProvider streams rows from drift database', () async {
      final database = NavisDatabase(NativeDatabase.memory());
      final artistsCompleter = Completer<List<ArtistsTableData>>();
      final container = ProviderContainer(
        overrides: [navisDatabaseProvider.overrideWithValue(database)],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final subscription = container.listen<AsyncValue<List<ArtistsTableData>>>(
        artistsProvider,
        (_, next) {
          next.whenData((artists) {
            if (artists.isNotEmpty && !artistsCompleter.isCompleted) {
              artistsCompleter.complete(artists);
            }
          });
        },
        fireImmediately: true,
      );
      addTearDown(subscription.close);

      await database.libraryDao.replaceArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(id: 'a1', name: 'Artist 1'),
      ]);

      final artists = await artistsCompleter.future.timeout(
        const Duration(seconds: 5),
      );
      expect(artists.single.id, 'a1');
    }, skip: !sqliteAvailable);

    test('subsonicApiProvider builds client when server config exists', () {
      final database = createTestDatabase();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          networkTypeProvider.overrideWith((_) => NetworkType.other),
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(
              ServerConfigModel(
                url: 'https://example.com',
                username: 'alice',
                password: 'secret',
                apiVersion: '1.16.1',
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(subsonicApiProvider), isNotNull);
    });

    test('subsonicApiProvider keeps its client for sync metadata updates', () {
      final database = createTestDatabase();
      addTearDown(database.close);
      final initial = ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      );
      final configState =
          NotifierProvider<
            _MutableServerConfigState,
            AsyncValue<ServerConfigModel?>
          >(_MutableServerConfigState.new);
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          networkTypeProvider.overrideWith((_) => NetworkType.other),
          serverConfigStateProvider.overrideWith(
            (ref) => ref.watch(configState),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(configState.notifier).set(initial);
      final original = container.read(subsonicApiProvider)!;
      container
          .read(configState.notifier)
          .set(
            initial.copyWith(capabilitiesJson: '{"navis":{"lastChecked":1}}'),
          );

      expect(container.read(subsonicApiProvider), same(original));
    });

    test('subsonicApiProvider builds a legacy client and keeps it for '
        'sync metadata updates', () {
      final database = createTestDatabase();
      addTearDown(database.close);
      const initial = ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
        useLegacyAuth: true,
      );
      final configState =
          NotifierProvider<
            _MutableServerConfigState,
            AsyncValue<ServerConfigModel?>
          >(_MutableServerConfigState.new);
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          networkTypeProvider.overrideWith((_) => NetworkType.other),
          serverConfigStateProvider.overrideWith(
            (ref) => ref.watch(configState),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(configState.notifier).set(initial);
      final original = container.read(subsonicApiProvider)!;
      expect(original.authConfig.authType, SubsonicAuthType.legacyPassword);
      container
          .read(configState.notifier)
          .set(
            initial.copyWith(capabilitiesJson: '{"navis":{"lastChecked":1}}'),
          );

      expect(container.read(subsonicApiProvider), same(original));
    });

    test(
      'in-flight API usage survives a network-driven client rebuild',
      () async {
        final database = createTestDatabase();
        addTearDown(database.close);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final requestReceived = Completer<HttpRequest>();
        final releaseResponse = Completer<void>();
        server.listen((request) async {
          requestReceived.complete(request);
          await releaseResponse.future;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode(<String, Object>{
              'subsonic-response': <String, Object>{
                'status': 'ok',
                'version': '1.16.1',
                'artists': <String, Object>{
                  'index': <Object>[
                    <String, Object>{
                      'artist': <Object>[
                        <String, Object>{'id': 'artist-1', 'name': 'Artist 1'},
                      ],
                    },
                  ],
                },
              },
            }),
          );
          await request.response.close();
        });
        var networkType = NetworkType.other;
        final container = ProviderContainer(
          overrides: [
            navisDatabaseProvider.overrideWithValue(database),
            networkTypeProvider.overrideWith((_) => networkType),
            serverConfigStateProvider.overrideWithValue(
              AsyncData(
                ServerConfigModel(
                  url: 'http://${server.address.host}:${server.port}',
                  username: 'alice',
                  password: 'secret',
                  apiVersion: '1.16.1',
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final original = container.read(subsonicApiProvider)!;
        final artistsFuture = original.getArtists();
        await requestReceived.future;

        networkType = NetworkType.wifi;
        container.invalidate(networkTypeProvider);
        final replacement = container.read(subsonicApiProvider)!;
        expect(replacement, isNot(same(original)));

        releaseResponse.complete();
        final artists = await artistsFuture;
        expect(artists.single.id, 'artist-1');
      },
      skip: !sqliteAvailable,
    );

    test('queueProvider delegates to playback-backed handler', () async {
      final repository = _MockSettingsRepository();
      final handler = _FakePlaybackHandler();
      when(() => repository.saveSettings(any())).thenAnswer((_) async {});
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          audioHandlerProvider.overrideWithValue(handler),
          lyricsPrewarmProvider.overrideWithValue((_) async {}),
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          currentMediaItemProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });

      await container.read(queueProvider.notifier).replace(<String>['song-1']);
      expect(handler.snapshot.queueSongIds, <String>['song-1']);

      await container.read(queueProvider.notifier).add(' song-2 ');
      expect(handler.snapshot.queueSongIds, <String>['song-1', 'song-2']);

      await container.read(queueProvider.notifier).playNext(' song-3 ');
      expect(handler.snapshot.queueSongIds, <String>[
        'song-1',
        'song-3',
        'song-2',
      ]);

      await container.read(queueProvider.notifier).reorder(2, 1);
      expect(handler.snapshot.queueSongIds, <String>[
        'song-1',
        'song-2',
        'song-3',
      ]);

      await container.read(queueProvider.notifier).clear();
      expect(handler.snapshot.queueSongIds, isEmpty);
    });

    test('queueProvider replacement reset signal can be suppressed', () async {
      final handler = _FakePlaybackHandler();
      final container = ProviderContainer(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          lyricsPrewarmProvider.overrideWithValue((_) async {}),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });

      expect(container.read<int>(regularQueueReplacementEpochProvider), 0);

      await container.read(queueProvider.notifier).replace(<String>[
        'seed',
      ], notifyMixSessionReset: false);
      expect(container.read<int>(regularQueueReplacementEpochProvider), 0);

      await container.read(queueProvider.notifier).replace(<String>['new']);
      expect(container.read<int>(regularQueueReplacementEpochProvider), 1);
    });

    test('queueProvider prewarms lyrics only for a small window', () async {
      final database = NavisDatabase(NativeDatabase.memory());
      final ids = List<String>.generate(50, (index) => 'song-$index');
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        for (final id in ids) SongsTableCompanion.insert(id: id, title: id),
      ]);
      final handler = _FakePlaybackHandler();
      final prewarmed = <String>[];
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          audioHandlerProvider.overrideWithValue(handler),
          lyricsPrewarmProvider.overrideWithValue((id) async {
            prewarmed.add(id);
          }),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
        await database.close();
      });

      await container.read(queueProvider.notifier).replace(ids, startIndex: 10);

      expect(prewarmed, <String>['song-10', 'song-11', 'song-12']);
    });

    test(
      'queueProvider prewarms lyrics without blocking replacement',
      () async {
        final database = NavisDatabase(NativeDatabase.memory());
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            id: 'song-1',
            title: 'Bring Me To Life',
            artistName: const Value('Evanescence'),
          ),
        ]);
        final handler = _FakePlaybackHandler();
        final lrclib = _MockLrclibClient();
        final searchStarted = Completer<void>();
        final releaseSearch = Completer<void>();
        when(
          () => lrclib.searchLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
          ),
        ).thenAnswer((_) async {
          if (!searchStarted.isCompleted) {
            searchStarted.complete();
          }
          await releaseSearch.future;
          return const <LrclibLyrics>[
            LrclibLyrics(
              artistName: 'Evanescence',
              trackName: 'Bring Me To Life',
              syncedLyrics: '[00:01.00]wake me up',
            ),
          ];
        });
        when(
          () => lrclib.getLyrics(
            artist: 'Evanescence',
            title: 'Bring Me To Life',
            album: 'Fallen',
            duration: 235,
          ),
        ).thenAnswer((_) async => null);
        final container = ProviderContainer(
          overrides: [
            navisDatabaseProvider.overrideWithValue(database),
            audioHandlerProvider.overrideWithValue(handler),
            lrclibClientProvider.overrideWithValue(lrclib),
            subsonicApiProvider.overrideWithValue(null),
            appSettingsProvider.overrideWithValue(
              const AsyncData(AppSettingsModel.defaults()),
            ),
            currentMediaItemProvider.overrideWithValue(const AsyncData(null)),
          ],
        );
        addTearDown(() async {
          if (!releaseSearch.isCompleted) {
            releaseSearch.complete();
          }
          container.dispose();
          await handler.dispose();
          await database.close();
        });

        await container
            .read(queueProvider.notifier)
            .replace(<String>['song-1'])
            .timeout(const Duration(seconds: 1));

        expect(handler.snapshot.queueSongIds, <String>['song-1']);
        await searchStarted.future.timeout(const Duration(seconds: 1));
        releaseSearch.complete();
        ExternalLyricsCacheTableData? cached;
        for (var i = 0; i < 20; i++) {
          cached = await database.libraryDao.getExternalLyricsCache('song-1');
          if (cached != null) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(cached?.source, LyricsSource.lrclibSynced.name);
      },
      skip: !sqliteAvailable,
    );

    test('queueProvider clear retains playback adjustments', () async {
      final repository = _MockSettingsRepository();
      final handler = _FakePlaybackHandler();
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          audioHandlerProvider.overrideWithValue(handler),
          lyricsPrewarmProvider.overrideWithValue((_) async {}),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(playbackSpeed: 1.5),
            ),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });

      await container.read(queueProvider.notifier).replace(<String>['song-1']);
      await container.read(queueProvider.notifier).clear();

      expect(handler.snapshot.queueSongIds, isEmpty);
      verifyNever(() => repository.saveSettings(any()));
      expect(
        container.read(appSettingsProvider).requireValue.playbackSpeed,
        1.5,
      );
    });

    test(
      'queueProvider normalizes replace IDs and clamps start index',
      () async {
        final handler = _FakePlaybackHandler();
        final container = ProviderContainer(
          overrides: [
            audioHandlerProvider.overrideWithValue(handler),
            lyricsPrewarmProvider.overrideWithValue((_) async {}),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await handler.dispose();
        });

        await container.read(queueProvider.notifier).replace(<String>[
          '  ',
          ' song-1 ',
          '',
          'song-2  ',
        ], startIndex: 99);

        expect(handler.snapshot.queueSongIds, <String>['song-1', 'song-2']);
        expect(handler.snapshot.currentIndex, 1);
        expect(handler.snapshot.currentSongId, 'song-2');

        await container.read(queueProvider.notifier).replace(<String>[
          '   ',
          '',
        ], startIndex: 0);
        expect(handler.snapshot.queueSongIds, isEmpty);

        await container.read(queueProvider.notifier).replace(<String>[
          ' song-4 ',
        ], startIndex: -5);
        expect(handler.snapshot.queueSongIds, <String>['song-4']);
        expect(handler.snapshot.currentIndex, 0);
        expect(handler.snapshot.currentSongId, 'song-4');
      },
    );

    test('queueProvider ignores blank add and playNext input', () async {
      final handler = _FakePlaybackHandler();
      final container = ProviderContainer(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          lyricsPrewarmProvider.overrideWithValue((_) async {}),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });

      await container.read(queueProvider.notifier).replace(<String>[
        'song-1',
      ], startIndex: 0);
      await container.read(queueProvider.notifier).add('   ');
      await container.read(queueProvider.notifier).playNext('   ');

      expect(handler.snapshot.queueSongIds, <String>['song-1']);
    });

    test(
      'queueProvider throws explicit unavailable error when handler missing',
      () async {
        final container = ProviderContainer(overrides: []);
        addTearDown(container.dispose);

        await expectLater(
          container.read(queueProvider.notifier).replace(<String>['song-1']),
          throwsA(
            isA<PlaybackUnavailableException>().having(
              (error) => error.reason,
              'reason',
              PlaybackUnavailableReason.initializing,
            ),
          ),
        );
      },
    );

    for (final credentialError in [true, false]) {
      test('audio initializer rehydrates exhausted credential errors only '
          '(credential: $credentialError)', () async {
        final repository = _MockServerConfigRepository();
        final settings = _MockSettingsRepository();
        final eq = _MockEqRepository();
        final preload = Completer<AppSettingsModel>();
        final error = credentialError
            ? const CredentialReadException()
            : const FormatException('fixture configuration failure');
        const config = ServerConfigModel(
          url: 'https://example.test',
          username: 'fixture',
          password: 'fixture',
          apiVersion: '1.16.1',
        );
        var reads = 0;
        var recovered = false;
        when(repository.watchActiveServer)
            .thenAnswer((_) => const Stream.empty());
        when(repository.getActiveServer).thenAnswer((_) async {
          reads++;
          if (!recovered) throw error;
          return config;
        });
        when(settings.getSettings).thenAnswer((_) => preload.future);
        when(eq.load).thenAnswer(
          (_) async => EqStoredState(
            configuration: EqConfiguration.flat(),
            presets: const [],
          ),
        );
        final container = ProviderContainer(
          retry: navisProviderRetry,
          overrides: [
            serverConfigRepositoryProvider.overrideWithValue(repository),
            annotationSyncDispatcherProvider.overrideWithValue(
              _MockAnnotationSyncDispatcher(),
            ),
            connectivityProvider.overrideWith((_) => Stream.value(const [])),
            settingsRepositoryProvider.overrideWithValue(settings),
            eqRepositoryProvider.overrideWithValue(eq),
            // End this hydration test before constructing native audio.
            navisDatabaseProvider.overrideWith(
              (_) =>
                  throw StateError('Stop before native audio initialization'),
            ),
          ],
        );
        addTearDown(container.dispose);
        container.listen(serverConfigProvider, (_, _) {});
        await expectLater(
          container.read(serverConfigProvider.future),
          throwsA(same(error)),
        );
        expect(reads, credentialError ? 4 : 1);
        final exhaustedReads = reads;
        recovered = true;

        final initialization = container.read(
          audioHandlerInitializerProvider,
        )();
        final stopped = expectLater(
          initialization,
          throwsA(
            predicate<Object>(
              (failure) => failure.toString().contains(
                'Stop before native audio initialization',
              ),
            ),
          ),
        );
        if (credentialError) {
          expect(await container.read(serverConfigProvider.future), config);
          expect(reads, exhaustedReads + 1);
          expect(container.read(serverConfigProvider).asData?.value, config);
        } else {
          await expectLater(
            container.read(serverConfigProvider.future),
            throwsA(same(error)),
          );
          expect(reads, exhaustedReads);
        }
        preload.complete(const AppSettingsModel.defaults());
        await stopped;
      });
    }

    test('audio bootstrap transitions to ready when handler initialization succeeds', () async {
      final handler = _FakePlaybackHandler();
      final container = ProviderContainer(
        overrides: [
          audioHandlerInitializerProvider.overrideWithValue(() async {
            return handler;
          }),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });

      await container.read(audioBootstrapControllerProvider.notifier).retry();
      final bootstrap = container.read(audioBootstrapControllerProvider);

      expect(bootstrap.status, AudioBootstrapStatus.ready);
      expect(bootstrap.handler, same(handler));
      expect(bootstrap.attempt, 1);
      expect(bootstrap.timedOut, isFalse);
      expect(bootstrap.recoveredFromTimeout, isFalse);
      expect(bootstrap.elapsedMs, isNotNull);
      expect(container.read(audioHandlerStateProvider), same(handler));
    });

    group('settled()', () {
      ProviderContainer settledContainer(
        FutureOr<NavisPlaybackHandler> Function() initialize, {
        Duration timeout = const Duration(seconds: 5),
      }) {
        final container = ProviderContainer(
          overrides: [
            audioBootstrapTimeoutProvider.overrideWithValue(timeout),
            audioBootstrapRetryDelayProvider.overrideWithValue(
              const Duration(hours: 1),
            ),
            audioHandlerInitializerProvider.overrideWithValue(
              () async => await initialize(),
            ),
          ],
        );
        addTearDown(container.dispose);
        return container;
      }

      test('completes when the attempt is ready', () async {
        final handler = _FakePlaybackHandler();
        addTearDown(handler.dispose);
        final pending = Completer<NavisPlaybackHandler>();
        final container = settledContainer(() => pending.future);
        final controller = container.read(
          audioBootstrapControllerProvider.notifier,
        );

        controller.ensureInitialized();
        var done = false;
        final waiting = controller.settled().then((_) => done = true);
        await Future<void>.delayed(Duration.zero);
        expect(done, isFalse);

        pending.complete(handler);
        await waiting;
        expect(
          container.read(audioBootstrapControllerProvider).isReady,
          isTrue,
        );
      });

      test('completes when the attempt fails', () async {
        final container = settledContainer(() => throw StateError('boom'));
        final controller = container.read(
          audioBootstrapControllerProvider.notifier,
        )..ensureInitialized();
        await controller.settled();
        expect(
          container.read(audioBootstrapControllerProvider).status,
          AudioBootstrapStatus.failed,
        );
      });

      test(
        'completes at the deadline without joining the stuck construction',
        () async {
          final stuck = Completer<NavisPlaybackHandler>();
          final late = _FakePlaybackHandler();
          addTearDown(() async {
            if (!stuck.isCompleted) stuck.complete(late);
            await Future<void>.delayed(Duration.zero);
            await late.dispose();
          });
          final container = settledContainer(
            () => stuck.future,
            timeout: const Duration(milliseconds: 40),
          );

          final controller = container.read(
            audioBootstrapControllerProvider.notifier,
          )..ensureInitialized();
          await controller.settled();

          final state = container.read(audioBootstrapControllerProvider);
          expect(state.status, AudioBootstrapStatus.failed);
          expect(state.timedOut, isTrue);
          expect(stuck.isCompleted, isFalse);
        },
      );

      test('returns at once when not initializing', () async {
        final handler = _FakePlaybackHandler();
        addTearDown(handler.dispose);
        var calls = 0;
        final container = settledContainer(() {
          calls++;
          return handler;
        });
        final controller = container.read(
          audioBootstrapControllerProvider.notifier,
        );
        await controller.retry();
        await controller.settled();
        expect(calls, 1);
      });

      test('is released when the session is torn down mid-wait', () async {
        final stuck = Completer<NavisPlaybackHandler>();
        final late = _FakePlaybackHandler();
        addTearDown(() async {
          if (!stuck.isCompleted) stuck.complete(late);
          await Future<void>.delayed(Duration.zero);
          await late.dispose();
        });
        final container = settledContainer(() => stuck.future);
        final controller = container.read(
          audioBootstrapControllerProvider.notifier,
        );
        controller.ensureInitialized();
        final waiting = controller.settled();
        await Future<void>.delayed(Duration.zero);

        await controller.abortForSessionTeardown();
        await waiting.timeout(const Duration(seconds: 1));

        expect(
          container.read(audioBootstrapControllerProvider).status,
          AudioBootstrapStatus.failed,
        );
      });

      test('does not start an attempt nobody started', () async {
        var calls = 0;
        final container = settledContainer(() {
          calls++;
          return _FakePlaybackHandler();
        });
        await container
            .read(audioBootstrapControllerProvider.notifier)
            .settled();
        expect(calls, 0);
      });
    });

    test('session reset waits for an in-flight audio bootstrap', () async {
      final initializer = Completer<NavisPlaybackHandler>();
      final handler = _FakePlaybackHandler();
      final container = ProviderContainer(
        overrides: [
          audioHandlerInitializerProvider.overrideWithValue(
            () => initializer.future,
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });

      container
          .read(audioBootstrapControllerProvider.notifier)
          .ensureInitialized();
      var resetCompleted = false;
      final reset = container
          .read(audioBootstrapControllerProvider.notifier)
          .resetSessionAndWait()
          .then((_) => resetCompleted = true);
      await Future<void>.delayed(Duration.zero);
      expect(resetCompleted, isFalse);

      initializer.complete(handler);
      await reset;

      expect(resetCompleted, isTrue);
      expect(handler.resetSessionCalls, 1);
    });

    test('bootstrap teardown retires a late handler before constructing its successor', () async {
      final stuckInitializer = Completer<NavisPlaybackHandler>();
      final staleHandler = _FakePlaybackHandler();
      final freshHandler = _FakePlaybackHandler();
      var initializerCalls = 0;
      final container = ProviderContainer(
        overrides: [
          audioHandlerInitializerProvider.overrideWithValue(() {
            initializerCalls += 1;
            return initializerCalls == 1
                ? stuckInitializer.future
                : Future<NavisPlaybackHandler>.value(freshHandler);
          }),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await staleHandler.dispose();
        await freshHandler.dispose();
      });

      container
          .read(audioBootstrapControllerProvider.notifier)
          .ensureInitialized();
      await Future<void>.delayed(Duration.zero);
      await container
          .read(audioBootstrapControllerProvider.notifier)
          .abortForSessionTeardown();

      expect(
        container.read(audioBootstrapControllerProvider).status,
        AudioBootstrapStatus.failed,
      );
      expect(container.read(audioHandlerStateProvider), isNull);

      final joined = container
          .read(audioBootstrapControllerProvider.notifier)
          .retry();
      expect(initializerCalls, 1);
      stuckInitializer.complete(staleHandler);
      await joined;
      await container.read(audioBootstrapControllerProvider.notifier).retry();
      expect(initializerCalls, 2);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(container.read(audioHandlerStateProvider), same(freshHandler));
    });

    test('saving a new session resumes a retired playback bootstrap', () async {
      final repository = _MockServerConfigRepository();
      final first = _FakePlaybackHandler();
      final fresh = _FakePlaybackHandler();
      final config = ServerConfigModel(
        url: 'https://example.com',
        username: 'fixture',
        password: 'synthetic',
        apiVersion: '1.16.1',
      );
      ServerConfigModel? active;
      when(repository.watchActiveServer)
          .thenAnswer((_) => const Stream.empty());
      when(repository.getActiveServer).thenAnswer((_) async => active);
      when(() => repository.save(config))
          .thenAnswer((_) async => active = config);
      when(() => repository.compareRetainedServer(config))
          .thenAnswer((_) async => RetainedServerMatch.none);
      var calls = 0;
      final container = ProviderContainer(
        overrides: [
          serverConfigRepositoryProvider.overrideWithValue(repository),
          audioHandlerInitializerProvider.overrideWithValue(
            () async => ++calls == 1 ? first : fresh,
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await first.dispose();
        await fresh.dispose();
      });
      await container.read(serverConfigProvider.future);
      final bootstrap = container.read(
        audioBootstrapControllerProvider.notifier,
      );
      await bootstrap.retry();
      await bootstrap.abortForSessionTeardown();

      await container.read(serverConfigProvider.notifier).save(config);
      await Future<void>.delayed(Duration.zero);

      expect(calls, 2);
      expect(container.read(audioBootstrapControllerProvider).isReady, isTrue);
      expect(container.read(audioHandlerProvider), same(fresh));
    });

    for (final stuck in [false, true]) {
      test(
        'session teardown re-arms normal bootstrap (stuck: $stuck)',
        () async {
          final first = _FakePlaybackHandler();
          final fresh = _FakePlaybackHandler();
          final pending = Completer<NavisPlaybackHandler>();
          var calls = 0;
          final container = ProviderContainer(
            overrides: [
              audioHandlerInitializerProvider.overrideWithValue(() {
                calls++;
                return calls == 1
                    ? (stuck ? pending.future : Future.value(first))
                    : Future.value(fresh);
              }),
            ],
          );
          addTearDown(() async {
            if (stuck && !pending.isCompleted) {
              pending.complete(first);
              await Future<void>.delayed(Duration.zero);
            }
            container.dispose();
            await first.dispose();
            await fresh.dispose();
          });
          final controller = container.read(
            audioBootstrapControllerProvider.notifier,
          );
          if (stuck) {
            controller.ensureInitialized();
            await Future<void>.delayed(Duration.zero);
          } else {
            await controller.retry();
          }
          await controller.abortForSessionTeardown();
          controller.ensureInitialized();
          await Future<void>.delayed(Duration.zero);
          if (stuck) {
            expect(calls, 1);
            pending.complete(first);
            await Future<void>.delayed(Duration.zero);
            controller.ensureInitialized();
            await Future<void>.delayed(Duration.zero);
          }

          expect(calls, 2);
          expect(
            container.read(audioBootstrapControllerProvider).isReady,
            isTrue,
          );
          expect(container.read(audioHandlerProvider), same(fresh));
        },
      );
    }

    test(
      'audio bootstrap timeout can recover when initialization completes late',
      () async {
        final delayedCompleter = Completer<NavisPlaybackHandler>();
        final delayedHandler = _FakePlaybackHandler();

        final container = ProviderContainer(
          overrides: [
            audioBootstrapTimeoutProvider.overrideWith(
              (_) => const Duration(milliseconds: 20),
            ),
            audioHandlerInitializerProvider.overrideWithValue(
              () => delayedCompleter.future,
            ),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await delayedHandler.dispose();
        });

        await container.read(audioBootstrapControllerProvider.notifier).retry();
        final failedState = container.read(audioBootstrapControllerProvider);
        expect(failedState.status, AudioBootstrapStatus.failed);
        expect(failedState.attempt, 1);
        expect(failedState.timedOut, isTrue);
        expect(failedState.recoveredFromTimeout, isFalse);
        expect(failedState.elapsedMs, isNotNull);

        delayedCompleter.complete(delayedHandler);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        final recovered = container.read(audioBootstrapControllerProvider);
        expect(recovered.status, AudioBootstrapStatus.ready);
        expect(recovered.handler, same(delayedHandler));
        expect(recovered.attempt, 1);
        expect(recovered.timedOut, isFalse);
        expect(recovered.recoveredFromTimeout, isTrue);
        expect(recovered.elapsedMs, isNotNull);
      },
    );

    test(
      'audio bootstrap records non-timeout initialization failures',
      () async {
        final container = ProviderContainer(
          overrides: [
            audioHandlerInitializerProvider.overrideWithValue(() async {
              throw StateError('bootstrap init failed');
            }),
          ],
        );
        addTearDown(container.dispose);

        await container.read(audioBootstrapControllerProvider.notifier).retry();
        final failed = container.read(audioBootstrapControllerProvider);

        expect(failed.status, AudioBootstrapStatus.failed);
        expect(failed.attempt, 1);
        expect(failed.timedOut, isFalse);
        expect(failed.recoveredFromTimeout, isFalse);
        expect(failed.elapsedMs, isNotNull);
        expect(failed.errorMessage, 'Playback initialization failed.');
      },
    );

    test('audio bootstrap gives up on a library a newer Navis used', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final directory = await Directory.systemTemp.createTemp('navis-newer-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/navis.sqlite';
      final created = NavisDatabase.atPath(path);
      await created.customStatement(
        'PRAGMA user_version = ${NavisDatabase.currentSchemaVersion + 1}',
      );
      await created.close();
      final database = NavisDatabase.atPath(path);
      addTearDown(database.close);
      // The real initializer: its failure must arrive unwrapped. Watchers of
      // any unreadable database also report uncaught errors, which the app
      // only logs.
      late ProviderContainer container;
      final uncaught = <Object>[];
      final attempted = Completer<void>();
      runZonedGuarded(() {
        container = ProviderContainer(
          retry: navisProviderRetry,
          overrides: [navisDatabaseProvider.overrideWithValue(database)],
        );
        attempted.complete(
          container.read(audioBootstrapControllerProvider.notifier).retry(),
        );
      }, (error, _) => uncaught.add(error));
      addTearDown(() => container.dispose());

      await attempted.future;

      expect(database.newerFile.value, isTrue);
      expect(
        container.read(audioBootstrapControllerProvider).status,
        AudioBootstrapStatus.failed,
      );
      expect(
        container
            .read(audioBootstrapControllerProvider.notifier)
            .isRetryScheduled,
        isFalse,
      );
    });

    test('audio bootstrap retries automatically after a failure', () async {
      final handler = _FakePlaybackHandler();
      var attempts = 0;
      final container = ProviderContainer(
        overrides: [
          audioBootstrapRetryDelayProvider.overrideWith(
            (_) => const Duration(milliseconds: 10),
          ),
          audioHandlerInitializerProvider.overrideWithValue(() async {
            attempts += 1;
            if (attempts <= 2) {
              throw StateError('transient bootstrap failure');
            }
            return handler;
          }),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await handler.dispose();
      });

      await container.read(audioBootstrapControllerProvider.notifier).retry();
      expect(
        container.read(audioBootstrapControllerProvider).status,
        AudioBootstrapStatus.failed,
      );
      expect(
        container
            .read(audioBootstrapControllerProvider.notifier)
            .isRetryScheduled,
        isTrue,
      );

      await Future<void>.delayed(const Duration(milliseconds: 50));
      final bootstrap = container.read(audioBootstrapControllerProvider);
      expect(bootstrap.status, AudioBootstrapStatus.ready);
      expect(bootstrap.handler, same(handler));
      expect(bootstrap.attempt, 3);
      expect(attempts, 3);
    });

    test(
      'late timeout recovery keeps one construction without scheduling a retry',
      () async {
        final delayedCompleter = Completer<NavisPlaybackHandler>();
        final delayedHandler = _FakePlaybackHandler();
        var attempts = 0;
        final container = ProviderContainer(
          overrides: [
            audioBootstrapTimeoutProvider.overrideWith(
              (_) => const Duration(milliseconds: 5),
            ),
            audioBootstrapRetryDelayProvider.overrideWith(
              (_) => const Duration(milliseconds: 50),
            ),
            audioHandlerInitializerProvider.overrideWithValue(() {
              attempts += 1;
              return delayedCompleter.future;
            }),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await delayedHandler.dispose();
        });

        await container.read(audioBootstrapControllerProvider.notifier).retry();
        expect(
          container
              .read(audioBootstrapControllerProvider.notifier)
              .isRetryScheduled,
          isFalse,
        );

        delayedCompleter.complete(delayedHandler);
        await Future<void>.delayed(const Duration(milliseconds: 15));
        expect(
          container.read(audioBootstrapControllerProvider).status,
          AudioBootstrapStatus.ready,
        );
        expect(
          container
              .read(audioBootstrapControllerProvider.notifier)
              .isRetryScheduled,
          isFalse,
        );

        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(attempts, 1);
      },
    );

    test(
      'timeout and repeated retries join one pending construction',
      () async {
        final pending = Completer<NavisPlaybackHandler>();
        final handler = _FakePlaybackHandler();
        var attempts = 0;
        final container = ProviderContainer(
          overrides: [
            audioBootstrapTimeoutProvider.overrideWithValue(
              const Duration(milliseconds: 5),
            ),
            audioBootstrapRetryDelayProvider.overrideWithValue(
              const Duration(milliseconds: 5),
            ),
            audioHandlerInitializerProvider.overrideWithValue(() {
              attempts++;
              return pending.future;
            }),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await handler.dispose();
        });
        final controller = container.read(
          audioBootstrapControllerProvider.notifier,
        );
        await controller.retry();
        expect(
          container.read(audioBootstrapControllerProvider).timedOut,
          isTrue,
        );
        final joined = [controller.retry(), controller.retry()];
        controller.ensureInitialized();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(attempts, 1);
        expect(controller.isRetryScheduled, isFalse);
        pending.complete(handler);
        await Future.wait(joined);
        expect(
          container.read(audioBootstrapControllerProvider).isReady,
          isTrue,
        );
        expect(container.read(audioBootstrapControllerProvider).attempt, 1);
        expect(container.read(audioHandlerProvider), same(handler));
      },
    );

    test('audio bootstrap cancels a scheduled retry when disposed', () async {
      var attempts = 0;
      final container = ProviderContainer(
        overrides: [
          audioBootstrapRetryDelayProvider.overrideWith(
            (_) => const Duration(milliseconds: 10),
          ),
          audioHandlerInitializerProvider.overrideWithValue(() async {
            attempts += 1;
            throw StateError('bootstrap failure');
          }),
        ],
      );

      await container.read(audioBootstrapControllerProvider.notifier).retry();
      expect(
        container
            .read(audioBootstrapControllerProvider.notifier)
            .isRetryScheduled,
        isTrue,
      );
      container.dispose();

      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(attempts, 1);
    });

    test(
      'session teardown discards its late completion before the next handler',
      () async {
        final staleCompleter = Completer<NavisPlaybackHandler>();
        final staleHandler = _FakePlaybackHandler();
        final nextHandler = _FakePlaybackHandler();
        var attempt = 0;

        final container = ProviderContainer(
          overrides: [
            audioBootstrapTimeoutProvider.overrideWith(
              (_) => const Duration(milliseconds: 20),
            ),
            audioHandlerInitializerProvider.overrideWithValue(() {
              attempt += 1;
              if (attempt == 1) {
                return staleCompleter.future;
              }
              return Future<NavisPlaybackHandler>.value(nextHandler);
            }),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await staleHandler.dispose();
          await nextHandler.dispose();
        });

        await container.read(audioBootstrapControllerProvider.notifier).retry();
        expect(
          container.read(audioBootstrapControllerProvider).status,
          AudioBootstrapStatus.failed,
        );

        final controller = container.read(
          audioBootstrapControllerProvider.notifier,
        );
        await controller.abortForSessionTeardown();
        final joined = controller.retry();
        expect(attempt, 1);
        staleCompleter.complete(staleHandler);
        await joined;
        await controller.retry();
        final bootstrap = container.read(audioBootstrapControllerProvider);
        expect(bootstrap.status, AudioBootstrapStatus.ready);
        expect(bootstrap.handler, same(nextHandler));

        await Future<void>.delayed(const Duration(milliseconds: 30));
        final afterStaleCompletion = container.read(
          audioBootstrapControllerProvider,
        );
        expect(afterStaleCompletion.status, AudioBootstrapStatus.ready);
        expect(afterStaleCompletion.handler, same(nextHandler));
      },
    );

    test(
      'albumProvider emits updated songs when hydration writes new rows',
      () async {
        final database = NavisDatabase(NativeDatabase.memory());
        final container = ProviderContainer(
          overrides: [navisDatabaseProvider.overrideWithValue(database)],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });

        await database.batch(
          (batch) =>
              batch.insertAll(database.albumsTable, <AlbumsTableCompanion>[
                AlbumsTableCompanion.insert(
                  id: 'album-1',
                  name: 'Album 1',
                  songsHydrated: const Value(false),
                ),
              ]),
        );

        final emittedCounts = <int>[];
        final firstWrite = Completer<void>();
        final completer = Completer<void>();
        final subscription = container.listen<AsyncValue<AlbumWithSongs?>>(
          albumProvider('album-1'),
          (_, next) {
            next.whenData((value) {
              if (value == null) {
                return;
              }
              emittedCounts.add(value.songs.length);
              if (value.songs.length == 1 && !firstWrite.isCompleted) {
                firstWrite.complete();
              }
              if (value.songs.length == 2 && !completer.isCompleted) {
                completer.complete();
              }
            });
          },
          fireImmediately: true,
        );
        addTearDown(subscription.close);

        await database.libraryDao.reconcileSongsForAlbumsChunk({
          'album-1': <SongsTableCompanion>[
            SongsTableCompanion.insert(
              id: 'song-1',
              title: 'Song 1',
              albumId: const Value('album-1'),
            ),
          ],
        });
        // Rapid writes may coalesce into one stream emission; wait until the
        // first write is visible so each write is observed on its own.
        await firstWrite.future.timeout(const Duration(seconds: 5));

        await database.libraryDao.reconcileSongsForAlbumsChunk({
          'album-1': <SongsTableCompanion>[
            SongsTableCompanion.insert(
              id: 'song-1',
              title: 'Song 1',
              albumId: const Value('album-1'),
            ),
            SongsTableCompanion.insert(
              id: 'song-2',
              title: 'Song 2',
              albumId: const Value('album-1'),
            ),
          ],
        });

        await completer.future.timeout(const Duration(seconds: 5));
        expect(emittedCounts, contains(1));
        expect(emittedCounts.last, 2);
      },
      skip: !sqliteAvailable,
    );
  });

  group('lyrics lookup metadata helper', () {
    test(
      'falls back to current media item metadata when song row is missing',
      () {
        final metadata = navisResolveLyricsLookupMetadata(
          songId: 'song-1',
          song: null,
          currentMediaItem: const MediaItem(
            id: 'song-1',
            title: 'Track Title',
            artist: 'Artist Name',
            album: 'Album Name',
            duration: Duration(seconds: 245),
          ),
        );

        expect(metadata, isNotNull);
        expect(metadata!.title, 'Track Title');
        expect(metadata.artist, 'Artist Name');
        expect(metadata.album, 'Album Name');
        expect(metadata.durationSeconds, 245);
      },
    );

    test('merges missing song fields from current media item', () {
      final metadata = navisResolveLyricsLookupMetadata(
        songId: 'song-1',
        song: const SongsTableData(
          isProvisional: false,
          isExternal: false,
          id: 'song-1',
          title: 'Track Title',
          artistName: null,
          albumName: null,
          duration: null,
        ),
        currentMediaItem: const MediaItem(
          id: 'song-1',
          title: 'Track Title',
          artist: 'Artist Name',
          album: 'Album Name',
          duration: Duration(seconds: 245),
        ),
      );

      expect(metadata, isNotNull);
      expect(metadata!.title, 'Track Title');
      expect(metadata.artist, 'Artist Name');
      expect(metadata.album, 'Album Name');
      expect(metadata.durationSeconds, 245);
    });

    test('ignores unrelated current media items', () {
      final metadata = navisResolveLyricsLookupMetadata(
        songId: 'song-1',
        song: null,
        currentMediaItem: const MediaItem(
          id: 'song-2',
          title: 'Other Track',
          artist: 'Other Artist',
        ),
      );

      expect(metadata, isNull);
    });
  });

  group('lyricsProvider server-first resolution', () {
    Future<NavisDatabase> createLyricsDatabase() async {
      final database = createTestDatabase();
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(
          id: 'album-1',
          name: 'Fallen',
          artistName: const Value('Evanescence'),
        ),
      ]);
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Bring Me To Life',
          albumId: const Value('album-1'),
          artistName: const Value('Evanescence'),
          albumName: const Value('Fallen'),
          duration: const Value(235),
        ),
      ]);
      return database;
    }

    for (final cacheType in [CacheType.permanent, CacheType.rolling, null]) {
      for (final serverKind in ['plain', 'synced', 'legacy']) {
        test(
          'interactive $serverKind lyrics heal negatives only for $cacheType downloads',
          () async {
            final database = await createLyricsDatabase();
            addTearDown(database.close);
            if (cacheType != null) {
              await database.cacheDao.upsertCachedTrack(
                CachedTracksTableCompanion.insert(
                  songId: 'song-1',
                  filePath: '/fake/song.mp3',
                  fileSize: 500,
                  format: 'mp3',
                  cacheType: cacheType,
                  downloadStatus: DownloadStatus.complete,
                  lastAccessedAt: DateTime.now(),
                ),
              );
            }
            await database.libraryDao.upsertExternalLyricsCache(
              songId: 'song-1',
              source: 'lrclibPlain',
              failureCount: 1,
              lastFailedAt: DateTime.now(),
            );
            final api = _MockSubsonicApiClient();
            final serverLyrics = serverKind == 'synced'
                ? const LyricsList(
                    structuredLyrics: [
                      StructuredLyrics(
                        synced: true,
                        line: [LyricLine(start: 1000, value: 'server words')],
                      ),
                    ],
                  )
                : const LyricsList(value: 'server words');
            when(() => api.getLyricsBySongId('song-1')).thenAnswer(
              (_) async =>
                  serverKind == 'legacy' ? const LyricsList() : serverLyrics,
            );
            when(
              () => api.getLyrics(
                artist: any(named: 'artist'),
                title: any(named: 'title'),
              ),
            ).thenAnswer((_) async => serverLyrics);
            final container = ProviderContainer(
              overrides: [
                navisDatabaseProvider.overrideWithValue(database),
                lrclibClientProvider.overrideWithValue(_MockLrclibClient()),
                subsonicApiProvider.overrideWithValue(api),
                useLrclibProvider.overrideWithValue(false),
                currentMediaItemProvider.overrideWithValue(
                  const AsyncData(null),
                ),
              ],
            );
            addTearDown(container.dispose);
            final resolution = await container.read(
              lyricsProvider('song-1').future,
            );
            expect(hasAnyLyrics(resolution.lyrics), isTrue);
            final cached = (await database.libraryDao.getExternalLyricsCache(
              'song-1',
            ))!;
            if (cacheType == CacheType.permanent) {
              expect(cached.failureCount, 0);
              expect(cached.lastFailedAt, isNull);
              expect(cached.ttlSeconds, permanentLyricsCacheTtlSeconds);
              expect(
                lyricsResolutionFromExternalCache(cached)?.source,
                resolution.source,
              );
              if (serverKind == 'synced') {
                expect(cached.syncedLyrics, '[00:01.00]server words');
              } else {
                expect(cached.plainLyrics, 'server words');
              }
            } else {
              expect(cached.failureCount, 1);
              expect(cached.plainLyrics, isNull);
              expect(cached.syncedLyrics, isNull);
            }
          },
          skip: !sqliteAvailable,
        );
      }
    }

    test('upgrades server plain lyrics with LRCLIB when enabled', () async {
      final database = await createLyricsDatabase();
      final lrclib = _MockLrclibClient();
      final api = _MockSubsonicApiClient();
      when(
        () => lrclib.searchLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
        ),
      ).thenAnswer(
        (_) async => const <LrclibLyrics>[
          LrclibLyrics(
            artistName: 'Evanescence',
            trackName: 'Bring Me To Life',
            albumName: 'Fallen',
            duration: 235,
            syncedLyrics: '[00:01.00]wake me up',
          ),
        ],
      );
      when(
        () => lrclib.getLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
          album: any(named: 'album'),
          duration: any(named: 'duration'),
        ),
      ).thenAnswer((_) async => null);
      when(() => api.getLyricsBySongId('song-1'))
          .thenAnswer((_) async => const LyricsList(value: 'server lyric'));
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          lrclibClientProvider.overrideWithValue(lrclib),
          subsonicApiProvider.overrideWithValue(api),
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          currentMediaItemProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final resolution = await container.read(lyricsProvider('song-1').future);

      expect(resolution.source, LyricsSource.lrclibSynced);
      verify(() => api.getLyricsBySongId('song-1')).called(1);
      verify(
        () => lrclib.searchLyrics(
          artist: 'Evanescence',
          title: 'Bring Me To Life',
        ),
      ).called(1);
      verifyNever(
        () => lrclib.getLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
          album: any(named: 'album'),
          duration: any(named: 'duration'),
        ),
      );
    }, skip: !sqliteAvailable);

    for (final entry in <String, AppSettingsModel>{
      'the lyrics switch is off': const AppSettingsModel.defaults().copyWith(
        useLrclib: false,
      ),
      'the LRCLIB service is off': const AppSettingsModel.defaults().copyWith(
        disabledIntegrations: '["lrclib"]',
      ),
      'the master switch is off': const AppSettingsModel.defaults().copyWith(
        externalIntegrationsEnabled: false,
      ),
    }.entries) {
      test('never contacts LRCLIB when ${entry.key}', () async {
        final database = await createLyricsDatabase();
        final lrclib = _MockLrclibClient();
        final api = _MockSubsonicApiClient();
        when(() => api.getLyricsBySongId('song-1'))
            .thenAnswer((_) async => const LyricsList(value: 'server lyric'));
        final container = ProviderContainer(
          overrides: [
            navisDatabaseProvider.overrideWithValue(database),
            lrclibClientProvider.overrideWithValue(lrclib),
            subsonicApiProvider.overrideWithValue(api),
            appSettingsProvider.overrideWithValue(AsyncData(entry.value)),
            currentMediaItemProvider.overrideWithValue(const AsyncData(null)),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });

        expect(container.read(useLrclibProvider), isFalse);
        final resolution = await container.read(
          lyricsProvider('song-1').future,
        );

        expect(resolution.source, LyricsSource.serverPlain);
        verifyNever(
          () => lrclib.searchLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
          ),
        );
        verifyNever(
          () => lrclib.getLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            album: any(named: 'album'),
            duration: any(named: 'duration'),
          ),
        );
      }, skip: !sqliteAvailable);
    }

    test('falls back to server lyrics when LRCLIB throws', () async {
      final database = await createLyricsDatabase();
      final lrclib = _MockLrclibClient();
      final api = _MockSubsonicApiClient();
      when(
        () => lrclib.searchLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
        ),
      ).thenThrow(DioException(requestOptions: RequestOptions()));
      when(() => api.getLyricsBySongId('song-1'))
          .thenAnswer((_) async => const LyricsList(value: 'server lyric'));
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          lrclibClientProvider.overrideWithValue(lrclib),
          subsonicApiProvider.overrideWithValue(api),
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          currentMediaItemProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final resolution = await container.read(lyricsProvider('song-1').future);

      expect(resolution.source, LyricsSource.serverPlain);
      verify(() => api.getLyricsBySongId('song-1')).called(1);
    }, skip: !sqliteAvailable);

    test('returns cached synced lyrics before LRCLIB lookup', () async {
      final database = await createLyricsDatabase();
      final lrclib = _MockLrclibClient();
      final api = _MockSubsonicApiClient();
      await database.libraryDao.upsertExternalLyricsCache(
        songId: 'song-1',
        source: LyricsSource.lrclibSynced.name,
        syncedLyrics: '[00:01.00]cached synced',
      );
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          lrclibClientProvider.overrideWithValue(lrclib),
          subsonicApiProvider.overrideWithValue(api),
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          currentMediaItemProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final resolution = await container.read(lyricsProvider('song-1').future);

      expect(resolution.source, LyricsSource.lrclibSynced);
      expect(
        resolution.lyrics.structuredLyrics.single.line.single.value,
        'cached synced',
      );
      verifyNever(() => api.getLyricsBySongId(any()));
      verifyNever(
        () => lrclib.searchLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
        ),
      );
    }, skip: !sqliteAvailable);

    test('does not call LRCLIB when disabled', () async {
      final database = await createLyricsDatabase();
      final lrclib = _MockLrclibClient();
      final api = _MockSubsonicApiClient();
      when(() => api.getLyricsBySongId('song-1'))
          .thenAnswer((_) async => const LyricsList(value: 'server lyric'));
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          lrclibClientProvider.overrideWithValue(lrclib),
          subsonicApiProvider.overrideWithValue(api),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(useLrclib: false),
            ),
          ),
          currentMediaItemProvider.overrideWithValue(const AsyncData(null)),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final resolution = await container.read(lyricsProvider('song-1').future);

      expect(resolution.source, LyricsSource.serverPlain);
      verify(() => api.getLyricsBySongId('song-1')).called(1);
      verifyNever(
        () => lrclib.searchLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
        ),
      );
    }, skip: !sqliteAvailable);

    test(
      'LRCLIB disabled prefers available server lyrics over LRCLIB cache',
      () async {
        final database = await createLyricsDatabase();
        final lrclib = _MockLrclibClient();
        final api = _MockSubsonicApiClient();
        await database.libraryDao.upsertExternalLyricsCache(
          songId: 'song-1',
          source: LyricsSource.lrclibSynced.name,
          syncedLyrics: '[00:01.00]cached lrclib',
        );
        when(() => api.getLyricsBySongId('song-1'))
            .thenAnswer((_) async => const LyricsList(value: 'server lyric'));
        final container = ProviderContainer(
          overrides: [
            navisDatabaseProvider.overrideWithValue(database),
            lrclibClientProvider.overrideWithValue(lrclib),
            subsonicApiProvider.overrideWithValue(api),
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(useLrclib: false),
              ),
            ),
            currentMediaItemProvider.overrideWithValue(const AsyncData(null)),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });

        final resolution = await container.read(
          lyricsProvider('song-1').future,
        );

        expect(resolution.source, LyricsSource.serverPlain);
        expect(resolution.lyrics.value, 'server lyric');
        verify(() => api.getLyricsBySongId('song-1')).called(1);
        verifyNever(
          () => lrclib.searchLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
          ),
        );
      },
      skip: !sqliteAvailable,
    );
  });

  group('resolvePreferredMixMode', () {
    // Rows of the Phase 2 truth table in the plan (deezer-152).
    IntegrationPolicy policy({
      bool master = true,
      bool deezerAllowed = true,
      bool lastFmAllowed = true,
    }) => IntegrationPolicy(
      masterEnabled: master,
      lastFmVerified: lastFmAllowed,
      disabledKeys: {if (!deezerAllowed) 'deezer.sameVibes'},
    );

    final rows = <String, (PreferredMixMode, IntegrationPolicy, bool, bool)>{
      '1 master off': (
        PreferredMixMode.legacyInstantMix,
        policy(master: false),
        false,
        true,
      ),
      '2 Server Mix chosen': (
        PreferredMixMode.legacyInstantMix,
        policy(),
        true,
        true,
      ),
      '3 Deezer, no key': (
        PreferredMixMode.sameVibesDeezer,
        policy(lastFmAllowed: false),
        false,
        false,
      ),
      '4 Deezer chosen, key valid': (
        PreferredMixMode.sameVibesDeezer,
        policy(),
        false,
        false,
      ),
      '5 Last.fm chosen, key valid': (
        PreferredMixMode.sameVibesLastFm,
        policy(),
        false,
        true,
      ),
      '6 Last.fm chosen, key gone: silent Deezer': (
        PreferredMixMode.sameVibesDeezer,
        policy(lastFmAllowed: false),
        false,
        true,
      ),
      '7 Deezer service off, key valid': (
        PreferredMixMode.sameVibesLastFm,
        const IntegrationPolicy(lastFmVerified: true, disabledKeys: {'deezer'}),
        false,
        true,
      ),
      '8 deezer.sameVibes off, key valid, Deezer chosen': (
        PreferredMixMode.sameVibesLastFm,
        policy(deezerAllowed: false),
        false,
        false,
      ),
      '9 neither allowed': (
        PreferredMixMode.legacyInstantMix,
        policy(deezerAllowed: false, lastFmAllowed: false),
        false,
        true,
      ),
      '10 settings loading (denyAll)': (
        PreferredMixMode.legacyInstantMix,
        const IntegrationPolicy.denyAll(),
        false,
        true,
      ),
    };
    for (final row in rows.entries) {
      test(row.key, () {
        final (expected, p, serverMix, lastFm) = row.value;
        expect(
          resolvePreferredMixMode(
            p,
            serverMixChosen: serverMix,
            lastFmChosen: lastFm,
          ),
          expected,
        );
      });
    }

    test('Last.fm feature switch off falls back to Deezer', () {
      expect(
        resolvePreferredMixMode(
          const IntegrationPolicy(
            lastFmVerified: true,
            disabledKeys: {'lastfm.sameVibes'},
          ),
          serverMixChosen: false,
          lastFmChosen: true,
        ),
        PreferredMixMode.sameVibesDeezer,
      );
    });

    test('isSameVibes is true for both Same Vibes modes only', () {
      expect(PreferredMixMode.sameVibesDeezer.isSameVibes, isTrue);
      expect(PreferredMixMode.sameVibesLastFm.isSameVibes, isTrue);
      expect(PreferredMixMode.legacyInstantMix.isSameVibes, isFalse);
    });
  });

  group('preferredMixModeProvider', () {
    ProviderContainer containerFor(AppSettingsModel settings, String key) {
      final container = ProviderContainer(
        overrides: [
          lastFmApiKeyProvider.overrideWithValue(key),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('defaults to Deezer when no Last.fm API key is available', () {
      expect(
        containerFor(
          AppSettingsModel.defaults(),
          '',
        ).read(preferredMixModeProvider),
        PreferredMixMode.sameVibesDeezer,
      );
    });

    test('uses Server Mix when the column says so', () {
      expect(
        containerFor(
          AppSettingsModel.defaults().copyWith(legacyInstantMixEnabled: true),
          'test-key',
        ).read(preferredMixModeProvider),
        PreferredMixMode.legacyInstantMix,
      );
    });

    test('uses Last.fm only when chosen and the key is available', () {
      final chosen = AppSettingsModel.defaults().copyWith(
        disabledIntegrations: '["$sameVibesLastFmSettingsKey"]',
      );
      expect(
        containerFor(chosen, 'test-key').read(preferredMixModeProvider),
        PreferredMixMode.sameVibesLastFm,
      );
      expect(
        containerFor(chosen, '').read(preferredMixModeProvider),
        PreferredMixMode.sameVibesDeezer,
      );
      expect(
        containerFor(
          AppSettingsModel.defaults(),
          'test-key',
        ).read(preferredMixModeProvider),
        PreferredMixMode.sameVibesDeezer,
      );
    });
  });

  group('preferredMixModeFromSettings', () {
    test('matches the provider for stored settings', () {
      final settings = AppSettingsModel.defaults().copyWith(
        disabledIntegrations: '["$sameVibesLastFmSettingsKey"]',
      );
      expect(
        preferredMixModeFromSettings(settings, lastFmVerified: true),
        PreferredMixMode.sameVibesLastFm,
      );
      expect(
        preferredMixModeFromSettings(settings, lastFmVerified: false),
        PreferredMixMode.sameVibesDeezer,
      );
      expect(
        preferredMixModeFromSettings(
          settings.copyWith(legacyInstantMixEnabled: true),
          lastFmVerified: true,
        ),
        PreferredMixMode.legacyInstantMix,
      );
    });
  });

  group('lastFmVerifiedFromSettings', () {
    test('uses the key in freshly loaded settings before the stream emits', () {
      final container = ProviderContainer(
        overrides: [
          appSettingsProvider.overrideWithValue(const AsyncLoading()),
        ],
      );
      addTearDown(container.dispose);
      final withKey = AppSettingsModel.defaults().copyWith(
        lastFmApiKey: ' own-key ',
        disabledIntegrations: '["$sameVibesLastFmSettingsKey"]',
      );

      expect(container.read(hasLastFmApiKeyProvider), isFalse);
      expect(lastFmVerifiedFromSettings(container.read, withKey), isTrue);
      expect(
        preferredMixModeFromSettings(
          withKey,
          lastFmVerified: lastFmVerifiedFromSettings(container.read, withKey),
        ),
        PreferredMixMode.sameVibesLastFm,
      );
      expect(
        lastFmVerifiedFromSettings(
          container.read,
          AppSettingsModel.defaults().copyWith(lastFmApiKey: '  '),
        ),
        isFalse,
      );
    });
  });

  group('a user Last.fm key with no bundled key (#697)', () {
    // Tests carry no dart-defines, so AppConstants.lastFmApiKey is empty here,
    // exactly like a shipped build.
    test('settings key feeds the effective key, the client and the policy', () {
      final container = ProviderContainer(
        overrides: [
          appSettingsProvider.overrideWithValue(
            AsyncData(
              AppSettingsModel.defaults().copyWith(lastFmApiKey: ' own-key '),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(lastFmBundledKeyProvider), isFalse);
      expect(container.read(lastFmApiKeyProvider), 'own-key');
      expect(container.read(hasLastFmApiKeyProvider), isTrue);
      expect(container.read(lastFmApiClientProvider), isNotNull);
      expect(container.read(integrationPolicyProvider).lastFmVerified, isTrue);
    });

    test('no settings key leaves Last.fm off', () {
      final container = ProviderContainer(
        overrides: [
          appSettingsProvider.overrideWithValue(
            AsyncData(AppSettingsModel.defaults()),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(lastFmApiKeyProvider), isEmpty);
      expect(container.read(lastFmApiClientProvider), isNull);
      expect(container.read(integrationPolicyProvider).lastFmVerified, isFalse);
    });
  });

  group('integrationPolicyProvider', () {
    ProviderContainer containerFor(
      AsyncValue<AppSettingsModel> settings, {
      String lastFmKey = 'test-key',
    }) {
      final container = ProviderContainer(
        overrides: [
          lastFmApiKeyProvider.overrideWithValue(lastFmKey),
          appSettingsProvider.overrideWithValue(settings),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('denies everything while settings load or fail', () {
      for (final settings in <AsyncValue<AppSettingsModel>>[
        const AsyncLoading<AppSettingsModel>(),
        AsyncError<AppSettingsModel>('boom', StackTrace.empty),
      ]) {
        final policy = containerFor(settings).read(integrationPolicyProvider);
        for (final feature in IntegrationFeature.values) {
          expect(policy.allows(feature), isFalse, reason: feature.key);
        }
      }
    });

    test('follows stored settings once loaded', () {
      final policy = containerFor(
        AsyncData(
          const AppSettingsModel.defaults().copyWith(
            disabledIntegrations: '["deezer.topSongs"]',
            useLrclib: false,
            listenBrainzTokenValid: true,
          ),
        ),
      ).read(integrationPolicyProvider);
      expect(policy.allows(IntegrationFeature.deezerTopSongs), isFalse);
      expect(policy.allows(IntegrationFeature.deezerTrending), isTrue);
      expect(policy.allows(IntegrationFeature.lrclibLyrics), isFalse);
      expect(policy.allows(IntegrationFeature.lastFmRadio), isTrue);
      expect(policy.allows(IntegrationFeature.listenBrainzFeedback), isTrue);
    });

    test('Last.fm needs a key and ListenBrainz needs a valid token', () {
      final policy = containerFor(
        AsyncData(const AppSettingsModel.defaults()),
        lastFmKey: '',
      ).read(integrationPolicyProvider);
      expect(policy.allows(IntegrationFeature.lastFmRadio), isFalse);
      expect(policy.allows(IntegrationFeature.listenBrainzFeedback), isFalse);
      expect(policy.allows(IntegrationFeature.deezerTrending), isTrue);
    });

    test('master off denies even verified services', () {
      final policy = containerFor(
        AsyncData(
          const AppSettingsModel.defaults().copyWith(
            externalIntegrationsEnabled: false,
          ),
        ),
      ).read(integrationPolicyProvider);
      for (final feature in IntegrationFeature.values) {
        expect(policy.allows(feature), isFalse, reason: feature.key);
      }
    });

    test('unrelated settings changes do not notify listeners', () async {
      final controller = StreamController<AppSettingsModel>();
      addTearDown(controller.close);
      final container = ProviderContainer(
        overrides: [
          lastFmApiKeyProvider.overrideWithValue('test-key'),
          appSettingsProvider.overrideWith((ref) => controller.stream),
        ],
      );
      addTearDown(container.dispose);
      final seen = <IntegrationPolicy>[];
      container.listen(
        integrationPolicyProvider,
        (_, next) => seen.add(next),
        fireImmediately: true,
      );

      controller.add(const AppSettingsModel.defaults());
      await pumpEventQueue();
      controller.add(
        const AppSettingsModel.defaults().copyWith(themeMode: 'light'),
      );
      await pumpEventQueue();
      controller.add(
        const AppSettingsModel.defaults().copyWith(
          disabledIntegrations: '["radio"]',
        ),
      );
      await pumpEventQueue();

      // Loading (denyAll), loaded, then the radio change; the theme change
      // produced no new policy.
      expect(seen.length, 3);
      expect(seen[0], const IntegrationPolicy.denyAll());
      expect(seen[2].allows(IntegrationFeature.radioNowPlaying), isFalse);
    });
  });

  group('audio handler runtime settings', () {
    late NavisDatabase database;
    late SettingsRepository settings;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      database = createTestDatabase();
      settings = SettingsRepository(database.appSettingsDao);
      await settings.saveSettings(
        const AppSettingsModel.defaults().copyWith(crossfadeEnabled: true),
      );
    });
    tearDown(() => database.close());

    Future<ProviderContainer> start(NavisPlaybackHandler? handler) async {
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          audioHandlerProvider.overrideWithValue(handler),
          connectivityProvider.overrideWith((_) => const Stream.empty()),
        ],
      );
      addTearDown(container.dispose);
      container.listen(appSettingsProvider, (_, _) {});
      await container.read(appSettingsProvider.future);
      container.read(audioHandlerInitializerProvider);
      await pumpEventQueue();
      return container;
    }

    test(
      're-applies once the settings stream emits a handler setting',
      () async {
        final handler = _FakePlaybackHandler();
        addTearDown(handler.dispose);
        final container = await start(handler);
        final seen = <bool?>[];
        handler.runtimeSettingsObservers.add(
          () => seen.add(
            container.read(appSettingsProvider).asData?.value.crossfadeEnabled,
          ),
        );

        await settings.saveSettings(
          const AppSettingsModel.defaults().copyWith(crossfadeEnabled: false),
        );
        await pumpEventQueue();

        expect(seen, <bool?>[false]);
      },
    );

    test('two quick toggles end on the last value', () async {
      final handler = _FakePlaybackHandler();
      addTearDown(handler.dispose);
      final container = await start(handler);
      final seen = <bool?>[];
      handler.runtimeSettingsObservers.add(
        () => seen.add(
          container.read(appSettingsProvider).asData?.value.crossfadeEnabled,
        ),
      );

      await Future.wait([
        for (final enabled in [false, true, false])
          settings.saveSettings(
            const AppSettingsModel.defaults().copyWith(
              crossfadeEnabled: enabled,
            ),
          ),
      ]);
      await pumpEventQueue();

      expect(seen, isNotEmpty);
      expect(seen.last, isFalse);
    });

    // #407: the replay-gain route and the Settings screen save, then call
    // applyRuntimeSettings() before the settings stream emits the new row.
    test('a ReplayGain save-then-apply ends on the saved values', () async {
      final handler = _FakePlaybackHandler();
      addTearDown(handler.dispose);
      final container = await start(handler);
      final seen = <(String?, ReplayGainLoudness?, double?)>[];
      handler.runtimeSettingsObservers.add(() {
        final s = container.read(appSettingsProvider).asData?.value;
        seen.add((
          s?.replayGainMode,
          s?.replayGainLoudness,
          s?.replayGainPreamp,
        ));
      });

      await settings.saveSettings(
        const AppSettingsModel.defaults().copyWith(
          crossfadeEnabled: true,
          replayGainMode: 'track',
          replayGainLoudness: ReplayGainLoudness.custom,
          replayGainPreamp: 3,
        ),
      );
      await handler.applyRuntimeSettings();
      await pumpEventQueue();

      expect(seen.last, ('track', ReplayGainLoudness.custom, 3.0));

      // A preset switch alone also re-applies and ends on the saved preset.
      final calls = handler.applyRuntimeSettingsCalls;
      await settings.saveSettings(
        const AppSettingsModel.defaults().copyWith(
          crossfadeEnabled: true,
          replayGainMode: 'track',
          replayGainLoudness: ReplayGainLoudness.loud,
          replayGainPreamp: 3,
        ),
      );
      await handler.applyRuntimeSettings();
      await pumpEventQueue();

      expect(handler.applyRuntimeSettingsCalls, greaterThan(calls));
      expect(seen.last, ('track', ReplayGainLoudness.loud, 3.0));
    });

    test('a desktop volume save does not re-apply', () async {
      final handler = _FakePlaybackHandler();
      addTearDown(handler.dispose);
      await start(handler);
      final before = handler.applyRuntimeSettingsCalls;

      await settings.saveDesktopPlaybackVolume(
        volume: 0.4,
        lastAudibleVolume: 0.4,
      );
      await pumpEventQueue();

      expect(handler.applyRuntimeSettingsCalls, before);
    });

    test('a settings change before the handler exists is ignored', () async {
      await start(null);

      await settings.saveSettings(
        const AppSettingsModel.defaults().copyWith(crossfadeEnabled: false),
      );
      await pumpEventQueue();
    });
  });

  group('preferredMixModeProvider and the policy', () {
    PreferredMixMode modeFor(
      AsyncValue<AppSettingsModel> settings, {
      String key = 'test-key',
    }) {
      final container = ProviderContainer(
        overrides: [
          lastFmApiKeyProvider.overrideWithValue(key),
          appSettingsProvider.overrideWithValue(settings),
        ],
      );
      addTearDown(container.dispose);
      return container.read(preferredMixModeProvider);
    }

    test('is the server mix while settings load', () {
      expect(
        modeFor(const AsyncLoading<AppSettingsModel>()),
        PreferredMixMode.legacyInstantMix,
      );
    });

    test('follows the stored mode column', () {
      expect(
        modeFor(AsyncData(const AppSettingsModel.defaults())),
        PreferredMixMode.sameVibesDeezer,
      );
      expect(
        modeFor(
          AsyncData(
            const AppSettingsModel.defaults().copyWith(
              legacyInstantMixEnabled: true,
            ),
          ),
        ),
        PreferredMixMode.legacyInstantMix,
      );
    });

    test(
      'stays on Deezer when Last.fm is off, Server Mix when master is off',
      () {
        expect(
          modeFor(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                disabledIntegrations: '["lastfm"]',
              ),
            ),
          ),
          PreferredMixMode.sameVibesDeezer,
        );
        expect(
          modeFor(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                externalIntegrationsEnabled: false,
              ),
            ),
          ),
          PreferredMixMode.legacyInstantMix,
        );
      },
    );
  });

  group('updateProvider', () {
    test(
      'unrelated settings and policy changes do not rerun updates',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        final settings = StreamController<AppSettingsModel>();
        addTearDown(settings.close);
        final store = _RecordingUpdateCheckStore();
        final container = ProviderContainer(
          overrides: [
            appSettingsProvider.overrideWith((ref) => settings.stream),
            updateCheckStoreProvider.overrideWithValue(store),
          ],
        );
        addTearDown(container.dispose);
        container.listen(appSettingsProvider, (_, _) {});
        settings.add(const AppSettingsModel.defaults());
        await container.read(appSettingsProvider.future);
        container.listen(updateProvider, (_, _) {});
        await container.read(updateProvider.future);
        expect(store.forceArguments, [false]);
        settings.add(
          const AppSettingsModel.defaults().copyWith(
            disabledIntegrations: '["deezer"]',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await container.read(updateProvider.future);
        expect(store.forceArguments, [false]);
      },
    );

    test('returns null when auto update checks are disabled', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final settings = const AppSettingsModel.defaults().copyWith(
        updateCheckEnabled: false,
      );
      final container = ProviderContainer(
        overrides: [
          appSettingsProvider.overrideWith((ref) => Stream.value(settings)),
          updateCheckStoreProvider.overrideWithValue(_NoOpUpdateCheckStore()),
        ],
      );
      addTearDown(container.dispose);
      await Future<void>.delayed(Duration.zero);

      expect(await container.read(updateProvider.future), isNull);
    });

    Future<List<bool>> checksFor(
      AppSettingsModel settings, {
      required bool force,
    }) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final store = _RecordingUpdateCheckStore();
      final container = ProviderContainer(
        overrides: [
          appSettingsProvider.overrideWith((ref) => Stream.value(settings)),
          updateCheckStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);
      container.listen(appSettingsProvider, (_, _) {});
      await container.read(appSettingsProvider.future);
      if (force) {
        container.read(updateForceCheckProvider.notifier).requestForceCheck();
      }
      await container.read(updateProvider.future);
      return store.forceArguments;
    }

    test(
      'update provider invalidation retains the diagnostics repository',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        final store = _RecordingUpdateCheckStore();
        final container = ProviderContainer(
          overrides: [
            appSettingsProvider.overrideWith(
              (ref) => Stream.value(const AppSettingsModel.defaults()),
            ),
            updateCheckStoreProvider.overrideWithValue(store),
          ],
        );
        addTearDown(container.dispose);
        container.listen(appSettingsProvider, (_, _) {});
        await container.read(appSettingsProvider.future);
        final repository = container.read(updateRepositoryProvider);
        await container.read(updateProvider.future);
        container.read(updateForceCheckProvider.notifier).requestForceCheck();
        await container.refresh(updateProvider.future);
        expect(container.read(updateRepositoryProvider), same(repository));
        expect(store.forceArguments, [false, true]);
      },
    );

    test('Check now works while automatic checks are off', () async {
      final settings = const AppSettingsModel.defaults().copyWith(
        updateCheckEnabled: false,
      );
      expect(await checksFor(settings, force: true), [true]);
      // Without the manual request, the automatic switch still blocks it.
      expect(await checksFor(settings, force: false), isEmpty);
    });

    test('automatic checks run when on', () async {
      expect(await checksFor(const AppSettingsModel.defaults(), force: false), [
        false,
      ]);
    });

    test(
      'the updates service and master switch still block Check now',
      () async {
        for (final settings in [
          const AppSettingsModel.defaults().copyWith(
            disabledIntegrations: '["updates"]',
          ),
          const AppSettingsModel.defaults().copyWith(
            externalIntegrationsEnabled: false,
          ),
        ]) {
          expect(await checksFor(settings, force: true), isEmpty);
        }
      },
    );

    test('a blocked check still consumes the manual request', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final container = ProviderContainer(
        overrides: [
          appSettingsProvider.overrideWith(
            (ref) => Stream.value(
              const AppSettingsModel.defaults().copyWith(
                externalIntegrationsEnabled: false,
              ),
            ),
          ),
          updateCheckStoreProvider.overrideWithValue(
            _RecordingUpdateCheckStore(),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(appSettingsProvider, (_, _) {});
      await container.read(appSettingsProvider.future);
      container.read(updateForceCheckProvider.notifier).requestForceCheck();
      await container.read(updateProvider.future);
      expect(
        container.read(updateForceCheckProvider.notifier).consumeForceCheck(),
        isFalse,
      );
    });
  });
}

class _RecordingUpdateCheckStore extends UpdateCheckStore {
  @override
  Future<bool> selectSource(String identity) async => false;

  final List<bool> forceArguments = <bool>[];

  /// Declines the check, so nothing reaches the network.
  @override
  Future<bool> shouldCheck({bool force = false}) async {
    forceArguments.add(force);
    return false;
  }

  @override
  Future<void> recordCheck([
    DateTime? checkedAt,
    String? sourceIdentity,
  ]) async {}

  @override
  Future<Map<String, Object?>?> readVerifiedManifest() async => null;

  @override
  Future<void> recordVerifiedManifest(
    Map<String, Object?> value, {
    String? sourceIdentity,
  }) async {}

  @override
  Future<void> clearVerifiedManifest({String? sourceIdentity}) async {}
}

class _NoOpUpdateCheckStore extends UpdateCheckStore {
  @override
  Future<bool> selectSource(String identity) async => false;

  @override
  Future<bool> shouldCheck({bool force = false}) async => true;

  @override
  Future<void> recordCheck([
    DateTime? checkedAt,
    String? sourceIdentity,
  ]) async {}

  @override
  Future<Map<String, Object?>?> readVerifiedManifest() async => null;

  @override
  Future<void> recordVerifiedManifest(
    Map<String, Object?> value, {
    String? sourceIdentity,
  }) async {}

  @override
  Future<void> clearVerifiedManifest({String? sourceIdentity}) async {}
}

class _RadioErrorHandler extends InertPlaybackHandler {
  new(this.errors);
  final StreamController<void> errors;

  @override
  Stream<void> get radioStreamErrorStream => errors.stream;
}
