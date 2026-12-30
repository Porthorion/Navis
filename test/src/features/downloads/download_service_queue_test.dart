import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/database/daos/download_queue_dao.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/domain/download_preferences.dart';
import 'package:navis/src/features/library/data/song_identity_reconciler.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/features/downloads/data/permanent_download_import_service.dart';
import 'package:navis/src/features/downloads/data/permanent_download_media_identity.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import '../../../helpers/test_database.dart';
import '../../../helpers/test_theme.dart';
import '../../../helpers/only_source.dart';

class _MockCacheManager extends Mock implements BaseCacheManager;

class _MockDio extends Mock implements Dio;

class _MockLrclibClient extends Mock implements LrclibClient;

/// Holds [getQueuedItems] until [release] so a test can tear down mid-await.
class _GatedQueueDao extends DownloadQueueDao {
  _GatedQueueDao(super.attachedDatabase);

  final entered = Completer<void>();
  final _gate = Completer<void>();

  void release() => _gate.complete();

  @override
  Future<List<DownloadQueueTableData>> getQueuedItems() async {
    if (!entered.isCompleted) entered.complete();
    await _gate.future;
    return super.getQueuedItems();
  }
}

/// Holds the first queue write of [step] ('downloading', or the 'verified'
/// journal of a transfer being filed) until [release].
class _HeldQueueDao extends DownloadQueueDao {
  _HeldQueueDao(super.attachedDatabase, this.step);

  final String step;
  final reached = Completer<void>();
  final release = Completer<void>();

  Future<void> _hold(bool here) async {
    if (!here || reached.isCompleted) return;
    reached.complete();
    await release.future;
  }

  @override
  Future<int> updateStatus(int id, DownloadStatus status) async {
    await _hold(status.name == step);
    return super.updateStatus(id, status);
  }

  @override
  Future<void> writeFinishJournal(int id, String? journal) async {
    await _hold(journal?.contains('"phase":"$step"') ?? false);
    return super.writeFinishJournal(id, journal);
  }
}

/// The file [_file], with [beforeCopy] and [afterCopy] run around a copy of it
/// (given the copy's path), and renaming refused as between two drives.
class _HookedFile implements File {
  _HookedFile(
    this._file, {
    this.beforeCopy,
    this.afterCopy,
    this.crossDrive = false,
  });

  final File _file;
  final Future<void> Function(String target)? beforeCopy;
  final Future<void> Function()? afterCopy;
  final bool crossDrive;

  @override
  String get path => _file.path;

  @override
  Directory get parent => _file.parent;

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<int> length() => _file.length();

  @override
  Future<String> resolveSymbolicLinks() => _file.resolveSymbolicLinks();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _file.delete(recursive: recursive);

  @override
  Future<File> rename(String newPath) => crossDrive
      ? Future.error(FileSystemException('Cross-device link', path))
      : _file.rename(newPath);

  @override
  Future<File> copy(String newPath) async {
    await beforeCopy?.call(newPath);
    final copy = await _file.copy(newPath);
    await afterCopy?.call();
    return copy;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _signal(Completer<void> done) {
  if (!done.isCompleted) done.complete();
}

/// Runs [action] with the files at [hooked]'s paths replaced by its values.
Future<T> _withFiles<T>(
  Map<String, File Function(File real)> hooked,
  Future<T> Function() action,
) => IOOverrides.runZoned(
  action,
  createFile: (path) {
    final real = Zone.root.run(() => File(path));
    return hooked[path]?.call(real) ?? real;
  },
);

/// A server whose transfers finish only when the test releases them, and
/// that honours cancellation like Dio does.
class _GatedServer {
  final List<Uri> requests = <Uri>[];
  final Map<String, Completer<void>> _gates = <String, Completer<void>>{};
  int active = 0;
  int peak = 0;
  String contentType = 'audio/mpeg';
  int? failStatus;

  /// Refuses or fails single songs; [failStatus] covers the rest.
  int? Function(String songId)? statusFor;
  Object? failure;
  void Function()? beforeResponse;
  List<int> bytes = [1, 2, 3, 4];
  int? contentLength;

  /// `(received, total)` pairs reported to `onReceiveProgress` before the gate.
  List<(int, int)> progressEvents = const [];

  String songOf(Uri uri) => uri.queryParameters['id']!;

  /// Once every gate is released, later transfers finish at once.
  bool open = false;

  Completer<void> gate(String songId) => _gates.putIfAbsent(
    songId,
    () => open ? (Completer<void>()..complete()) : Completer<void>(),
  );

  void release(String songId) {
    final gate = this.gate(songId);
    if (!gate.isCompleted) gate.complete();
  }

  void releaseAll() {
    open = true;
    for (final gate in _gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
  }

  void install(_MockDio dio) {
    when(
      () => dio.downloadUri(
        any<Uri>(),
        any<dynamic>(),
        cancelToken: any<CancelToken?>(named: 'cancelToken'),
        onReceiveProgress: any<ProgressCallback?>(named: 'onReceiveProgress'),
      ),
    ).thenAnswer((invocation) async {
      final uri = invocation.positionalArguments[0] as Uri;
      final savePath = invocation.positionalArguments[1] as String;
      final token = invocation.namedArguments[#cancelToken] as CancelToken?;
      requests.add(uri);
      active++;
      if (active > peak) peak = active;
      try {
        await File(savePath).parent.create(recursive: true);
        await File(savePath).writeAsBytes(bytes);
        final progress =
            invocation.namedArguments[#onReceiveProgress] as ProgressCallback?;
        for (final (received, total) in progressEvents) {
          progress?.call(received, total);
        }
        await Future.any<void>(<Future<void>>[
          gate(songOf(uri)).future,
          if (token != null) token.whenCancel.then((error) => throw error),
        ]);
      } finally {
        active--;
      }
      beforeResponse?.call();
      if (failure case final Exception error) throw error;
      if (failure case final Error error) throw error;
      if (statusFor?.call(songOf(uri)) ?? failStatus case final status?) {
        throw DioException(
          requestOptions: RequestOptions(path: uri.path),
          response: Response<void>(
            requestOptions: RequestOptions(path: uri.path),
            statusCode: status,
          ),
          type: DioExceptionType.badResponse,
        );
      }
      return Response<void>(
        requestOptions: RequestOptions(path: uri.path),
        statusCode: 200,
        headers: Headers.fromMap(<String, List<String>>{
          Headers.contentTypeHeader: <String>[contentType],
          if (contentLength != null)
            Headers.contentLengthHeader: ['$contentLength'],
        }),
      );
    });
  }
}

/// Answers a settings read only once [hold] is done, with the value from
/// before the wait, and fails the next [failures] reads.
class _SlowSettingsDao extends AppSettingsDao {
  new(super.attachedDatabase);

  Completer<void>? hold;
  int failures = 0;
  int reads = 0;

  @override
  Future<AppSettingsTableData?> getSettings() async {
    reads++;
    if (failures > 0) {
      failures--;
      throw StateError('unreadable');
    }
    final settings = await super.getSettings();
    await hold?.future;
    return settings;
  }
}

/// Joins before the first removal of a stale row, after the song was looked up.
class _StaleRemovalDao extends DownloadQueueDao {
  new(super.attachedDatabase, this.join);
  final Future<void> Function() join;
  var _joined = false;

  @override
  Future<void> removeForSong(int id, String songId) async {
    await _joinOnce();
    await super.removeForSong(id, songId);
  }

  @override
  Future<DownloadQueueTableData?> findById(int id) async {
    final row = await super.findById(id);
    await _joinOnce();
    return row;
  }

  Future<void> _joinOnce() async {
    if (_joined) return;
    _joined = true;
    await join();
  }
}

/// Runs [afterFinishIntent] once the bytes of a finished part are recorded.
class _HookedQueueDao extends DownloadQueueDao {
  new(super.attachedDatabase, this.afterFinishIntent);

  final void Function() afterFinishIntent;

  @override
  Future<void> writeFinishJournal(int id, String? journal) async {
    await super.writeFinishJournal(id, journal);
    if (journal != null && jsonDecode(journal)['phase'] == 'verified') {
      afterFinishIntent();
    }
  }
}

/// Hands out the list from before [join], as a pick just ahead of it does.
class _StalePickDao extends DownloadQueueDao {
  new(super.attachedDatabase, this.join);

  final Future<void> Function() join;
  var _joined = false;

  @override
  Future<List<DownloadQueueTableData>> getQueuedItems() async {
    final items = await super.getQueuedItems();
    if (!_joined && items.isNotEmpty) {
      _joined = true;
      await join();
    }
    return items;
  }
}

/// Runs [act] once, after the download is published and before it is recorded.
class _PublishedDao extends DownloadQueueDao {
  new(super.attachedDatabase, this.act);

  final Future<void> Function() act;
  var _acted = false;

  @override
  Future<void> writeFinishJournal(int id, String? journal) async {
    await super.writeFinishJournal(id, journal);
    if (!_acted &&
        journal != null &&
        jsonDecode(journal)['phase'] == 'published') {
      _acted = true;
      await act();
    }
  }
}

/// Runs [act] once, after the filing read and before its transaction.
class _FilingDao extends DownloadQueueDao {
  new(super.attachedDatabase, this.act);

  final Future<void> Function() act;
  var _published = false;
  var _acted = false;

  @override
  Future<void> writeFinishJournal(int id, String? journal) async {
    await super.writeFinishJournal(id, journal);
    _published |= journal?.contains('"phase":"published"') ?? false;
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function() action, {
    bool requireNew = false,
  }) async {
    if (_published && !_acted) {
      _acted = true;
      await act();
    }
    return await super.transaction(action, requireNew: requireNew);
  }
}

class _OfflineArtworkStore extends PermanentArtworkStore {
  new(Directory root)
    : super(readApplicationSupportDirectory: () async => root);

  @override
  Future<bool> ensure(String? coverArtId, SubsonicApiClient source) async =>
      false;
}

void main() {
  late NavisDatabase database;
  late Directory supportDir;
  late _MockDio dio;
  late _GatedServer server;
  late SubsonicApiClient api;
  var onWifi = true;
  var online = true;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(Uri.parse('https://example.com/rest/stream.view'));
    registerFallbackValue(CancelToken());
    registerFallbackValue(Options());
  });

  // A closed loopback port: background lyrics lookups fail at once.
  SubsonicApiClient loopbackClient({String idKey = ''}) => SubsonicApiClient(
    baseUrl: 'http://127.0.0.1:9',
    authConfig: const SubsonicAuthConfig(
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
    ),
    enableLogging: false,
    idKey: idKey,
    readKnownIdKeys: () => {'key'},
  );

  setUp(() async {
    database = createTestDatabase();
    supportDir = await Directory.systemTemp.createTemp('navis_queue_');
    dio = _MockDio();
    server = _GatedServer()..install(dio);
    onWifi = true;
    online = true;
    api = loopbackClient();
  });

  tearDown(() async {
    server.releaseAll();
    await database.close();
    await supportDir.delete(recursive: true);
  });

  DownloadService buildService({
    PermanentArtworkStore? artworkStore,
    Dio? transport,
    DownloadQueueDao? queueDao,
    bool Function()? readOnline,
    AppSettingsDao? settingsDao,
    bool Function()? customEnabled,
    String? Function()? customPath,
    Future<void> Function(Directory)? validateCustomRoot,
    bool? isAndroid,
    bool? isIOS,
    Future<int?> Function(String)? readFreeBytes,
    Future<Directory> Function()? readSupport,
    Duration folderRecheckInterval = const Duration(seconds: 5),
    Duration playbackHoldLimit = const Duration(seconds: 15),
    Future<Map<String, String>> Function(Iterable<String>)? resolveLibraryIds,
    SourceFor? sourceFor,
    BaseCacheManager? covers,
  }) {
    final lrclib = _MockLrclibClient();
    final cacheManager = _MockCacheManager();
    when(() => cacheManager.downloadFile(any(), key: any(named: 'key')))
        .thenThrow(StateError('no cover art in this test'));
    final service = DownloadService(
      appSettingsDao: settingsDao ?? database.appSettingsDao,
      cacheDao: database.cacheDao,
      downloadQueueDao: queueDao ?? database.downloadQueueDao,
      libraryDao: database.libraryDao,
      sourceFor: sourceFor ?? onlySource(() => api),
      isConnected: () => true,
      readWifiOnly: () => false,
      readIsWifi: () => onWifi,
      readIsOnline: readOnline ?? () => online,
      readFreeBytes: readFreeBytes ?? (_) async => null,
      readCustomDownloadFolderEnabled: customEnabled ?? () => false,
      readCustomDownloadFolderPath: customPath ?? () => null,
      validateCustomRoot: validateCustomRoot,
      isAndroid: isAndroid,
      isIOS: isIOS,
      readApplicationDocumentsDirectory: () async =>
          Directory(p.join(supportDir.path, 'documents')),
      folderRecheckInterval: folderRecheckInterval,
      playbackHoldLimit: playbackHoldLimit,
      resolveLibraryIds: resolveLibraryIds,
      lrclibClient: lrclib,
      readCoverArtCacheManager: () => covers ?? cacheManager,
      readApplicationSupportDirectory: readSupport ?? () async => supportDir,
      artworkStore: artworkStore ?? _OfflineArtworkStore(supportDir),
      dio: transport ?? dio,
    );
    addTearDown(service.dispose);
    return service;
  }

  Future<void> addSongs(int count, {String suffix = 'mp3'}) async {
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      for (var i = 0; i < count; i++)
        SongsTableCompanion.insert(
          id: 'song-$i',
          title: 'Song $i',
          artistName: const Value('Artist'),
          suffix: Value(suffix),
          bitRate: const Value(1411),
          coverArt: Value('cover-$i'),
        ),
    ]);
  }

  Future<void> waitUntil(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    for (var i = 0; i < timeout.inMilliseconds ~/ 5 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(condition(), isTrue, reason: 'condition not reached in time');
  }

  Future<List<DownloadQueueTableData>> queue() =>
      database.downloadQueueDao.watchQueue().first;

  test('disposing while the queue loads stops the pump before it reads connectivity', () async {
    final queueDao = _GatedQueueDao(database);
    var disposed = false;
    final service = buildService(
      queueDao: queueDao,
      readOnline: () {
        if (disposed) throw StateError('read after dispose');
        return online;
      },
    );
    final pump = service.processQueuedDownloads();
    await queueDao.entered.future;
    final disposal = service.dispose();
    disposed = true;
    queueDao.release();
    await disposal;
    await pump;
  }, skip: !sqliteAvailable || Platform.isWindows);

  test(
    'a quality change finished during a slow folder check runs only once',
    () async {
      final custom = await Directory(p.join(supportDir.path, 'chosen'))
          .create();
      server.releaseAll();
      await addSongs(1);
      final checking = Completer<void>();
      final hold = Completer<void>();
      var racing = false;
      var armed = false;
      final service = buildService(
        customEnabled: () => true,
        customPath: () => custom.path,
        validateCustomRoot: (_) async {
          if (!armed) return;
          armed = false;
          checking.complete();
          await hold.future;
        },
        // Runs before the row is marked as downloading.
        readFreeBytes: (_) async {
          if (racing) {
            racing = false;
            armed = true;
            // A change of the queue starts a second pass over it.
            final row =
                (await database.downloadQueueDao.getQueuedItems()).single;
            await database.downloadQueueDao.updateProgress(row.id, 0.1);
            await checking.future;
          }
          return null;
        },
      );
      await service.start();
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();
      racing = true;
      await service.enqueueSong(
        'song-0',
        forceRedownload: true,
        quality: '128',
        format: 'mp3',
      );
      await checking.future;
      while ((await database.cacheDao.getCachedTrack('song-0'))!.bitRate !=
          128) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));

      hold.complete();
      await service.processQueuedDownloads();
      expect(server.requests, hasLength(2));
    },
    skip: !sqliteAvailable,
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test('capacity reservations hold new workers while an admitted transfer finishes', () async {
    final service = buildService(readFreeBytes: (_) async => 30 * 1024 * 1024);
    await service.start();
    await database.libraryDao.upsertSongs([
      for (final id in ['song-0', 'song-1'])
        SongsTableCompanion.insert(
          id: id,
          title: id,
          size: const Value(8 * 1024 * 1024),
        ),
    ]);
    await service.enqueueSong('song-0');
    await waitUntil(() => server.active == 1);
    await service.enqueueSong('song-1');
    await waitUntil(
      () => service.folderProblem == DownloadFolderProblem.noSpace,
    );
    expect(server.requests, hasLength(1));
    server.release('song-0');
    await waitUntil(() => service.activeQueueIds.isEmpty);
    expect(await database.cacheDao.getCachedTrack('song-0'), isNotNull);
    expect((await queue()).single.songId, 'song-1');
    server.releaseAll();
    await service.processQueuedDownloads();
    expect(await queue(), isEmpty);
  }, skip: !sqliteAvailable);

  test('a waiting download survives a library reset (#1829)', () async {
    await addSongs(1);
    onWifi = online = false;
    final service = buildService();
    await service.start();
    await service.enqueueSong('song-0');
    expect((await queue()).single.songId, 'song-0');

    await database.libraryDao.clearLibraryData();
    onWifi = online = true;
    server.releaseAll();
    await service.processQueuedDownloads();
    await waitUntil(() => service.activeQueueIds.isEmpty);

    expect(server.requests.map(server.songOf), ['song-0']);
    expect(await database.cacheDao.getCachedTrack('song-0'), isNotNull);
  }, skip: !sqliteAvailable);

  for (final uploaded in [false, true]) {
    test(
      'SAF finish journal reconciles a crash ${uploaded ? 'after' : 'before'} upload',
      () async {
        const tree = 'content://fixture/tree/root';
        const locator = 'content://fixture/document/audio';
        const channel = MethodChannel(
          'com.navis.app/permanent_download_storage',
        );
        const playback = MethodChannel(
          'com.navis.app/permanent_download_playback',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        await database.appSettingsDao.updateDownloadsPaused(paused: true);
        await addSongs(1);
        final staging = File(
          p.join(
            supportDir.path,
            'audio',
            'permanent',
            '.navis-saf-transfer.mp3',
          ),
        );
        await staging.parent.create(recursive: true);
        await staging.writeAsBytes([1, 2, 3, 4]);
        final materialized = File(p.join(supportDir.path, 'provider-copy.tmp'));
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => switch (call.method) {
            'validateWritableTree' => {
              'uri': tree,
              'canRead': true,
              'canWrite': true,
              'canReplace': true,
            },
            'findDocument' =>
              (call.arguments as Map)['relativePath'] == 'Artist/Song.mp3' &&
                      uploaded
                  ? locator
                  : null,
            'materialize' => (await staging.copy(materialized.path)).path,
            'listRecursively' => [],
            _ => null,
          },
        );
        messenger.setMockMethodCallHandler(playback, (_) async => uploaded);
        addTearDown(() {
          messenger.setMockMethodCallHandler(channel, null);
          messenger.setMockMethodCallHandler(playback, null);
        });
        final id = await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: const Value('song-0'),
            status: DownloadStatus.downloading,
            addedAt: DateTime(2026),
          ),
        );
        await database.downloadQueueDao.writeFinishJournal(
          id,
          jsonEncode({
            'path': staging.path,
            'size': 4,
            'sha256': sha256.convert([1, 2, 3, 4]).toString(),
            'format': 'mp3',
            'bitRate': 192,
            'treeUri': tree,
            'relativePath': 'Artist/Song.mp3',
          }),
        );
        final service = buildService(
          isAndroid: true,
          customEnabled: () => true,
          customPath: () => tree,
        );
        await service.start();
        if (uploaded) {
          expect(await queue(), isEmpty);
          final row = (await database.cacheDao.getCachedTrack('song-0'))!;
          expect(row.storageKind, 'androidSaf');
          expect(row.filePath, locator);
        } else {
          expect((await queue()).single.status, DownloadStatus.queued);
          expect((await queue()).single.finishJournal, isNull);
          expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
        }
        expect(staging.existsSync(), isFalse);
        expect(materialized.existsSync(), isFalse);
        expect(server.requests, isEmpty);
      },
      skip: !sqliteAvailable,
    );
  }

  test(
    'a full custom root probe retains the no-space classification',
    () async {
      final service = buildService(
        customEnabled: () => true,
        customPath: () => supportDir.path,
        validateCustomRoot: (_) async => throw const FileSystemException(
          'Fixture full',
          '',
          OSError('ENOSPC', 28),
        ),
      );
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.noSpace);
      expect(
        (await queue()).single.failureReason,
        DownloadFailureReason.noSpace,
      );
      expect((await queue()).single.retryCount, 0);
      expect(server.requests, isEmpty);
    },
    skip: !sqliteAvailable || Platform.isWindows,
  );

  group('remote copies (ext- ids)', () {
    const extId = 'ext-deezer-song-9';
    Future<Map<String, String>> toLibrary(Iterable<String> ids) async => {
      for (final id in ids)
        if (id == extId) id: 'song-0',
    };

    test('a batch queues the library song for a remote copy', () async {
      final service = buildService(resolveLibraryIds: toLibrary);
      await addSongs(1);

      expect(await service.enqueueSongs([extId]), 1);

      expect((await queue()).map((i) => i.songId), ['song-0']);
    }, skip: !sqliteAvailable);

    test('a library song and its remote copy are queued once', () async {
      final service = buildService(resolveLibraryIds: toLibrary);
      await addSongs(1);

      expect(await service.enqueueSongs(['song-0', extId]), 1);
      expect(await service.enqueueSongs([extId]), 0);

      expect((await queue()).map((i) => i.songId), ['song-0']);
    }, skip: !sqliteAvailable);

    test('a single enqueue maps the remote copy too', () async {
      final service = buildService(resolveLibraryIds: toLibrary);
      await addSongs(1);

      await service.enqueueSong(extId);

      expect((await queue()).map((i) => i.songId), ['song-0']);
    }, skip: !sqliteAvailable);

    test('a failing resolver falls back to the ids as given', () async {
      final service = buildService(
        resolveLibraryIds: (_) => throw StateError('boom'),
      );
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: extId, title: 'Remote'),
      ]);

      expect(await service.enqueueSongs([extId]), 1);
      await service.enqueueSong(extId);

      expect((await queue()).map((i) => i.songId), [extId]);
    }, skip: !sqliteAvailable);

    test('an unmatched remote copy is queued as before', () async {
      final service = buildService(
        resolveLibraryIds: (_) async => const <String, String>{},
      );
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: extId, title: 'Remote'),
      ]);

      expect(await service.enqueueSongs([extId]), 1);

      expect((await queue()).map((i) => i.songId), [extId]);
    }, skip: !sqliteAvailable);
  });

  group('saved queue settings at start', () {
    Future<void> queueRows(
      int count, {
      bool paused = false,
      int? concurrent,
    }) async {
      final settings = database.appSettingsDao;
      await settings.updateDownloadsPaused(paused: paused);
      if (concurrent != null) {
        await settings.updateMaxConcurrentDownloads(concurrent);
      }
      await addSongs(count);
      for (var i = 0; i < count; i++) {
        await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: Value('song-$i'),
            status: DownloadStatus.queued,
            addedAt: DateTime(2026, 1, 1, 0, i),
          ),
        );
      }
    }

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 300));

    final triggers = <String, void Function(DownloadService)>{
      'nothing else happens': (_) {},
      'the queue is kicked once': (s) => unawaited(s.processQueuedDownloads()),
      'the queue is kicked twice': (s) {
        unawaited(s.processQueuedDownloads());
        unawaited(s.processQueuedDownloads());
      },
      'a restored song finishes loading': (s) => s
        ..yieldToPlayback(loading: true, songId: 'x')
        ..yieldToPlayback(loading: false),
    };
    for (final MapEntry(key: name, value: trigger) in triggers.entries) {
      for (final delay in [0, 1, 3, 10]) {
        test('paused downloads stay queued when $name ($delay ms)', () async {
          await queueRows(1, paused: true);
          final service = buildService();
          final started = service.start();
          if (delay == 0) {
            trigger(service);
          } else {
            Timer(Duration(milliseconds: delay), () => trigger(service));
          }
          await started;
          await settle();
          expect(service.isPaused, isTrue);
          expect(server.requests, isEmpty);
          expect((await queue()).single.status, DownloadStatus.queued);
        }, skip: !sqliteAvailable);
      }
    }

    test('an early kick keeps to the saved number of downloads', () async {
      await queueRows(2, concurrent: 1);
      final service = buildService();
      final started = service.start();
      unawaited(service.processQueuedDownloads());
      await started;
      await waitUntil(() => server.active > 0);
      await settle();
      expect(server.active, 1);
    }, skip: !sqliteAvailable);

    test('a restart reads the saved Pause again', () async {
      final service = buildService();
      await service.start();
      await service.stop();
      await queueRows(1, paused: true);
      final started = service.start();
      unawaited(service.processQueuedDownloads());
      await started;
      await settle();
      expect(server.requests, isEmpty);
    }, skip: !sqliteAvailable);

    /// A kick that waits for the saved settings, as read before any tap.
    Future<(DownloadService, void Function())> readingSettings() async {
      final settings = _SlowSettingsDao(database)..hold = Completer<void>();
      final service = buildService(settingsDao: settings);
      unawaited(service.processQueuedDownloads());
      await waitUntil(() => settings.reads > 0);
      return (service, settings.hold!.complete);
    }

    test('Resume before the settings are read wins', () async {
      await queueRows(2, paused: true, concurrent: 1);
      final (service, finishReading) = await readingSettings();
      await service.setPaused(paused: false);
      finishReading();
      await waitUntil(() => server.active > 0);
      await settle();
      expect(service.isPaused, isFalse);
      // The saved number still counts.
      expect(server.active, 1);
    }, skip: !sqliteAvailable);

    test('Pause before the settings are read wins', () async {
      await queueRows(1);
      final (service, finishReading) = await readingSettings();
      await service.setPaused(paused: true);
      finishReading();
      await settle();
      expect(service.isPaused, isTrue);
      expect(server.requests, isEmpty);
    }, skip: !sqliteAvailable);

    test('a number chosen before the settings are read wins', () async {
      await queueRows(3, concurrent: 3);
      final (service, finishReading) = await readingSettings();
      final saved = service.setMaxConcurrentDownloads(1);
      finishReading();
      await saved;
      await waitUntil(() => server.active > 0);
      await settle();
      expect(service.maxConcurrentDownloads, 1);
      expect(server.active, 1);
    }, skip: !sqliteAvailable);

    test('a queue cleared before the settings are read stays clear', () async {
      await queueRows(1);
      final (service, finishReading) = await readingSettings();
      await service.clearQueue();
      finishReading();
      await settle();
      expect(server.requests, isEmpty);
    }, skip: !sqliteAvailable);

    test('settings that cannot be read do not hold the queue', () async {
      final logged = <String>[];
      void listener(LogEvent event) {
        if (event.level == Level.warning) logged.add('${event.message}');
      }

      Logger.addLogListener(listener);
      addTearDown(() => Logger.removeLogListener(listener));
      await queueRows(1);
      final settings = _SlowSettingsDao(database)..failures = 1;
      final service = buildService(settingsDao: settings);
      // Without start() no settings watcher can set things right afterwards.
      unawaited(service.processQueuedDownloads());
      await waitUntil(() => server.requests.length == 1);
      expect(service.isPaused, isFalse);
      expect(
        logged,
        contains(
          'DownloadService: saved queue settings unreadable: StateError.',
        ),
      );
    }, skip: !sqliteAvailable);

    test('a check taking over a try again keeps the saved Pause', () async {
      await queueRows(1, paused: true);
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'large',
          title: 'Large',
          duration: const Value(200),
        ),
      ]);
      var free = 0;
      Completer<int>? slow;
      final service = buildService(
        readFreeBytes: (_) => slow?.future ?? Future.value(free),
      );
      await service.enqueueSongs(['large']);
      expect(service.folderProblem, DownloadFolderProblem.noSpace);

      free = 1024 * 1024 * 1024;
      final answer = slow = Completer<int>();
      final retry = service.refreshDownloadFolder();
      slow = null;
      // Takes over the unanswered try again, lifts the hold and kicks the pump.
      await service.enqueueSong('song-0');
      await settle();
      expect(service.folderProblem, isNull);
      expect(server.requests, isEmpty);
      expect(service.isPaused, isTrue);
      answer.complete(free);
      await retry;
    }, skip: !sqliteAvailable);
  });

  test('a download failure logs its reason and detail', () async {
    final logged = <String>[];
    void listener(LogEvent event) {
      if (event.level == Level.warning) logged.add('${event.message}');
    }

    Logger.addLogListener(listener);
    addTearDown(() => Logger.removeLogListener(listener));
    server
      ..failStatus = 404
      ..releaseAll();
    final service = buildService();
    await service.start();
    await addSongs(1);
    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();

    expect(
      logged,
      contains(
        allOf(contains('song-0'), contains('notFound'), contains('HTTP 404')),
      ),
    );
  }, skip: !sqliteAvailable || Platform.isWindows);

  test(
    'a storage write failure keeps its cause in the detail and the log',
    () async {
      final logged = <String>[];
      void listener(LogEvent event) => logged.add('${event.message}');
      Logger.addLogListener(listener);
      addTearDown(() => Logger.removeLogListener(listener));
      server
        ..failure = const FileSystemException(
          'writeFrom failed',
          '/storage/emulated/0/Music/secret-name.flac',
          OSError('Input/output error', 5),
        )
        ..releaseAll();
      final service = buildService();
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();

      final detail = (await queue()).single.failureDetail!;
      expect(detail, startsWith('File write failed: FileSystemException'));
      expect(detail, contains('Input/output error'));
      expect(detail, isNot(contains('secret-name')));
      expect(logged, contains(contains('Input/output error')));
    },
    skip: !sqliteAvailable || Platform.isWindows,
  );

  for (final (name, error, secrets) in <(String, Object, List<String>)>[
    (
      'a rename failure',
      const FileSystemException(
        "Cannot rename file to '/storage/emulated/0/Music/secret-name.flac'",
        '/storage/emulated/0/Music/secret-name.flac.part',
        OSError('No such file or directory', 2),
      ),
      ['secret-name'],
    ),
    (
      'a platform failure',
      PlatformException(
        code: 'saf',
        message:
            'Cannot write content://com.android.externalstorage.documents/'
            'tree/primary%3AMusic/secret-name.flac in /sdcard/Music/secret-name.flac',
      ),
      ['secret-name'],
    ),
    (
      'a quoted path with an apostrophe',
      const FileSystemException(
        "Cannot rename file to '/storage/emulated/0/Music/Guns N' Roses/x.flac'",
        '',
        OSError('No such file or directory', 2),
      ),
      ['Roses', 'Guns', 'x.flac', 'Music'],
    ),
    (
      'a Windows path with spaces',
      const FileSystemException(
        r'Cannot open file C:\Users\Jane Doe\Music\Secret Song.flac',
        '',
        OSError('Access is denied', 5),
      ),
      ['Jane', 'Doe', 'Secret', 'Song', 'Users'],
    ),
    (
      'an unquoted path with spaces',
      const FileSystemException(
        'Cannot open file /storage/emulated/0/Music/My Secret Song.flac',
        '',
        OSError('Permission denied', 13),
      ),
      ['Secret', 'Song', 'My ', 'Music', 'storage'],
    ),
  ]) {
    test('$name leaves no path in the detail or the log', () async {
      final logged = <String>[];
      void listener(LogEvent event) => logged.add('${event.message}');
      Logger.addLogListener(listener);
      addTearDown(() => Logger.removeLogListener(listener));
      server
        ..failure = error
        ..releaseAll();
      final service = buildService();
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();

      final detail = (await queue()).single.failureDetail!;
      for (final secret in secrets) {
        expect(detail, isNot(contains(secret)));
      }
      expect(detail, isNot(contains('/storage')));
      expect(detail, isNot(contains('content://')));
      expect(detail, isNot(contains('/sdcard')));
      expect(
        logged.where(
          (l) =>
              l.contains('download of song-0') &&
              (l.contains('failed') || l.contains('held')),
        ),
        isNotEmpty,
      );
      for (final line in logged) {
        for (final secret in secrets) {
          expect(line, isNot(contains(secret)));
        }
      }
    }, skip: !sqliteAvailable || Platform.isWindows);
  }

  test(
    'emits one complete notice per drained batch, none while items remain',
    () async {
      server.releaseAll();
      final service = buildService();
      final events = <DownloadNotice>[];
      final subscription = service.downloadNotices.listen(events.add);
      addTearDown(subscription.cancel);
      await service.start();
      await addSongs(4);
      await service.enqueueSong('song-0');
      await service.enqueueSong('song-1');
      await service.enqueueSong('song-2');
      await service.processQueuedDownloads();
      await waitUntil(() => events.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await queue(), isEmpty);
      expect(events.map((e) => e.completed), [3]);
      expect(events.single.failure, isNull);
      // A second batch emits its own event.
      await service.enqueueSong('song-3');
      await service.processQueuedDownloads();
      await waitUntil(() => events.length == 2);
      expect(events.map((e) => e.completed), [3, 1]);
    },
    skip: !sqliteAvailable,
  );

  test(
    'no complete notice while a sibling worker is still downloading',
    () async {
      final service = buildService();
      final events = <DownloadNotice>[];
      final subscription = service.downloadNotices.listen(events.add);
      addTearDown(subscription.cancel);
      await service.start();
      await addSongs(2);
      await service.enqueueSong('song-0');
      await service.enqueueSong('song-1');
      await waitUntil(() => server.active == 2);
      server.release('song-0');
      await waitUntil(() => service.activeQueueIds.length == 1);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(events, isEmpty);
      server.release('song-1');
      await waitUntil(() => events.isNotEmpty);
      expect(events.map((e) => e.completed), [2]);
    },
    skip: !sqliteAvailable,
  );

  test(
    'no complete notice while a retry-backoff item is still queued',
    () async {
      final service = buildService();
      final events = <DownloadNotice>[];
      final subscription = service.downloadNotices.listen(events.add);
      addTearDown(subscription.cancel);
      await service.start();
      await addSongs(2);
      server
        ..failStatus = 503
        ..releaseAll();
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();
      expect((await queue()).single.status, DownloadStatus.queued);
      server.failStatus = null;
      await service.enqueueSong('song-1');
      await service.processQueuedDownloads();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect((await queue()).single.songId, 'song-0');
      expect(events, isEmpty);
    },
    skip: !sqliteAvailable,
  );

  test('a final background failure emits a failed notice', () async {
    server.failStatus = 404;
    server.releaseAll();
    final service = buildService();
    final events = <DownloadNotice>[];
    final subscription = service.downloadNotices.listen(events.add);
    addTearDown(subscription.cancel);
    await service.start();
    await addSongs(1);
    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();
    await waitUntil(() => events.isNotEmpty);
    expect(events.single.failure, DownloadFailureReason.notFound);
    expect(events.single.completed, 0);
  }, skip: !sqliteAvailable);

  for (final code in [404, 410, 500, 503, 401, 403]) {
    test(
      'HTTP $code persists its reason with the correct retry policy',
      () async {
        server.failStatus = code;
        server.releaseAll();
        final service = buildService();
        await service.start();
        await addSongs(1);
        await service.enqueueSong('song-0');
        await service.processQueuedDownloads();
        await service.processQueuedDownloads();
        final item = (await queue()).single;
        final refused = code == 401 || code == 403;
        final reason = refused || code >= 500
            ? DownloadFailureReason.serverError
            : DownloadFailureReason.notFound;
        expect(item.failureReason, reason);
        expect(item.failureDetail, 'HTTP $code');
        expect(item.retryCount, code >= 500 ? 1 : 0);
        expect(
          item.status,
          code >= 500 ? DownloadStatus.queued : DownloadStatus.failed,
        );
        expect(server.requests, hasLength(1));
      },
      skip: !sqliteAvailable,
    );
  }

  for (final type in [
    DioExceptionType.connectionError,
    DioExceptionType.receiveTimeout,
    DioExceptionType.unknown,
  ]) {
    test('$type persists a transient reason and stops at the cap', () async {
      server.failure = DioException(
        requestOptions: RequestOptions(path: '/fixture'),
        type: type,
      );
      server.releaseAll();
      final service = buildService();
      await service.start();
      await addSongs(1);
      await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-0'),
          status: DownloadStatus.queued,
          addedAt: DateTime(2026),
          retryCount: const Value(maxRetries),
        ),
      );
      await service.processQueuedDownloads();
      final item = (await queue()).single;
      expect(
        item.failureReason,
        type == DioExceptionType.connectionError
            ? DownloadFailureReason.network
            : type == DioExceptionType.receiveTimeout
            ? DownloadFailureReason.timeout
            : DownloadFailureReason.unknown,
      );
      expect(item.retryCount, maxRetries);
      expect(item.status, DownloadStatus.failed);
      await service.setPaused(paused: true);
      await database.downloadQueueDao.retry(item.id);
      final retried = (await queue()).single;
      expect(retried.failureReason, isNull);
      expect(retried.failureDetail, isNull);
      expect(retried.retryCount, 0);
    }, skip: !sqliteAvailable);
  }

  test('offline waits without attempts, reconnect resumes and success clears the failure', () async {
    server.failure = DioException(
      requestOptions: RequestOptions(path: '/fixture'),
      type: DioExceptionType.connectionError,
    );
    server.beforeResponse = () => online = false;
    server.releaseAll();
    final service = buildService();
    await service.start();
    await addSongs(1);
    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();
    final item = (await queue()).single;
    expect(item.failureReason, DownloadFailureReason.network);
    expect(item.retryCount, 0);
    expect(service.effectiveConcurrency, 0);
    await service.processQueuedDownloads();
    expect(server.requests, hasLength(1));
    server.failure = null;
    server.beforeResponse = null;
    online = true;
    await service.processQueuedDownloads();
    expect(server.requests, hasLength(2));
    expect(await queue(), isEmpty);
    expect(await database.cacheDao.getCachedTrack('song-0'), isNotNull);
  }, skip: !sqliteAvailable);

  group('playback loading', () {
    // The limit must outlast every "still held" check even on a loaded
    // machine; "released" checks wait for the limit with a generous budget.
    const holdLimit = Duration(seconds: 1);
    const releaseBudget = Duration(seconds: 15);
    Future<DownloadService> startedWithSong() async {
      final service = buildService(playbackHoldLimit: holdLimit);
      await service.start();
      await addSongs(1);
      return service;
    }

    test(
      'new downloads wait while a song loads and start when it is ready',
      () async {
        final service = await startedWithSong();
        service.yieldToPlayback(loading: true, songId: 'a');
        await service.enqueueSong('song-0');
        await service.processQueuedDownloads();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(server.requests, isEmpty);
        service.yieldToPlayback(loading: false);
        await waitUntil(() => server.requests.length == 1);
      },
      skip: !sqliteAvailable,
    );

    test('playback loading never cancels a running download', () async {
      final service = await startedWithSong();
      await service.enqueueSong('song-0');
      await waitUntil(() => server.requests.length == 1);
      service.yieldToPlayback(loading: true, songId: 'a');
      server.release('song-0');
      await waitUntil(() => server.active == 0);
      await service.processQueuedDownloads();
      await waitUntil(() => service.activeQueueIds.isEmpty);
      expect(await queue(), isEmpty);
      expect(await database.cacheDao.getCachedTrack('song-0'), isNotNull);
    }, skip: !sqliteAvailable);

    test(
      'a stuck loading state releases downloads after the hold limit',
      () async {
        final service = await startedWithSong();
        service.yieldToPlayback(loading: true, songId: 'a');
        await service.enqueueSong('song-0');
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(server.requests, isEmpty);
        await waitUntil(
          () => !service.holdingForPlayback,
          timeout: releaseBudget,
        );
        await waitUntil(() => server.requests.length == 1);
      },
      skip: !sqliteAvailable,
    );

    test('a rebuffer of the same track does not hold again', () async {
      final service = await startedWithSong();
      service.yieldToPlayback(loading: true, songId: 'a');
      service.yieldToPlayback(loading: false);
      service.yieldToPlayback(loading: true, songId: 'a');
      expect(service.holdingForPlayback, isFalse);
      await service.enqueueSong('song-0');
      await waitUntil(() => server.requests.length == 1);
      // A different track holds again.
      service.yieldToPlayback(loading: true, songId: 'b');
      expect(service.holdingForPlayback, isTrue);
    }, skip: !sqliteAvailable);

    test(
      'stopAndWait during an armed hold neither pumps nor keeps the hold',
      () async {
        final service = buildService();
        await service.start();
        await addSongs(1);
        service.yieldToPlayback(loading: true, songId: 'a');
        await service.enqueueSong('song-0');
        await service.stopAndWait();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(service.holdingForPlayback, isFalse);
        expect(server.requests, isEmpty);
        expect(await queue(), hasLength(1));
      },
      skip: !sqliteAvailable,
    );

    test('a hold released mid-maintenance still pumps afterwards', () async {
      final customRoot = Directory(p.join(supportDir.path, 'custom'));
      await customRoot.create();
      var customOn = false;
      final validationGate = Completer<void>();
      var validations = 0;
      final service = buildService(
        customEnabled: () => customOn,
        customPath: () => customOn ? customRoot.path : null,
        validateCustomRoot: (_) async {
          if (validations++ == 0) await validationGate.future;
        },
      );
      await service.start();
      await addSongs(1);
      service.yieldToPlayback(loading: true, songId: 'a');
      await service.enqueueSong('song-0');
      customOn = true;
      final configuring = service.configureCustomDownloadFolder(
        enabled: true,
        path: customRoot.path,
      );
      await waitUntil(() => validations == 1);
      service.yieldToPlayback(loading: false);
      expect(service.holdingForPlayback, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.requests, isEmpty);
      validationGate.complete();
      await configuring;
      await waitUntil(() => server.requests.length == 1);
      server.release('song-0');
      await waitUntil(() => service.activeQueueIds.isEmpty);
      expect(await database.cacheDao.getCachedTrack('song-0'), isNotNull);
    }, skip: !sqliteAvailable);

    test(
      'chained holds are each bounded once and downloads then start',
      () async {
        final service = await startedWithSong();
        service.yieldToPlayback(loading: true, songId: 'a');
        await service.enqueueSong('song-0');
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(service.holdingForPlayback, isTrue);
        expect(server.requests, isEmpty);
        service.yieldToPlayback(loading: false);
        service.yieldToPlayback(loading: true, songId: 'b');
        expect(service.holdingForPlayback, isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(server.requests, isEmpty);
        await waitUntil(
          () => !service.holdingForPlayback,
          timeout: releaseBudget,
        );
        await waitUntil(() => server.requests.length == 1);
      },
      skip: !sqliteAvailable,
    );
  });

  test('an already offline queue never starts a transfer', () async {
    online = false;
    final service = buildService();
    await service.start();
    await addSongs(1);
    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();
    expect(server.requests, isEmpty);
    expect((await queue()).single.retryCount, 0);
    online = true;
    server.releaseAll();
    await service.processQueuedDownloads();
    expect(await queue(), isEmpty);
  }, skip: !sqliteAvailable);

  for (final empty in [false, true]) {
    test(
      'real native gzip transport ${empty ? 'rejects empty audio' : 'registers complete original audio'}',
      () async {
        final previousHttp = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previousHttp);
        final payload = empty ? <int>[] : List<int>.filled(4096, 7);
        final compressed = gzip.encode(payload);
        expect(compressed.length, isNot(payload.length));
        final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        var downloads = 0;
        final subscription = http.listen((request) async {
          if (request.uri.path.endsWith('/download.view')) {
            downloads++;
            request.response.headers.set(
              HttpHeaders.contentTypeHeader,
              'audio/mpeg',
            );
            request.response.headers.set(
              HttpHeaders.contentEncodingHeader,
              'gzip',
            );
            request.response.contentLength = compressed.length;
            request.response.add(compressed);
          } else {
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'subsonic-response': {'status': 'ok', 'version': '1.16.1'},
              }),
            );
          }
          await request.response.close();
        });
        addTearDown(() async {
          await subscription.cancel();
          await http.close(force: true);
        });
        api = SubsonicApiClient(
          idKey: '',
          baseUrl: 'http://127.0.0.1:${http.port}',
          authConfig: const SubsonicAuthConfig(
            username: 'fixture',
            password: 'fixture',
            apiVersion: '1.16.1',
          ),
          enableLogging: false,
        );
        final transport = Dio();
        addTearDown(() => transport.close(force: true));
        // Dio's real IOHttpClientAdapter and Dart's auto-decompression are used.
        final service = buildService(transport: transport);
        await service.start();
        await addSongs(1);
        await service.enqueueSong('song-0');
        await service.processQueuedDownloads();
        expect(downloads, 1);
        final cached = await database.cacheDao.getCachedTrack('song-0');
        if (empty) {
          expect(cached, isNull);
          expect(
            (await queue()).single.failureReason,
            DownloadFailureReason.truncated,
          );
        } else {
          expect(await queue(), isEmpty);
          expect(cached, isNotNull);
          expect(File(cached!.filePath).readAsBytesSync(), payload);
          expect(cached.fileSize, payload.length);
        }
      },
      skip: !sqliteAvailable,
    );
  }

  for (final empty in [false, true]) {
    test(
      'detects ${empty ? 'empty transcode' : 'truncated original'} before registration',
      () async {
        server.contentLength = empty ? null : 10;
        if (empty) server.bytes = [];
        server.releaseAll();
        final service = buildService();
        await service.start();
        await addSongs(1);
        await service.enqueueSong('song-0', quality: empty ? '192' : null);
        await service.processQueuedDownloads();
        final item = (await queue()).single;
        expect(item.failureReason, DownloadFailureReason.truncated);
        expect(item.failureDetail, empty ? 'Empty file' : '4 / 10 bytes');
        expect(item.retryCount, 1);
        expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
        expect(
          supportDir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.navis-part')),
          isEmpty,
        );
      },
      skip: !sqliteAvailable,
    );
  }

  test(
    'exact original size registers; estimated transcode length need not match',
    () async {
      final service = buildService();
      await service.start();
      await addSongs(2);
      server.contentLength = 4;
      server.releaseAll();
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();
      expect(await database.cacheDao.getCachedTrack('song-0'), isNotNull);
      server.contentLength = 100;
      await service.enqueueSong('song-1', quality: '192');
      await service.processQueuedDownloads();
      expect(await database.cacheDao.getCachedTrack('song-1'), isNotNull);
    },
    skip: !sqliteAvailable,
  );

  group('transcoded transfer length', () {
    // Like Navidrome: with estimateContentLength a transcode announces more
    // bytes than it sends; without it the body is chunked.
    Future<(HttpServer, List<Uri>)> serveAudio({
      required bool Function(Uri uri) isEstimated,
    }) async {
      final previousHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousHttp);
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <Uri>[];
      final subscription = http.listen((request) async {
        final uri = request.uri;
        requests.add(uri);
        final body = List<int>.filled(4096, 7);
        request.response.headers.contentType = ContentType('audio', 'mpeg');
        if (uri.path.endsWith('/download.view')) {
          request.response.contentLength = body.length + 1000;
        } else if (isEstimated(uri)) {
          request.response.contentLength = body.length + 1000;
        }
        if (request.response.contentLength > 0) {
          final socket = await request.response.detachSocket();
          socket.add(body);
          await socket.flush();
          socket.destroy();
          return;
        }
        request.response.add(body);
        await request.response.close();
      });
      addTearDown(() async {
        await subscription.cancel();
        await http.close(force: true);
      });
      api = SubsonicApiClient(
        idKey: '',
        baseUrl: 'http://127.0.0.1:${http.port}',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      );
      return (http, requests);
    }

    test('a quality download registers and never asks the server to estimate a length', () async {
      final (_, requests) = await serveAudio(
        isEstimated: (uri) =>
            uri.queryParameters['estimateContentLength'] == 'true',
      );
      final transport = Dio();
      addTearDown(() => transport.close(force: true));
      final service = buildService(transport: transport);
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '128');
      await service.processQueuedDownloads();
      final stream = requests.singleWhere(
        (uri) => uri.path.endsWith('/stream.view'),
      );
      expect(stream.queryParameters, isNot(contains('estimateContentLength')));
      expect(stream.queryParameters['maxBitRate'], '128');
      expect(await queue(), isEmpty);
      final cached = await database.cacheDao.getCachedTrack('song-0');
      expect(File(cached!.filePath).lengthSync(), 4096);
    }, skip: !sqliteAvailable);

    test('an original cut short of its Content-Length fails and stores the transport error', () async {
      await serveAudio(isEstimated: (_) => false);
      final transport = Dio();
      addTearDown(() => transport.close(force: true));
      final service = buildService(transport: transport);
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();
      final item = (await queue()).single;
      expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
      expect(item.failureReason, isNotNull);
      expect(item.failureDetail, contains('Connection closed'));
      // The exception quotes the request URL: no credentials in the detail.
      expect(item.failureDetail, isNot(contains('alice')));
      expect(item.failureDetail!.length, lessThanOrEqualTo(200));
      expect(
        supportDir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.navis-part')),
        isEmpty,
      );
    }, skip: !sqliteAvailable);

    test('an unknown transport error is stored redacted and truncated, not as "unknown"', () async {
      server.failure = DioException(
        requestOptions: RequestOptions(path: '/rest/stream.view'),
        type: DioExceptionType.unknown,
        error: HttpException(
          'Connection closed while receiving data',
          uri: Uri.parse(
            'http://host/rest/stream.view?u=alice&t=tok&s=salt&id=1'
            '&padding=${'x' * 400}',
          ),
        ),
      );
      server.releaseAll();
      final service = buildService();
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '128');
      await service.processQueuedDownloads();
      final item = (await queue()).single;
      expect(item.failureReason, DownloadFailureReason.unknown);
      final detail = item.failureDetail!;
      expect(detail, startsWith('HttpException: Connection closed'));
      expect(detail, contains('u=REDACTED'));
      expect(detail, isNot(contains('alice')));
      expect(detail, isNot(contains('tok')));
      expect(detail.length, lessThanOrEqualTo(200));
    }, skip: !sqliteAvailable);

    for (final (name, error) in [
      (
        'SocketException',
        const SocketException(
          "Failed host lookup: 'music.example.com'",
          osError: OSError('Name or service not known', -2),
          port: 4533,
        ),
      ),
      (
        'HttpException',
        HttpException(
          'Connection closed while receiving data',
          uri: Uri.parse(
            'https://music.example.com:4533/rest/stream?id=song-1&t=tok',
          ),
        ),
      ),
    ]) {
      test(
        'the stored $name detail keeps the type but not the server host or port',
        () async {
          server.failure = DioException(
            requestOptions: RequestOptions(
              baseUrl: 'https://music.example.com:4533',
              path: '/rest/stream.view',
            ),
            type: DioExceptionType.unknown,
            error: error,
          );
          server.releaseAll();
          final service = buildService();
          await service.start();
          await addSongs(1);
          await service.enqueueSong('song-0', quality: '128');
          await service.processQueuedDownloads();
          final detail = (await queue()).single.failureDetail!;
          expect(detail, startsWith('$name: '));
          expect(detail, contains('<server>'));
          expect(detail, isNot(contains('music.example.com')));
          expect(detail, isNot(contains('4533')));
          expect(detail, isNot(contains('tok')));
        },
        skip: !sqliteAvailable,
      );
    }

    test('a failure without an underlying error keeps the Dio error type as its detail', () async {
      server.failure = DioException(
        requestOptions: RequestOptions(path: '/rest/stream.view'),
        type: DioExceptionType.unknown,
      );
      server.releaseAll();
      final service = buildService();
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '128');
      await service.processQueuedDownloads();
      expect((await queue()).single.failureDetail, 'unknown');
    }, skip: !sqliteAvailable);

    test('a transcode without a Content-Length reports progress against the expected size', () async {
      // Expected size at 128 kbps for 200 s: 3,200,000 bytes.
      // One overshooting chunk: the first write, clamped below 100%.
      server.progressEvents = [(9000000, -1)];
      final service = buildService();
      await service.start();
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-0',
          title: 'Song',
          artistName: const Value('Artist'),
          suffix: const Value('mp3'),
          duration: const Value(200),
        ),
      ]);
      await service.enqueueSong('song-0', quality: '128');
      Future<double> progress() async => (await queue()).single.progress;
      await waitUntil(() => server.active == 1);
      // Held at 0.99 so later chunks stay throttled until the transfer ends.
      for (var i = 0; i < 400 && await progress() < 0.99; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(await progress(), 0.99);
      server.releaseAll();
      await service.processQueuedDownloads();
      expect(await database.cacheDao.getCachedTrack('song-0'), isNotNull);
    }, skip: !sqliteAvailable);
  });

  for (final clearAll in [false, true]) {
    test(
      '${clearAll ? 'clearing the queue' : 'cancelling the last item'} emits a cleared no-space hold while offline and paused',
      () async {
        final service = buildService(readFreeBytes: (_) async => 0);
        final problems = <DownloadFolderProblem?>[];
        final subscription = service.folderChanges.listen(problems.add);
        addTearDown(subscription.cancel);
        await service.start();
        await addSongs(1);
        await service.enqueueSong('song-0');
        await service.processQueuedDownloads();
        expect(service.folderProblem, DownloadFolderProblem.noSpace);
        expect((await queue()).single.status, DownloadStatus.queued);
        await waitUntil(() => problems.last == DownloadFolderProblem.noSpace);

        online = false;
        await service.setPaused(paused: true);
        if (clearAll) {
          await service.clearQueue();
        } else {
          await service.cancelQueueItem((await queue()).single.id);
        }

        await waitUntil(() => problems.last == null);
        expect(service.folderProblem, isNull);
        expect(await queue(), isEmpty);
        expect(server.requests, isEmpty);
      },
      skip: !sqliteAvailable,
    );
  }

  for (final problem in [
    DownloadFolderProblem.unset,
    DownloadFolderProblem.missing,
    DownloadFolderProblem.inaccessible,
  ]) {
    test(
      'cancelling the last item preserves the $problem folder problem',
      () async {
        final service = buildService(
          customEnabled: () => true,
          customPath: () =>
              problem == DownloadFolderProblem.unset ? null : supportDir.path,
          validateCustomRoot: (_) async =>
              throw DownloadFolderUnavailableException(problem),
        );
        final problems = <DownloadFolderProblem?>[];
        final subscription = service.folderChanges.listen(problems.add);
        addTearDown(subscription.cancel);
        await service.start();
        await addSongs(1);
        await service.enqueueSong('song-0');
        expect(service.folderProblem, problem);

        await service.cancelQueueItem((await queue()).single.id);
        await service.processQueuedDownloads();

        expect(await queue(), isEmpty);
        expect(service.folderProblem, problem);
        expect(problems, [null, problem]);
        expect(server.requests, isEmpty);
      },
      skip: !sqliteAvailable,
    );
  }

  test('free space preflight holds all items and automatically resumes after space is freed', () async {
    var free = 1;
    final paths = <String>[];
    final service = buildService(
      readFreeBytes: (path) async {
        paths.add(path);
        return free;
      },
      folderRecheckInterval: const Duration(milliseconds: 20),
    );
    await service.start();
    await addSongs(2);
    await service.enqueueSong('song-0');
    await service.enqueueSong('song-1');
    await service.processQueuedDownloads();
    expect(service.folderProblem, DownloadFolderProblem.noSpace);
    expect(server.requests, isEmpty);
    expect(
      (await queue()).map((i) => i.failureReason),
      everyElement(DownloadFailureReason.noSpace),
    );
    expect((await queue()).map((i) => i.retryCount), everyElement(0));
    expect(paths, everyElement(p.join(supportDir.path, 'audio', 'permanent')));
    free = 1024 * 1024 * 1024;
    server.releaseAll();
    await waitUntil(() => server.requests.length == 2);
    await service.processQueuedDownloads();
    expect(await queue(), isEmpty);
  }, skip: !sqliteAvailable);

  test(
    'choosing an Android folder persists its grant before using it',
    () async {
      const tree = 'content://fixture/tree/root';
      const channel = MethodChannel('com.navis.app/permanent_download_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'validateWritableTree' => {
            'uri': tree,
            'canRead': true,
            'canWrite': true,
            'canReplace': true,
          },
          'listRecursively' => <Object?>[],
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = buildService(isAndroid: true);

      await service.configureCustomDownloadFolder(enabled: true, path: tree);

      // Without a persisted grant Android drops access on restart or update.
      expect(calls.take(2), ['persistTree', 'validateWritableTree']);
    },
    skip: !sqliteAvailable,
  );

  test('Android folder validation rejects an unusable app-owned tree', () async {
    const tree = 'content://fixture.diagnostics.documents/tree/root';
    const channel = MethodChannel('com.navis.app/permanent_download_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      // A non-persistable grant returns success from the native bridge; the
      // writable probe must still reject a tree that cannot replace documents.
      return switch (call.method) {
        'validateWritableTree' => {
          'uri': tree,
          'canRead': true,
          'canWrite': true,
          'canReplace': false,
        },
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = buildService(isAndroid: true);

    await expectLater(
      service.configureCustomDownloadFolder(enabled: true, path: tree),
      throwsA(isA<FileSystemException>()),
    );

    expect(calls, ['persistTree', 'validateWritableTree']);
    expect(
      (await database.appSettingsDao.getSettings())
          ?.customDownloadFolderEnabled,
      isFalse,
    );
  }, skip: !sqliteAvailable);

  test('SAF provider ENOSPC stays held across automatic rechecks and repeated failures', () async {
    const tree = 'content://fixture/tree/root';
    const channel = MethodChannel('com.navis.app/permanent_download_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var writes = 0;
    var full = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'validateWritableTree':
          return {
            'uri': tree,
            'canRead': true,
            'canWrite': true,
            'canReplace': true,
          };
        case 'findDocument':
          return null;
        case 'writeFromFile':
          if ((call.arguments as Map)['relativePath'] ==
              '.navis-downloads.sqlite') {
            return 'content://fixture/document/index';
          }
          writes++;
          if (full) throw PlatformException(code: 'NO_SPACE');
          return 'content://fixture/document/audio';
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    server.releaseAll();
    final service = buildService(
      isAndroid: true,
      customEnabled: () => true,
      customPath: () => tree,
      readFreeBytes: (_) async => 1024 * 1024 * 1024,
      folderRecheckInterval: const Duration(milliseconds: 10),
    );
    await service.start();
    await addSongs(1);
    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();
    expect(writes, 1);
    final finish = jsonDecode((await queue()).single.finishJournal!) as Map;
    expect(finish['phase'], 'verified');
    expect(
      finish['partPath'],
      isNull,
      reason: 'Renaming does not create another part file',
    );
    for (var i = 0; i < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await service.processQueuedDownloads();
    }
    expect(
      writes,
      1,
      reason: 'Private staging space cannot clear provider exhaustion',
    );
    expect(server.requests, hasLength(1));
    expect(service.folderProblem, DownloadFolderProblem.noSpace);
    expect((await queue()).single.retryCount, 0);
    expect((await queue()).single.failureReason, DownloadFailureReason.noSpace);
    // Explicit repair may try once, but a repeated provider failure holds again.
    await service.refreshDownloadFolder();
    await service.processQueuedDownloads();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await service.processQueuedDownloads();
    expect(writes, 2);
    expect(server.requests, hasLength(2));
    expect((await queue()).single.retryCount, 0);
    full = false;
    await service.refreshDownloadFolder();
    await service.processQueuedDownloads();
    expect(writes, 3);
    expect(await queue(), isEmpty);
    expect(
      (await database.cacheDao.getCachedTrack('song-0'))!.storageKind,
      'androidSaf',
    );
  }, skip: !sqliteAvailable);

  /// A download held by a full Android provider, with folder checks the test
  /// can delay.
  Future<
    ({
      DownloadService service,
      int Function() checks,
      int Function() writes,
      void Function(Completer<void>?) answerAfter,
      void Function() makeRoom,
      void Function() chooseOtherFolder,
    })
  >
  heldByFullProvider({Duration interval = const Duration(minutes: 1)}) async {
    const channel = MethodChannel('com.navis.app/permanent_download_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var checks = 0;
    var writes = 0;
    var full = true;
    var folder = 'content://fixture/tree/root';
    Completer<void>? slow;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'validateWritableTree':
          checks++;
          await slow?.future;
          return {
            'uri': folder,
            'canRead': true,
            'canWrite': true,
            'canReplace': true,
          };
        case 'writeFromFile':
          if ((call.arguments as Map)['relativePath'] ==
              '.navis-downloads.sqlite') {
            return 'content://fixture/document/index';
          }
          writes++;
          if (full) throw PlatformException(code: 'NO_SPACE');
          return 'content://fixture/document/audio';
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    server.releaseAll();
    final service = buildService(
      isAndroid: true,
      customEnabled: () => true,
      customPath: () => folder,
      readFreeBytes: (_) async => 1024 * 1024 * 1024,
      folderRecheckInterval: interval,
    );
    await service.start();
    await addSongs(1);
    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();
    expect(service.folderProblem, DownloadFolderProblem.noSpace);
    expect(writes, 1);
    return (
      service: service,
      checks: () => checks,
      writes: () => writes,
      answerAfter: (Completer<void>? gate) => slow = gate,
      makeRoom: () => full = false,
      chooseOtherFolder: () {
        folder = 'content://fixture/tree/other';
        full = false;
      },
    );
  }

  for (final asked in [false, true]) {
    final overtaker = asked ? 'a check asked for' : 'the recheck timer';
    test('$overtaker lifts the hold for a slow try again', () async {
      final held = await heldByFullProvider(
        interval: asked
            ? const Duration(minutes: 1)
            : const Duration(milliseconds: 200),
      );
      held.makeRoom();
      final answer = Completer<void>();
      final checks = held.checks();
      held.answerAfter(answer);
      final retry = held.service.refreshDownloadFolder();
      await waitUntil(() => held.checks() == checks + 1);
      held.answerAfter(null);
      if (asked) await held.service.processQueuedDownloads();
      // While the try again still waits for its folder.
      await waitUntil(
        () => held.writes() == 2 && held.service.folderProblem == null,
      );
      answer.complete();
      await retry;
      await held.service.processQueuedDownloads();
      expect(await queue(), isEmpty);
      expect(held.service.folderProblem, isNull);
    }, skip: !sqliteAvailable);
  }

  test('a try again overtaken before its answer still counts', () async {
    final held = await heldByFullProvider();
    held.makeRoom();
    final first = Completer<void>();
    final second = Completer<void>();
    var checks = held.checks();
    held.answerAfter(first);
    final retry = held.service.refreshDownloadFolder();
    await waitUntil(() => held.checks() == checks + 1);
    held.answerAfter(second);
    final other = held.service.processQueuedDownloads();
    await waitUntil(() => held.checks() == checks + 2);
    held.answerAfter(null);
    first.complete();
    await retry;
    second.complete();
    await other;
    expect(await queue(), isEmpty);
    expect(held.service.folderProblem, isNull);
  }, skip: !sqliteAvailable);

  test('a check that starts no download resumes the queue itself', () async {
    final held = await heldByFullProvider();
    held.makeRoom();
    final never = Completer<void>();
    final checks = held.checks();
    held.answerAfter(never);
    final retry = held.service.refreshDownloadFolder();
    await waitUntil(() => held.checks() == checks + 1);
    held.answerAfter(null);
    // Already queued: nothing changes that would start the queue.
    await held.service.enqueueSong('song-0');
    await waitUntil(() => held.writes() == 2);
    await waitUntil(() => held.service.activeQueueIds.isEmpty);
    expect(await queue(), isEmpty);
    never.complete();
    await retry;
  }, skip: !sqliteAvailable);

  test('a full provider found while a try again waits still holds', () async {
    const channel = MethodChannel('com.navis.app/permanent_download_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var checks = 0;
    var writes = 0;
    final write = Completer<void>();
    Completer<void>? answer;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'validateWritableTree':
          checks++;
          await answer?.future;
          return {
            'uri': 'content://fixture/tree/root',
            'canRead': true,
            'canWrite': true,
            'canReplace': true,
          };
        case 'writeFromFile':
          if ((call.arguments as Map)['relativePath'] ==
              '.navis-downloads.sqlite') {
            return 'content://fixture/document/index';
          }
          writes++;
          await write.future;
          throw PlatformException(code: 'NO_SPACE');
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    server.releaseAll();
    final service = buildService(
      isAndroid: true,
      customEnabled: () => true,
      customPath: () => 'content://fixture/tree/root',
      readFreeBytes: (_) async => 1024 * 1024 * 1024,
      folderRecheckInterval: const Duration(minutes: 1),
    );
    await service.start();
    await addSongs(1);
    await service.enqueueSong('song-0');
    await waitUntil(() => writes == 1);
    final pending = answer = Completer<void>();
    final before = checks;
    final retry = service.refreshDownloadFolder();
    await waitUntil(() => checks == before + 1);
    answer = null;
    write.complete();
    await waitUntil(
      () => service.folderProblem == DownloadFolderProblem.noSpace,
    );
    // A later check must not take over the outdated try again.
    await service.processQueuedDownloads();
    expect(service.folderProblem, DownloadFolderProblem.noSpace);
    expect(writes, 1);
    pending.complete();
    await retry;
    expect(service.folderProblem, DownloadFolderProblem.noSpace);
    expect(writes, 1);
  }, skip: !sqliteAvailable);

  test('a folder chosen during a try again drops the old answer', () async {
    final held = await heldByFullProvider();
    final old = Completer<void>();
    final checks = held.checks();
    held.answerAfter(old);
    final first = held.service.refreshDownloadFolder();
    await waitUntil(() => held.checks() == checks + 1);
    held.answerAfter(null);
    held.chooseOtherFolder();
    // What the folder setting's listener does.
    await held.service.refreshDownloadFolder();
    await waitUntil(() => held.writes() == 2);
    old.completeError(PlatformException(code: 'NO_SPACE'));
    await first;
    await held.service.processQueuedDownloads();
    expect(held.service.folderProblem, isNull);
  }, skip: !sqliteAvailable);

  test(
    'playlist warns through the existing notice when its estimate cannot fit',
    () async {
      final service = buildService(
        readFreeBytes: (_) async => 20 * 1024 * 1024,
      );
      final notices = <DownloadFolderProblem>[];
      final subscription = service.folderNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      await service.setPaused(paused: true);
      await service.start();
      await database.libraryDao.upsertSongs([
        for (final id in ['a', 'b'])
          SongsTableCompanion.insert(
            id: id,
            title: id,
            size: const Value(8 * 1024 * 1024),
          ),
      ]);
      await service.enqueuePlaylist('playlist', ['a', 'b']);
      await Future<void>.delayed(Duration.zero);
      expect(notices, [DownloadFolderProblem.noSpace]);
      await service.setMaxConcurrentDownloads(1);
      expect(service.folderProblem, DownloadFolderProblem.noSpace);
      expect(await queue(), hasLength(2));
      expect((await queue()).map((i) => i.retryCount), everyElement(0));
    },
    skip: !sqliteAvailable,
  );

  for (final wrapper in ['none', 'dio', 'folder']) {
    test(
      'write ENOSPC holds remaining items without retries, wrapper=$wrapper',
      () async {
        const error = FileSystemException(
          'Fixture full',
          '',
          OSError('ENOSPC', 28),
        );
        server.failure = switch (wrapper) {
          'dio' => DioException(
            requestOptions: RequestOptions(path: '/fixture'),
            error: error,
          ),
          'folder' => DownloadFolderUnavailableException(
            DownloadFolderProblem.inaccessible,
            osError: error.osError,
          ),
          _ => error,
        };
        server.releaseAll();
        final service = buildService();
        await service.start();
        await service.setMaxConcurrentDownloads(1);
        await addSongs(2);
        await service.enqueueSong('song-0');
        await service.enqueueSong('song-1');
        await service.processQueuedDownloads();
        expect(service.folderProblem, DownloadFolderProblem.noSpace);
        expect(server.requests, hasLength(1));
        expect((await queue()).map((i) => i.retryCount), everyElement(0));
        expect(
          (await queue()).map((i) => i.failureReason),
          everyElement(DownloadFailureReason.noSpace),
        );
      },
      skip: !sqliteAvailable,
    );
  }

  for (final phase in [
    'before rename',
    'after rename',
    'corrupt final',
    'missing final',
  ]) {
    test('startup recovers crash $phase using the finish journal', () async {
      await database.appSettingsDao.updateDownloadsPaused(paused: true);
      await addSongs(1);
      final root = Directory(p.join(supportDir.path, 'audio', 'permanent'));
      await root.create(recursive: true);
      final finalFile = File(p.join(root.path, 'Artist', 'Song 0.mp3'));
      await finalFile.parent.create();
      final part = File('${finalFile.path}.navis-part');
      await part.writeAsBytes([1, 2, 3, 4]);
      final id = await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-0'),
          status: DownloadStatus.downloading,
          addedAt: DateTime(2026),
        ),
      );
      await database.downloadQueueDao.writeFinishJournal(
        id,
        jsonEncode({
          'path': finalFile.path,
          'size': 4,
          'sha256': sha256.convert([1, 2, 3, 4]).toString(),
          'format': 'mp3',
          'bitRate': 192,
        }),
      );
      if (phase != 'before rename') await part.rename(finalFile.path);
      if (phase == 'corrupt final') await finalFile.writeAsBytes([4, 3, 2, 1]);
      if (phase == 'missing final') await finalFile.delete();
      final service = buildService();
      await service.start();
      if (phase == 'after rename') {
        expect(await queue(), isEmpty);
        expect(
          (await database.cacheDao.getCachedTrack('song-0'))!.filePath,
          finalFile.path,
        );
        expect(finalFile.existsSync(), isTrue);
      } else {
        expect((await queue()).single.status, DownloadStatus.queued);
        expect(
          (await queue()).single.finishJournal,
          phase == 'corrupt final' ? isNotNull : isNull,
        );
        expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
        expect(finalFile.existsSync(), phase == 'corrupt final');
      }
      expect(part.existsSync(), isFalse);
      expect(server.requests, isEmpty);
      // Repeating startup is harmless.
      await service.stop();
      await service.start();
      expect(server.requests, isEmpty);
    }, skip: !sqliteAvailable);
  }

  for (final unverified in [true, false]) {
    test('unpaused startup ${unverified ? 'holds' : 'recovers'} journaled '
        'downloads when rebase failed=$unverified', () async {
      await addSongs(2);
      final journals = <int, String>{};
      for (final (i, status) in [
        DownloadStatus.downloading,
        DownloadStatus.queued,
      ].indexed) {
        final id = await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: Value('song-$i'),
            status: status,
            addedAt: DateTime(2026, 1, i + 1),
          ),
        );
        // A stale (pre-rebase) path: no file there, though the download is
        // whole.
        journals[id] = jsonEncode({
          'phase': 'published',
          'path': p.join(supportDir.path, 'audio', 'permanent', 'stale$i.mp3'),
          'size': 4,
          'sha256': sha256.convert([1, 2, 3, 4]).toString(),
          'format': 'mp3',
          'bitRate': 192,
        });
        await database.downloadQueueDao.writeFinishJournal(id, journals[id]);
      }
      database.containerRebaseFailed = unverified;
      server.releaseAll();
      final service = buildService();
      await service.start();
      await service.processQueuedDownloads();
      if (unverified) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final rows = await queue();
        expect(rows, hasLength(2));
        for (final row in rows) {
          expect(row.finishJournal, journals[row.id]);
          expect(row.status, isNot(DownloadStatus.failed));
        }
        expect(server.requests, isEmpty);
        expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
        expect(await database.cacheDao.getCachedTrack('song-1'), isNull);
      } else {
        await waitUntil(() => server.requests.isNotEmpty);
      }
    }, skip: !sqliteAvailable);
  }

  test(
    'unpaused startup requeues an interrupted transfer when rebase failed',
    () async {
      await addSongs(1);
      final id = await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-0'),
          status: DownloadStatus.downloading,
          addedAt: DateTime(2026),
        ),
      );
      await database.downloadQueueDao.writeFinishJournal(
        id,
        jsonEncode({'phase': 'transferring', 'partPath': 'stale.navis-part'}),
      );
      database.containerRebaseFailed = true;
      server.releaseAll();
      final service = buildService();
      await service.start();
      await service.processQueuedDownloads();
      await waitUntil(() => server.requests.isNotEmpty);
    },
    skip: !sqliteAvailable,
  );

  for (final phase in ['verified', 'published']) {
    for (final saf in [false, true]) {
      test(
        'finish recovery preserves a foreign ${saf ? 'SAF' : 'filesystem'} replacement at phase $phase',
        () async {
          await database.appSettingsDao.updateDownloadsPaused(paused: true);
          await addSongs(1);
          const tree = 'content://fixture/tree/root';
          const replacement = 'content://fixture/document/replacement';
          const channel = MethodChannel(
            'com.navis.app/permanent_download_storage',
          );
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          final root = Directory(p.join(supportDir.path, 'custom'));
          await root.create();
          final file = File(p.join(root.path, 'replacement.mp3'));
          final deleted = <String>[];
          messenger.setMockMethodCallHandler(
            channel,
            (call) async => switch (call.method) {
              'validateWritableTree' => {
                'uri': tree,
                'canRead': true,
                'canWrite': true,
                'canReplace': true,
              },
              'findDocument' => replacement,
              'materialize' => (await file.copy(
                p.join(supportDir.path, 'copy.tmp'),
              )).path,
              'delete' => deleted.add((call.arguments as Map)['uri'] as String),
              _ => null,
            },
          );
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          final id = await database.downloadQueueDao.enqueue(
            DownloadQueueTableCompanion.insert(
              songId: const Value('song-0'),
              status: DownloadStatus.downloading,
              addedAt: DateTime(2026),
            ),
          );
          await database.downloadQueueDao.writeFinishJournal(
            id,
            jsonEncode({
              'phase': phase,
              'path': saf
                  ? p.join(supportDir.path, 'audio', 'permanent', 'staging.mp3')
                  : file.path,
              'size': 4,
              'sha256': sha256.convert([1, 2, 3, 4]).toString(),
              'format': 'mp3',
              if (saf) 'treeUri': tree,
              if (saf) 'relativePath': 'Artist/Song.mp3',
              if (saf && phase == 'published')
                'publicationLocator': 'content://fixture/document/original',
            }),
          );
          await file.writeAsBytes([9, 8, 7, 6]);
          final service = buildService(
            isAndroid: saf,
            customEnabled: () => true,
            customPath: () => saf ? tree : root.path,
          );
          await service.start();
          expect(file.readAsBytesSync(), [9, 8, 7, 6]);
          expect(deleted, isEmpty);
          expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
          expect((await queue()).single.status, DownloadStatus.queued);
          await service.stop();
          await service.start();
          expect(file.readAsBytesSync(), [9, 8, 7, 6]);
          expect(deleted, isEmpty);
        },
        skip: !sqliteAvailable,
      );
    }
  }

  test(
    'sign-out drains deferred recovery and rejects stale registration',
    () async {
      const tree = 'content://fixture/tree/root';
      const locator = 'content://fixture/document/audio';
      const channel = MethodChannel('com.navis.app/permanent_download_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var accessible = false;
      final entered = Completer<void>();
      final release = Completer<void>();
      final materialized = File(p.join(supportDir.path, 'materialized.mp3'));
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'validateWritableTree':
            if (!accessible) throw PlatformException(code: 'PERMISSION_DENIED');
            return {
              'uri': tree,
              'canRead': true,
              'canWrite': true,
              'canReplace': true,
            };
          case 'findDocument':
            return locator;
          case 'materialize':
            entered.complete();
            await release.future;
            await materialized.writeAsBytes([1, 2, 3, 4]);
            return materialized.path;
          default:
            return null;
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await database.appSettingsDao.updateDownloadsPaused(paused: true);
      await addSongs(1);
      final id = await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-0'),
          status: DownloadStatus.downloading,
          addedAt: DateTime(2026),
        ),
      );
      await database.downloadQueueDao.writeFinishJournal(
        id,
        jsonEncode({
          'phase': 'published',
          'publicationLocator': locator,
          'path': p.join(supportDir.path, 'audio', 'permanent', 'stage.mp3'),
          'treeUri': tree,
          'relativePath': 'Artist/Song.mp3',
          'size': 4,
          'sha256': sha256.convert([1, 2, 3, 4]).toString(),
          'format': 'mp3',
        }),
      );
      final service = buildService(
        isAndroid: true,
        customEnabled: () => true,
        customPath: () => tree,
      );
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      await service.start();
      accessible = true;
      final recovering = service.processQueuedDownloads();
      await entered.future;
      var stopped = false;
      final stopping = service.stopAndWait().then((_) {
        stopped = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final drainedEarly = stopped;
      release.complete();
      await stopping;
      // Draining alone is insufficient: a stale recovery must not register
      // even before the caller clears the server's data.
      expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
      // Sign-out clears data only after the download service has drained.
      await database.downloadQueueDao.clearQueue();
      await database.cacheDao.removeCachedTrack('song-0');
      await recovering;
      expect(drainedEarly, isFalse);
      expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
      expect(await queue(), isEmpty);
      expect(materialized.existsSync(), isFalse);
    },
    skip: !sqliteAvailable,
  );

  for (final localOnly in [false, true]) {
    test(
      'startup retains an inaccessible artist subtree, localOnly=$localOnly',
      () async {
        final custom = Directory(p.join(supportDir.path, 'custom'));
        final artist = Directory(p.join(custom.path, 'Artist'));
        await artist.create(recursive: true);
        final file = File(p.join(artist.path, 'Song.mp3'));
        await file.writeAsBytes([1, 2, 3, 4]);
        if (!localOnly) await addSongs(1);
        await database.appSettingsDao.updateDownloadsPaused(paused: true);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-0',
            filePath: file.path,
            fileSize: 4,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        );
        addTearDown(() async {
          await Process.run('chmod', ['700', artist.path]);
        });
        expect((await Process.run('chmod', ['000', artist.path])).exitCode, 0);
        // Establish the real dart:io behavior that triggered this regression.
        expect(file.statSync().type, FileSystemEntityType.notFound);
        final service = buildService(
          customEnabled: () => true,
          customPath: () => custom.path,
        );
        await service.start();
        final retained = await database.cacheDao.getCachedTrack('song-0');
        expect(retained, isNotNull);
        expect(retained!.filePath, file.path);
        expect(await queue(), isEmpty);
        // The folder itself checks out, so nothing else is held for it.
        expect(service.folderProblem, isNull);
        expect((await Process.run('chmod', ['700', artist.path])).exitCode, 0);
        expect(file.readAsBytesSync(), [1, 2, 3, 4]);
        expect(server.requests, isEmpty);
      },
      skip: !sqliteAvailable || !Platform.isLinux,
    );
  }

  test(
    'startup requeues a registered download whose file is missing',
    () async {
      await database.appSettingsDao.updateDownloadsPaused(paused: true);
      await addSongs(1);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-0',
          filePath: p.join(supportDir.path, 'audio', 'permanent', 'gone.mp3'),
          fileSize: 4,
          format: 'mp3',
          bitRate: const Value(192),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      final service = buildService();
      await service.start();
      expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
      expect((await queue()).single.songId, 'song-0');
      expect((await queue()).single.quality, '192');
    },
    skip: !sqliteAvailable,
  );

  test(
    'iOS startup requeues a missing file from the former app-support location '
    'and ignores a persisted custom folder',
    () async {
      await database.appSettingsDao.updateDownloadsPaused(paused: true);
      await addSongs(2);
      final kept = File(p.join(supportDir.path, 'audio', 'permanent', 'a.mp3'));
      await kept.parent.create(recursive: true);
      await kept.writeAsBytes([1]);
      for (final entry in {
        'song-0': kept.path,
        'song-1': p.join(supportDir.path, 'audio', 'permanent', 'gone.mp3'),
      }.entries) {
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: entry.key,
            filePath: entry.value,
            fileSize: 1,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        );
      }
      // A file the user copied into the Files-visible folder is not an orphan.
      final foreign = File(
        p.join(supportDir.path, 'documents', 'Downloads', 'mine.mp3'),
      );
      await foreign.parent.create(recursive: true);
      await foreign.writeAsBytes([9]);
      final service = buildService(
        isIOS: true,
        customEnabled: () => true,
        customPath: () => p.join(supportDir.path, 'custom'),
      );
      await service.start();
      expect(await database.cacheDao.getCachedTrack('song-0'), isNotNull);
      expect(await database.cacheDao.getCachedTrack('song-1'), isNull);
      expect((await queue()).single.songId, 'song-1');
      expect(
        await service.resolveActivePermanentDownloadPath(),
        p.join(supportDir.path, 'documents', 'Downloads'),
      );
      expect(service.folderProblem, isNull);
      expect(foreign.existsSync(), isTrue);
    },
    skip: !sqliteAvailable,
  );

  test('startup recovery deletes and requeues nothing when the iOS container '
      'path rebase failed', () async {
    final previous = NavisDatabase.containerHomeReader;
    addTearDown(() => NavisDatabase.containerHomeReader = previous);
    final file = File(p.join(supportDir.path, 'recovery.sqlite'));
    // Seed a profile, then reopen it so the service's own start() is the
    // first thing to touch the database: its guard has to open it first.
    await database.close();
    database = createTestDatabase(file: file);
    await database.appSettingsDao.updateDownloadsPaused(paused: true);
    await addSongs(1);
    final root = Directory(p.join(supportDir.path, 'audio', 'permanent'));
    final orphan = File(p.join(root.path, 'orphan.mp3'));
    await orphan.parent.create(recursive: true);
    await orphan.writeAsBytes([1]);
    await database.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: 'song-0',
        filePath: p.join(root.path, 'stale-path.mp3'),
        fileSize: 1,
        format: 'mp3',
        cacheType: CacheType.permanent,
        downloadStatus: DownloadStatus.complete,
        lastAccessedAt: DateTime(2026),
      ),
    );
    await database.close();
    NavisDatabase.containerHomeReader = () async => throw StateError('boom');
    database = createTestDatabase(file: file);
    await buildService().start();
    expect(await database.cacheDao.getCachedTrack('song-0'), isNotNull);
    expect(await queue(), isEmpty);
    expect(orphan.existsSync(), isTrue);
    expect(database.containerRebaseFailed, isTrue);
  }, skip: !sqliteAvailable);

  for (final unverified in [true, false]) {
    test('queued download with a missing cached file '
        '${unverified ? 'keeps' : 'removes'} the record when '
        'rebase failed=$unverified', () async {
      final service = buildService();
      await service.start();
      await service.setPaused(paused: true);
      await addSongs(1);
      await service.enqueueSong('song-0');
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-0',
          filePath: p.join(supportDir.path, 'audio', 'permanent', 'gone.mp3'),
          fileSize: 4,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      database.containerRebaseFailed = unverified;
      await service.setPaused(paused: false);
      // The transfer is held at the gate, so the record is observed after the
      // cache check and before the download can replace it.
      await waitUntil(() => server.active == 1);
      expect(
        await database.cacheDao.getCachedTrack('song-0'),
        unverified ? isNotNull : isNull,
      );
      server.releaseAll();
      await service.processQueuedDownloads();
    }, skip: !sqliteAvailable);
  }

  test(
    'custom cleanup preserves foreign suffix files without ownership',
    () async {
      final custom = Directory(p.join(supportDir.path, 'custom'));
      await custom.create();
      final part = File(p.join(custom.path, 'old.mp3.navis-part'));
      final foreign = File(p.join(custom.path, 'foreign.mp3'));
      final outside = File(p.join(supportDir.path, 'outside.mp3.navis-part'));
      await part.writeAsBytes([1]);
      await foreign.writeAsBytes([2]);
      await outside.writeAsBytes([3]);
      await Link(p.join(custom.path, 'linked.navis-part')).create(outside.path);
      final service = buildService(
        customEnabled: () => true,
        customPath: () => custom.path,
      );
      await service.start();
      expect(part.readAsBytesSync(), [1]);
      expect(foreign.readAsBytesSync(), [2]);
      expect(outside.existsSync(), isTrue);
      expect(
        Link(p.join(custom.path, 'linked.navis-part')).existsSync(),
        isTrue,
      );
    },
    skip: !sqliteAvailable || Platform.isWindows,
  );

  test('SAF startup preserves foreign suffix documents and checks staging capacity', () async {
    const channel = MethodChannel('com.navis.app/permanent_download_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final deleted = <String>[];
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'validateWritableTree' => {
          'uri': 'content://fixture/tree/root',
          'canRead': true,
          'canWrite': true,
          'canReplace': true,
        },
        'listRecursively' => [
          for (final name in ['old.mp3.navis-part', 'foreign.mp3'])
            {
              'uri': 'content://fixture/$name',
              'relativePath': name,
              'displayName': name,
              'size': 4,
            },
        ],
        'delete' => deleted.add((call.arguments as Map)['uri'] as String),
        _ => null,
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final queried = <String>[];
    final service = buildService(
      isAndroid: true,
      customEnabled: () => true,
      customPath: () => 'content://fixture/tree/root',
      readFreeBytes: (path) async {
        queried.add(path);
        return 0;
      },
    );
    await service.start();
    expect(deleted, isEmpty);
    await addSongs(1);
    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();
    expect(
      queried,
      everyElement(p.join(supportDir.path, 'audio', 'permanent')),
    );
    expect(service.folderProblem, DownloadFolderProblem.noSpace);
    expect(server.requests, isEmpty);
  }, skip: !sqliteAvailable);

  group('a name taken while the download runs', () {
    late Directory custom;

    setUp(() => custom = Directory(p.join(supportDir.path, 'custom')));

    File named(String name) => File(p.join(custom.path, 'Artist', name));

    List<String> songs() => [
      for (final file in custom.listSync(recursive: true).whereType<File>())
        if (!p.basename(file.path).startsWith('.')) p.basename(file.path),
    ]..sort();

    Future<CachedTracksTableData> cached() async =>
        (await database.cacheDao.getCachedTrack('song-0'))!;

    Future<DownloadService> start({DownloadQueueDao? queueDao}) async {
      await custom.create();
      final service = buildService(
        queueDao: queueDao,
        customEnabled: () => true,
        customPath: () => custom.path,
      );
      await service.start();
      return service;
    }

    Future<void> finish(DownloadService service) async {
      server.releaseAll();
      await service.processQueuedDownloads();
      await waitUntil(() => service.activeQueueIds.isEmpty);
    }

    /// Runs [action]; [arrive] runs when Navis creates the [at]th time the
    /// folder [directory], after it has picked a name in it.
    Future<T> whileFiling<T>(
      Directory directory,
      void Function() arrive,
      Future<T> Function() action, {
      int at = 1,
    }) {
      var seen = 0;
      return IOOverrides.runZoned(
        action,
        createDirectory: (path) {
          if (p.equals(path, directory.path) && ++seen == at) {
            Zone.root.run(arrive);
          }
          return Zone.root.run(() => Directory(path));
        },
      );
    }

    for (final size in [2, 4]) {
      test('a song kept from the player cache leaves a $size byte file that '
          'took its name', () async {
        await addSongs(1);
        final cachedFile = File(p.join(supportDir.path, 'song-0.mp3'))
          ..writeAsBytesSync([1, 2, 3, 4]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-0',
            filePath: cachedFile.path,
            fileSize: 4,
            format: 'mp3',
            cacheType: CacheType.rolling,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        );
        final service = await start();
        final theirs = List.filled(size, 9);

        final kept = await whileFiling(named('.').parent, () {
          named('Song 0.mp3')
            ..parent.createSync(recursive: true)
            ..writeAsBytesSync(theirs);
        }, () => service.promoteToPermanent('song-0'));

        expect(kept, isTrue);
        expect(named('Song 0.mp3').readAsBytesSync(), theirs);
        final stored = (await cached()).filePath;
        expect(p.basename(stored), matches(r'^Song 0 \[[0-9a-f]{8}\]\.mp3$'));
        expect(File(stored).readAsBytesSync(), [1, 2, 3, 4]);
        expect(songs(), hasLength(2));
      }, skip: !sqliteAvailable);
    }

    Future<File> rolling(int i, List<int> bytes) async {
      final file = File(p.join(supportDir.path, 'song-$i.mp3'))
        ..writeAsBytesSync(bytes);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-$i',
          filePath: file.path,
          fileSize: bytes.length,
          format: 'mp3',
          cacheType: CacheType.rolling,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      return file;
    }

    Future<void> sameTitles() => database
        .update(database.songsTable)
        .write(const SongsTableCompanion(title: Value('Same')));

    Future<List<int>> bytesOf(int i) async =>
        File((await database.cacheDao.getCachedTrack('song-$i'))!.filePath)
            .readAsBytesSync();

    Future<void> orTimeout(Completer<void> done) => done.future.timeout(
      const Duration(milliseconds: 300),
      onTimeout: () {},
    );

    test('two cached songs of one name kept at once each keep their own '
        'audio', () async {
      await addSongs(2);
      await sameTitles();
      final first = await rolling(0, [1, 1, 1, 1]);
      final second = await rolling(1, [2, 2, 2, 2]);
      final service = await start();
      final firstReached = Completer<void>();
      final secondReached = Completer<void>();
      final firstCopied = Completer<void>();
      final secondCopied = Completer<void>();

      // The worst order two copies can take: both have found the part name
      // free, and the second is written before the first is renamed.
      final kept = await _withFiles(
        {
          first.path: (real) => _HookedFile(
            real,
            beforeCopy: (_) {
              _signal(firstReached);
              return orTimeout(secondReached);
            },
            afterCopy: () {
              _signal(firstCopied);
              return orTimeout(secondCopied);
            },
          ),
          second.path: (real) => _HookedFile(
            real,
            beforeCopy: (_) {
              _signal(secondReached);
              return firstCopied.future;
            },
            afterCopy: () async => _signal(secondCopied),
          ),
        },
        () async {
          final one = service.promoteToPermanent('song-0');
          await firstReached.future;
          final two = service.promoteToPermanent('song-1');
          return await Future.wait([one, two]);
        },
      );

      expect(kept, [true, true]);
      expect(await bytesOf(0), [1, 1, 1, 1]);
      expect(await bytesOf(1), [2, 2, 2, 2]);
      expect(songs(), hasLength(2));
    }, skip: !sqliteAvailable);

    test('one cached song kept twice at once is one file', () async {
      await addSongs(1);
      final cachedFile = await rolling(0, [1, 2, 3, 4]);
      final service = await start();
      final reached = Completer<void>();
      final again = Completer<void>();
      var copies = 0;

      final kept = await _withFiles(
        {
          cachedFile.path: (real) => _HookedFile(
            real,
            beforeCopy: (_) async {
              if (++copies > 1) return _signal(again);
              _signal(reached);
              await orTimeout(again);
            },
          ),
        },
        () async {
          final one = service.promoteToPermanent('song-0');
          await reached.future;
          final two = service.promoteToPermanent('song-0');
          return await Future.wait([one, two]);
        },
      );

      expect(kept, [true, true]);
      expect(songs(), ['Song 0.mp3']);
      expect(await bytesOf(0), [1, 2, 3, 4]);
    }, skip: !sqliteAvailable);

    test('a keep that fails does not hold up the next one', () async {
      await addSongs(2);
      final first = await rolling(0, [1]);
      await rolling(1, [2]);
      final service = await start();

      await _withFiles(
        {
          first.path: (real) => _HookedFile(
            real,
            beforeCopy: (_) async => throw StateError('broken'),
          ),
        },
        () =>
            expectLater(service.promoteToPermanent('song-0'), throwsStateError),
      );

      expect(await service.promoteToPermanent('song-1'), isTrue);
    }, skip: !sqliteAvailable);

    test(
      'a stop waits for a cached song whose keep waits for a filing',
      () async {
        final dao = _HeldQueueDao(database, 'verified');
        await addSongs(2);
        await rolling(1, [2, 2]);
        final service = await start(queueDao: dao);
        await service.enqueueSong('song-0');
        server.releaseAll();
        final run = service.processQueuedDownloads();
        await dao.reached.future;

        var done = false;
        final kept = service
            .enqueueSong('song-1')
            .whenComplete(() => done = true);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final stopped = service.stopAndWait();
        dao.release.complete();
        await stopped;

        expect(done, isTrue);
        await kept;
        await run;
      },
      skip: !sqliteAvailable,
    );

    /// Cached 'Same' song-0 and a queued song-1 of the same name.
    Future<(DownloadService, File)> sameNameQueued({
      DownloadQueueDao? queueDao,
    }) async {
      await addSongs(2);
      await sameTitles();
      final cachedFile = await rolling(0, [7, 7, 7, 7]);
      final service = await start(queueDao: queueDao);
      await service.enqueueSong('song-1');
      return (service, cachedFile);
    }

    Future<void> eachHasItsOwn(DownloadService service) async {
      await waitUntil(() => service.activeQueueIds.isEmpty);
      expect(await queue(), isEmpty);
      expect(await bytesOf(0), [7, 7, 7, 7]);
      expect(await bytesOf(1), server.bytes);
      expect(songs(), hasLength(2));
    }

    test('a cached song kept while one of the same name is downloading gets '
        'its own file', () async {
      final (service, _) = await sameNameQueued();
      final run = service.processQueuedDownloads();
      await waitUntil(() => server.active == 1);

      expect(await service.promoteToPermanent('song-0'), isTrue);
      server.releaseAll();
      await run;

      await eachHasItsOwn(service);
    }, skip: !sqliteAvailable);

    test('a cached song kept while one of the same name is being filed gets '
        'its own file', () async {
      final dao = _HeldQueueDao(database, 'verified');
      final (service, _) = await sameNameQueued(queueDao: dao);
      server.releaseAll();
      final run = service.processQueuedDownloads();
      await dao.reached.future;

      final kept = service.promoteToPermanent('song-0');
      // Time for it to answer, were it not waiting for the filing.
      await Future.any([
        kept,
        Future<void>.delayed(const Duration(milliseconds: 300)),
      ]);
      dao.release.complete();

      expect(await kept, isTrue);
      await run;
      await eachHasItsOwn(service);
    }, skip: !sqliteAvailable);

    test('a download about to pick its name leaves the one a cached song is '
        'being copied to', () async {
      final dao = _HeldQueueDao(database, 'downloading');
      final (service, cachedFile) = await sameNameQueued(queueDao: dao);
      // Past its space check, so the copy does not hold it back.
      final run = service.processQueuedDownloads();
      await dao.reached.future;
      final copying = Completer<void>();
      final copy = Completer<void>();

      await _withFiles(
        {
          cachedFile.path: (real) => _HookedFile(
            real,
            beforeCopy: (_) {
              _signal(copying);
              return copy.future;
            },
          ),
        },
        () async {
          final kept = service.promoteToPermanent('song-0');
          await copying.future;
          dao.release.complete();
          await waitUntil(() => server.active == 1);
          copy.complete();
          expect(await kept, isTrue);
        },
      );
      server.releaseAll();
      await run;

      await eachHasItsOwn(service);
    }, skip: !sqliteAvailable);

    /// Downloads [count] songs into app storage.
    Future<DownloadService> inApp(int count) async {
      server.releaseAll();
      await addSongs(count);
      await custom.create();
      final service = buildService();
      await service.start();
      for (var i = 0; i < count; i++) {
        await service.enqueueSong('song-$i');
        await service.processQueuedDownloads();
      }
      await waitUntil(() => service.activeQueueIds.isEmpty);
      return service;
    }

    test('a move that picks the file\'s own path again keeps it, also when '
        'file identity cannot be read', () async {
      // The download has the hashed name; its plain name is free again.
      final first = await inApp(1);
      final plain = File((await cached()).filePath);
      await first.stopAndWait();
      final hashed = plain.renameSync(
        p.join(plain.parent.path, 'Song 0 [0605d2cb].mp3'),
      );
      File('${hashed.path}.mime').writeAsStringSync('audio/mpeg');
      await database
          .update(database.cachedTracksTable)
          .write(CachedTracksTableCompanion(filePath: Value(hashed.path)));
      // Read outside the override: `parent` makes a Directory too.
      final folder = plain.parent.path;
      var seen = 0;
      var asked = 0;

      await IOOverrides.runZoned(
        () => buildService().start(),
        createDirectory: (path) {
          // Another file takes the plain name after it was picked.
          if (p.equals(path, folder) && ++seen == 1) {
            Zone.root.run(() => plain.writeAsBytesSync([9, 9]));
          }
          return Zone.root.run(() => Directory(path));
        },
        fseIdentical: (a, b) async {
          if (++asked > 20) throw StateError('endless');
          return false;
        },
      );

      expect(seen, greaterThan(1));
      expect(asked, lessThan(10));
      expect((await cached()).filePath, hashed.path);
      expect(hashed.readAsBytesSync(), server.bytes);
      expect(File('${hashed.path}.mime').existsSync(), isTrue);
      expect(plain.readAsBytesSync(), [9, 9]);
    }, skip: !sqliteAvailable);

    test('a move to another drive keeps the download when a file takes the '
        'name during the copy', () async {
      final service = await inApp(1);
      final source = (await cached()).filePath;
      var arrived = false;

      await _withFiles(
        {
          source: (real) => _HookedFile(
            real,
            crossDrive: true,
            beforeCopy: (part) async {
              if (arrived) return;
              arrived = true;
              named('Song 0.mp3')
                ..parent.createSync(recursive: true)
                ..writeAsBytesSync([9, 9]);
            },
          ),
        },
        () => service.configureCustomDownloadFolder(
          enabled: true,
          path: custom.path,
        ),
      );

      expect(arrived, isTrue);
      expect(await bytesOf(0), server.bytes);
      expect(named('Song 0.mp3').readAsBytesSync(), [9, 9]);
      expect(File(source).existsSync(), isFalse);
    }, skip: !sqliteAvailable);

    Future<(DownloadService, Directory, List<File>)> downloadedOutside(
      int count,
    ) async {
      await custom.create();
      server.releaseAll();
      await addSongs(count);
      final service = buildService(
        customEnabled: () => false,
        customPath: () => null,
      );
      await service.start();
      for (var i = 0; i < count; i++) {
        await service.enqueueSong('song-$i');
        await service.processQueuedDownloads();
      }
      await waitUntil(() => service.activeQueueIds.isEmpty);
      final files = [
        for (var i = 0; i < count; i++)
          File((await database.cacheDao.getCachedTrack('song-$i'))!.filePath),
      ];
      return (service, Directory(p.join(custom.path, 'Artist')), files);
    }

    test(
      'a folder move leaves a file that took a name in the new folder',
      () async {
        final (service, artist, [source]) = await downloadedOutside(1);
        final bytes = source.readAsBytesSync();

        await whileFiling(
          artist,
          () {
            named('Song 0.mp3')
              ..parent.createSync(recursive: true)
              ..writeAsBytesSync([9, 9]);
          },
          () => service.configureCustomDownloadFolder(
            enabled: true,
            path: custom.path,
          ),
        );

        expect(named('Song 0.mp3').readAsBytesSync(), [9, 9]);
        final stored = (await cached()).filePath;
        expect(p.basename(stored), matches(r'^Song 0 \[[0-9a-f]{8}\]\.mp3$'));
        expect(File(stored).readAsBytesSync(), bytes);
        expect(source.existsSync(), isFalse);
      },
      skip: !sqliteAvailable,
    );

    test('a folder move that is taken back leaves a file that took the old '
        'name', () async {
      final (service, artist, [first, _]) = await downloadedOutside(2);
      final bytes = first.readAsBytesSync();
      // The second song cannot be moved: its name is a folder.
      await Directory(p.join(artist.path, 'Song 1.mp3'))
          .create(recursive: true);

      await expectLater(
        whileFiling(
          artist,
          () => first.writeAsBytesSync([9, 9]),
          () => service.configureCustomDownloadFolder(
            enabled: true,
            path: custom.path,
          ),
          at: 2,
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(first.readAsBytesSync(), [9, 9]);
      final stored = (await cached()).filePath;
      expect(stored, named('Song 0.mp3').path);
      expect(File(stored).readAsBytesSync(), bytes);
    }, skip: !sqliteAvailable);

    test(
      'keeps that file, and the download is found at its own name',
      () async {
        await addSongs(1);
        var service = await start();
        server.beforeResponse = () =>
            named('Song 0.mp3').writeAsBytesSync([9, 9]);
        await service.enqueueSong('song-0');
        await finish(service);

        expect(named('Song 0.mp3').readAsBytesSync(), [9, 9]);
        final stored = (await cached()).filePath;
        expect(p.basename(stored), matches(r'^Song 0 \[[0-9a-f]{8}\]\.mp3$'));
        expect(File(stored).lengthSync(), (await cached()).fileSize);
        expect(songs(), hasLength(2));

        // A restart and a rescan of the folder keep it at that name.
        await service.stopAndWait();
        service = await start();
        await service.importCustomDownloadFolder(
          await service.previewCustomDownloadFolder(custom.path),
        );
        expect(p.basename((await cached()).filePath), p.basename(stored));
        expect(songs(), hasLength(2));

        await service.removeDownloadedTracks(
          ['song-0'],
          confirmed: {'song-0': (await cached()).filePath},
        );
        expect(songs(), ['Song 0.mp3']);
        expect(named('Song 0.mp3').readAsBytesSync(), [9, 9]);
      },
    );

    test('also at the last moment, and when the next names go too', () async {
      await addSongs(1);
      final taken = <String>[];
      final service = await start(
        queueDao: _HookedQueueDao(database, () {
          if (taken.length == 3) return;
          // The name just chosen, taken before the rename.
          final name = const [
            'Song 0.mp3',
            'Song 0 [0605d2cb].mp3',
            'Song 0 [0605d2cb-2].mp3',
          ][taken.length];
          taken.add(name);
          named(name).writeAsBytesSync([9, taken.length]);
        }),
      );
      await service.enqueueSong('song-0');
      await finish(service);

      expect(taken, hasLength(3));
      for (final (i, name) in taken.indexed) {
        expect(named(name).readAsBytesSync(), [9, i + 1], reason: name);
      }
      expect(p.basename((await cached()).filePath), 'Song 0 [0605d2cb-3].mp3');
      expect(songs(), hasLength(4));
      expect(await queue(), isEmpty);
    });

    test('keeps a name that differs only in case', () async {
      await addSongs(1);
      final service = await start();
      server.beforeResponse = () =>
          named('SONG 0.MP3').writeAsBytesSync([9, 9]);
      await service.enqueueSong('song-0');
      await finish(service);

      expect(named('SONG 0.MP3').readAsBytesSync(), [9, 9]);
      expect(File((await cached()).filePath).lengthSync(), isNot(2));
      expect(songs(), hasLength(2));
    });

    for (final change in [false, true])
      test("the song's own file, back meanwhile, is replaced: "
          'quality change=$change', () async {
        await addSongs(1);
        final service = await start();
        server.releaseAll();
        await service.enqueueSong('song-0');
        await finish(service);
        final old = File((await cached()).filePath);
        final bytes = old.readAsBytesSync();
        old.deleteSync();

        server.beforeResponse = () => old.writeAsBytesSync(bytes);
        server.bytes = [5, 5, 5, 5, 5, 5];
        if (change) {
          await service.changeDownloadQuality(
            'song-0',
            from: const DownloadQualityChoice(),
            to: const DownloadQualityChoice(quality: '128', format: 'mp3'),
            confirmed: {'song-0': old.path},
          );
        } else {
          await service.enqueueSong('song-0', forceRedownload: true);
        }
        await finish(service);

        expect(p.basename((await cached()).filePath), 'Song 0.mp3');
        expect(songs(), ['Song 0.mp3']);
        expect(old.lengthSync(), (await cached()).fileSize);
        expect(old.readAsBytesSync(), isNot(bytes));
        expect(await queue(), isEmpty);
      });

    test('the download of another quality does not let the new one replace a '
        'file', () async {
      await addSongs(1);
      final service = await start();
      server.releaseAll();
      await service.enqueueSong('song-0');
      await finish(service);
      // The recorded download is lossless: the change gets another extension.
      final old = File((await cached()).filePath)
          .renameSync(named('Song 0.flac').path);
      await (database.update(database.cachedTracksTable)).write(
        CachedTracksTableCompanion(
          filePath: Value(old.path),
          format: const Value('flac'),
        ),
      );

      server.beforeResponse = () =>
          named('Song 0.mp3').writeAsBytesSync([9, 9]);
      await service.changeDownloadQuality(
        'song-0',
        from: const DownloadQualityChoice(),
        to: const DownloadQualityChoice(quality: '128', format: 'mp3'),
        confirmed: {'song-0': old.path},
      );
      await finish(service);

      expect(named('Song 0.mp3').readAsBytesSync(), [9, 9]);
      final stored = (await cached()).filePath;
      expect(p.basename(stored), matches(r'^Song 0 \[[0-9a-f]{8}\]\.mp3$'));
      expect(old.existsSync(), isFalse);
      expect(songs(), hasLength(2));
    });

    test("another file at the song's recorded place is kept", () async {
      await addSongs(1);
      final service = await start();
      server.releaseAll();
      await service.enqueueSong('song-0');
      await finish(service);
      final old = File((await cached()).filePath)..deleteSync();

      server.beforeResponse = () => old.writeAsBytesSync([9]);
      await service.enqueueSong('song-0', forceRedownload: true);
      await finish(service);

      expect(old.readAsBytesSync(), [9]);
      expect(songs(), hasLength(2));
    });

    test('a download resumed after a restart leaves one file', () async {
      await addSongs(1);
      var service = await start();
      await service.enqueueSong('song-0');
      await waitUntil(() => server.active == 1);
      await service.stopAndWait();
      server.releaseAll();
      service = await start();
      await finish(service);

      expect(songs(), ['Song 0.mp3']);
      expect(p.basename((await cached()).filePath), 'Song 0.mp3');
    });
  }, skip: !sqliteAvailable);

  test('a staging file that a stop left does not hold a song back', () async {
    const channel = MethodChannel('com.navis.app/permanent_download_storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'validateWritableTree' => {
          'uri': 'content://fixture/tree/root',
          'canRead': true,
          'canWrite': true,
          'canReplace': true,
        },
        'writeFromFile' => 'content://fixture/document/1',
        _ => null,
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await addSongs(1);
    final staging = File(
      p.join(
        supportDir.path,
        'audio',
        'permanent',
        '.navis-saf-transfer-${sha1.convert(utf8.encode('song-0'))}.mp3',
      ),
    );
    await staging.create(recursive: true);
    await staging.writeAsBytes([9]);
    server.releaseAll();
    final service = buildService(
      isAndroid: true,
      customEnabled: () => true,
      customPath: () => 'content://fixture/tree/root',
    );
    await service.start();
    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();
    await waitUntil(() => service.activeQueueIds.isEmpty);

    expect(await queue(), isEmpty);
    expect(
      (await database.cacheDao.getCachedTrack('song-0'))?.filePath,
      'content://fixture/document/1',
    );
    expect(staging.existsSync(), isFalse);
  }, skip: !sqliteAvailable);

  for (final other in [false, true])
    test('custom cleanup keeps foreign parts when the folder '
        '${other ? 'changes' : 'is switched off'} at any moment', () async {
      final lost = <String>[];
      for (var n = 0; n <= 12; n++) {
        File foreign(String folder) =>
            File(p.join(supportDir.path, '$folder$n', 'x.mp3.navis-part'))
              ..createSync(recursive: true)
              ..writeAsBytesSync([2]);
        final parts = [foreign('one'), foreign('two')];
        var reads = 0;
        bool switched() => reads++ >= n;
        final service = buildService(
          customEnabled: () => !switched() || other,
          customPath: () => parts[other && switched() ? 1 : 0].parent.path,
        );
        await service.start();
        await service.dispose();
        for (final part in parts) {
          if (!part.existsSync()) lost.add('$n ${part.parent.path}');
        }
      }
      expect(lost, isEmpty);
    }, skip: !sqliteAvailable);

  test('custom cleanup removes only the persisted owned part path', () async {
    await database.appSettingsDao.updateDownloadsPaused(paused: true);
    await addSongs(1);
    final custom = Directory(p.join(supportDir.path, 'custom'));
    await custom.create();
    final part = File(p.join(custom.path, 'owned.mp3.navis-part'));
    final foreign = File(p.join(custom.path, 'foreign.mp3.navis-part'));
    final id = await database.downloadQueueDao.enqueue(
      DownloadQueueTableCompanion.insert(
        songId: const Value('song-0'),
        status: DownloadStatus.downloading,
        addedAt: DateTime(2026),
      ),
    );
    await database.downloadQueueDao.writeFinishJournal(
      id,
      jsonEncode({'phase': 'transferring', 'partPath': part.path}),
    );
    await part.writeAsBytes([1]);
    await foreign.writeAsBytes([2]);
    final service = buildService(
      customEnabled: () => true,
      customPath: () => custom.path,
    );
    await service.start();
    expect(part.existsSync(), isFalse);
    expect(foreign.readAsBytesSync(), [2]);
    expect((await queue()).single.status, DownloadStatus.queued);
  }, skip: !sqliteAvailable);

  test(
    'a pre-existing transfer part name is preserved and never downloaded over',
    () async {
      await addSongs(1);
      final custom = Directory(p.join(supportDir.path, 'custom'));
      final part = File(p.join(custom.path, 'Artist', 'Song 0.mp3.navis-part'));
      await part.parent.create(recursive: true);
      await part.writeAsBytes([9, 8, 7, 6]);
      final service = buildService(
        customEnabled: () => true,
        customPath: () => custom.path,
      );
      await service.start();
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();
      expect(part.readAsBytesSync(), [9, 8, 7, 6]);
      expect(server.requests, isEmpty);
      expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
    },
    skip: !sqliteAvailable,
  );

  test(
    'part ownership is journaled before the transfer writes bytes',
    () async {
      await addSongs(1);
      final service = buildService();
      await service.start();
      await service.enqueueSong('song-0');
      await waitUntil(() => server.active == 1);
      final journal = jsonDecode((await queue()).single.finishJournal!) as Map;
      expect(journal['phase'], 'transferring');
      // The part file is opened right after the request starts; on slow
      // machines that can land a moment after the server sees the request.
      await waitUntil(() => File(journal['partPath'] as String).existsSync());
      await service.stopAndWait();
    },
    skip: !sqliteAvailable,
  );

  test('Android startup holds an unset folder without disabling it', () async {
    await database.appSettingsDao.updateCustomDownloadFolderEnabled(
      enabled: true,
    );
    final service = buildService(customEnabled: () => true, isAndroid: true);
    await service.start();
    expect(service.folderProblem, DownloadFolderProblem.unset);
    expect(
      (await database.appSettingsDao.getSettings())!
          .customDownloadFolderEnabled,
      isTrue,
    );
  }, skip: !sqliteAvailable);

  test('a reconnected folder resumes without a manual queue retry', () async {
    final root = Directory(p.join(supportDir.path, 'removable'));
    final service = buildService(
      customEnabled: () => true,
      customPath: () => root.path,
      folderRecheckInterval: const Duration(milliseconds: 20),
    );
    await service.start();
    await addSongs(1);
    await service.enqueueSong('song-0', quality: '192', format: 'mp3');
    expect(service.folderProblem, DownloadFolderProblem.missing);
    expect(server.requests, isEmpty);
    server.releaseAll();
    await root.create();
    await waitUntil(() => server.requests.isNotEmpty);
    await waitUntil(() => service.folderProblem == null);
    await service.processQueuedDownloads();
    expect(await queue(), isEmpty);
  }, skip: !sqliteAvailable);

  for (final problem in [
    DownloadFolderProblem.unset,
    DownloadFolderProblem.missing,
    DownloadFolderProblem.inaccessible,
  ]) {
    test(
      'holds queue without retries for $problem and resumes after repair',
      () async {
        var path = problem == DownloadFolderProblem.unset
            ? null
            : problem == DownloadFolderProblem.missing
            ? p.join(supportDir.path, 'disconnected')
            : supportDir.path;
        var denied = problem == DownloadFolderProblem.inaccessible;
        final service = buildService(
          customEnabled: () => true,
          customPath: () => path,
          validateCustomRoot: (_) async {
            if (denied) {
              throw const FileSystemException(
                'Fixture permission denied',
                '',
                OSError('denied', 13),
              );
            }
          },
        );
        final notices = <DownloadFolderProblem>[];
        final subscription = service.folderNotices.listen(notices.add);
        addTearDown(subscription.cancel);
        await service.start();
        await addSongs(2);
        await service.enqueueSong('song-0', quality: '192', format: 'mp3');
        await service.enqueueSong('song-1', quality: '192', format: 'mp3');
        await service.processQueuedDownloads();
        expect(service.folderProblem, problem);
        expect(service.effectiveConcurrency, 0);
        expect(server.requests, isEmpty);
        final held = await queue();
        expect(held, hasLength(2));
        expect(held.map((i) => i.status), everyElement(DownloadStatus.queued));
        expect(held.map((i) => i.retryCount), everyElement(0));
        expect(
          held.map((i) => i.failureReason),
          everyElement(
            problem == DownloadFolderProblem.inaccessible
                ? DownloadFailureReason.permission
                : DownloadFailureReason.folderUnavailable,
          ),
        );
        expect(notices, [problem]);
        denied = false;
        path = supportDir.path;
        server.releaseAll();
        await service.refreshDownloadFolder();
        await service.processQueuedDownloads();
        expect(service.folderProblem, isNull);
        expect(await queue(), isEmpty);
        expect(server.requests, hasLength(2));
      },
      skip: !sqliteAvailable,
    );
  }

  for (final problem in [
    DownloadFolderProblem.unset,
    DownloadFolderProblem.missing,
    DownloadFolderProblem.inaccessible,
  ]) {
    test(
      'disabling a $problem folder resumes into app storage and retains unreachable records across restart',
      () async {
        await database.appSettingsDao.getSettings();
        final root = Directory(p.join(supportDir.path, 'custom'));
        final path = problem == DownloadFolderProblem.unset ? null : root.path;
        final retained = File(p.join(root.path, 'Artist', 'Retained.mp3'));
        if (problem != DownloadFolderProblem.missing) {
          await retained.parent.create(recursive: true);
          await retained.writeAsBytes([7, 8, 9]);
          expect((await Process.run('chmod', ['000', root.path])).exitCode, 0);
          addTearDown(() => Process.run('chmod', ['700', root.path]));
        }
        await database.appSettingsDao.updateCustomDownloadFolderPath(path);
        await database.appSettingsDao.updateCustomDownloadFolderEnabled(
          enabled: true,
        );
        var settings = (await database.appSettingsDao.getSettings())!;
        final subscription = database.appSettingsDao.watchSettings().listen(
          (value) => settings = value!,
        );
        addTearDown(subscription.cancel);
        await addSongs(4);
        final legacy = File(
          p.join(supportDir.path, 'audio', 'permanent', 'legacy.mp3'),
        );
        await legacy.parent.create(recursive: true);
        await legacy.writeAsBytes([4, 5, 6]);
        for (final (songId, file) in [
          ('song-2', retained),
          ('song-3', legacy),
        ]) {
          await database.cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: songId,
              filePath: file.path,
              fileSize: 3,
              format: 'mp3',
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime(2026),
            ),
          );
        }
        final before = await database.cacheDao.getCachedTrack('song-2');
        final service = buildService(
          customEnabled: () => settings.customDownloadFolderEnabled,
          customPath: () => settings.customDownloadFolderPath,
        );
        await service.start();
        await service.enqueueSong('song-0', quality: '192', format: 'mp3');
        await service.enqueueSong('song-1', quality: '192', format: 'mp3');
        await service.processQueuedDownloads();
        expect(service.folderProblem, problem);
        expect((await queue()).map((item) => item.retryCount), everyElement(0));
        expect(server.requests, isEmpty);

        server.releaseAll();
        await service.configureCustomDownloadFolder(enabled: false);
        await waitUntil(() => !settings.customDownloadFolderEnabled);
        expect(settings.customDownloadFolderPath, isNull);
        expect(settings.customDownloadFolderStorageKind, 'filesystem');
        await service.processQueuedDownloads();
        expect(service.folderProblem, isNull);
        expect(await queue(), isEmpty);
        expect(server.requests, hasLength(2));
        expect(await database.cacheDao.getPermanentEntries(), hasLength(4));
        expect(await database.cacheDao.getCachedTrack('song-2'), before);
        for (final id in ['song-0', 'song-1', 'song-3']) {
          final entry = (await database.cacheDao.getCachedTrack(id))!;
          expect(p.isWithin(legacy.parent.path, entry.filePath), isTrue);
          expect(await File(entry.filePath).length(), greaterThan(0));
        }
        expect(legacy.existsSync(), isFalse);

        await service.stopAndWait();
        await service.start();
        await service.processQueuedDownloads();
        expect(service.folderProblem, isNull);
        expect(await queue(), isEmpty);
        expect(server.requests, hasLength(2));
        expect(await database.cacheDao.getCachedTrack('song-2'), before);
        if (problem == DownloadFolderProblem.missing) {
          expect(root.existsSync(), isFalse);
        } else {
          expect((await Process.run('chmod', ['700', root.path])).exitCode, 0);
          expect(await retained.readAsBytes(), [7, 8, 9]);
        }
      },
      skip: !sqliteAvailable || !Platform.isLinux,
    );
  }

  test(
    'lost SAF permission holds the queue until app storage is selected',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('com.navis.app/permanent_download_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(
          code: 'PERMISSION_DENIED',
          message: 'Fixture permission lost',
        ),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var custom = true;
      final service = buildService(
        customEnabled: () => custom,
        customPath: () => custom ? 'content://fixture/tree/root' : null,
        isAndroid: true,
      );
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.processQueuedDownloads();
      final item = (await queue()).single;
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(item.status, DownloadStatus.queued);
      expect(item.retryCount, 0);
      expect(server.requests, isEmpty);
      custom = false;
      server.releaseAll();
      await service.refreshDownloadFolder();
      await service.processQueuedDownloads();
      expect(await queue(), isEmpty);
    },
    skip: !sqliteAvailable,
  );

  for (final wrapped in [false, true]) {
    test(
      'write permission lost during transfer holds without backoff, wrapped=$wrapped',
      () async {
        var denied = true;
        final service = buildService(
          customEnabled: () => true,
          customPath: () => supportDir.path,
          validateCustomRoot: (_) async {},
        );
        when(
          () => dio.downloadUri(
            any<Uri>(),
            any<dynamic>(),
            cancelToken: any<CancelToken?>(named: 'cancelToken'),
            onReceiveProgress: any<ProgressCallback?>(
              named: 'onReceiveProgress',
            ),
          ),
        ).thenAnswer((i) async {
          if (denied) {
            const error = FileSystemException(
              'Fixture permission lost',
              '',
              OSError('denied', 13),
            );
            if (wrapped) {
              throw DioException(
                requestOptions: RequestOptions(path: '/fixture'),
                error: error,
              );
            }
            throw error;
          }
          await File(i.positionalArguments[1] as String).parent
              .create(recursive: true);
          await File(i.positionalArguments[1] as String)
              .writeAsBytes([1, 2, 3]);
          return Response<void>(
            requestOptions: RequestOptions(path: '/fixture'),
            statusCode: 200,
            headers: Headers.fromMap({
              Headers.contentTypeHeader: ['audio/mpeg'],
            }),
          );
        });
        await service.start();
        await addSongs(1);
        await service.enqueueSong('song-0', quality: '192', format: 'mp3');
        await service.processQueuedDownloads();
        expect(service.folderProblem, DownloadFolderProblem.inaccessible);
        expect((await queue()).single.retryCount, 0);
        expect((await queue()).single.status, DownloadStatus.queued);
        denied = false;
        await service.refreshDownloadFolder();
        await service.processQueuedDownloads();
        expect(await queue(), isEmpty);
      },
      skip: !sqliteAvailable,
    );
  }

  test(
    'a folder check already running does not undo a permission hold',
    () async {
      Completer<void>? checking;
      final transfer = Completer<void>();
      var transfers = 0;
      final service = buildService(
        customEnabled: () => true,
        customPath: () => supportDir.path,
        validateCustomRoot: (_) async => checking?.future,
      );
      when(
        () => dio.downloadUri(
          any<Uri>(),
          any<dynamic>(),
          cancelToken: any<CancelToken?>(named: 'cancelToken'),
          onReceiveProgress: any<ProgressCallback?>(named: 'onReceiveProgress'),
        ),
      ).thenAnswer((_) async {
        transfers++;
        await transfer.future;
        throw const FileSystemException(
          'Fixture permission lost',
          '',
          OSError('denied', 13),
        );
      });
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await waitUntil(() => transfers == 1);

      checking = Completer<void>();
      final check = service.processQueuedDownloads();
      await pumpEventQueue();
      transfer.complete();
      await waitUntil(() => service.folderProblem != null);
      checking.complete();
      await check;
      await pumpEventQueue();

      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(transfers, 1);
    },
    skip: !sqliteAvailable,
  );

  group('a permission hold outlasts', () {
    late List<Completer<int>> transfers;
    late bool over;

    // Each transfer fails with the OS error its completer gets.
    void failTransfers() {
      transfers = [];
      over = false;
      when(
        () => dio.downloadUri(
          any<Uri>(),
          any<dynamic>(),
          cancelToken: any<CancelToken?>(named: 'cancelToken'),
          onReceiveProgress: any<ProgressCallback?>(named: 'onReceiveProgress'),
        ),
      ).thenAnswer((_) async {
        final transfer = Completer<int>();
        transfers.add(transfer);
        if (over) transfer.complete(13);
        final code = await transfer.future;
        throw FileSystemException('Fixture', '', OSError('fixture', code));
      });
    }

    // Before the service is disposed, which waits for running transfers.
    void releaseAtEnd() => addTearDown(() {
      over = true;
      for (final transfer in transfers) {
        if (!transfer.isCompleted) transfer.complete(13);
      }
    });

    test('a free-space check already running', () async {
      failTransfers();
      const plenty = 1024 * 1024 * 1024;
      var free = plenty;
      Completer<void>? measuring;
      final service = buildService(
        readFreeBytes: (_) async {
          await measuring?.future;
          return free;
        },
      );
      releaseAtEnd();
      await service.start();
      await service.setMaxConcurrentDownloads(2);
      await addSongs(2);
      await service.enqueueSong('song-0');
      await waitUntil(() => transfers.length == 1);
      free = 0;
      await service.enqueueSong('song-1');
      await waitUntil(
        () => service.folderProblem == DownloadFolderProblem.noSpace,
      );

      free = plenty;
      measuring = Completer<void>();
      unawaited(service.processQueuedDownloads());
      await pumpEventQueue();
      transfers.first.complete(13);
      await waitUntil(
        () => service.folderProblem == DownloadFolderProblem.inaccessible,
      );
      measuring.complete();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(transfers, hasLength(1));
    }, skip: !sqliteAvailable);

    for (final (failure, code, problem) in [
      ('a full disk', 28, DownloadFolderProblem.noSpace),
      ('a refused write', 13, DownloadFolderProblem.inaccessible),
    ]) {
      test('$failure found while a try again waits still holds', () async {
        failTransfers();
        var checks = 0;
        Completer<void>? answer;
        final service = buildService(
          customEnabled: () => true,
          customPath: () => supportDir.path,
          validateCustomRoot: (_) async {
            checks++;
            await answer?.future;
          },
          readFreeBytes: (_) async => 1024 * 1024 * 1024,
        );
        releaseAtEnd();
        await service.start();
        await addSongs(1);
        await service.enqueueSong('song-0', quality: '192', format: 'mp3');
        await waitUntil(() => transfers.length == 1);
        answer = Completer<void>();
        final before = checks;
        final retry = service.refreshDownloadFolder();
        await waitUntil(() => checks == before + 1);
        transfers.first.complete(code);
        await waitUntil(() => service.folderProblem == problem);
        final pending = answer;
        answer = null;
        // Staging space may rightly be rechecked; a refusal waits for the user.
        if (code == 13) {
          await service.processQueuedDownloads();
          expect(service.folderProblem, problem);
          expect(transfers, hasLength(1));
        }
        pending.complete();
        await retry;
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(service.folderProblem, problem);
        expect(transfers, hasLength(1));
      }, skip: !sqliteAvailable);
    }

    test('an app storage reading error is not a folder problem', () async {
      var broken = false;
      final service = buildService(
        readFreeBytes: (_) async =>
            broken ? throw const FileSystemException('no reading') : 0,
      );
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0');
      await waitUntil(
        () => service.folderProblem == DownloadFolderProblem.noSpace,
      );
      broken = true;

      await expectLater(
        service.refreshDownloadFolder(),
        throwsA(isA<FileSystemException>()),
      );
      expect(service.folderProblem, DownloadFolderProblem.noSpace);
    }, skip: !sqliteAvailable);

    test('a full disk in another download, until the user resumes', () async {
      failTransfers();
      final service = buildService(
        readFreeBytes: (_) async => 1024 * 1024 * 1024,
        folderRecheckInterval: const Duration(milliseconds: 10),
      );
      releaseAtEnd();
      await service.start();
      await service.setMaxConcurrentDownloads(2);
      await addSongs(2);
      for (var i = 0; i < 2; i++) {
        await service.enqueueSong('song-$i', quality: '192', format: 'mp3');
      }
      await waitUntil(() => transfers.length == 2);
      transfers.first.complete(13);
      await waitUntil(() => service.folderProblem != null);
      transfers.last.complete(Platform.isWindows ? 112 : 28);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(transfers, hasLength(2));

      await service.refreshDownloadFolder();
      await waitUntil(() => transfers.length == 4);
      expect(service.folderProblem, isNull);
    }, skip: !sqliteAvailable);
  });

  group('after a permission hold', () {
    late bool writeRefused;
    late bool probeRefused;
    late int attempts;
    late int probes;
    Completer<void>? probing;
    const denied = FileSystemException('Fixture', '', OSError('denied', 13));

    setUp(() {
      writeRefused = true;
      probeRefused = false;
      attempts = 0;
      probes = 0;
      probing = null;
    });

    void stubTransfers() {
      when(
        () => dio.downloadUri(
          any<Uri>(),
          any<dynamic>(),
          cancelToken: any<CancelToken?>(named: 'cancelToken'),
          onReceiveProgress: any<ProgressCallback?>(named: 'onReceiveProgress'),
        ),
      ).thenAnswer((i) async {
        attempts++;
        if (writeRefused) throw denied;
        final file = File(i.positionalArguments[1] as String);
        await file.parent.create(recursive: true);
        await file.writeAsBytes([1, 2, 3]);
        return Response<void>(
          requestOptions: RequestOptions(path: '/fixture'),
          statusCode: 200,
          headers: Headers.fromMap({
            Headers.contentTypeHeader: ['audio/mpeg'],
          }),
        );
      });
    }

    DownloadService folderService({
      String? path,
      Duration interval = const Duration(milliseconds: 10),
      Future<int?> Function(String)? readFreeBytes,
    }) => buildService(
      readFreeBytes: readFreeBytes,
      customEnabled: () => true,
      customPath: () => path ?? supportDir.path,
      folderRecheckInterval: interval,
      validateCustomRoot: (_) async {
        probes++;
        await probing?.future;
        if (probeRefused) throw denied;
      },
    );

    Future<void> holdOnWrite(DownloadService service) async {
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
    }

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 100));

    for (final operation in ['a sign-out', 'a folder change']) {
      test(
        'a try again that gets no answer does not block $operation',
        () async {
          writeRefused = false;
          stubTransfers();
          final never = Completer<void>();
          var hang = false;
          final service = buildService(
            customEnabled: () => true,
            customPath: () => supportDir.path,
            validateCustomRoot: (_) async {
              if (!hang) return;
              hang = false;
              await never.future;
            },
          );
          await service.start();
          await addSongs(1);
          hang = true;
          final retry = service.refreshDownloadFolder();
          await waitUntil(() => !hang);
          const limit = Duration(seconds: 5);
          await service
              .enqueueSong('song-0', quality: '192', format: 'mp3')
              .timeout(limit);
          final next = Directory(p.join(supportDir.path, 'next'));
          await next.create();
          await (operation == 'a sign-out'
                  ? service.stopAndWait()
                  : service.configureCustomDownloadFolder(
                      enabled: true,
                      path: next.path,
                    ))
              .timeout(limit);
          never.complete();
          await retry;
        },
        skip: !sqliteAvailable,
      );
    }

    test('nothing checks or holds after stopping', () async {
      writeRefused = false;
      stubTransfers();
      final service = folderService();
      await service.start();
      probing = Completer<void>();
      probes = 0;
      final retry = service.refreshDownloadFolder();
      await waitUntil(() => probes == 1);
      final other = service.processQueuedDownloads();
      await waitUntil(() => probes == 2);
      await service.stopAndWait();
      probeRefused = true;
      probing!.complete();
      await retry;
      await other;
      await settle();
      expect(probes, 2);
      expect(service.folderProblem, isNull);
    }, skip: !sqliteAvailable);

    test('a second try again that fails starts no timed rechecks', () async {
      stubTransfers();
      final answers = <Completer<void>>[];
      var slow = false;
      final service = buildService(
        customEnabled: () => true,
        customPath: () => supportDir.path,
        folderRecheckInterval: const Duration(milliseconds: 10),
        validateCustomRoot: (_) async {
          probes++;
          if (!slow) return;
          final answer = Completer<void>();
          answers.add(answer);
          await answer.future;
        },
      );
      await holdOnWrite(service);
      slow = true;
      final first = service.refreshDownloadFolder();
      await waitUntil(() => answers.length == 1);
      final failed = expectLater(
        service.refreshDownloadFolder(),
        throwsStateError,
      );
      await waitUntil(() => answers.length == 2);
      slow = false;
      answers[1].completeError(StateError('no answer'));
      await failed;
      answers[0].complete();
      await first;
      probes = 0;
      await settle();
      expect(probes, 0);
      expect(attempts, 1);
    }, skip: !sqliteAvailable);

    test('a return checks once, and a refused folder waits again', () async {
      stubTransfers();
      final service = folderService();
      await holdOnWrite(service);
      probeRefused = true;
      probes = 0;

      await service.recheckAfterReturn();
      await settle();
      expect(probes, 1);
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);

      await service.recheckAfterReturn();
      await settle();
      expect(probes, 2);

      probeRefused = false;
      writeRefused = false;
      await settle();
      expect(probes, 2);
      await service.recheckAfterReturn();
      expect(service.folderProblem, isNull);
      expect(await queue(), isEmpty);
    }, skip: !sqliteAvailable);

    test('a return whose write is still refused holds quietly', () async {
      stubTransfers();
      final service = folderService();
      await holdOnWrite(service);
      expect(service.heldNotices, 1);

      await service.recheckAfterReturn();
      await settle();
      expect(attempts, 2);
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(service.heldNotices, 1);

      // The user's own retry says so again.
      await service.refreshDownloadFolder();
      await service.processQueuedDownloads();
      expect(attempts, 3);
      expect(service.heldNotices, 2);
    }, skip: !sqliteAvailable);

    test('once nothing is left, a later refusal is announced again', () async {
      stubTransfers();
      final service = folderService();
      await holdOnWrite(service);
      await service.clearQueue();
      await service.recheckAfterReturn();
      expect(service.folderProblem, isNull);

      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(service.heldNotices, 2);
    }, skip: !sqliteAvailable);

    test('a finished download ends the quiet return check', () async {
      final transfers = <Completer<bool>>[];
      when(
        () => dio.downloadUri(
          any<Uri>(),
          any<dynamic>(),
          cancelToken: any<CancelToken?>(named: 'cancelToken'),
          onReceiveProgress: any<ProgressCallback?>(named: 'onReceiveProgress'),
        ),
      ).thenAnswer((i) async {
        final transfer = Completer<bool>();
        transfers.add(transfer);
        if (!await transfer.future) throw denied;
        final file = File(i.positionalArguments[1] as String);
        await file.parent.create(recursive: true);
        await file.writeAsBytes([1, 2, 3]);
        return Response<void>(
          requestOptions: RequestOptions(path: '/fixture'),
          statusCode: 200,
          headers: Headers.fromMap({
            Headers.contentTypeHeader: ['audio/mpeg'],
          }),
        );
      });
      final service = folderService();
      await service.start();
      await service.setMaxConcurrentDownloads(1);
      await addSongs(2);
      for (var i = 0; i < 2; i++) {
        await service.enqueueSong('song-$i', quality: '192', format: 'mp3');
      }
      await waitUntil(() => transfers.length == 1);
      transfers[0].complete(false);
      await waitUntil(() => service.folderProblem != null);
      await settle();
      final back = service.recheckAfterReturn();
      await waitUntil(() => transfers.length == 2);
      transfers[1].complete(true);
      await waitUntil(() => transfers.length == 3);
      transfers[2].complete(false);
      await back;
      await settle();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(service.heldNotices, 2);
    }, skip: !sqliteAvailable);

    test('a quietly lifted hold leaves the next one to be announced', () async {
      stubTransfers();
      final custom = Directory(p.join(supportDir.path, 'custom'));
      await custom.create();
      final service = folderService(
        path: custom.path,
        interval: const Duration(minutes: 1),
      );
      final notices = <DownloadFolderProblem>[];
      final subscription = service.folderNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      await holdOnWrite(service);
      await addSongs(3);
      await service.enqueueSong('song-1', quality: '192', format: 'mp3');
      writeRefused = false;
      await service.recheckAfterReturn();
      await service.processQueuedDownloads();
      expect(await queue(), isEmpty);
      await custom.delete(recursive: true);
      await service.enqueueSong('song-2', quality: '192', format: 'mp3');
      await pumpEventQueue();
      expect(notices, [
        DownloadFolderProblem.inaccessible,
        DownloadFolderProblem.missing,
      ]);
    }, skip: !sqliteAvailable);

    test('an unreadable finished row keeps no return check running', () async {
      stubTransfers();
      final loop = Link(p.join(supportDir.path, 'Loop.mp3'));
      await loop.create(loop.path);
      await addSongs(2);
      final id = await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-1'),
          status: DownloadStatus.queued,
          addedAt: DateTime(2026),
        ),
      );
      await database.downloadQueueDao.writeFinishJournal(
        id,
        jsonEncode({
          'phase': 'published',
          'path': loop.path,
          'size': 4,
          'sha256': sha256.convert([1, 2, 3, 4]).toString(),
          'format': 'mp3',
          'bitRate': 192,
        }),
      );
      final service = folderService();
      await service.start();
      await service.processQueuedDownloads();
      final parked = (await queue()).single;
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.processQueuedDownloads();
      await settle();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      final held = (await queue()).firstWhere((row) => row.id == id);
      expect(held.failureReason, DownloadFailureReason.unknown);
      expect(held.failureDetail, parked.failureDetail);
      writeRefused = false;
      await service.recheckAfterReturn();
      await service.processQueuedDownloads();
      expect((await queue()).single.songId, 'song-1');
      writeRefused = true;
      final before = service.heldNotices;
      await database.cacheDao.removeCachedTrack('song-0');
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(service.heldNotices, before + 1);
    }, skip: !sqliteAvailable || Platform.isWindows);

    test('a return during a folder move waits for the next one', () async {
      const channel = MethodChannel('com.navis.app/permanent_download_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final moving = Completer<void>();
      final move = Completer<void>();
      var validations = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'persistTree') {
          moving.complete();
          await move.future;
          throw PlatformException(code: 'SAF_STORAGE_ERROR');
        }
        if (call.method != 'validateWritableTree') return null;
        validations++;
        return <String, Object?>{
          'uri': 'content://tree',
          'displayName': 'Music',
          'canRead': true,
          'canWrite': true,
          'canReplace': true,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      server.failure = const FileSystemException(
        'Fixture',
        '',
        OSError('denied', 13),
      );
      server.releaseAll();
      final service = buildService(
        isAndroid: true,
        customEnabled: () => true,
        customPath: () => 'content://tree',
      );
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);

      final failed = expectLater(
        service.configureCustomDownloadFolder(
          enabled: true,
          path: 'content://other',
        ),
        throwsA(anything),
      );
      await moving.future;
      final before = validations;
      await service.recheckAfterReturn();
      expect(validations, before);
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      move.complete();
      await failed;

      await service.recheckAfterReturn();
      expect(validations, greaterThan(before));
    }, skip: !sqliteAvailable);

    test('a full disk after a quiet lift is announced', () async {
      stubTransfers();
      var free = 1024 * 1024 * 1024;
      final service = folderService(readFreeBytes: (_) async => free);
      final notices = <DownloadFolderProblem>[];
      final subscription = service.folderNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      await holdOnWrite(service);
      await addSongs(3);
      // A batch measures only songs whose size it can estimate.
      await database.libraryDao.upsertSongs([
        for (final id in ['song-1', 'song-2'])
          SongsTableCompanion.insert(
            id: id,
            title: id,
            duration: const Value(200),
          ),
      ]);
      // A request during the hold announces it.
      await service.enqueueSong('song-1', quality: '192', format: 'mp3');
      expect(notices, [DownloadFolderProblem.inaccessible]);
      await service.clearQueue();
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      // Paused: the queue does not drain, so only the lift itself can tell.
      await service.setPaused(paused: true);
      await service.recheckAfterReturn();
      expect(service.folderProblem, isNull);

      free = 0;
      await service.enqueueSongs(['song-1'], quality: '192', format: 'mp3');
      await service.enqueueSongs(['song-2'], quality: '192', format: 'mp3');
      expect(notices, [
        DownloadFolderProblem.inaccessible,
        DownloadFolderProblem.noSpace,
      ]);
    }, skip: !sqliteAvailable);

    test('choosing the folder again ends the quiet return check', () async {
      stubTransfers();
      final custom = Directory(p.join(supportDir.path, 'custom'));
      await custom.create();
      final service = folderService(path: custom.path);
      await holdOnWrite(service);
      await service.recheckAfterReturn();
      expect(service.heldNotices, 1);

      await service.configureCustomDownloadFolder(
        enabled: true,
        path: custom.path,
      );
      await waitUntil(() => service.heldNotices == 2);
    }, skip: !sqliteAvailable);

    test('choosing an Android folder ends the quiet return check', () async {
      const channel = MethodChannel('com.navis.app/permanent_download_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'validateWritableTree') return null;
        return <String, Object?>{
          'uri': 'content://tree',
          'displayName': 'Music',
          'canRead': true,
          'canWrite': true,
          'canReplace': true,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      server.failure = const FileSystemException(
        'Fixture',
        '',
        OSError('denied', 13),
      );
      server.releaseAll();
      final service = buildService(
        isAndroid: true,
        customEnabled: () => true,
        customPath: () => 'content://tree',
      );
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      await service.recheckAfterReturn();
      await service.processQueuedDownloads();
      expect(service.heldNotices, 1);

      await service.configureCustomDownloadFolder(
        enabled: true,
        path: 'content://tree',
      );
      await waitUntil(() => service.heldNotices == 2);
    }, skip: !sqliteAvailable);

    test('a check beside the return check starts no timed rechecks', () async {
      stubTransfers();
      final service = folderService();
      await holdOnWrite(service);
      probeRefused = true;
      probes = 0;
      probing = Completer<void>();
      final back = service.recheckAfterReturn();
      await waitUntil(() => probes == 1);
      final other = service.processQueuedDownloads();
      await waitUntil(() => probes == 2);
      probing!.complete();
      await back;
      await other;
      probing = null;

      probeRefused = false;
      writeRefused = false;
      await settle();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(attempts, 1);
    }, skip: !sqliteAvailable);

    test('a repair that finds the folder missing rechecks by itself', () async {
      stubTransfers();
      final custom = Directory(p.join(supportDir.path, 'custom'));
      await custom.create();
      final service = folderService(path: custom.path);
      await holdOnWrite(service);
      await custom.delete(recursive: true);
      await service.refreshDownloadFolder();
      expect(service.folderProblem, DownloadFolderProblem.missing);
      writeRefused = false;
      await custom.create();
      await waitUntil(() => attempts == 2);
      await service.processQueuedDownloads();
      expect(service.folderProblem, isNull);
      expect(await queue(), isEmpty);
    }, skip: !sqliteAvailable);

    test('a refusal hold during a running folder check stays held', () async {
      final transfer = Completer<void>();
      var transfers = 0;
      when(
        () => dio.downloadUri(
          any<Uri>(),
          any<dynamic>(),
          cancelToken: any<CancelToken?>(named: 'cancelToken'),
          onReceiveProgress: any<ProgressCallback?>(named: 'onReceiveProgress'),
        ),
      ).thenAnswer((_) async {
        transfers++;
        await transfer.future;
        final request = RequestOptions(path: '/fixture');
        throw DioException.badResponse(
          statusCode: 403,
          requestOptions: request,
          response: Response<void>(requestOptions: request, statusCode: 403),
        );
      });
      final service = folderService();
      await service.start();
      await service.setMaxConcurrentDownloads(3);
      await addSongs(4);
      await service.enqueueSongs(['song-0', 'song-1', 'song-2', 'song-3']);
      await waitUntil(() => transfers == 3);
      probes = 0;
      probing = Completer<void>();
      final check = service.processQueuedDownloads();
      // The queue may start a folder check of its own beside this one.
      await waitUntil(() => probes >= 1);
      transfer.complete();
      await waitUntil(() => service.folderProblem != null);
      probing!.complete();
      await check;
      await settle();
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);
      expect(transfers, 3);
    }, skip: !sqliteAvailable);

    test('a real folder problem takes over a refusal hold', () async {
      server.failStatus = 403;
      server.releaseAll();
      final service = folderService(interval: const Duration(minutes: 1));
      await service.start();
      await addSongs(4);
      await service.enqueueSongs([for (var i = 0; i < 4; i++) 'song-$i']);
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);

      probeRefused = true;
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
    }, skip: !sqliteAvailable);

    test('a batch sends no storage notice over it', () async {
      final fail = Completer<void>();
      var transfers = 0;
      when(
        () => dio.downloadUri(
          any<Uri>(),
          any<dynamic>(),
          cancelToken: any<CancelToken?>(named: 'cancelToken'),
          onReceiveProgress: any<ProgressCallback?>(named: 'onReceiveProgress'),
        ),
      ).thenAnswer((_) async {
        transfers++;
        await fail.future;
        throw denied;
      });
      var free = 1024 * 1024 * 1024;
      var measured = 0;
      Completer<void>? measuring;
      final service = buildService(
        readFreeBytes: (_) async {
          measured++;
          await measuring?.future;
          return free;
        },
      );
      final notices = <DownloadFolderProblem>[];
      final subscription = service.folderNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      await service.start();
      await addSongs(2);
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await waitUntil(() => transfers == 1);
      // A batch measures only songs whose size it can estimate.
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Song 1',
          duration: const Value(200),
        ),
      ]);
      measuring = Completer<void>();
      measured = 0;
      final batch = service.enqueueSongs(
        ['song-1'],
        quality: '192',
        format: 'mp3',
      );
      await waitUntil(() => measured == 1);
      fail.complete();
      await waitUntil(() => service.folderProblem != null);
      free = 0;
      measuring.complete();
      await batch;
      await pumpEventQueue();
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      expect(notices, isEmpty);
    }, skip: !sqliteAvailable);

    test('an older free-space check lifts nothing after a repair', () async {
      stubTransfers();
      final custom = Directory(p.join(supportDir.path, 'custom'));
      await custom.create();
      var free = 0;
      var measured = 0;
      Completer<void>? measuring;
      final service = buildService(
        customEnabled: () => true,
        customPath: () => custom.path,
        validateCustomRoot: (_) async {},
        readFreeBytes: (_) async {
          measured++;
          await measuring?.future;
          return free;
        },
        folderRecheckInterval: const Duration(minutes: 1),
      );
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.noSpace);
      free = 1024 * 1024 * 1024;
      measuring = Completer<void>();
      measured = 0;
      final older = service.processQueuedDownloads();
      await waitUntil(() => measured == 1);
      await custom.delete(recursive: true);
      await service.refreshDownloadFolder();
      expect(service.folderProblem, DownloadFolderProblem.missing);
      final seen = <DownloadFolderProblem?>[];
      final changes = service.folderChanges.listen(seen.add);
      addTearDown(changes.cancel);
      measuring.complete();
      await older;
      await pumpEventQueue();
      // Never lifted in between, not even until the next check.
      expect(seen, [DownloadFolderProblem.missing]);
      expect(attempts, 0);
    }, skip: !sqliteAvailable);
  });

  group('server refusals', () {
    final songs = [for (var i = 0; i < 10; i++) 'song-$i'];

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 100));

    Future<DownloadService> refusedQueue({
      bool Function(String)? refuses,
    }) async {
      server.statusFor = (id) => refuses?.call(id) ?? true ? 403 : null;
      final service = buildService();
      await service.start();
      await service.setMaxConcurrentDownloads(3);
      await addSongs(10);
      await service.enqueueSongs(songs);
      await service.processQueuedDownloads();
      return service;
    }

    Future<int> count(DownloadStatus status) async =>
        (await queue()).where((item) => item.status == status).length;

    for (final code in [401, 403]) {
      test('one HTTP $code fails its song and nothing else', () async {
        server.statusFor = (id) => id == 'song-1' ? code : null;
        server.releaseAll();
        final service = buildService();
        await service.start();
        await addSongs(4);
        await service.enqueueSongs(songs.sublist(0, 4));
        await service.processQueuedDownloads();

        expect(service.folderProblem, isNull);
        final failed = (await queue()).single;
        expect(failed.songId, 'song-1');
        expect(failed.status, DownloadStatus.failed);
        expect(failed.failureReason, DownloadFailureReason.serverError);
        expect(failed.retryCount, 0);
        expect(server.requests, hasLength(4));
        expect(service.heldNotices, 0);
      }, skip: !sqliteAvailable);
    }

    test('refusals in a row hold the queue; a return asks once', () async {
      var refusing = true;
      server.releaseAll();
      final service = await refusedQueue(refuses: (_) => refusing);

      expect(service.folderProblem, DownloadFolderProblem.serverRefused);
      final first = server.requests.length;
      expect(first, inInclusiveRange(3, 5));
      expect(await count(DownloadStatus.failed), first);
      expect(await count(DownloadStatus.queued), 10 - first);
      expect(service.heldNotices, 1);
      expect(service.effectiveConcurrency, 0);

      await service.processQueuedDownloads();
      // A desktop window getting focus again asks nothing.
      await service.recheckHeldFolder();
      await settle();
      expect(server.requests, hasLength(first));

      for (var again = 1; again <= 2; again++) {
        await service.recheckAfterReturn();
        await settle();
        expect(server.requests, hasLength(first + again));
        expect(service.folderProblem, DownloadFolderProblem.serverRefused);
        expect(await count(DownloadStatus.failed), first + again);
        expect(service.heldNotices, 1);
      }

      refusing = false;
      await service.recheckAfterReturn();
      await waitUntil(() => server.requests.length == 10);
      await service.processQueuedDownloads();
      expect(service.folderProblem, isNull);
      expect(await count(DownloadStatus.queued), 0);
      expect(service.effectiveConcurrency, 3);
    }, skip: !sqliteAvailable);

    test('Try Again asks up to three again, a return asks one', () async {
      var refusing = true;
      server
        ..statusFor = ((_) => refusing ? 403 : null)
        ..releaseAll();
      final service = buildService();
      await service.start();
      // One at a time, so the counts are exact.
      await service.setMaxConcurrentDownloads(1);
      await addSongs(10);
      await service.enqueueSongs(songs);
      await service.processQueuedDownloads();
      expect(server.requests, hasLength(3));

      await service.refreshDownloadFolder();
      await service.processQueuedDownloads();
      await settle();
      expect(server.requests, hasLength(6));
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);
      expect(service.heldNotices, 2);

      await service.recheckAfterReturn();
      await settle();
      expect(server.requests, hasLength(7));
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);
      expect(service.heldNotices, 2);

      refusing = false;
      final repair = service.refreshDownloadFolder();
      await service.processQueuedDownloads();
      await repair;
      await service.processQueuedDownloads();
      expect(service.folderProblem, isNull);
      expect(await count(DownloadStatus.queued), 0);
    }, skip: !sqliteAvailable);

    test('old refusals do not count against a new batch', () async {
      server
        ..statusFor = ((id) => id == 'song-3' ? null : 403)
        ..releaseAll();
      final service = buildService();
      await service.start();
      await service.setMaxConcurrentDownloads(3);
      await addSongs(4);
      await service.enqueueSongs(['song-0', 'song-1']);
      await service.processQueuedDownloads();
      await settle();
      expect(service.effectiveConcurrency, 3);

      await service.enqueueSongs(['song-2', 'song-3']);
      await service.processQueuedDownloads();
      expect(service.folderProblem, isNull);
      expect(server.requests, hasLength(4));
    }, skip: !sqliteAvailable);

    for (final clearAll in [true, false]) {
      final action = clearAll
          ? 'clearing the queue'
          : 'cancelling the last one';
      test('$action leaves no hold behind', () async {
        server.releaseAll();
        final service = await refusedQueue();
        expect(service.folderProblem, DownloadFolderProblem.serverRefused);

        if (clearAll) {
          await service.clearQueue();
        } else {
          // The failed rows stay and do not count as queued.
          for (final item in await queue()) {
            if (item.status == DownloadStatus.queued) {
              await service.cancelQueueItem(item.id);
            }
          }
          expect(await count(DownloadStatus.failed), greaterThan(0));
        }
        await settle();
        expect(service.folderProblem, isNull);
        expect(service.effectiveConcurrency, 3);
      }, skip: !sqliteAvailable);
    }

    Future<List<DownloadFolderProblem>> listenNotices(
      DownloadService service,
    ) async {
      final notices = <DownloadFolderProblem>[];
      final subscription = service.folderNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      return notices;
    }

    test('queuing during the hold is said once until Try Again', () async {
      server.releaseAll();
      final service = await refusedQueue();
      final notices = await listenNotices(service);
      await addSongs(13);

      await service.enqueueSong('song-10');
      await settle();
      expect(notices, [DownloadFolderProblem.serverRefused]);

      await service.recheckAfterReturn();
      await settle();
      await service.enqueueSong('song-11');
      await settle();
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);
      expect(notices, hasLength(1));

      await service.refreshDownloadFolder();
      await service.processQueuedDownloads();
      await service.enqueueSong('song-12');
      await settle();
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);
      expect(notices, hasLength(2));
    }, skip: !sqliteAvailable);

    test('a refusal after a return that worked is news again', () async {
      var refusing = true;
      server.releaseAll();
      final service = await refusedQueue(refuses: (_) => refusing);
      final notices = await listenNotices(service);
      await addSongs(21);
      await service.enqueueSong('song-10');
      await settle();
      expect(notices, hasLength(1));

      refusing = false;
      await service.recheckAfterReturn();
      await waitUntil(() => server.requests.length == 11);
      await service.processQueuedDownloads();
      refusing = true;
      await service.enqueueSongs([for (var i = 11; i < 20; i++) 'song-$i']);
      await service.processQueuedDownloads();
      await service.enqueueSong('song-20');
      await settle();
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);
      expect(notices, hasLength(2));
    }, skip: !sqliteAvailable);

    test('a full disk found on a return is still announced', () async {
      var free = 1024 * 1024 * 1024;
      server
        ..failStatus = 403
        ..releaseAll();
      final service = buildService(
        readFreeBytes: (_) async => free,
        folderRecheckInterval: const Duration(minutes: 1),
      );
      await service.start();
      await service.setMaxConcurrentDownloads(1);
      await addSongs(6);
      Future<void> add(int i) =>
          service.enqueueSong('song-$i', quality: '192', format: 'mp3');
      for (var i = 0; i < 4; i++) {
        await add(i);
      }
      await service.processQueuedDownloads();
      final notices = <DownloadFolderProblem>[];
      final subscription = service.folderNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      await add(4);
      await settle();
      expect(notices, [DownloadFolderProblem.serverRefused]);

      free = 0;
      await service.recheckAfterReturn();
      await settle();
      expect(service.folderProblem, DownloadFolderProblem.noSpace);
      await add(5);
      await settle();
      expect(notices, [
        DownloadFolderProblem.serverRefused,
        DownloadFolderProblem.noSpace,
      ]);
    }, skip: !sqliteAvailable);

    test('a late failure does not replace the hold notice', () async {
      server.statusFor = (id) => id == 'song-3' ? 404 : 403;
      final service = buildService();
      await service.start();
      await service.setMaxConcurrentDownloads(4);
      await addSongs(5);
      await service.enqueueSongs(songs.sublist(0, 5));
      await waitUntil(() => server.requests.length == 4);
      server.release('song-0');
      await waitUntil(() => service.songNotices == 1);
      server.release('song-1');
      await waitUntil(() => service.songNotices == 2);
      server.release('song-2');
      await waitUntil(() => service.heldNotices == 1);
      server.release('song-3');
      await service.processQueuedDownloads();
      expect(await count(DownloadStatus.failed), 4);
      expect(service.songNotices, 2);
    }, skip: !sqliteAvailable);

    test('a transfer that works finishes during the hold', () async {
      for (var i = 1; i < 10; i++) {
        server.release('song-$i');
      }
      // Three refused beside it: after the first one nothing new starts.
      server.statusFor = (id) => id == 'song-0' ? null : 403;
      final service = buildService();
      await service.start();
      await service.setMaxConcurrentDownloads(4);
      await addSongs(10);
      await service.enqueueSongs(songs);
      await waitUntil(() => service.folderProblem != null);
      final held = server.requests.length;
      server.release('song-0');
      await service.processQueuedDownloads();
      expect(
        (await database.cacheDao.getCachedTrack('song-0'))?.cacheType,
        CacheType.permanent,
      );
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);

      await service.recheckAfterReturn();
      await settle();
      expect(server.requests, hasLength(held + 1));
    }, skip: !sqliteAvailable);

    test('a stored download can be removed during the hold', () async {
      server.releaseAll();
      final service = await refusedQueue(refuses: (id) => id != 'song-0');
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);
      final track = (await database.cacheDao.getCachedTrack('song-0'))!;
      await File(track.filePath).delete();

      await service.removeDownloadedTracks(['song-0']);
      expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
      expect(service.folderProblem, DownloadFolderProblem.serverRefused);
    }, skip: !sqliteAvailable);
  });

  group('hold notices', () {
    late Directory custom;
    late List<DownloadFolderProblem> notices;

    setUp(() async {
      custom = Directory(p.join(supportDir.path, 'custom'));
      await custom.create();
    });

    Future<DownloadService> pausedService({
      Future<int?> Function(String)? readFreeBytes,
    }) async {
      final service = buildService(
        customEnabled: () => true,
        customPath: () => custom.path,
        validateCustomRoot: (_) async {},
        readFreeBytes: readFreeBytes,
        folderRecheckInterval: const Duration(minutes: 1),
      );
      notices = [];
      final subscription = service.folderNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      await service.start();
      await service.setPaused(paused: true);
      // A batch measures only songs whose size it can estimate.
      await addSongs(3);
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 'song-0',
          title: 'Song 0',
          duration: const Value(200),
        ),
      ]);
      return service;
    }

    test('a low free-space answer replaces no newer hold', () async {
      var free = 1024 * 1024 * 1024;
      var measured = 0;
      Completer<void>? measuring;
      final service = await pausedService(
        readFreeBytes: (_) async {
          measured++;
          await measuring?.future;
          return free;
        },
      );
      measuring = Completer<void>();
      final batch = service.enqueueSongs(['song-0']);
      await waitUntil(() => measured == 1);
      await custom.delete();
      await service.refreshDownloadFolder();
      expect(service.folderProblem, DownloadFolderProblem.missing);
      free = 0;
      measuring.complete();
      await batch;
      await pumpEventQueue();
      expect(service.folderProblem, DownloadFolderProblem.missing);
      expect(notices, isEmpty);
    }, skip: !sqliteAvailable);

    test('a folder that came back and left again is announced', () async {
      final service = await pausedService();
      await custom.delete();
      await service.enqueueSong('song-1');
      await custom.create();
      await service.refreshDownloadFolder();
      expect(service.folderProblem, isNull);
      await custom.delete();
      await service.enqueueSong('song-2');
      await pumpEventQueue();
      expect(notices, [
        DownloadFolderProblem.missing,
        DownloadFolderProblem.missing,
      ]);
    }, skip: !sqliteAvailable);
  });

  test(
    'startup checks the folder once for several unreadable downloads',
    () async {
      await database.appSettingsDao.updateDownloadsPaused(paused: true);
      await addSongs(8);
      final custom = Directory(p.join(supportDir.path, 'custom'));
      final locked = Directory(p.join(custom.path, 'Locked'));
      await locked.create(recursive: true);
      for (var i = 0; i < 8; i++) {
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-$i',
            filePath: p.join(locked.path, '$i.mp3'),
            fileSize: 4,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        );
      }
      expect((await Process.run('chmod', ['000', locked.path])).exitCode, 0);
      addTearDown(() => Process.run('chmod', ['700', locked.path]));
      var probes = 0;
      final service = buildService(
        customEnabled: () => true,
        customPath: () => custom.path,
        validateCustomRoot: (_) async => probes++,
      );
      await service.start();
      // A few for the whole start, never one per file.
      expect(probes, lessThan(8));
      expect(await database.cacheDao.getPermanentEntries(), hasLength(8));
    },
    skip: !sqliteAvailable || !Platform.isLinux,
  );

  group('startup recovery with one unreadable file', () {
    late Directory custom;

    setUp(() => custom = Directory(p.join(supportDir.path, 'custom')));

    Future<void> chmod(String mode, String path) async =>
        expect((await Process.run('chmod', [mode, path])).exitCode, 0);

    Future<File> writeSong(String name) async {
      final file = File(p.join(custom.path, name, 'Kept.mp3'));
      await file.parent.create(recursive: true);
      await file.writeAsBytes([1, 2, 3, 4]);
      return file;
    }

    Future<int> queueRow(String songId, DownloadStatus status) =>
        database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: Value(songId),
            status: status,
            addedAt: DateTime(2026),
          ),
        );

    String intent(String path, {String? treeUri}) => jsonEncode({
      'phase': 'published',
      'path': path,
      'size': 4,
      'sha256': sha256.convert([1, 2, 3, 4]).toString(),
      'format': 'mp3',
      'bitRate': 192,
      if (treeUri != null) 'treeUri': treeUri,
      if (treeUri != null) 'relativePath': 'Two.mp3',
    });

    DownloadService customService({
      Future<void> Function(Directory)? validateCustomRoot,
    }) => buildService(
      customEnabled: () => true,
      customPath: () => custom.path,
      validateCustomRoot: validateCustomRoot,
    );

    // A link to itself fails to read with ELOOP: no permission error.
    Future<Link> loopingFile() async {
      final loop = Link(p.join(custom.path, 'Artist', 'Loop.mp3'));
      await loop.parent.create(recursive: true);
      await loop.create(loop.path);
      return loop;
    }

    test('in a finish intent that fails with another error', () async {
      await addSongs(2);
      final loop = await loopingFile();
      final journal = intent(loop.path);
      final id = await queueRow('song-0', DownloadStatus.queued);
      await database.downloadQueueDao.writeFinishJournal(id, journal);
      await queueRow('song-1', DownloadStatus.queued);
      server.releaseAll();
      final service = customService();
      await service.start();
      await service.processQueuedDownloads();
      expect(service.folderProblem, isNull);
      expect(server.requests.map(server.songOf), ['song-1']);
      final row = (await queue()).single;
      expect(row.finishJournal, journal);
      expect(row.status, DownloadStatus.queued);
      expect(row.failureReason, DownloadFailureReason.unknown);
    }, skip: !sqliteAvailable || Platform.isWindows);

    test('in a finish intent while the folder is refused and lifted', () async {
      // The second row's document lookup keeps startup recovery running.
      final looking = Completer<void>();
      final lookup = Completer<void>();
      const channel = MethodChannel('com.navis.app/permanent_download_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (!looking.isCompleted) looking.complete();
        await lookup.future;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await addSongs(2);
      final staged = await writeSong('Artist');
      final journal = intent(staged.path);
      final first = await queueRow('song-0', DownloadStatus.queued);
      await database.downloadQueueDao.writeFinishJournal(first, journal);
      final second = await queueRow('song-1', DownloadStatus.queued);
      await database.downloadQueueDao.writeFinishJournal(
        second,
        intent(p.join(custom.path, 'Two.mp3'), treeUri: 'content://tree'),
      );
      await chmod('000', staged.path);
      addTearDown(() => chmod('600', staged.path));
      server.releaseAll();
      var refused = true;
      var probes = 0;
      final service = customService(
        validateCustomRoot: (_) async {
          if (probes++ > 0 && refused) {
            throw const FileSystemException(
              'Fixture',
              '',
              OSError('denied', 13),
            );
          }
        },
      );
      final started = service.start();
      await looking.future;
      expect(service.folderProblem, DownloadFolderProblem.inaccessible);
      refused = false;
      final back = service.recheckAfterReturn();
      await pumpEventQueue();
      lookup.complete();
      await started;
      await back;
      await service.processQueuedDownloads();
      expect(server.requests.map(server.songOf), ['song-1']);
      expect((await queue()).single.finishJournal, journal);
    }, skip: !sqliteAvailable || !Platform.isLinux);

    test('in a finish intent that turns out to conflict', () async {
      await addSongs(1);
      final staged = await writeSong('Artist');
      final id = await queueRow('song-0', DownloadStatus.queued);
      await database.downloadQueueDao.writeFinishJournal(
        id,
        intent(staged.path),
      );
      await chmod('000', staged.path);
      addTearDown(() => chmod('600', staged.path));
      server.releaseAll();
      final service = customService();
      await service.start();
      await service.processQueuedDownloads();
      expect(server.requests, isEmpty);

      // Readable again with other contents: the next start gives up on it.
      await chmod('600', staged.path);
      await staged.writeAsBytes([9]);
      await service.stopAndWait();
      await service.start();
      await service.processQueuedDownloads();
      expect(server.requests.map(server.songOf), ['song-0']);
    }, skip: !sqliteAvailable || !Platform.isLinux);

    test('in the stored file of a queued song', () async {
      await addSongs(2);
      final kept = await writeSong('Locked');
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-0',
          filePath: kept.path,
          fileSize: 4,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      final before = await database.cacheDao.getCachedTrack('song-0');
      await chmod('000', kept.parent.path);
      addTearDown(() => chmod('700', kept.parent.path));
      await queueRow('song-0', DownloadStatus.queued);
      await queueRow('song-1', DownloadStatus.queued);
      server.releaseAll();
      final service = customService();
      await service.start();
      await service.processQueuedDownloads();
      expect(service.folderProblem, isNull);
      expect(server.requests.map(server.songOf), ['song-1']);
      final row = (await queue()).single;
      expect(row.status, DownloadStatus.failed);
      expect(row.failureReason, DownloadFailureReason.permission);
      expect(await database.cacheDao.getCachedTrack('song-0'), before);
      await chmod('700', kept.parent.path);
      expect(await kept.length(), 4);
    }, skip: !sqliteAvailable || !Platform.isLinux);

    test('in a finish intent on a full disk', () async {
      await addSongs(1);
      final staged = await writeSong('Artist');
      final id = await queueRow('song-0', DownloadStatus.queued);
      await database.downloadQueueDao.writeFinishJournal(
        id,
        intent(staged.path),
      );
      await chmod('000', staged.path);
      addTearDown(() => chmod('600', staged.path));
      var probes = 0;
      final service = customService(
        validateCustomRoot: (_) async {
          if (probes++ > 0) {
            throw const FileSystemException('Fixture', '', OSError('full', 28));
          }
        },
      );
      await service.start();
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.noSpace);
    }, skip: !sqliteAvailable || !Platform.isLinux);

    for (final folderRefused in [false, true]) {
      test('among existing downloads, folder refused=$folderRefused', () async {
        await addSongs(2);
        final kept = await writeSong('Locked');
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: kept.path,
            fileSize: 4,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        );
        final before = await database.cacheDao.getCachedTrack('song-1');
        await queueRow('song-0', DownloadStatus.queued);
        await chmod('000', kept.parent.path);
        addTearDown(() => chmod('700', kept.parent.path));
        server.releaseAll();
        var probes = 0;
        final service = buildService(
          customEnabled: () => true,
          customPath: () => custom.path,
          // The start's own check passes; later ones may be refused.
          validateCustomRoot: (_) async {
            if (folderRefused && probes++ > 0) {
              throw const FileSystemException(
                'Fixture',
                '',
                OSError('denied', 13),
              );
            }
          },
        );
        await service.start();
        await service.processQueuedDownloads();
        expect(
          service.folderProblem,
          folderRefused ? DownloadFolderProblem.inaccessible : null,
        );
        expect(server.requests, hasLength(folderRefused ? 0 : 1));
        expect(await database.cacheDao.getCachedTrack('song-1'), before);
        expect(
          (await queue()).map((item) => item.songId),
          folderRefused ? ['song-0'] : isEmpty,
        );
      }, skip: !sqliteAvailable || !Platform.isLinux);
    }

    for (final status in [DownloadStatus.downloading, DownloadStatus.queued]) {
      test('in a finish intent of a ${status.name} row', () async {
        await addSongs(2);
        final staged = await writeSong('Artist');
        final id = await queueRow('song-0', status);
        final journal = jsonEncode({
          'phase': 'published',
          'path': staged.path,
          'size': 4,
          'sha256': sha256.convert([1, 2, 3, 4]).toString(),
          'format': 'mp3',
          'bitRate': 192,
        });
        await database.downloadQueueDao.writeFinishJournal(id, journal);
        await queueRow('song-1', DownloadStatus.queued);
        await chmod('000', staged.path);
        addTearDown(() => chmod('600', staged.path));
        server.releaseAll();
        final service = buildService(
          customEnabled: () => true,
          customPath: () => custom.path,
        );
        await service.start();
        await service.processQueuedDownloads();
        expect(service.folderProblem, isNull);
        expect(server.requests.map(server.songOf), ['song-1']);
        expect((await queue()).single.finishJournal, journal);
        expect(await database.cacheDao.getCachedTrack('song-0'), isNull);

        await chmod('600', staged.path);
        await service.stopAndWait();
        await service.start();
        await service.processQueuedDownloads();
        expect(await queue(), isEmpty);
        expect(server.requests, hasLength(1));
        expect(
          (await database.cacheDao.getCachedTrack('song-0'))!.filePath,
          staged.path,
        );
      }, skip: !sqliteAvailable || !Platform.isLinux);
    }
  });

  test('runs up to the configured number of downloads at once', () async {
    final service = buildService();
    await service.start();
    await service.setMaxConcurrentDownloads(3);
    await addSongs(6);
    for (var i = 0; i < 6; i++) {
      await service.enqueueSong('song-$i', quality: '192', format: 'mp3');
    }

    await waitUntil(() => server.active == 3);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.active, 3);
    expect(service.activeQueueIds, hasLength(3));

    server.releaseAll();
    await service.processQueuedDownloads();
    server.releaseAll();
    await service.processQueuedDownloads();

    expect(server.peak, 3);
    expect(await queue(), isEmpty);
    expect(await database.cacheDao.getPermanentlyCachedSongIds(), hasLength(6));
    // Every finished download got its own file.
    final paths = (await database.cacheDao.getPermanentEntries())
        .map((entry) => entry.filePath)
        .toSet();
    expect(paths, hasLength(6));
    for (final path in paths) {
      expect(File(path).existsSync(), isTrue);
    }
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  test('concurrent songs with the same name never share a file', () async {
    final service = buildService();
    await service.start();
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      for (final id in const ['twin-a', 'twin-b'])
        SongsTableCompanion.insert(
          id: id,
          title: 'Same Title',
          artistName: const Value('Same Artist'),
          suffix: const Value('mp3'),
        ),
    ]);
    await service.enqueueSong('twin-a', quality: '192', format: 'mp3');
    await service.enqueueSong('twin-b', quality: '192', format: 'mp3');
    await waitUntil(() => server.active == 2);
    server.releaseAll();
    await service.processQueuedDownloads();

    final entries = await database.cacheDao.getPermanentEntries();
    expect(entries, hasLength(2));
    expect(entries.map((e) => e.filePath).toSet(), hasLength(2));
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  test('mobile data runs one download at a time', () async {
    onWifi = false;
    final service = buildService();
    await service.start();
    await service.setMaxConcurrentDownloads(4);
    await addSongs(3);
    for (var i = 0; i < 3; i++) {
      await service.enqueueSong('song-$i', quality: '128', format: 'mp3');
    }
    expect(service.effectiveConcurrency, 1);
    await waitUntil(() => server.active == 1);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.active, 1);

    for (var i = 0; i < 3; i++) {
      server.release('song-$i');
      await waitUntil(() => server.active <= 1);
    }
    server.releaseAll();
    await service.processQueuedDownloads();
    expect(server.peak, 1);
    expect(await queue(), isEmpty);
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  test(
    'pausing returns transfers to the queue and resuming finishes them',
    () async {
      final service = buildService();
      await service.start();
      await addSongs(2);
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.enqueueSong('song-1', quality: '192', format: 'mp3');
      await waitUntil(() => server.active == 2);

      await service.setPaused(paused: true);
      await service.processQueuedDownloads();

      expect(server.active, 0);
      expect(service.isPaused, isTrue);
      expect(
        await database.appSettingsDao.watchDownloadsPaused().first,
        isTrue,
      );
      final paused = await queue();
      expect(paused, hasLength(2));
      expect(
        paused.map((item) => item.status),
        everyElement(DownloadStatus.queued),
      );
      expect(await database.cacheDao.getPermanentlyCachedSongIds(), isEmpty);
      // No part file is left behind.
      final leftovers = supportDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.navis-part'));
      expect(leftovers, isEmpty);

      server.releaseAll();
      await service.setPaused(paused: false);
      await service.processQueuedDownloads();
      expect(await queue(), isEmpty);
      expect(
        await database.cacheDao.getPermanentlyCachedSongIds(),
        hasLength(2),
      );
    },
    skip: sqliteAvailable ? null : 'sqlite3 not available',
  );

  test('a paused queue stays paused after a restart', () async {
    await database.appSettingsDao.updateDownloadsPaused(paused: true);
    final service = buildService();
    await service.start();
    await addSongs(1);
    await service.enqueueSong('song-0', quality: '192', format: 'mp3');
    await service.processQueuedDownloads();
    expect(server.requests, isEmpty);
    expect(service.effectiveConcurrency, 0);
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  test(
    'cancelling the active download stops it and registers nothing',
    () async {
      final service = buildService();
      await service.start();
      await addSongs(1);
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await waitUntil(() => server.active == 1);
      final id = (await queue()).single.id;

      await service.cancelQueueItem(id);
      await service.processQueuedDownloads();

      expect(await queue(), isEmpty);
      expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
      final files = supportDir.listSync(recursive: true).whereType<File>();
      expect(files.where((f) => f.path.contains('Song 0')), isEmpty);
    },
    skip: sqliteAvailable ? null : 'sqlite3 not available',
  );

  test('clearing the queue stops every transfer', () async {
    final service = buildService();
    await service.start();
    await addSongs(3);
    for (var i = 0; i < 3; i++) {
      await service.enqueueSong('song-$i', quality: '192', format: 'mp3');
    }
    await waitUntil(() => server.active == 2);
    await service.clearQueue();
    await service.processQueuedDownloads();
    expect(await queue(), isEmpty);
    expect(await database.cacheDao.getPermanentlyCachedSongIds(), isEmpty);
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  test('a failed download waits out its backoff before retrying', () async {
    server.failStatus = 500;
    final service = buildService();
    await service.start();
    await addSongs(1);
    server.release('song-0');
    await service.enqueueSong('song-0', quality: '192', format: 'mp3');
    await service.processQueuedDownloads();
    // The queue change that returns the item must not restart it at once.
    await service.processQueuedDownloads();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(server.requests, hasLength(1));
    final item = (await queue()).single;
    expect(item.status, DownloadStatus.queued);
    expect(item.retryCount, 1);
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  test('transcoded downloads use stream.view without an estimated length; '
      'originals use download.view', () async {
    final service = buildService();
    await service.start();
    await addSongs(2);
    server.releaseAll();
    server.release('song-0');
    server.release('song-1');
    await service.enqueueSong('song-0', quality: '256', format: 'opus');
    await service.enqueueSong('song-1');
    server.contentType = 'audio/ogg';
    await service.processQueuedDownloads();

    final transcoded = server.requests.firstWhere(
      (uri) => uri.queryParameters['id'] == 'song-0',
    );
    expect(transcoded.path, endsWith('/rest/stream.view'));
    expect(transcoded.queryParameters['maxBitRate'], '256');
    expect(transcoded.queryParameters['format'], 'opus');
    expect(
      transcoded.queryParameters,
      isNot(contains('estimateContentLength')),
    );
    final original = server.requests.firstWhere(
      (uri) => uri.queryParameters['id'] == 'song-1',
    );
    expect(original.path, endsWith('/rest/download.view'));
    expect(original.queryParameters, isNot(contains('format')));
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  test(
    'a server that ignores the requested format stores what it sent',
    () async {
      final service = buildService();
      await service.start();
      await addSongs(1, suffix: 'flac');
      server
        ..contentType = 'audio/flac'
        ..release('song-0');
      await service.enqueueSong('song-0', quality: '192', format: 'opus');
      await service.processQueuedDownloads();

      final cached = (await database.cacheDao.getCachedTrack('song-0'))!;
      expect(cached.format, 'flac');
      expect(cached.bitRate, 1411);
      expect(p.extension(cached.filePath), '.flac');
      expect(File(cached.filePath).existsSync(), isTrue);
    },
    skip: sqliteAvailable ? null : 'sqlite3 not available',
  );

  test('an error document is never registered as audio', () async {
    final service = buildService();
    await service.start();
    await addSongs(1);
    server
      ..contentType = 'text/xml; charset=utf-8'
      ..release('song-0');
    await service.enqueueSong('song-0', quality: '192', format: 'mp3');
    await service.processQueuedDownloads();

    expect(await database.cacheDao.getCachedTrack('song-0'), isNull);
    expect((await queue()).single.retryCount, 0);
    expect(
      (await queue()).single.failureReason,
      DownloadFailureReason.notAudio,
    );
    expect((await queue()).single.status, DownloadStatus.failed);
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  test('an original download counts as original afterwards', () async {
    final service = buildService();
    await service.start();
    await addSongs(1, suffix: 'flac');
    server
      ..contentType = 'audio/flac'
      ..release('song-0');
    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();
    final cached = (await database.cacheDao.getCachedTrack('song-0'))!;
    // Original downloads record the song's bitrate.
    expect(cached.bitRate, 1411);

    await service.enqueueSong('song-0');
    await service.processQueuedDownloads();
    expect(server.requests, hasLength(1));
    expect(await queue(), isEmpty);
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  test(
    'a download keeps its cover, and removing it deletes the cover',
    () async {
      final artDio = _MockDio();
      when(
        () => artDio.getUri<List<int>>(
          any<Uri>(),
          options: any(named: 'options'),
        ),
      ).thenAnswer(
        (invocation) async => Response<List<int>>(
          requestOptions: RequestOptions(path: 'cover'),
          statusCode: 200,
          data: <int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3],
        ),
      );
      final store = PermanentArtworkStore(
        readApplicationSupportDirectory: () async => supportDir,
        dio: artDio,
      );
      final service = buildService(artworkStore: store);
      await service.start();
      await addSongs(1);
      server.release('song-0');
      await service.enqueueSong('song-0', quality: '192', format: 'mp3');
      await service.processQueuedDownloads();
      await waitUntil(() => store.loadedFileFor('cover-0') != null);
      final art = (await store.fileFor('cover-0'))!;
      expect(p.extension(art.path), '.jpg');
      expect(art.existsSync(), isTrue);
      expect(await store.count(), 1);

      await service.removeDownloadedTracks(['song-0']);

      expect(art.existsSync(), isFalse);
      expect(await store.fileFor('cover-0'), isNull);
    },
    skip: sqliteAvailable ? null : 'sqlite3 not available',
  );

  test('a library being rebuilt never loses download covers', () async {
    final artDio = _MockDio();
    when(
      () =>
          artDio.getUri<List<int>>(any<Uri>(), options: any(named: 'options')),
    ).thenAnswer(
      (invocation) async => Response<List<int>>(
        requestOptions: RequestOptions(path: 'cover'),
        statusCode: 200,
        data: <int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3],
      ),
    );
    final store = PermanentArtworkStore(
      readApplicationSupportDirectory: () async => supportDir,
      dio: artDio,
    );
    final service = buildService(artworkStore: store);
    await service.start();
    await addSongs(1);
    server.release('song-0');
    await service.enqueueSong('song-0', quality: '192', format: 'mp3');
    await service.processQueuedDownloads();
    await waitUntil(() => store.loadedFileFor('cover-0') != null);

    // Reset Caches & Rebuild Library deletes library rows but keeps the
    // downloads; until the catalog returns, no cover is provably unused.
    await database.delete(database.songsTable).go();
    await service.pruneDownloadArtwork();

    expect(await store.fileFor('cover-0'), isNotNull);
    expect((await store.fileFor('cover-0'))!.existsSync(), isTrue);
  }, skip: sqliteAvailable ? null : 'sqlite3 not available');

  group('a download folder that is away', () {
    Future<Directory> folder(String name) =>
        Directory(p.join(supportDir.path, name)).create();

    Future<int> rows() async =>
        (await database.cacheDao.getPermanentEntries()).length;

    Directory appRoot() =>
        Directory(p.join(supportDir.path, 'audio', 'permanent'));

    const indexTable =
        'CREATE TABLE download_records (relative_path TEXT PRIMARY KEY, '
        'song_id TEXT NOT NULL, profile_fingerprint TEXT NOT NULL, '
        'file_size INTEGER NOT NULL, format TEXT NOT NULL, '
        'updated_at INTEGER NOT NULL)';

    DownloadService serviceFor(Directory Function() active) => buildService(
      customEnabled: () => true,
      customPath: () => active().path,
    );

    Future<void> downloadThree(Directory drive) async {
      server.releaseAll();
      await addSongs(3);
      final service = serviceFor(() => drive);
      await service.start();
      await service.enqueueSongs(['song-0', 'song-1', 'song-2']);
      await service.processQueuedDownloads();
      await service.stop();
      expect(await rows(), 3);
      server.requests.clear();
    }

    test('an empty mount point holds the folder until it is back', () async {
      final drive = await folder('nas');
      await downloadThree(drive);
      await drive.rename('${drive.path}_away');
      await drive.create();

      final service = serviceFor(() => drive);
      await service.start();
      await service.processQueuedDownloads();
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.missing);
      expect(server.requests, isEmpty);
      expect(await rows(), 3);
      expect(drive.listSync(), isEmpty);

      await drive.delete();
      await Directory('${drive.path}_away').rename(drive.path);
      await service.processQueuedDownloads();
      expect(service.folderProblem, isNull);
      expect(server.requests, isEmpty);
      expect(await rows(), 3);
    });

    testWidgets('Downloads shows the folder card with every download in reach, '
        'until the drive is back', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(640, 360);
      addTearDown(tester.view.reset);
      late final Directory drive;
      late final DownloadService service;
      await tester.runAsync(() async {
        drive = await folder('nas');
        await downloadThree(drive);
        await drive.rename('${drive.path}_away');
        await drive.create();
        service = serviceFor(() => drive);
        await service.start();
        await service.processQueuedDownloads();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [downloadServiceProvider.overrideWithValue(service)],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DownloadsScreen(),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final card = find.byKey(const ValueKey('downloadsFolderHoldBanner'));
      await settle();
      expect(card, findsOneWidget);
      await tester.tap(find.text('Downloaded'));
      await settle();
      final rows = find.byType(AdaptiveTrackRow, skipOffstage: false);
      expect(rows, findsNWidgets(3));
      await tester.ensureVisible(rows.last);
      await tester.pump();
      expect(rows.last.hitTestable(), findsOneWidget);

      await tester.runAsync(() async {
        await drive.delete();
        await Directory('${drive.path}_away').rename(drive.path);
        await service.processQueuedDownloads();
      });
      await settle();
      expect(card, findsNothing);
      expect(rows, findsNWidgets(3));
      expect(server.requests, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(service.stop);
    });

    for (final all in [false, true]) {
      test(
        'files deleted by hand from a reachable folder are noticed: all=$all',
        () async {
          final drive = await folder('usb');
          await downloadThree(drive);
          final entries = await database.cacheDao.getPermanentEntries();
          for (final entry in entries.take(all ? 3 : 1)) {
            await File(entry.filePath).delete();
          }

          final service = serviceFor(() => drive);
          await service.start();
          await service.processQueuedDownloads();

          expect(service.folderProblem, isNull);
          expect(server.requests, hasLength(all ? 3 : 1));
          expect(await rows(), 3);
        },
      );
    }

    // The folder was active when it moved, or (after a choice that adopted
    // nothing) only its new place is.
    for (final rescanOnly in [false, true]) {
      test('the new place of a moved folder is adopted: '
          'rescan=$rescanOnly', () async {
        final drive = await folder('usb');
        await downloadThree(drive);
        // The server has lost one song, which lives on as a download.
        await (database.update(database.songsTable)
              ..where((song) => song.id.equals('song-0')))
            .write(SongsTableCompanion(serverDeletedAt: Value(DateTime(2026))));
        final before = {
          for (final entry in await database.cacheDao.getPermanentEntries())
            entry.songId: entry,
        };
        final moved = await drive.rename(p.join(supportDir.path, 'moved'));
        var active = rescanOnly ? moved : drive;
        final service = serviceFor(() => active);
        await service.start();

        final preview = await service.previewCustomDownloadFolder(moved.path);
        if (!rescanOnly) {
          await service.configureCustomDownloadFolder(
            enabled: true,
            path: moved.path,
          );
          active = moved;
        }
        final result = await service.importCustomDownloadFolder(preview);

        expect(result.importedCount, 3);
        for (final entry in await database.cacheDao.getPermanentEntries()) {
          final old = before[entry.songId]!;
          expect(
            entry.filePath,
            p.join(moved.path, p.relative(old.filePath, from: drive.path)),
          );
          expect(File(entry.filePath).existsSync(), isTrue);
          expect(entry.bitRate, old.bitRate);
        }
        expect(await service.enqueueSongs(['song-1', 'song-2']), 0);
        await service.processQueuedDownloads();
        await service.stop();
        final next = serviceFor(() => moved);
        await next.start();
        await next.processQueuedDownloads();
        expect(server.requests, isEmpty);
        expect(await rows(), 3);

        // Nothing is left to do for a further rescan.
        final again = await next.importCustomDownloadFolder(
          await next.previewCustomDownloadFolder(moved.path),
        );
        expect(again.importedCount, 0);
      });
    }

    test('a copy takes over from an away folder: the same file first, else '
        'another quality, and a waiting download is not needed', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      final old = {
        for (final entry in await database.cacheDao.getPermanentEntries())
          entry.songId: File(entry.filePath),
      };
      final copy = await folder('copy');
      Future<String> put(String name, List<int> bytes) async {
        final file = await File(p.join(copy.path, 'Artist', name))
            .create(recursive: true);
        await file.writeAsBytes(bytes);
        return file.path;
      }

      // Without the index, so files are matched by name.
      await put('song 0.mp3', [1]);
      final same = await put('Song 0.mp3', await old['song-0']!.readAsBytes());
      await put('song  0.mp3', [1, 2]);
      final smaller = await put('Song 1.mp3', [1, 2]);
      await put('Song 2.mp3', []);
      await drive.rename('${drive.path}_away');
      await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-0'),
          status: DownloadStatus.queued,
          addedAt: DateTime(2026),
        ),
      );

      final service = serviceFor(() => copy);
      final result = await service.importCustomDownloadFolder(
        await service.previewCustomDownloadFolder(copy.path),
      );

      expect(result.importedCount, 2);
      Future<CachedTracksTableData> row(String id) async =>
          (await database.cacheDao.getCachedTrack(id))!;
      expect((await row('song-0')).filePath, same);
      expect((await row('song-0')).bitRate, 1411);
      expect((await row('song-1')).filePath, smaller);
      expect((await row('song-1')).fileSize, 2);
      expect((await row('song-1')).bitRate, isNull);
      // An empty file is no download.
      expect((await row('song-2')).filePath, old['song-2']!.path);

      // The old drive comes back: its files are the user's.
      await Directory('${drive.path}_away').rename(drive.path);
      await service.start();
      await service.processQueuedDownloads();
      expect(await queue(), isEmpty);
      expect(server.requests, isEmpty);
      expect((await row('song-0')).filePath, same);
      for (final file in old.values) {
        expect(file.existsSync(), isTrue);
      }
      // A download whose file is there stays with it.
      await put('Song 2.mp3', [1, 2, 3, 4]);
      final again = await service.importCustomDownloadFolder(
        await service.previewCustomDownloadFolder(copy.path),
      );
      expect(again.importedCount, 0);
      expect((await row('song-2')).filePath, old['song-2']!.path);
    });

    // Chooses and imports [chosen] twice: what the first import writes to the
    // folder index must not vouch for a weak file in the second.
    Future<List<int>> importTwice(Directory chosen) async {
      final service = serviceFor(() => chosen);
      return [
        for (var i = 0; i < 2; i++)
          (await service.importCustomDownloadFolder(
            await service.previewCustomDownloadFolder(chosen.path),
          )).importedCount,
      ];
    }

    test('a title alone takes over from an away folder only with the recorded '
        'size', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      final old = (await database.cacheDao.getCachedTrack('song-0'))!;
      final other = await folder('other');
      await File(p.join(other.path, 'Song 0.mp3')).writeAsBytes([1]);
      final same = p.join(other.path, 'Song 1.mp3');
      await File((await database.cacheDao.getCachedTrack('song-1'))!.filePath)
          .copy(same);
      await drive.rename('${drive.path}_away');

      expect(await importTwice(other), [1, 0]);
      expect(
        (await database.cacheDao.getCachedTrack('song-0'))!.filePath,
        old.filePath,
      );
      expect(
        (await database.cacheDao.getCachedTrack('song-1'))!.filePath,
        same,
      );
    });

    test('a truncated copy does not take over from an away folder', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      final old = (await database.cacheDao.getCachedTrack('song-0'))!;
      final copy = await drive.rename(p.join(supportDir.path, 'copy'));
      await File(p.join(copy.path, p.relative(old.filePath, from: drive.path)))
          .writeAsBytes([1]);

      expect(await importTwice(copy), [2, 0]);
      expect(
        (await database.cacheDao.getCachedTrack('song-0'))!.filePath,
        old.filePath,
      );
    });

    test('a moved folder keeps files that grew after they were indexed, and '
        'the recorded file whatever the index says', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      // As Navis before 1.4 did with every FLAC, or a tag editor does.
      final grown = (await database.cacheDao.getCachedTrack('song-0'))!;
      await File(grown.filePath).writeAsBytes([1, 2, 3], mode: FileMode.append);
      final kept = (await database.cacheDao.getCachedTrack('song-1'))!;
      final index =
          sqlite3.open(p.join(drive.path, permanentDownloadManifestFileName))
            ..execute(
              "UPDATE download_records SET file_size = 99 WHERE song_id = 'song-1'",
            );
      index.close();
      final moved = await drive.rename(p.join(supportDir.path, 'moved'));

      expect(await importTwice(moved), [3, 0]);
      for (final old in [grown, kept]) {
        expect(
          (await database.cacheDao.getCachedTrack(old.songId))!.filePath,
          p.join(moved.path, p.relative(old.filePath, from: drive.path)),
        );
      }
    });

    test('a moved folder keeps a retagged file without an artist folder and a '
        'FLAC that tagging made smaller, not one cut short', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      final index = sqlite3.open(
        p.join(drive.path, permanentDownloadManifestFileName),
      );
      Future<void> replace(
        int i,
        String name,
        List<int> bytes, {
        int lost = 250,
      }) async {
        final file = File(p.join(drive.path, name));
        await File(
          (await database.cacheDao.getCachedTrack('song-$i'))!.filePath,
        ).delete();
        await file.writeAsBytes(bytes);
        final format = p.extension(name).substring(1);
        if (format == 'flac') {
          await PermanentDownloadMediaIdentity().write(
            file: file,
            songId: 'song-$i',
            profileFingerprint:
                index
                        .select(
                          'SELECT profile_fingerprint FROM download_records',
                        )
                        .first
                        .values
                        .single!
                    as String,
          );
        }
        index.execute(
          'UPDATE download_records SET relative_path = ?, format = ?, '
          "file_size = ? WHERE song_id = 'song-$i'",
          [name, format, format == 'flac' ? await file.length() + lost : 4],
        );
        await (database.update(
          database.cachedTracksTable,
        )..where((track) => track.songId.equals('song-$i'))).write(
          CachedTracksTableCompanion(
            filePath: Value(file.path),
            format: Value(format),
            fileSize: const Value(5000),
          ),
        );
      }

      await replace(1, 'Song 1.mp3', List.filled(9, 1));
      final flac = [
        ...'fLaC'.codeUnits,
        ...[0, 0, 0, 0],
        // An empty comment block, then the audio.
        ...[0x84, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0],
        ...[0xff, 0xf8, ...List.filled(8000, 0)],
      ];
      await replace(2, 'Song 2.flac', flac);
      await replace(0, 'Song 0.flac', flac, lost: 1000);
      final away = (await database.cacheDao.getCachedTrack('song-0'))!.filePath;
      index.close();
      final moved = await drive.rename(p.join(supportDir.path, 'moved'));

      expect(await importTwice(moved), [2, 0]);
      for (final (i, path) in [
        (1, p.join(moved.path, 'Song 1.mp3')),
        (2, p.join(moved.path, 'Song 2.flac')),
        (0, away),
      ]) {
        expect(
          (await database.cacheDao.getCachedTrack('song-$i'))!.filePath,
          path,
        );
      }
    });

    test('a lost index is rewritten with the sizes on disk', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      final index = p.join(drive.path, permanentDownloadManifestFileName);
      await File(index).delete();
      // A song kept from the player cache is tagged after its size is noted.
      await (database.update(database.cachedTracksTable))
          .write(const CachedTracksTableCompanion(fileSize: Value(2)));

      final service = serviceFor(() => drive);
      await service.start();
      await service.processQueuedDownloads();

      final written = sqlite3.open(index);
      addTearDown(written.close);
      final entries = await database.cacheDao.getPermanentEntries();
      expect(
        written
            .select('SELECT file_size FROM download_records')
            .map((row) => row['file_size']),
        unorderedEquals([
          for (final entry in entries) File(entry.filePath).lengthSync(),
        ]),
      );
    });

    test('downloads kept from another folder are left alone', () async {
      final first = await folder('first');
      await downloadThree(first);
      await first.rename('${first.path}_away');
      final second = await folder('second');

      final service = serviceFor(() => second);
      await service.start();
      await service.processQueuedDownloads();

      expect(server.requests, isEmpty);
      expect(await rows(), 3);
      expect(await queue(), isEmpty);

      // The first folder comes back: its files stay where the user has them.
      await service.stop();
      await Directory('${first.path}_away').rename(first.path);
      final again = serviceFor(() => second);
      await again.start();
      await again.processQueuedDownloads();
      for (final entry in await database.cacheDao.getPermanentEntries()) {
        expect(p.isWithin(first.path, entry.filePath), isTrue);
        expect(File(entry.filePath).existsSync(), isTrue);
      }
    });

    test('neither a rescan nor choosing the empty mount point again gives up '
        'its downloads', () async {
      final drive = await folder('nas');
      await downloadThree(drive);
      await drive.rename('${drive.path}_away');
      await drive.create();
      final service = serviceFor(() => drive);
      await service.start();
      final missing = throwsA(
        isA<DownloadFolderUnavailableException>().having(
          (error) => error.problem,
          'problem',
          DownloadFolderProblem.missing,
        ),
      );

      await expectLater(
        service.previewCustomDownloadFolder(drive.path),
        missing,
      );
      await expectLater(
        service.configureCustomDownloadFolder(enabled: true, path: drive.path),
        missing,
      );
      await service.processQueuedDownloads();

      expect(drive.listSync(), isEmpty);
      expect(service.folderProblem, DownloadFolderProblem.missing);
      expect(server.requests, isEmpty);
      expect(await rows(), 3);
    });

    test('an index left on the mount point proves nothing', () async {
      final drive = await folder('nas');
      await downloadThree(drive);
      await drive.rename('${drive.path}_away');
      await drive.create();
      // What a rescan by an older version left behind.
      sqlite3.open(p.join(drive.path, permanentDownloadManifestFileName))
        ..execute(indexTable)
        ..close();

      final service = serviceFor(() => drive);
      await service.start();
      await service.processQueuedDownloads();

      expect(service.folderProblem, DownloadFolderProblem.missing);
      expect(server.requests, isEmpty);
      expect(await rows(), 3);
    });

    test('a file its folder index does not list is not forgotten', () async {
      final drive = await folder('nas');
      await downloadThree(drive);
      final kept = (await database.cacheDao.getPermanentEntries()).first;
      await drive.rename('${drive.path}_away');
      // An older version downloaded one song again onto the mount point.
      final stray = await File(kept.filePath).create(recursive: true);
      await stray.writeAsBytes([1, 2, 3, 4]);
      sqlite3.open(p.join(drive.path, permanentDownloadManifestFileName))
        ..execute(indexTable)
        ..execute('INSERT INTO download_records VALUES (?, ?, ?, 4, ?, 0)', [
          p.relative(stray.path, from: drive.path),
          kept.songId,
          '',
          'mp3',
        ])
        ..close();

      final service = serviceFor(() => drive);
      await service.start();
      await service.processQueuedDownloads();

      expect(server.requests, isEmpty);
      expect(await rows(), 3);
    });

    for (final leavesMountPoint in [false, true]) {
      test('a drive that goes away during the startup scan loses nothing: '
          'mount point stays=$leavesMountPoint', () async {
        final drive = await folder('usb');
        await downloadThree(drive);
        var checks = 0;
        final service = buildService(
          customEnabled: () => true,
          customPath: () => drive.path,
          validateCustomRoot: (_) async {
            if (++checks != 2) return;
            // Right after the check before the scan has passed.
            await drive.rename('${drive.path}_away');
            if (leavesMountPoint) await drive.create();
          },
        );
        await service.start();
        await service.processQueuedDownloads();

        expect(service.folderProblem, DownloadFolderProblem.missing);
        expect(server.requests, isEmpty);
        expect(await rows(), 3);

        if (leavesMountPoint) await drive.delete();
        await Directory('${drive.path}_away').rename(drive.path);
        await service.processQueuedDownloads();
        expect(service.folderProblem, isNull);
        expect(server.requests, isEmpty);
        expect(await rows(), 3);
      });
    }

    test('a drive that is back before the scan ends loses nothing', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      var checks = 0;
      final service = buildService(
        customEnabled: () => true,
        customPath: () => drive.path,
        validateCustomRoot: (_) async {
          checks++;
          if (checks == 2) {
            await drive.rename('${drive.path}_away');
            await drive.create();
          } else if (checks == 3) {
            await drive.delete();
            await Directory('${drive.path}_away').rename(drive.path);
          }
        },
      );
      await service.start();
      await service.processQueuedDownloads();

      expect(checks, greaterThan(3));
      expect(service.folderProblem, isNull);
      expect(server.requests, isEmpty);
      expect(await rows(), 3);
    });

    test('a finished download is not fetched again when its drive goes away '
        'before it is recorded', () async {
      final drive = await folder('usb');
      await addSongs(1);
      final id = await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-0'),
          status: DownloadStatus.downloading,
          addedAt: DateTime(2026),
        ),
      );
      final finished = await File(p.join(drive.path, 'Artist', 'Song 0.mp3'))
          .create(recursive: true);
      await finished.writeAsBytes([1, 2, 3, 4]);
      await database.downloadQueueDao.writeFinishJournal(
        id,
        jsonEncode({
          'phase': 'published',
          'publicationLocator': finished.path,
          'path': finished.path,
          'size': 4,
          'sha256': sha256.convert([1, 2, 3, 4]).toString(),
          'format': 'mp3',
        }),
      );
      server.releaseAll();
      var checks = 0;
      final service = buildService(
        customEnabled: () => true,
        customPath: () => drive.path,
        validateCustomRoot: (_) async {
          if (++checks == 2) await drive.rename('${drive.path}_away');
        },
      );
      await service.start();
      expect(service.folderProblem, DownloadFolderProblem.missing);

      await Directory('${drive.path}_away').rename(drive.path);
      await service.processQueuedDownloads();

      expect(server.requests, isEmpty);
      expect(await rows(), 1);
      expect(await queue(), isEmpty);
    });

    test('files the index never listed are noticed once deleted', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      sqlite3.open(p.join(drive.path, permanentDownloadManifestFileName))
        ..execute('DELETE FROM download_records')
        ..close();
      final first = serviceFor(() => drive);
      await first.start();
      await first.stop();

      final gone = (await database.cacheDao.getPermanentEntries()).first;
      await File(gone.filePath).delete();
      final service = serviceFor(() => drive);
      await service.start();
      await service.processQueuedDownloads();

      expect(server.requests, hasLength(1));
      expect(File(gone.filePath).existsSync(), isTrue);
    });

    test('a song kept from the player cache is noticed once deleted', () async {
      final drive = await folder('usb');
      await addSongs(1);
      final cached = await File(p.join(supportDir.path, 'song-0.mp3'))
          .writeAsBytes([1, 2, 3, 4]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-0',
          filePath: cached.path,
          fileSize: 4,
          format: 'mp3',
          bitRate: const Value(1411),
          cacheType: CacheType.rolling,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      final first = serviceFor(() => drive);
      await first.start();
      expect(await first.promoteToPermanent('song-0'), isTrue);
      await first.stop();
      final track = (await database.cacheDao.getCachedTrack('song-0'))!;
      await File(track.filePath).delete();

      server.releaseAll();
      final service = serviceFor(() => drive);
      await service.start();
      await service.processQueuedDownloads();
      expect(server.requests, hasLength(1));
    });

    test('a deleted file of a song the server no longer has goes with its '
        'song', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      await (database.update(database.songsTable)
            ..where((song) => song.id.equals('song-0')))
          .write(SongsTableCompanion(serverDeletedAt: Value(DateTime(2026))));
      final track = (await database.cacheDao.getCachedTrack('song-0'))!;
      await File(track.filePath).delete();

      await serviceFor(() => drive).start();

      expect(await database.libraryDao.getSongById('song-0'), isNull);
      expect(await rows(), 2);
    });

    test(
      'files of an earlier folder stay there when another is chosen',
      () async {
        final first = await folder('first');
        await downloadThree(first);
        final third = await folder('third');
        final second = await folder('second');
        final service = serviceFor(() => second);
        await service.start();

        await service.configureCustomDownloadFolder(
          enabled: true,
          path: third.path,
        );

        final entries = await database.cacheDao.getPermanentEntries();
        expect(entries, hasLength(3));
        for (final entry in entries) {
          expect(p.isWithin(first.path, entry.filePath), isTrue);
          expect(File(entry.filePath).existsSync(), isTrue);
        }
      },
    );

    test('Download fetches a song again when its old folder is gone, and an '
        'automatic download does not', () async {
      final first = await folder('first');
      await downloadThree(first);
      await first.delete(recursive: true);
      final second = await folder('second');
      final service = serviceFor(() => second);
      await service.start();

      expect(await service.enqueueSongs(['song-0'], skipDownloaded: true), 0);
      expect(await service.enqueueSongs(['song-0']), 1);
      await service.enqueueSong('song-1');
      await service.processQueuedDownloads();

      expect(server.requests, hasLength(2));
      for (final id in ['song-0', 'song-1']) {
        final track = await database.cacheDao.getCachedTrack(id);
        expect(p.isWithin(second.path, track!.filePath), isTrue);
      }
    });

    test('Download queues nothing while the folder is away', () async {
      final drive = await folder('usb');
      await downloadThree(drive);
      await drive.rename('${drive.path}_away');
      final service = serviceFor(() => drive);
      await service.start();

      expect(await service.enqueueSongs(['song-0']), 0);
      await service.enqueueSong('song-1');
      expect(await queue(), isEmpty);
    });

    for (final leavesMountPoint in [true, false])
      test(
        'removing downloads keeps those that are away, and drops those of a '
        'folder no longer in use: mount point stays=$leavesMountPoint',
        () async {
          final drive = await folder('usb');
          await downloadThree(drive);
          final app = await File(p.join(appRoot().path, 'app.mp3'))
              .create(recursive: true);
          await database.cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: 'song-app',
              filePath: app.path,
              fileSize: 1,
              format: 'mp3',
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime(2026),
            ),
          );
          await drive.rename('${drive.path}_away');
          if (leavesMountPoint) await drive.create();
          final service = serviceFor(() => drive);
          await service.start();

          final asked = await service.ownDownloads([
            'song-0',
            'song-1',
            'song-2',
          ]);
          await expectLater(
            service.removeDownloadedTracks([
              'song-0',
              'song-app',
              'song-1',
            ], confirmed: asked),
            throwsA(isA<DownloadFolderUnavailableException>()),
          );
          expect(app.existsSync(), isFalse);
          expect(await rows(), 3);

          final other = await folder('other');
          await serviceFor(() => other).removeDownloadedTracks([
            'song-0',
            'song-1',
            'song-2',
          ], confirmed: asked);
          expect(await rows(), 0);
        },
      );

    for (final inFolder in [true, false]) {
      test('a queued download of a song whose file is not there keeps the '
          'record only in a user folder: $inFolder', () async {
        final drive = await folder('usb');
        final other = await folder('other');
        await addSongs(1);
        final path = p.join(inFolder ? other.path : appRoot().path, 'gone.mp3');
        final service = serviceFor(() => drive);
        await service.start();
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-0',
            filePath: path,
            fileSize: 1,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        );
        server.failStatus = 404;
        server.releaseAll();
        await service.enqueueSong('song-0');
        await service.processQueuedDownloads();
        expect(await rows(), inFolder ? 1 : 0);
      });
    }
  }, skip: !sqliteAvailable);

  group('an Android download folder', () {
    const card = 'content://fixture/tree/1234-5678%3A';
    const other = 'content://fixture/tree/primary%3AMusic';
    late Set<String> documents;
    late Set<String> away;
    late int indexed;
    late int size;
    // Runs before each native call.
    void Function(String method)? onCall;

    String document(String tree, int i) => '$tree/document/song-$i';

    setUp(() async {
      documents = {for (var i = 0; i < 3; i++) document(card, i)};
      away = {};
      indexed = 0;
      size = 4;
      onCall = null;
      bool there(String uri) => !away.any((tree) => uri.startsWith(tree));
      Future<Object?> native(MethodCall call) async {
        onCall?.call(call.method);
        final arguments = call.arguments as Map?;
        if (arguments?['treeUri'] case final String tree when !there(tree)) {
          throw PlatformException(code: 'SAF_STORAGE_ERROR');
        }
        return switch (call.method) {
          'validateWritableTree' => {
            'uri': arguments!['treeUri'],
            'canRead': true,
            'canWrite': true,
            'canReplace': true,
          },
          'exists' =>
            there(arguments!['uri'] as String) &&
                documents.contains(arguments['uri']),
          'delete' => documents.remove(arguments!['uri']),
          'isDescendant' => false,
          'listRecursively' => [
            for (var i = 0; i < 3; i++)
              if (documents.contains(document('${arguments!['treeUri']}', i)))
                {
                  'uri': document('${arguments['treeUri']}', i),
                  'relativePath': 'Artist/Song $i.mp3',
                  'displayName': 'Song $i.mp3',
                  'size': size,
                },
          ],
          'writeFromFile' => () {
            final index = sqlite3.open(arguments!['sourcePath'] as String);
            indexed = index.select('SELECT * FROM download_records').length;
            index.close();
            return '${arguments['treeUri']}/document/index';
          }(),
          _ => null,
        };
      }

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final name in ['storage', 'playback']) {
        final channel = MethodChannel('com.navis.app/permanent_download_$name');
        messenger.setMockMethodCallHandler(channel, native);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      online = false;
      await addSongs(3);
      for (var i = 0; i < 3; i++) {
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-$i',
            filePath: document(card, i),
            storageKind: const Value('androidSaf'),
            fileSize: 4,
            format: 'mp3',
            bitRate: const Value(1411),
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        );
      }
    });

    DownloadService serviceFor(String tree) => buildService(
      isAndroid: true,
      customEnabled: () => true,
      customPath: () => tree,
    );
    Future<int> rows() async =>
        (await database.cacheDao.getPermanentEntries()).length;

    test('notices a really deleted file, also on a whole card', () async {
      documents.remove(document(card, 1));
      await serviceFor(card).start();
      expect((await queue()).single.songId, 'song-1');
      expect(await rows(), 2);
    });

    test('forgets nothing when the card is pulled during the scan', () async {
      onCall = (method) {
        if (method == 'exists') away = {card};
      };
      final service = serviceFor(card);
      await service.start();
      expect(service.folderProblem, isNotNull);
      expect(await queue(), isEmpty);
      expect(await rows(), 3);
    });

    test(
      'forgets nothing when the card is back before the scan ends',
      () async {
        var dropped = false;
        onCall = (method) {
          if (method == 'exists' && !dropped) {
            dropped = true;
            away = {card};
          } else if (method == 'validateWritableTree') {
            away = {};
          }
        };
        await serviceFor(card).start();
        expect(dropped, isTrue);
        expect(await queue(), isEmpty);
        expect(await rows(), 3);
      },
    );

    test('starts when Android cannot tell where a document belongs', () async {
      onCall = (method) {
        if (method == 'isDescendant') {
          throw PlatformException(code: 'SAF_STORAGE_ERROR');
        }
      };
      final service = serviceFor(other);
      await service.start();
      expect(await rows(), 3);
      expect(await queue(), isEmpty);
    });

    for (final cardAway in [true, false]) {
      test('choosing another folder forgets only files that are there: '
          'card away=$cardAway', () async {
        if (cardAway) away = {card};
        final service = serviceFor(card);
        await service.start();
        await service.configureCustomDownloadFolder(enabled: true, path: other);
        expect(await rows(), cardAway ? 3 : 0);
        expect(documents, hasLength(3));
      });
    }

    for (final cardAway in [true, false]) {
      test('copies in another tree take over only from a card that is away: '
          'away=$cardAway', () async {
        documents.addAll([for (var i = 0; i < 3; i++) document(other, i)]);
        if (cardAway) away = {card};
        final service = serviceFor(other);
        await service.start();

        final result = await service.importCustomDownloadFolder(
          await service.previewCustomDownloadFolder(other),
        );

        expect(result.importedCount, cardAway ? 3 : 0);
        for (final entry in await database.cacheDao.getPermanentEntries()) {
          expect(
            entry.filePath,
            startsWith(cardAway ? '$other/document/' : '$card/document/'),
          );
          expect(entry.storageKind, 'androidSaf');
          expect(entry.bitRate, 1411);
        }
        expect(documents, hasLength(6));
        expect(indexed, 3);
      });
    }

    test(
      'an empty document does not take over from a card that is away',
      () async {
        documents.addAll([for (var i = 0; i < 3; i++) document(other, i)]);
        away = {card};
        size = 0;
        final service = serviceFor(other);
        await service.start();

        for (var i = 0; i < 2; i++) {
          final result = await service.importCustomDownloadFolder(
            await service.previewCustomDownloadFolder(other),
          );
          expect(result.importedCount, 0);
        }
        for (final entry in await database.cacheDao.getPermanentEntries()) {
          expect(entry.filePath, startsWith('$card/document/'));
        }
        expect(indexed, 0);
      },
    );

    test('a document that is already gone can be removed', () async {
      final service = serviceFor(card);
      await service.start();
      documents.remove(document(card, 1));
      await service.removeDownloadedTracks([
        'song-0',
        'song-1',
        'song-2',
      ], confirmed: await service.ownDownloads(['song-0', 'song-1', 'song-2']));
      expect(await rows(), 0);
      expect(documents, isEmpty);
    });
  }, skip: !sqliteAvailable);

  test('an automatic download never replaces a downloaded song', () async {
    server.releaseAll();
    await addSongs(2, suffix: 'flac');
    server.contentType = 'audio/flac';
    final service = buildService();
    await service.start();
    await service.enqueueSongs(['song-0']);
    await service.processQueuedDownloads();
    server.requests.clear();

    final queued = await service.enqueueSongs(
      ['song-0', 'song-1'],
      quality: '192',
      format: 'opus',
      skipDownloaded: true,
    );

    expect(queued, 1);
    expect(
      (await queue()).map((item) => item.songId),
      isNot(contains('song-0')),
    );
    final cached = await database.cacheDao.getCachedTrack('song-0');
    expect(cached!.format, 'flac');
  });

  group('changing the quality of a download', () {
    const original = DownloadQualityChoice();
    const low = DownloadQualityChoice(quality: '128', format: 'mp3');

    Future<CachedTracksTableData> cached() async =>
        (await database.cacheDao.getCachedTrack('song-0'))!;

    Future<DownloadService> downloaded() async {
      server.releaseAll();
      await addSongs(1);
      final service = buildService();
      await service.start();
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();
      server.requests.clear();
      return service;
    }

    test('keeps the old file until the new one is recorded', () async {
      final service = await downloaded();
      final old = await cached();
      online = false;

      expect(
        await service.changeDownloadQuality('song-0', from: original, to: low),
        isTrue,
      );
      await service.processQueuedDownloads();

      expect(File(old.filePath).existsSync(), isTrue);
      expect((await cached()).filePath, old.filePath);

      online = true;
      await service.processQueuedDownloads();

      // mp3 1411 satisfies a 128 request, and is still fetched again.
      expect(server.requests, hasLength(1));
      final replaced = await cached();
      expect(replaced.bitRate, 128);
      expect(File(replaced.filePath).existsSync(), isTrue);
      expect(File(old.filePath).existsSync(), isFalse);
      expect(await queue(), isEmpty);
    });

    test(
      'a file the player queue may hold goes once the song leaves it',
      () async {
        final service = await downloaded();
        final old = await cached();
        service.retainForPlayback(['song-0']);

        await service.changeDownloadQuality('song-0', from: original, to: low);
        await service.processQueuedDownloads();

        expect((await cached()).bitRate, 128);
        expect(File(old.filePath).existsSync(), isTrue);

        service.retainForPlayback(const []);
        await waitUntil(() => !File(old.filePath).existsSync());
        expect(File((await cached()).filePath).existsSync(), isTrue);
      },
    );

    test('a failed or cancelled change loses nothing', () async {
      final service = await downloaded();
      final old = await cached();
      server.failStatus = 404;
      await service.changeDownloadQuality('song-0', from: original, to: low);
      await service.processQueuedDownloads();

      expect((await queue()).single.status, DownloadStatus.failed);
      expect(File(old.filePath).existsSync(), isTrue);
      await service.cancelQueueItem((await queue()).single.id);
      expect((await cached()).filePath, old.filePath);
    });

    test('an answer far too small for the song does not replace it', () async {
      final service = await downloaded();
      final old = await cached();
      await database
          .update(database.songsTable)
          .write(const SongsTableCompanion(duration: Value(200)));
      await service.changeDownloadQuality('song-0', from: original, to: low);
      await service.processQueuedDownloads();

      expect(server.requests, isNotEmpty);
      expect((await cached()).filePath, old.filePath);
      expect(File(old.filePath).existsSync(), isTrue);
      expect(await queue(), hasLength(1));

      // A tenth of 200 s at 128 kbit/s is 320 kB.
      server.bytes = List.filled(400000, 1);
      await service.cancelQueueItem((await queue()).single.id);
      await service.changeDownloadQuality('song-0', from: original, to: low);
      await service.processQueuedDownloads();
      expect((await cached()).bitRate, 128);
    });

    for (final linked in [false, if (!Platform.isWindows) true])
      test('a new file that takes the old name is not deleted: '
          'recorded through a link=$linked', () async {
        final service = await downloaded();
        final old = await cached();
        await File(old.filePath).delete();
        if (linked) {
          final audio = p.join(supportDir.path, 'audio');
          final link = await Link(p.join(supportDir.path, 'link'))
              .create(audio);
          await database
              .update(database.cachedTracksTable)
              .write(
                CachedTracksTableCompanion(
                  filePath: Value(old.filePath.replaceFirst(audio, link.path)),
                ),
              );
        }
        // Spelled through a link it is not provably app storage.
        await service.changeDownloadQuality(
          'song-0',
          from: original,
          to: low,
          confirmed: {'song-0': (await cached()).filePath},
        );
        await service.processQueuedDownloads();

        expect((await cached()).filePath, old.filePath);
        expect((await cached()).bitRate, 128);
        expect(File(old.filePath).existsSync(), isTrue);
      });

    test('picking the stored quality again drops a waiting change', () async {
      final service = await downloaded();
      online = false;
      await service.changeDownloadQuality('song-0', from: original, to: low);

      expect(
        await service.changeDownloadQuality(
          'song-0',
          from: original,
          to: original,
        ),
        isFalse,
      );

      expect(await queue(), isEmpty);
      expect(File((await cached()).filePath).existsSync(), isTrue);
    });

    test('removing the download drops a waiting change', () async {
      final service = await downloaded();
      online = false;
      await service.changeDownloadQuality('song-0', from: original, to: low);

      await service.removeDownloadedTracks(['song-0']);

      expect(await queue(), isEmpty);
    });

    test(
      'an old file that cannot be deleted does not fail the new one',
      () async {
        final service = await downloaded();
        final locked = await Directory(p.join(supportDir.path, 'locked'))
            .create();
        final held = await File(p.join(locked.path, 'old.mp3'))
            .writeAsBytes([1]);
        await (database.update(database.cachedTracksTable))
            .write(CachedTracksTableCompanion(filePath: Value(held.path)));
        await Process.run('chmod', ['500', locked.path]);
        addTearDown(() => Process.run('chmod', ['700', locked.path]));

        await service.changeDownloadQuality(
          'song-0',
          from: original,
          to: low,
          confirmed: {'song-0': held.path},
        );
        await service.processQueuedDownloads();

        expect(held.existsSync(), isTrue);
        expect((await cached()).bitRate, 128);
        expect(File((await cached()).filePath).existsSync(), isTrue);
        expect(await queue(), isEmpty);
      },
      skip: Platform.isWindows,
    );

    test(
      'an Android folder keeps the old document and takes a second name',
      () async {
        const tree = 'content://fixture/tree/root';
        const channel = MethodChannel(
          'com.navis.app/permanent_download_storage',
        );
        final documents = <String>{};
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          final arguments = call.arguments as Map?;
          final path = arguments?['relativePath'] as String?;
          final uri = 'content://fixture/document/$path';
          switch (call.method) {
            case 'validateWritableTree':
              return {
                'uri': tree,
                'canRead': true,
                'canWrite': true,
                'canReplace': true,
              };
            case 'findDocument':
              return documents.contains(uri) ? uri : null;
            case 'writeFromFile':
              documents.add(uri);
              return uri;
            case 'exists':
              return documents.contains(arguments!['uri']);
            case 'delete':
              documents.remove(arguments!['uri']);
              return null;
            default:
              return null;
          }
        });
        const playback = MethodChannel(
          'com.navis.app/permanent_download_playback',
        );
        messenger.setMockMethodCallHandler(
          playback,
          (call) async =>
              documents.contains((call.arguments as Map)['uri'] as String),
        );
        addTearDown(() {
          messenger.setMockMethodCallHandler(channel, null);
          messenger.setMockMethodCallHandler(playback, null);
        });
        server.releaseAll();
        await addSongs(1);
        final service = buildService(
          isAndroid: true,
          customEnabled: () => true,
          customPath: () => tree,
          readFreeBytes: (_) async => 1024 * 1024 * 1024,
        );
        await service.start();
        await service.enqueueSong('song-0');
        await service.processQueuedDownloads();
        final old = (await cached()).filePath;

        expect(
          await service.changeDownloadQuality(
            'song-0',
            from: original,
            to: low,
          ),
          isNull,
        );
        await service.changeDownloadQuality(
          'song-0',
          from: original,
          to: low,
          confirmed: await service.ownDownloads(['song-0']),
        );
        await service.processQueuedDownloads();

        final replaced = (await cached()).filePath;
        expect(replaced, isNot(old));
        expect(replaced, contains('-2].mp3'));
        expect(documents, contains(replaced));
        expect(documents, isNot(contains(old)));
        expect(await queue(), isEmpty);

        // Deleted by hand: the next one gets the first name, twice.
        for (final (from, to) in [(low, original), (original, low)]) {
          documents.clear();
          await service.changeDownloadQuality(
            'song-0',
            from: from,
            to: to,
            confirmed: await service.ownDownloads(['song-0']),
          );
          await service.processQueuedDownloads();
          expect((await cached()).filePath, old);
          expect(documents, contains(old));
        }
      },
    );
  }, skip: !sqliteAvailable);

  group('owning server', () {
    // Songs and covers of a server that is not connected.
    final foreign = <String>{};
    setUp(foreign.clear);
    // Gives in after many asks, so a row picked again and again ends in a
    // request and fails its test instead of looping.
    var refused = 0;
    setUp(() => refused = 0);
    SubsonicApiClient? owned(String id) =>
        foreign.contains(id) && ++refused < 50 ? null : api;

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 100));

    Future<int> enqueueRow(String songId, {String? journal}) async {
      final id = await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: Value(songId),
          status: DownloadStatus.queued,
          addedAt: DateTime(2026),
        ),
      );
      if (journal != null) {
        await database.downloadQueueDao.writeFinishJournal(id, journal);
      }
      return id;
    }

    test('an unowned song waits untouched while the next downloads', () async {
      foreign.add('song-0');
      server.releaseAll();
      await addSongs(2);
      await enqueueRow('song-0');
      await enqueueRow('song-1');
      final service = buildService(sourceFor: owned);
      final notices = <DownloadNotice>[];
      final subscription = service.downloadNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      await service.processQueuedDownloads();
      await settle();

      expect(server.requests.map(server.songOf), ['song-1']);
      final waiting = (await queue()).single;
      expect(waiting.songId, 'song-0');
      expect(waiting.status, DownloadStatus.queued);
      expect(waiting.retryCount, 0);
      expect(waiting.failureReason, isNull);
      // It does not keep the finished batch from being said.
      expect(notices, hasLength(1));

      foreign.clear();
      await service.processQueuedDownloads();
      expect(server.requests.map(server.songOf), ['song-1', 'song-0']);
      expect(await queue(), isEmpty);
    }, skip: !sqliteAvailable);

    test('an unowned song keeps no refusal hold alive', () async {
      foreign.add('song-3');
      server.statusFor = (_) => 403;
      server.releaseAll();
      await addSongs(4);
      for (var i = 0; i < 4; i++) {
        await enqueueRow('song-$i');
      }
      final service = buildService(sourceFor: owned);
      await service.setMaxConcurrentDownloads(1);
      await service.processQueuedDownloads();
      await settle();

      expect(server.requests, hasLength(3));
      expect(service.folderProblem, isNull);
      final waiting = (await queue()).singleWhere((i) => i.songId == 'song-3');
      expect(waiting.status, DownloadStatus.queued);
      expect(waiting.failureReason, isNull);
    }, skip: !sqliteAvailable);

    test('a journaled row of an unowned song still finishes', () async {
      foreign.add('song-0');
      await addSongs(1);
      final file = File(p.join(supportDir.path, 'kept.mp3'))
        ..writeAsBytesSync([1, 2, 3, 4]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-0',
          filePath: file.path,
          fileSize: 4,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      await enqueueRow('song-0', journal: jsonEncode({'phase': 'conflict'}));
      await buildService(sourceFor: owned).processQueuedDownloads();

      expect(await queue(), isEmpty);
      expect(server.requests, isEmpty);
    }, skip: !sqliteAvailable);

    test('a journaled row that needs the server waits for it', () async {
      foreign.add('song-0');
      server.releaseAll();
      await addSongs(1);
      await enqueueRow('song-0', journal: jsonEncode({'phase': 'conflict'}));
      final service = buildService(sourceFor: owned);
      // Returns: the row is not picked again and again.
      await service.processQueuedDownloads().timeout(
        const Duration(seconds: 2),
      );

      expect(server.requests, isEmpty);
      final waiting = (await queue()).single;
      expect(waiting.status, DownloadStatus.queued);
      expect(waiting.failureReason, isNull);
    }, skip: !sqliteAvailable);

    test('an owner gone after the pick leaves the song queued', () async {
      var asked = 0;
      await addSongs(1);
      await enqueueRow('song-0');
      // Asked by the "anything left?" check and by the pick, then gone.
      final service = buildService(
        sourceFor: (id) => ++asked <= 2 ? api : null,
      );
      await service.processQueuedDownloads();
      await settle();

      expect(asked, greaterThan(2));
      expect(server.requests, isEmpty);
      final waiting = (await queue()).single;
      expect(waiting.status, DownloadStatus.queued);
      expect(waiting.retryCount, 0);
      expect(waiting.failureReason, isNull);
    }, skip: !sqliteAvailable);

    test('a suffixed id is asked raw and stored in full', () async {
      server.releaseAll();
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: '12~key',
          title: 'Keyed',
          suffix: const Value('mp3'),
          coverArt: const Value('al-1~key'),
        ),
      ]);
      await enqueueRow('12~key');
      final covers = _MockCacheManager();
      final urls = <String>[];
      when(() => covers.downloadFile(any(), key: any(named: 'key')))
          .thenAnswer((call) async {
            urls.add(call.positionalArguments.first as String);
            throw StateError('no cover art in this test');
          });
      api = loopbackClient(idKey: 'key');
      await buildService(
        covers: covers,
        sourceFor: (id) => sourceOf(id, api: api),
      ).processQueuedDownloads();

      expect(server.requests.map(server.songOf), ['12']);
      await waitUntil(() => urls.isNotEmpty);
      expect(Uri.parse(urls.single).queryParameters['id'], 'al-1');
      expect(await database.cacheDao.getCachedTrack('12~key'), isNotNull);
      expect(await database.cacheDao.getCachedTrack('12'), isNull);
    }, skip: !sqliteAvailable);

    test('cover and lyrics come from the client after the transfer', () async {
      final later = _MockApi();
      when(
        () => later.getCoverArtUrl(
          id: any(named: 'id'),
          size: any(named: 'size'),
        ),
      ).thenReturn(Uri.parse('https://later.example.com/cover'));
      when(() => later.getLyricsBySongId(any()))
          .thenAnswer((_) async => const LyricsList(value: 'words'));
      var current = api;
      final latest = _MockApi();
      final covers = _MockCacheManager();
      when(() => covers.downloadFile(any(), key: any(named: 'key')))
          .thenAnswer((_) async {
            // After the lyrics were asked for.
            await Future<void>.delayed(const Duration(milliseconds: 20));
            current = latest;
            throw StateError('no cover art in this test');
          });
      final artwork = _RecordingArtworkStore(supportDir);
      await addSongs(1);
      await enqueueRow('song-0');
      final service = buildService(
        covers: covers,
        artworkStore: artwork,
        sourceFor: (id) => current,
      );
      final run = service.processQueuedDownloads();
      await waitUntil(() => server.requests.isNotEmpty);
      current = later;
      server.releaseAll();
      await run;
      await waitUntil(() => artwork.apis.isNotEmpty);
      await settle();

      expect(server.requests.single.host, '127.0.0.1');
      expect(artwork.apis, [latest]);
      verify(() => later.getLyricsBySongId('song-0')).called(1);
    }, skip: !sqliteAvailable);

    test('a cover without an owner is not fetched', () async {
      foreign.add('cover-0');
      server.releaseAll();
      final artwork = _RecordingArtworkStore(supportDir);
      await addSongs(1);
      await enqueueRow('song-0');
      final covers = _MockCacheManager();
      await buildService(
        covers: covers,
        artworkStore: artwork,
        sourceFor: owned,
      ).processQueuedDownloads();
      await settle();

      expect(await queue(), isEmpty);
      expect(artwork.apis, isEmpty);
      verifyNever(() => covers.downloadFile(any(), key: any(named: 'key')));
    }, skip: !sqliteAvailable);

    test('nothing is asked for a cover once the service is gone', () async {
      final filling = Completer<void>();
      final filled = Completer<void>();
      final covers = _MockCacheManager();
      when(() => covers.downloadFile(any(), key: any(named: 'key')))
          .thenAnswer((_) async {
            filling.complete();
            await filled.future;
            throw StateError('no cover art in this test');
          });
      var gone = false;
      final asked = <String>[];
      final artwork = _RecordingArtworkStore(supportDir);
      server.releaseAll();
      await addSongs(1);
      await enqueueRow('song-0');
      final service = buildService(
        covers: covers,
        artworkStore: artwork,
        sourceFor: (id) {
          if (gone) asked.add(id);
          return api;
        },
      );
      await service.processQueuedDownloads();
      await filling.future;
      final disposing = service.dispose();
      gone = true;
      filled.complete();
      await disposing;
      await settle();

      expect(asked, isEmpty);
      expect(artwork.apis, isEmpty);
    }, skip: !sqliteAvailable);

    test('a waiting row keeps no full-disk hold alive', () async {
      foreign.add('song-0');
      server.releaseAll();
      var free = 0;
      await addSongs(3);
      await enqueueRow('song-0');
      final mine = await enqueueRow('song-1');
      final service = buildService(
        sourceFor: owned,
        readFreeBytes: (_) async => free,
      );
      await service.processQueuedDownloads();
      expect(service.folderProblem, DownloadFolderProblem.noSpace);

      await service.cancelQueueItem(mine);
      await service.processQueuedDownloads();
      await settle();
      expect(service.folderProblem, isNull);

      free = 1 << 30;
      await enqueueRow('song-2');
      await service.processQueuedDownloads();
      expect(server.requests.map(server.songOf), ['song-2']);
    }, skip: !sqliteAvailable);

    test('a waiting row does not have a full folder checked', () async {
      foreign.add('song-0');
      await addSongs(1);
      await enqueueRow('song-0');
      final custom = await Directory(p.join(supportDir.path, 'custom'))
          .create();
      var checks = 0;
      final service = buildService(
        sourceFor: owned,
        customEnabled: () => true,
        customPath: () => custom.path,
        validateCustomRoot: (_) async {
          checks++;
          throw const FileSystemException('full', '', OSError('full', 28));
        },
        folderRecheckInterval: const Duration(milliseconds: 20),
      );
      await service.processQueuedDownloads();
      await settle();
      final asked = checks;
      await settle();

      // The hold ends, and its recheck with it.
      expect(checks, asked);
      expect(service.folderProblem, isNull);
    }, skip: !sqliteAvailable);

    test('the batch is said when its last song loses its server', () async {
      server.statusFor = (song) => song == 'song-1' ? 500 : null;
      server.releaseAll();
      await addSongs(2);
      await enqueueRow('song-0');
      await enqueueRow('song-1');
      final service = buildService(sourceFor: owned);
      final notices = <DownloadNotice>[];
      final subscription = service.downloadNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      await service.processQueuedDownloads();
      await settle();
      expect((await queue()).single.retryCount, 1);
      expect(notices, isEmpty);

      foreign.add('song-1');
      await service.processQueuedDownloads();
      await service.processQueuedDownloads();
      await settle();
      expect(notices.map((notice) => notice.completed), [1]);
    }, skip: !sqliteAvailable);

    test('cancelling the last song in backoff says no batch', () async {
      server.statusFor = (song) => song == 'song-1' ? 500 : null;
      server.releaseAll();
      await addSongs(2);
      await enqueueRow('song-0');
      await enqueueRow('song-1');
      final service = buildService(sourceFor: owned);
      final notices = <DownloadNotice>[];
      final subscription = service.downloadNotices.listen(notices.add);
      addTearDown(subscription.cancel);
      await service.processQueuedDownloads();
      await settle();
      expect((await queue()).single.retryCount, 1);
      expect(notices, isEmpty);

      await service.cancelQueueItem((await queue()).single.id);
      await service.processQueuedDownloads();
      await settle();
      expect(await queue(), isEmpty);
      expect(notices, isEmpty);
    }, skip: !sqliteAvailable);

    test('no row is asked about once the service is gone', () async {
      late DownloadService service;
      var gone = false;
      var later = 0;
      await addSongs(3);
      for (var i = 0; i < 3; i++) {
        await enqueueRow('song-$i');
      }
      final disposed = Completer<void>();
      service = buildService(
        readFreeBytes: (_) async => 0,
        sourceFor: (id) {
          if (gone) {
            later++;
          } else if (service.folderProblem == DownloadFolderProblem.noSpace) {
            gone = true;
            disposed.complete(service.dispose());
          }
          return api;
        },
      );
      await service.processQueuedDownloads();
      await disposed.future;
      await settle();

      expect(later, 0);
    }, skip: !sqliteAvailable);

    test('a promotion that outlives the service asks no owner', () async {
      final measuring = Completer<void>();
      final measured = Completer<void>();
      final asked = <String>[];
      await addSongs(1);
      final file = File(p.join(supportDir.path, 'rolling.mp3'))
        ..writeAsBytesSync([1, 2, 3, 4]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-0',
          filePath: file.path,
          fileSize: 4,
          format: 'mp3',
          cacheType: CacheType.rolling,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      final service = buildService(
        readFreeBytes: (_) async {
          measuring.complete();
          await measured.future;
          return null;
        },
        sourceFor: (id) {
          asked.add(id);
          return api;
        },
      );
      final promotion = service.promoteToPermanent('song-0');
      await measuring.future;
      final disposing = service.dispose();
      measured.complete();
      expect(await promotion, isTrue);
      await disposing;

      expect(asked, isEmpty);
    }, skip: !sqliteAvailable);

    test('a row that found its owner again is not held back later', () async {
      var gone = false;
      var asked = 0;
      var leaveAfter = 2;
      var free = 0;
      await addSongs(1);
      final row = await enqueueRow('song-0');
      final service = buildService(
        readFreeBytes: (_) async => free,
        sourceFor: (id) => gone || ++asked > leaveAfter ? null : api,
      );
      // Gone after the pick.
      await service.processQueuedDownloads();
      await settle();
      expect(asked, greaterThan(leaveAfter));
      expect((await queue()).single.failureReason, isNull);

      // Back, with a full disk.
      leaveAfter = 1 << 30;
      await service.processQueuedDownloads();
      await settle();
      expect(service.folderProblem, DownloadFolderProblem.noSpace);

      final file = File(p.join(supportDir.path, 'kept.mp3'))
        ..writeAsBytesSync([1, 2, 3, 4]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-0',
          filePath: file.path,
          fileSize: 4,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime(2026),
        ),
      );
      await database.downloadQueueDao.writeFinishJournal(
        row,
        jsonEncode({'phase': 'conflict'}),
      );
      free = 1 << 30;
      gone = true;
      await service.processQueuedDownloads();
      await settle();

      expect(await queue(), isEmpty);
    }, skip: !sqliteAvailable);
  });

  group('a file that may be the person\'s own', () {
    const original = DownloadQualityChoice();
    const low = DownloadQualityChoice(quality: '128', format: 'mp3');
    const theirs = [9, 9, 9];
    String? chosen;

    Future<CachedTracksTableData?> row() =>
        database.cacheDao.getCachedTrack('song-0');

    Future<Directory> folder(String name) async {
      final directory = await Directory.systemTemp.createTemp('navis_$name');
      addTearDown(() async {
        if (directory.existsSync()) await directory.delete(recursive: true);
      });
      return directory;
    }

    DownloadService serviceFor({bool? isIOS}) => buildService(
      customEnabled: () => chosen != null,
      customPath: () => chosen,
      isIOS: isIOS,
    );

    /// One downloaded song whose file then holds [theirs].
    Future<(DownloadService, File)> downloaded(
      String? into, {
      bool? isIOS,
    }) async {
      chosen = into;
      server.releaseAll();
      await addSongs(1);
      final service = serviceFor(isIOS: isIOS);
      await service.start();
      await service.enqueueSong('song-0');
      await service.processQueuedDownloads();
      final file = File((await row())!.filePath);
      await file.writeAsBytes(theirs);
      return (service, file);
    }

    Future<void> record(String songId, String path) =>
        database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: songId,
            filePath: path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        );

    Directory appRoot() =>
        Directory(p.join(supportDir.path, 'audio', 'permanent'));

    Future<File> appDownload(String songId) async {
      final file = File(p.join(appRoot().path, '$songId.mp3'));
      await file.create(recursive: true);
      await file.writeAsBytes(theirs);
      await record(songId, file.path);
      return file;
    }

    Future<bool?> change(
      DownloadService service, {
      Map<String, String> confirmed = const <String, String>{},
    }) => service.changeDownloadQuality(
      'song-0',
      from: original,
      to: low,
      confirmed: confirmed,
    );

    test('a chosen folder that hangs costs one wait per action', () async {
      await addSongs(20);
      for (var i = 0; i < 20; i++) {
        await appDownload('song-$i');
      }
      final ids = [for (var i = 0; i < 20; i++) 'song-$i'];
      chosen = p.join(supportDir.path, 'hung');
      final service = serviceFor();
      await IOOverrides.runZoned(
        () async {
          const limit = Duration(seconds: 9);
          final own = await service.ownDownloads(ids).timeout(limit);
          expect(own, hasLength(20));
          expect(await service.removeDownloadedTracks(ids).timeout(limit), 20);
        },
        createDirectory: (path) => path == chosen
            ? _HungDirectory()
            : Zone.root.run(() => Directory(path)),
      );
    }, skip: !sqliteAvailable);

    test('a file that cannot be deleted stays a download', () async {
      final file = await appDownload('song-0');
      // No write permission on the folder, so the delete fails.
      Process.runSync('chmod', ['555', file.parent.path]);
      addTearDown(() => Process.runSync('chmod', ['755', file.parent.path]));

      await expectLater(
        serviceFor().removeDownloadedTracks(['song-0']),
        throwsA(isA<FileSystemException>()),
      );

      expect(file.existsSync(), isTrue);
      expect((await row())?.filePath, file.path);
    }, skip: !sqliteAvailable || Platform.isWindows);

    test('is only removed once confirmed with its path', () async {
      final (service, file) = await downloaded((await folder('mine')).path);
      expect(await service.ownDownloads(['song-0', 'unknown']), {
        'song-0': file.path,
      });

      expect(await service.removeDownloadedTracks(['song-0']), 1);
      expect(
        await service.removeDownloadedTracks(
          ['song-0'],
          confirmed: {'song-0': '${file.path}.other'},
        ),
        1,
      );
      expect(file.readAsBytesSync(), theirs);
      expect((await row())!.filePath, file.path);

      expect(
        await service.removeDownloadedTracks(
          ['song-0'],
          confirmed: {'song-0': file.path},
        ),
        0,
      );
      expect(file.existsSync(), isFalse);
      expect(await row(), isNull);
    });

    test('stays in a mixed batch while the others go', () async {
      final (service, file) = await downloaded((await folder('mine')).path);
      final app = await appDownload('song-app');

      expect(await service.removeDownloadedTracks(['song-0', 'song-app']), 1);
      expect(file.existsSync(), isTrue);
      expect(app.existsSync(), isFalse);
      expect(await database.cacheDao.getCachedTrack('song-app'), isNull);
    });

    test('a kept download keeps its waiting quality change', () async {
      final (service, file) = await downloaded((await folder('mine')).path);
      online = false;
      await change(service, confirmed: {'song-0': file.path});

      await service.removeDownloadedTracks(['song-0']);
      expect(await queue(), hasLength(1));
    });

    test('app storage is removed as before', () async {
      final (service, file) = await downloaded(null);
      expect(await service.ownDownloads(['song-0']), isEmpty);
      expect(await service.removeDownloadedTracks(['song-0']), 0);
      expect(file.existsSync(), isFalse);
    });

    test('a chosen folder that is away leaves app storage as before', () async {
      chosen = p.join((await folder('usb')).path, 'gone');
      await addSongs(1);
      final app = await appDownload('song-0');
      final service = serviceFor();
      expect(await service.ownDownloads(['song-0']), isEmpty);
      expect(app.existsSync(), isTrue);
    });

    test('every download on iOS', () async {
      final (service, file) = await downloaded(null, isIOS: true);
      expect(await service.ownDownloads(['song-0']), {'song-0': file.path});
      expect(await service.removeDownloadedTracks(['song-0']), 1);
      expect(await change(service), isNull);
      expect(file.readAsBytesSync(), theirs);
      expect(await queue(), isEmpty);
    });

    test('an Android folder document', () async {
      await addSongs(1);
      const document = 'content://fixture/document/audio';
      await record('song-0', document);
      final service = serviceFor();
      expect(await service.ownDownloads(['song-0']), {'song-0': document});
      expect(await service.removeDownloadedTracks(['song-0']), 1);
      expect(await change(service), isNull);
      expect(await row(), isNotNull);
    });

    test('a chosen folder inside app storage', () async {
      final inside = Directory(p.join(supportDir.path, 'audio', 'mine'));
      await inside.create(recursive: true);
      final (service, file) = await downloaded(inside.path);
      expect(await service.ownDownloads(['song-0']), {'song-0': file.path});
      expect(await service.removeDownloadedTracks(['song-0']), 1);
      expect(file.existsSync(), isTrue);
    });

    test('a link in app storage that leads to a folder of theirs', () async {
      await addSongs(1);
      final target = await folder('mine');
      final file = await File(p.join(target.path, 'a.mp3')).writeAsBytes([1]);
      await appRoot().create(recursive: true);
      final link = p.join(appRoot().path, 'linked');
      await Link(link).create(target.path);
      await record('song-0', p.join(link, 'a.mp3'));
      final service = serviceFor();

      expect(await service.removeDownloadedTracks(['song-0']), 1);
      expect(file.existsSync(), isTrue);
    }, skip: Platform.isWindows);

    test('a look that throws counts and keeps', () async {
      await addSongs(1);
      final app = await appDownload('song-0');
      final service = buildService(
        readSupport: () async => throw StateError('no support folder'),
      );
      expect(await service.ownDownloads(['song-0']), {'song-0': app.path});
      expect(await service.removeDownloadedTracks(['song-0']), 1);
      expect(app.existsSync(), isTrue);
    });

    test('a look that fails halfway counts and keeps', () async {
      final app = await appDownload('song-0');
      var looks = 0;
      final service = buildService(
        // The first look works, the one for links fails.
        readSupport: () async =>
            looks++ == 0 ? supportDir : throw StateError('gone'),
      );
      expect(await service.ownDownloads(['song-0']), {'song-0': app.path});
    });

    test('a folder switch between question and delete keeps it', () async {
      final (service, inApp) = await downloaded(null);
      final asked = await service.ownDownloads(['song-0']);
      final mine = await folder('mine');
      await service.configureCustomDownloadFolder(
        enabled: true,
        path: mine.path,
      );
      chosen = mine.path;
      final moved = (await row())!.filePath;
      expect(moved, isNot(inApp.path));

      expect(
        await service.removeDownloadedTracks(['song-0'], confirmed: asked),
        1,
      );
      expect(File(moved).readAsBytesSync(), theirs);
      expect(await change(service, confirmed: asked), isNull);
    });

    test('an unconfirmed change queues nothing and drops nothing', () async {
      final (service, file) = await downloaded((await folder('mine')).path);
      online = false;
      expect(await change(service, confirmed: {'song-0': file.path}), isTrue);
      final waiting = (await queue()).single;

      expect(await change(service), isNull);
      expect((await queue()).single, waiting);
    });

    /// A quality change of an own file, waiting until the server is back.
    Future<(DownloadService, File)> waiting({
      required bool confirmed,
      String? into,
    }) async {
      final (service, file) = await downloaded(
        into ?? (await folder('mine')).path,
      );
      online = false;
      if (confirmed) {
        expect(await change(service, confirmed: {'song-0': file.path}), isTrue);
      } else {
        // What 1.5.5 left in the queue.
        await service.enqueueSong(
          'song-0',
          forceRedownload: true,
          quality: '128',
          format: 'mp3',
        );
      }
      return (service, file);
    }

    Future<void> finish(DownloadService service, File old) async {
      online = true;
      await service.processQueuedDownloads();
      expect(await queue(), isEmpty);
      final track = (await row())!;
      expect(track.bitRate, 128);
      expect(track.filePath, isNot(old.path));
      expect(File(track.filePath).existsSync(), isTrue);
    }

    void expectOld(File file, {required bool stays}) {
      expect(file.existsSync(), stays);
      if (stays) expect(file.readAsBytesSync(), theirs);
    }

    for (final confirmed in [true, false]) {
      test('a finished change drops the old file only when confirmed: '
          '$confirmed', () async {
        final (service, file) = await waiting(confirmed: confirmed);
        await finish(service, file);
        expectOld(file, stays: !confirmed);
      });

      test('the same after a restart: $confirmed', () async {
        final (service, file) = await waiting(confirmed: confirmed);
        await service.stopAndWait();
        final next = serviceFor();
        online = true;
        await next.start();
        await finish(next, file);
        expectOld(file, stays: !confirmed);
      });

      test('the same after a failure and a retry: $confirmed', () async {
        final (service, file) = await waiting(confirmed: confirmed);
        await database.downloadQueueDao.recordFailure(
          (await queue()).single.id,
          DownloadFailureReason.unknown,
        );
        await database.downloadQueueDao.retryAllFailed();
        await finish(service, file);
        expectOld(file, stays: !confirmed);
      });

      test('the same for a song in the player: $confirmed', () async {
        final (service, file) = await waiting(confirmed: confirmed);
        service.retainForPlayback(['song-0']);
        await finish(service, file);
        expectOld(file, stays: true);

        service.retainForPlayback(const []);
        await service.stopAndWait();
        expectOld(file, stays: !confirmed);
      });
    }

    test(
      'a folder switch keeps the old file of a song in the player',
      () async {
        final (service, file) = await waiting(confirmed: true);
        service.retainForPlayback(['song-0']);
        await finish(service, file);
        final other = await folder('other');
        await service.configureCustomDownloadFolder(
          enabled: true,
          path: other.path,
        );
        chosen = other.path;

        service.retainForPlayback(const []);
        await service.stopAndWait();
        expectOld(file, stays: true);
      },
    );

    /// A rescan of the chosen folder, which moves no file.
    Future<void> rescan(DownloadService service, Directory folder) async =>
        service.importCustomDownloadFolder(
          await service.previewCustomDownloadFolder(folder.path),
        );

    test('a rescan while the change waits keeps the confirmation', () async {
      final mine = await folder('mine');
      final (service, file) = await waiting(confirmed: true, into: mine.path);
      await rescan(service, mine);
      await finish(service, file);
      expectOld(file, stays: false);
    });

    // An import can give that file to another song, so it stays.
    test(
      'a rescan while the song is in the player keeps the old file',
      () async {
        final mine = await folder('mine');
        final (service, file) = await waiting(confirmed: true, into: mine.path);
        service.retainForPlayback(['song-0']);
        await finish(service, file);
        await rescan(service, mine);
        service.retainForPlayback(const []);
        await service.stopAndWait();
        expectOld(file, stays: true);
      },
    );

    test('a file that another song names through a link stays', () async {
      final mine = await folder('mine');
      final (service, file) = await waiting(confirmed: true, into: mine.path);
      final link = await Link(p.join(supportDir.path, 'link'))
          .create(mine.path);
      await record(
        'song-1',
        p.join(link.path, p.relative(file.path, from: mine.path)),
      );
      await finish(service, file);
      expectOld(file, stays: true);
    }, skip: !sqliteAvailable || Platform.isWindows);

    test(
      'a replaced file that became the download of another song stays',
      () async {
        final mine = await folder('mine');
        final (service, file) = await waiting(confirmed: true, into: mine.path);
        service.retainForPlayback(['song-0']);
        await finish(service, file);
        await record('song-1', file.path);
        service.retainForPlayback(const []);
        await service.stopAndWait();
        expectOld(file, stays: true);
      },
    );

    test('confirmed changes run in the order they were added', () async {
      final start = DateTime(2026);
      for (var i = 0; i < 8; i++) {
        await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: Value('order-$i'),
            status: DownloadStatus.queued,
            addedAt: start.add(Duration(minutes: i)),
            // Any order of numbers, as path hashes give.
            priority: Value(i == 0 ? 0 : 2 + (i * 5) % 8),
          ),
        );
      }
      final expected = [for (var i = 1; i < 8; i++) 'order-$i', 'order-0'];
      final dao = database.downloadQueueDao;
      expect([
        for (final item in await dao.getQueuedItems()) item.songId,
      ], expected);
      expect([
        for (final item in await dao.watchQueue().first) item.songId,
      ], expected);
    });

    test('a change confirmed for another path queues nothing', () async {
      final (service, file) = await downloaded((await folder('mine')).path);
      expect(
        await change(service, confirmed: {'song-0': '${file.path}.other'}),
        isNull,
      );
      expect(await queue(), isEmpty);
    });

    test('a folder switch takes the confirmation back', () async {
      final drive = await folder('usb');
      final (service, file) = await waiting(confirmed: true, into: drive.path);
      // Away during the switch, so the record stays.
      await drive.rename('${drive.path}_away');
      addTearDown(() async {
        final away = Directory('${drive.path}_away');
        if (away.existsSync()) await away.delete(recursive: true);
      });
      final other = await folder('other');
      await service.configureCustomDownloadFolder(
        enabled: true,
        path: other.path,
      );
      chosen = other.path;
      await Directory('${drive.path}_away').rename(drive.path);
      expect((await row())!.filePath, file.path);

      await finish(service, file);
      expectOld(file, stays: true);
    });

    test('a record that points elsewhere by then is not covered', () async {
      final (service, file) = await waiting(confirmed: true);
      // As a merge of two songs or an import leaves it.
      final other = await File(p.join(file.parent.path, 'b.mp3'))
          .writeAsBytes(theirs);
      await record('song-0', other.path);

      await finish(service, other);
      expectOld(other, stays: true);
    });

    test('an own file in the player stays after its folder stops being the '
        'chosen one', () async {
      // Inside app storage, so afterwards it looks like any download.
      final inside = Directory(p.join(supportDir.path, 'audio', 'mine'));
      await inside.create(recursive: true);
      final (service, file) = await waiting(
        confirmed: false,
        into: inside.path,
      );
      service.retainForPlayback(['song-0']);
      await finish(service, file);
      chosen = null;

      service.retainForPlayback(const []);
      await service.stopAndWait();
      expectOld(file, stays: true);
    });

    test(
      'a file that becomes theirs while its song is in the player stays',
      () async {
        final (service, file) = await downloaded(null);
        online = false;
        await change(service);
        service.retainForPlayback(['song-0']);
        await finish(service, file);
        chosen = appRoot().path;

        service.retainForPlayback(const []);
        await service.stopAndWait();
        expectOld(file, stays: true);
      },
    );

    test('the Android folder clean-up takes the confirmation back', () async {
      final drive = await folder('usb');
      final (service, file) = await waiting(confirmed: true, into: drive.path);
      await service.stopAndWait();
      await drive.rename('${drive.path}_away');
      addTearDown(() async {
        final away = Directory('${drive.path}_away');
        if (away.existsSync()) await away.delete(recursive: true);
      });

      await buildService(
        isAndroid: true,
        customEnabled: () => true,
        customPath: () => drive.path,
      ).start();

      expect((await queue()).single.priority, 1);
    });

    test('a cut transfer never replaces a confirmed file', () async {
      final (service, file) = await waiting(confirmed: true);
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 'song-0',
          title: 'Song 0',
          duration: const Value(200),
        ),
      ]);
      online = true;
      await service.processQueuedDownloads();

      expect(
        (await queue()).single.failureReason,
        DownloadFailureReason.truncated,
      );
      expectOld(file, stays: true);
      expect((await row())!.filePath, file.path);
    });

    test('a change in app storage drops the old file as before', () async {
      final (service, file) = await downloaded(null);
      online = false;
      expect(await change(service), isTrue);
      await finish(service, file);
      expectOld(file, stays: false);
    });
  }, skip: !sqliteAvailable);

  group('a sync that merges two songs', () {
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

    // Without it the merge cannot tell where app storage is and keeps
    // everything.
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, (_) async => supportDir.path);
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null);
    });

    Directory custom() =>
        Directory(p.join(supportDir.path, 'custom'))..createSync();

    Future<void> addCopies(Map<String, String> suffixById) =>
        database.libraryDao.upsertSongs([
          for (final MapEntry(key: id, value: suffix) in suffixById.entries)
            SongsTableCompanion.insert(
              id: id,
              title: 'Song',
              artistName: const Value('Artist'),
              albumName: const Value('Album'),
              duration: const Value(200),
              track: const Value(1),
              recordingMbid: const Value('mbid-1'),
              suffix: Value(suffix),
            ),
        ]);

    File copy(Directory folder, String suffix) =>
        File(p.join(folder.path, 'Artist', 'Song.$suffix'))
          ..createSync(recursive: true)
          ..writeAsBytesSync(suffix.codeUnits);

    Future<void> putPermanent(
      String songId,
      String path, {
      CacheType type = CacheType.permanent,
    }) => database.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: songId,
        filePath: path,
        fileSize: 3,
        format: 'mp3',
        lastAccessedAt: DateTime.now(),
        cacheType: type,
        downloadStatus: DownloadStatus.complete,
      ),
    );

    Future<DownloadService> adopt(
      Directory folder,
      Map<String, String> idByFormat,
    ) async {
      final service = buildService(
        customEnabled: () => true,
        customPath: () => folder.path,
      );
      await service.start();
      final preview = await service.previewCustomDownloadFolder(folder.path);
      await service.importCustomDownloadFolder(
        preview,
        manualSongIds: {
          for (final item in preview.items)
            if (idByFormat[item.format] case final id?) item.relativePath: id,
        },
      );
      for (final id in idByFormat.values) {
        expect(await database.cacheDao.getCachedTrack(id), isNotNull);
      }
      return service;
    }

    // What a catalog promotion does when the server no longer lists [gone].
    Future<void> mergeInSync(String gone, String into) async {
      final song = (await database.libraryDao.getSongById(gone))!;
      final removal = await database.libraryDao.retainOrRemoveServerSongs([
        song,
      ]);
      final deferred = [...removal.deferredCacheFiles];
      final session =
          await SongIdentityReconciler(
            database.songIdentityDao,
            deferredFileDeletions: deferred,
          ).startSession(
            provisionalSongs: await database.songIdentityDao
                .getProvisionalSongs(serverId: song.serverId),
          );
      await session.reconcile([(await database.libraryDao.getSongById(into))!]);
      await session.finalize();
      expect(await database.libraryDao.getSongById(gone), isNull);
      await database.libraryDao.cleanupRemovedCacheFiles(deferred);
    }

    Future<void> expectOnlyRow(String songId, File file) async {
      final rows = await database.cacheDao.getPermanentEntries();
      expect(rows.map((row) => row.songId), [songId]);
      expect(
        File(rows.single.filePath).resolveSymbolicLinksSync(),
        file.resolveSymbolicLinksSync(),
      );
    }

    test('keeps both adopted files, also after two restarts', () async {
      final folder = custom();
      final flac = copy(folder, 'flac');
      final mp3 = copy(folder, 'mp3');
      await addCopies({'a': 'flac', 'b': 'mp3'});
      var service = await adopt(folder, {'flac': 'a', 'mp3': 'b'});

      await mergeInSync('b', 'a');

      expect(flac.existsSync(), isTrue);
      expect(mp3.existsSync(), isTrue);
      await expectOnlyRow('a', flac);

      for (var restart = 0; restart < 2; restart++) {
        await service.dispose();
        service = buildService(
          customEnabled: () => true,
          customPath: () => folder.path,
        );
        await service.start();
        final result = await service.importCustomDownloadFolder(
          await service.previewCustomDownloadFolder(folder.path),
        );
        expect(result.importedCount, 0);
        expect(mp3.readAsBytesSync(), 'mp3'.codeUnits);
        await expectOnlyRow('a', flac);
        expect(await queue(), isEmpty);
      }
      expect(server.requests, isEmpty);
    }, skip: !sqliteAvailable);

    test('keeps every file through two merges in a row', () async {
      final folder = custom();
      final files = [
        for (final s in ['flac', 'mp3', 'ogg']) copy(folder, s),
      ];
      await addCopies({'a': 'flac', 'b': 'mp3', 'c': 'ogg'});
      await adopt(folder, {'flac': 'a', 'mp3': 'b', 'ogg': 'c'});

      // One at a time, so that neither match is ambiguous.
      final c = (await database.libraryDao.getSongById('c'))!;
      await database.libraryDao.upsertSongs([
        c.toCompanion(false).copyWith(recordingMbid: const Value('other')),
      ]);
      await mergeInSync('b', 'a');
      await database.libraryDao.upsertSongs([c.toCompanion(false)]);
      await mergeInSync('c', 'a');

      expect(files.map((file) => file.existsSync()), everyElement(isTrue));
      await expectOnlyRow('a', files.first);
    }, skip: !sqliteAvailable);

    test('keeps the library copy when it loses, with no deferral', () async {
      final folder = custom();
      final flac = copy(folder, 'flac');
      final mp3 = copy(folder, 'mp3');
      await addCopies({'a': 'flac', 'b': 'mp3'});
      await adopt(folder, {'flac': 'a', 'mp3': 'b'});
      // An unreadable canonical copy loses to the old one.
      flac.writeAsBytesSync(const []);

      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'b',
        canonicalSongId: 'a',
        matchReason: 'recordingMbid',
      );

      expect(flac.existsSync(), isTrue);
      await expectOnlyRow('a', mp3);
    }, skip: !sqliteAvailable);

    test(
      'still removes a duplicate in app storage and a cached copy',
      () async {
        await addCopies({'a': 'flac', 'b': 'mp3', 'c': 'mp3'});
        final folder = Directory(p.join(supportDir.path, 'audio', 'permanent'));
        final kept = copy(folder, 'flac');
        final duplicate = copy(folder, 'mp3');
        // Outside app storage: rolling copies never depend on that rule.
        final cached = copy(custom(), 'mp3');
        await putPermanent('a', kept.path);
        await putPermanent('b', duplicate.path);
        await putPermanent('c', cached.path, type: CacheType.rolling);

        for (final old in ['b', 'c']) {
          await database.songIdentityDao.remapSongIdentity(
            oldSongId: old,
            canonicalSongId: 'a',
            matchReason: 'recordingMbid',
          );
        }

        expect(duplicate.existsSync(), isFalse);
        expect(cached.existsSync(), isFalse);
        await expectOnlyRow('a', kept);
      },
      skip: !sqliteAvailable,
    );

    for (final (name, ownerId) in [
      ('the surviving song', 'a'),
      ('a song outside the merge', 'c'),
    ]) {
      test('keeps a file that $name names by another spelling', () async {
        await addCopies({'a': 'flac', 'b': 'mp3', 'c': 'mp3'});
        final folder = Directory(p.join(supportDir.path, 'audio', 'permanent'));
        final shared = copy(folder, 'mp3');
        final link = Link(p.join(supportDir.path, 'audio', 'linked'))
          ..createSync(folder.path);
        final spelled = p.join(link.path, 'Artist', 'Song.mp3');
        await putPermanent(ownerId, shared.path);
        if (ownerId != 'a') {
          await putPermanent('a', copy(folder, 'flac').path);
        }
        await putPermanent('b', spelled);

        await database.songIdentityDao.remapSongIdentity(
          oldSongId: 'b',
          canonicalSongId: 'a',
          matchReason: 'recordingMbid',
        );

        expect(shared.existsSync(), isTrue);
      }, skip: !sqliteAvailable || Platform.isWindows);
    }

    test('keeps a file when another row cannot be compared', () async {
      await addCopies({'a': 'flac', 'b': 'mp3', 'c': 'mp3'});
      final folder = Directory(p.join(supportDir.path, 'audio', 'permanent'));
      final duplicate = copy(folder, 'mp3');
      final locked = Directory(p.join(supportDir.path, 'locked'))..createSync();
      final hidden = copy(locked, 'mp3');
      await putPermanent('a', copy(folder, 'flac').path);
      await putPermanent('b', duplicate.path);
      await putPermanent('c', hidden.path);
      await Process.run('chmod', ['000', locked.path]);
      addTearDown(() => Process.run('chmod', ['755', locked.path]));

      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'b',
        canonicalSongId: 'a',
        matchReason: 'recordingMbid',
      );

      expect(duplicate.existsSync(), isTrue);
    }, skip: !sqliteAvailable || Platform.isWindows);

    Directory appFolder() =>
        Directory(p.join(supportDir.path, 'audio', 'permanent'));

    Future<List<String>> mergeDeferred(String gone, String into) async {
      final deferred = <String>[];
      await database.songIdentityDao.remapSongIdentity(
        oldSongId: gone,
        canonicalSongId: into,
        matchReason: 'recordingMbid',
        deferredFileDeletions: deferred,
      );
      return deferred;
    }

    /// Rows a (flac, kept) and b (mp3, losing), both in app storage.
    Future<File> losingCopy() async {
      await addCopies({'a': 'flac', 'b': 'mp3', 'c': 'mp3'});
      final duplicate = copy(appFolder(), 'mp3');
      await putPermanent('a', copy(appFolder(), 'flac').path);
      await putPermanent('b', duplicate.path);
      return duplicate;
    }

    Future<void> queueJournal(Map<String, String> journal) async {
      final id = await database
          .into(database.downloadQueueTable)
          .insert(
            DownloadQueueTableCompanion.insert(
              songId: const Value('c'),
              status: DownloadStatus.downloading,
              addedAt: DateTime.now(),
            ),
          );
      await database.downloadQueueDao.writeFinishJournal(
        id,
        jsonEncode(journal),
      );
    }

    test('keeps a file another row links to under its own name', () async {
      final duplicate = await losingCopy();
      final link = Link(p.join(custom().path, 'mine.mp3'))
        ..createSync(duplicate.path);
      await putPermanent('c', link.path);

      await database.libraryDao.cleanupRemovedCacheFiles(
        await mergeDeferred('b', 'a'),
      );

      expect(duplicate.existsSync(), isTrue);
    }, skip: !sqliteAvailable || Platform.isWindows);

    test('keeps a file that another row names by the same text', () async {
      final duplicate = await losingCopy();
      await putPermanent('c', duplicate.path);

      await database.libraryDao.cleanupRemovedCacheFiles(
        await mergeDeferred('b', 'a'),
      );

      expect(duplicate.existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    final appearing = <String, Future<void> Function(File)>{
      'a row': (file) => putPermanent('c', file.path),
      'a finish journal': (file) =>
          queueJournal({'phase': 'verified', 'path': file.path}),
      'a part file journal': (file) => queueJournal({
        'phase': 'transferring',
        'partPath': '${file.path}.navis-part',
      }),
    };
    for (final MapEntry(key: name, value: appear) in appearing.entries) {
      test('keeps a file $name takes before the delete', () async {
        final duplicate = await losingCopy();
        final deferred = await mergeDeferred('b', 'a');
        await appear(duplicate);

        await database.libraryDao.cleanupRemovedCacheFiles(deferred);

        expect(duplicate.existsSync(), isTrue);
      }, skip: !sqliteAvailable);

      test('keeps a file $name takes during the cleanup', () async {
        final duplicate = await losingCopy();
        final deferred = await mergeDeferred('b', 'a');
        // Only after an earlier file of the list went through.
        final earlier = File(p.join(supportDir.path, 'earlier.mp3'))
          ..writeAsStringSync('x');
        database.libraryDao.debugBeforeCacheFileDelete = (path) async {
          if (path == duplicate.path) await appear(duplicate);
        };

        await database.libraryDao.cleanupRemovedCacheFiles([
          earlier.path,
          ...deferred,
        ]);

        expect(earlier.existsSync(), isFalse);
        expect(duplicate.existsSync(), isTrue);
      }, skip: !sqliteAvailable);
    }

    test('keeps a file that was replaced since the cleanup began', () async {
      final duplicate = await losingCopy();
      final deferred = await mergeDeferred('b', 'a');
      database.libraryDao.debugBeforeCacheFileDelete = (_) async =>
          duplicate.writeAsStringSync('another recording');

      await database.libraryDao.cleanupRemovedCacheFiles(deferred);

      expect(duplicate.existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    test('keeps a file a row named while it was briefly away', () async {
      final duplicate = await losingCopy();
      final deferred = await mergeDeferred('b', 'a');
      final earlier = File(p.join(supportDir.path, 'earlier.mp3'))
        ..writeAsStringSync('x');
      database.libraryDao.debugBeforeCacheFileDelete = (path) async {
        if (path == earlier.path) {
          duplicate.deleteSync();
          await putPermanent('c', duplicate.path);
        } else {
          duplicate.writeAsStringSync('mp3');
        }
      };

      await database.libraryDao.cleanupRemovedCacheFiles([
        earlier.path,
        ...deferred,
      ]);

      expect(duplicate.existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    test('a named file that went away does not block a delete', () async {
      final duplicate = await losingCopy();
      final other = copy(custom(), 'mp3');
      await putPermanent('c', other.path);
      final deferred = await mergeDeferred('b', 'a');
      final earlier = File(p.join(supportDir.path, 'earlier.mp3'))
        ..writeAsStringSync('x');
      database.libraryDao.debugBeforeCacheFileDelete = (path) async {
        if (path == duplicate.path) other.deleteSync();
      };

      await database.libraryDao.cleanupRemovedCacheFiles([
        earlier.path,
        ...deferred,
      ]);

      expect(duplicate.existsSync(), isFalse);
    }, skip: !sqliteAvailable);

    test('does not list a missing file, whose name is then free', () async {
      final duplicate = await losingCopy();
      duplicate.deleteSync();

      final deferred = await mergeDeferred('b', 'a');

      expect(deferred, isEmpty);
    }, skip: !sqliteAvailable);

    test('leaves a missing file and its part file alone', () async {
      final part = File(p.join(supportDir.path, 'gone.mp3.part'))
        ..writeAsStringSync('x');

      await database.libraryDao.cleanupRemovedCacheFiles([
        p.join(supportDir.path, 'gone.mp3'),
      ]);

      expect(part.existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    test('a row whose file is missing does not block a delete', () async {
      final duplicate = await losingCopy();
      await putPermanent('c', p.join(supportDir.path, 'gone', 'Song.mp3'));

      await database.libraryDao.cleanupRemovedCacheFiles(
        await mergeDeferred('b', 'a'),
      );

      expect(duplicate.existsSync(), isFalse);
    }, skip: !sqliteAvailable);

    test('removes a long list of rolling files', () async {
      await addCopies({'a': 'flac'});
      await putPermanent('a', copy(appFolder(), 'flac').path);
      final rolling = Directory(p.join(supportDir.path, 'audio', 'rolling'))
        ..createSync(recursive: true);
      final files = [
        for (var i = 0; i < 300; i++)
          File(p.join(rolling.path, '$i.mp3'))..writeAsStringSync('flac'),
      ];

      await database.libraryDao.cleanupRemovedCacheFiles(
        files.map((file) => file.path),
      );

      expect(files.where((file) => file.existsSync()), isEmpty);
    }, skip: !sqliteAvailable);

    test('deletes no permanent file while a repair is re-adopting', () async {
      await database.close();
      final file = File(p.join(supportDir.path, 'navis.sqlite'));
      database = NavisDatabase.atPath(file.path);
      final duplicate = await losingCopy();
      final cached = File(p.join(supportDir.path, 'audio', 'rolling', 'c.mp3'))
        ..createSync(recursive: true);
      await putPermanent('c', cached.path, type: CacheType.rolling);
      File('${file.path}.readopt').writeAsStringSync('');

      await database.libraryDao.cleanupRemovedCacheFiles([
        ...await mergeDeferred('b', 'a'),
        ...await mergeDeferred('c', 'a'),
      ]);

      expect(duplicate.existsSync(), isTrue);
      expect(cached.existsSync(), isFalse);
    }, skip: !sqliteAvailable);

    Directory rollingFolder() =>
        Directory(p.join(supportDir.path, 'audio', 'rolling'))
          ..createSync(recursive: true);

    /// A listed permanent file and a rolling one, both losing in a merge.
    Future<(File, File, List<String>)> losingPair() async {
      final duplicate = await losingCopy();
      final cached = copy(rollingFolder(), 'mp3');
      await addCopies({'r': 'mp3'});
      await putPermanent('r', cached.path, type: CacheType.rolling);
      return (
        duplicate,
        cached,
        [...await mergeDeferred('b', 'a'), ...await mergeDeferred('r', 'a')],
      );
    }

    Future<void> unreadableRow() async {
      final loop = Link(p.join(supportDir.path, 'loop'));
      loop.createSync(loop.path);
      await putPermanent('c', p.join(loop.path, 'Song.mp3'));
    }

    final doubts = <String, Future<void> Function()>{
      'a row that cannot be looked at': unreadableRow,
      'a broken finish journal': () async {
        final id = await database
            .into(database.downloadQueueTable)
            .insert(
              DownloadQueueTableCompanion.insert(
                songId: const Value('c'),
                status: DownloadStatus.downloading,
                addedAt: DateTime.now(),
              ),
            );
        await database.downloadQueueDao.writeFinishJournal(id, '{broken');
      },
    };
    for (final MapEntry(key: name, value: add) in doubts.entries) {
      test('$name keeps a download, not a rolling file', () async {
        final (duplicate, cached, deferred) = await losingPair();
        await add();

        await database.libraryDao.cleanupRemovedCacheFiles(deferred);

        expect(duplicate.existsSync(), isTrue);
        expect(cached.existsSync(), isFalse);
      }, skip: !sqliteAvailable || Platform.isWindows);
    }

    test('a journal after a broken one still names its rolling file', () async {
      final (_, cached, deferred) = await losingPair();
      await doubts['a broken finish journal']!();
      await queueJournal({'phase': 'verified', 'path': cached.path});

      await database.libraryDao.cleanupRemovedCacheFiles(deferred);

      expect(cached.existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    test('keeps a rolling file another row links to, despite doubt', () async {
      final (_, cached, deferred) = await losingPair();
      final link = Link(p.join(custom().path, 'linked.mp3'))
        ..createSync(cached.path);
      await putPermanent('a', link.path);
      await unreadableRow();

      await database.libraryDao.cleanupRemovedCacheFiles(deferred);

      expect(cached.existsSync(), isTrue);
    }, skip: !sqliteAvailable || Platform.isWindows);

    test('a link in the rolling folder to a download is no rolling '
        'file', () async {
      final duplicate = copy(custom(), 'mp3');
      await addCopies({'c': 'mp3'});
      final link = Link(p.join(rollingFolder().path, 'linked.mp3'))
        ..createSync(duplicate.path);
      await unreadableRow();

      await database.libraryDao.cleanupRemovedCacheFiles([link.path]);

      expect(link.existsSync(), isTrue);
    }, skip: !sqliteAvailable || Platform.isWindows);

    test('stops looking after one look that hangs', () async {
      final (duplicate, cached, deferred) = await losingPair();
      final share = p.join(supportDir.path, 'share');
      await putPermanent('c', p.join(share, '1.mp3'));
      await addCopies({'d': 'mp3', 'e': 'mp3'});
      await putPermanent('d', p.join(share, '2.mp3'));
      final named = copy(rollingFolder(), 'flac');
      await putPermanent('e', named.path);
      var hung = 0;
      database.libraryDao
        ..fileLookLimit = const Duration(milliseconds: 200)
        ..debugBeforeFileLook = (path) async {
          if (p.isWithin(share, path)) {
            hung++;
            await Completer<void>().future;
          }
        };

      await database.libraryDao.cleanupRemovedCacheFiles([
        ...deferred,
        named.path,
      ]);

      expect(hung, 1);
      expect(duplicate.existsSync(), isTrue);
      expect(cached.existsSync(), isFalse);
      expect(named.existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    test('looks at only one listed file on a share that hangs', () async {
      final share = p.join(supportDir.path, 'share');
      final cached = copy(rollingFolder(), 'mp3');
      var hung = 0;
      database.libraryDao
        ..fileLookLimit = const Duration(milliseconds: 200)
        ..debugBeforeFileLook = (path) async {
          if (p.isWithin(share, path)) {
            hung++;
            await Completer<void>().future;
          }
        };

      await database.libraryDao.cleanupRemovedCacheFiles([
        p.join(share, '1.mp3'),
        p.join(share, '2.mp3'),
        cached.path,
      ]);

      expect(hung, 1);
      expect(cached.existsSync(), isFalse);
    }, skip: !sqliteAvailable);

    test('a server removal does not list a missing download', () async {
      final duplicate = await losingCopy();
      duplicate.deleteSync();

      final removal = await database.libraryDao.retainOrRemoveServerSongs([
        (await database.libraryDao.getSongById('b'))!,
      ]);

      expect(await database.libraryDao.getSongById('b'), isNull);
      expect(removal.deferredCacheFiles, isEmpty);
    }, skip: !sqliteAvailable);

    test('never deletes a download in a merge on iOS', () async {
      database.songIdentityDao.isIOS = true;
      final duplicate = await losingCopy();
      final cached = copy(custom(), 'mp3');
      await putPermanent('c', cached.path, type: CacheType.rolling);

      await database.libraryDao.cleanupRemovedCacheFiles([
        ...await mergeDeferred('b', 'a'),
        ...await mergeDeferred('c', 'a'),
      ]);

      expect(duplicate.existsSync(), isTrue);
      expect(cached.existsSync(), isFalse);
    }, skip: !sqliteAvailable);
  });

  group('a song joined to another one while it downloads', () {
    Future<int> enqueue(
      String songId, {
      DownloadStatus status = DownloadStatus.queued,
      int priority = 0,
      String? format,
    }) => database.downloadQueueDao.enqueue(
      DownloadQueueTableCompanion.insert(
        songId: Value(songId),
        status: status,
        addedAt: DateTime.now(),
        priority: Value(priority),
        format: Value(format),
      ),
    );

    /// What a sync does: everything moves to song-1 and song-0 goes.
    Future<void> join() async {
      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'song-0',
        canonicalSongId: 'song-1',
        matchReason: 'recordingMbid',
      );
      await (database.delete(
        database.songsTable,
      )..where((song) => song.id.equals('song-0'))).go();
    }

    Future<void> eventually(Future<bool> Function() condition) async {
      for (var i = 0; i < 400 && !await condition(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(
        await condition(),
        isTrue,
        reason: 'condition not reached in time',
      );
    }

    Future<void> finished(DownloadService service) async {
      await eventually(() async => (await queue()).isEmpty);
      await service.dispose();
    }

    List<String> audioFiles() {
      final folder = Directory(p.join(supportDir.path, 'audio'));
      if (!folder.existsSync()) return [];
      return [
        for (final entry in folder.listSync(recursive: true))
          // Not the folder's own index.
          if (entry is File && !p.basename(entry.path).startsWith('.'))
            entry.path,
      ];
    }

    List<String> requested() => server.requests.map(server.songOf).toList();

    Future<void> expectOnlyDownload() async {
      final rows = await database.select(database.cachedTracksTable).get();
      expect(rows.map((row) => row.songId), ['song-1']);
      expect(rows.single.cacheType, CacheType.permanent);
      expect(rows.single.downloadStatus, DownloadStatus.complete);
      expect(audioFiles(), [rows.single.filePath]);
      expect(await queue(), isEmpty);
    }

    Future<DownloadService> running({int priority = 0}) async {
      await enqueue('song-0', priority: priority);
      final service = buildService();
      unawaited(service.processQueuedDownloads());
      await waitUntil(() => server.requests.length == 1);
      return service;
    }

    Future<String> putDownload(String songId, {String? path}) async {
      final file = File(
        path ??
            p.join(supportDir.path, 'audio', 'permanent', '$songId-kept.mp3'),
      )..createSync(recursive: true);
      file.writeAsBytesSync([9, 9, 9]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: songId,
          filePath: file.path,
          fileSize: 3,
          format: 'mp3',
          lastAccessedAt: DateTime.now(),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        ),
      );
      return file.path;
    }

    setUp(() => addSongs(2));

    test('a song with a download joins the running one: one file', () async {
      final service = await running();
      final kept = await putDownload('song-1');
      await database.songIdentityDao.remapSongIdentity(
        oldSongId: 'song-1',
        canonicalSongId: 'song-0',
        matchReason: 'recordingMbid',
      );
      server.releaseAll();
      await finished(service);
      final rows = await database.select(database.cachedTracksTable).get();
      expect(rows.single.filePath, kept);
      expect(audioFiles(), [kept]);
    }, skip: !sqliteAvailable);

    // The player's queue names the old id before a join and the new one after,
    // in either order with the end of a quality change.
    for (final joinFirst in [true, false]) {
      test('a replaced file stays while the player has the song, joined '
          '${joinFirst ? 'before' : 'after'} the change finished', () async {
        final old = await putDownload('song-0');
        final service = await running(priority: 1);
        service.retainForPlayback(['song-0']);
        if (joinFirst) await join();
        server.releaseAll();
        await eventually(() async => (await queue()).isEmpty);
        if (!joinFirst) await join();
        final inQueue = joinFirst ? 'song-0' : 'song-1';
        service.retainForPlayback([inQueue]);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(File(old).existsSync(), isTrue);
        service
          ..retainForPlayback([])
          ..retainForPlayback([]);
        await eventually(() async => !File(old).existsSync());
        await service.dispose();
        expect(audioFiles(), hasLength(1));
      }, skip: !sqliteAvailable);
    }

    // The job was queued for the new song in another quality, so it is no
    // quality change, yet its file takes the place of the joined one.
    test('a queued job replaces the joined file, once the player is done '
        'with it', () async {
      final old = await putDownload('song-0');
      await enqueue('song-1', format: 'flac');
      await join();
      server.releaseAll();
      final service = buildService()..retainForPlayback(['song-1']);
      await service.processQueuedDownloads();
      expect(requested(), ['song-1']);
      expect(File(old).existsSync(), isTrue);
      service
        ..retainForPlayback([])
        ..retainForPlayback([]);
      await eventually(() async => !File(old).existsSync());
      await finished(service);
      await expectOnlyDownload();
    }, skip: !sqliteAvailable);

    test('a queued job leaves a joined file of the person', () async {
      final mine = await putDownload(
        'song-0',
        path: p.join(supportDir.path, 'mine', 'Song.mp3'),
      );
      await enqueue('song-1', format: 'flac');
      await join();
      server.releaseAll();
      final service = buildService();
      await service.processQueuedDownloads();
      await finished(service);
      final row = await database.cacheDao.getCachedTrack('song-1');
      expect(row!.filePath, isNot(mine));
      expect(File(mine).existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    test('joined right after the filing read: the new id', () async {
      server.releaseAll();
      await enqueue('song-0');
      final service = buildService(queueDao: _FilingDao(database, join));
      await service.processQueuedDownloads();
      await finished(service);
      expect(requested(), ['song-0']);
      await expectOnlyDownload();
    }, skip: !sqliteAvailable);

    test('a download that appears just before the filing stays', () async {
      server.releaseAll();
      await enqueue('song-0');
      String? kept;
      final service = buildService(
        queueDao: _FilingDao(
          database,
          () async => kept = await putDownload('song-0'),
        ),
      );
      await service.processQueuedDownloads();
      await finished(service);
      final row = await database.cacheDao.getCachedTrack('song-0');
      expect(row!.filePath, kept);
      expect(File(kept!).readAsBytesSync(), [9, 9, 9]);
      expect(audioFiles(), [kept]);
    }, skip: !sqliteAvailable);

    test('joined while its stale job is removed: it downloads', () async {
      server.releaseAll();
      await (database.delete(
        database.songsTable,
      )..where((song) => song.id.equals('song-0'))).go();
      await enqueue('song-0');
      final service = buildService(queueDao: _StaleRemovalDao(database, join));
      await service.processQueuedDownloads();
      await finished(service);
      await expectOnlyDownload();
    }, skip: !sqliteAvailable);

    for (final downloaded in [false, true]) {
      test('joined while a rolling copy is promoted, new song '
          '${downloaded ? 'already downloaded' : 'not downloaded'}', () async {
        server.releaseAll();
        final rolling = File(p.join(supportDir.path, 'rolling', 'r.mp3'))
          ..createSync(recursive: true)
          ..writeAsBytesSync([9, 9, 9]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-0',
            filePath: rolling.path,
            fileSize: 3,
            format: 'mp3',
            lastAccessedAt: DateTime.now(),
            cacheType: CacheType.rolling,
            downloadStatus: DownloadStatus.complete,
          ),
        );
        await enqueue('song-0');
        String? kept;
        var joined = false;
        // The free space is asked for between the song's lookup and the copy.
        final service = buildService(
          readFreeBytes: (_) async {
            if (!joined) {
              joined = true;
              if (downloaded) kept = await putDownload('song-1');
              await database.songIdentityDao.remapSongIdentity(
                oldSongId: 'song-0',
                canonicalSongId: 'song-1',
                matchReason: 'recordingMbid',
                retainOldCacheFile: true,
              );
            }
            return null;
          },
        );
        await service.processQueuedDownloads();
        await finished(service);
        await expectOnlyDownload();
        if (kept != null) expect(audioFiles(), [kept]);
        expect(rolling.existsSync(), downloaded);
        expect(server.requests, isEmpty);
      }, skip: !sqliteAvailable);
    }

    test('a failed quality change of the new song stays', () async {
      await enqueue('song-0');
      await enqueue('song-1', status: DownloadStatus.failed, priority: 1);
      await join();
      final row = (await queue()).single;
      expect(
        (row.songId, row.status, row.priority),
        ('song-1', DownloadStatus.failed, 1),
      );
    }, skip: !sqliteAvailable);

    for (final unreadable in [false, true]) {
      test('the new song has a SAF download'
          '${unreadable ? ' that cannot be checked: kept, tried again' : ''}'
          ': the spare document goes', () async {
        const tree = 'content://fixture/tree/card';
        const kept = '$tree/document/kept';
        const spare = '$tree/document/new';
        final documents = {kept};
        Future<Object?> native(MethodCall call) async {
          final arguments = call.arguments as Map?;
          switch (call.method) {
            case 'validateWritableTree':
              return {
                'uri': tree,
                'canRead': true,
                'canWrite': true,
                'canReplace': true,
              };
            case 'exists':
              if (unreadable && arguments!['uri'] == kept) {
                throw PlatformException(code: 'SAF_PERMISSION_DENIED');
              }
              return documents.contains(arguments!['uri']);
            case 'delete':
              return documents.remove(arguments!['uri']);
            case 'findDocument':
              return null;
            case 'isDescendant':
              return false;
            case 'writeFromFile':
              if (!(arguments!['relativePath'] as String).endsWith('.mp3')) {
                return '$tree/document/index';
              }
              documents.add(spare);
              return spare;
            default:
              return null;
          }
        }

        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        for (final name in ['storage', 'playback']) {
          final channel = MethodChannel(
            'com.navis.app/permanent_download_$name',
          );
          messenger.setMockMethodCallHandler(channel, native);
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        }
        await enqueue('song-0');
        final service = buildService(
          isAndroid: true,
          customEnabled: () => true,
          customPath: () => tree,
        );
        unawaited(service.processQueuedDownloads());
        await waitUntil(() => server.requests.length == 1);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: kept,
            storageKind: const Value('androidSaf'),
            fileSize: 3,
            format: 'mp3',
            lastAccessedAt: DateTime.now(),
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
          ),
        );
        await join();
        server.releaseAll();
        if (unreadable) {
          await eventually(
            () async => (await queue()).single.failureReason != null,
          );
          // Queued again, not given up.
          final job = (await queue()).single;
          expect(
            (job.songId, job.status, job.retryCount),
            ('song-1', DownloadStatus.queued, 1),
          );
          expect(documents, {kept});
        } else {
          await eventually(() async => (await queue()).isEmpty);
          expect(documents, {kept});
        }
        await service.dispose();
        final row = await database.cacheDao.getCachedTrack('song-1');
        expect(row!.filePath, kept);
      }, skip: !sqliteAvailable);
    }

    test('during the transfer: the new song has the download', () async {
      final service = await running();
      await join();
      server.release('song-0');
      await finished(service);
      await expectOnlyDownload();
    }, skip: !sqliteAvailable);

    test('before the worker looked the song up: it still downloads', () async {
      server.releaseAll();
      await enqueue('song-0');
      final service = buildService(queueDao: _StalePickDao(database, join));
      await service.processQueuedDownloads();
      await finished(service);
      expect(requested(), ['song-1']);
      await expectOnlyDownload();
    }, skip: !sqliteAvailable);

    test('the new song has its own job: one download', () async {
      final service = await running();
      await enqueue('song-1');
      await join();
      server.release('song-0');
      // The dropped job ends first and leaves the other one to run.
      await eventually(() async => requested().length == 2);
      server.releaseAll();
      await finished(service);
      await expectOnlyDownload();
    }, skip: !sqliteAvailable);

    test(
      'the new song has a failed job: the running one replaces it',
      () async {
        final service = await running();
        await enqueue('song-1', status: DownloadStatus.failed);
        await join();
        server.releaseAll();
        await finished(service);
        expect(requested(), ['song-0']);
        await expectOnlyDownload();
      },
      skip: !sqliteAvailable,
    );

    test('the new song has a download already: it stays', () async {
      final service = await running();
      final kept = await putDownload('song-1');
      await join();
      server.release('song-0');
      await finished(service);
      expect(File(kept).readAsBytesSync(), [9, 9, 9]);
      expect(audioFiles(), [kept]);
      await expectOnlyDownload();
    }, skip: !sqliteAvailable);

    test('a quality change replaces the file of the new song', () async {
      await putDownload('song-0');
      final service = await running(priority: 1);
      await join();
      server.release('song-0');
      await finished(service);
      await expectOnlyDownload();
    }, skip: !sqliteAvailable);

    test('cancelled after the join: it stays cancelled', () async {
      final service = await running();
      await join();
      await service.cancelQueueItem((await queue()).single.id);
      server.releaseAll();
      await finished(service);
      expect(await database.select(database.cachedTracksTable).get(), isEmpty);
      expect(audioFiles(), isEmpty);
    }, skip: !sqliteAvailable);

    for (final (name, answer) in [('404', 404), ('an error document', 200)]) {
      test('$name for the old id is asked again under the new', () async {
        server.statusFor = (id) => id == 'song-0' && answer == 404 ? 404 : null;
        server.beforeResponse = () =>
            server.contentType = server.requests.length == 1 && answer == 200
            ? 'text/xml'
            : 'audio/mpeg';
        final service = await running();
        await join();
        server.releaseAll();
        await finished(service);
        expect(requested(), ['song-0', 'song-1']);
        await expectOnlyDownload();
        final song = await database.libraryDao.getSongById('song-1');
        expect(song!.catalogAvailability, isNot('suspectedMissing'));
      }, skip: !sqliteAvailable);
    }

    Future<DownloadService> actingLate(
      Future<void> Function(DownloadService) act,
    ) async {
      await enqueue('song-0');
      late final DownloadService service;
      service = buildService(
        queueDao: _PublishedDao(database, () => act(service)),
      );
      unawaited(service.processQueuedDownloads());
      await waitUntil(() => server.requests.length == 1);
      return service;
    }

    test('joined after publishing: the new song has the download', () async {
      final service = await actingLate((_) => join());
      server.release('song-0');
      await finished(service);
      await expectOnlyDownload();
    }, skip: !sqliteAvailable);

    test('joined after publishing to a paused job: no stray file', () async {
      await enqueue('song-1', status: DownloadStatus.paused);
      final service = await actingLate((_) => join());
      server.release('song-0');
      await eventually(
        () async => (await queue()).length == 1 && audioFiles().isEmpty,
      );
      await service.dispose();
      expect((await queue()).single.status, DownloadStatus.paused);
      expect(await database.select(database.cachedTracksTable).get(), isEmpty);
    }, skip: !sqliteAvailable);

    test('cancelled after publishing: no file and no record', () async {
      final service = await actingLate(
        (service) async => service.cancelQueueItem((await queue()).single.id),
      );
      server.release('song-0');
      await eventually(
        () async => (await queue()).isEmpty && audioFiles().isEmpty,
      );
      await service.dispose();
      expect(await database.select(database.cachedTracksTable).get(), isEmpty);
    }, skip: !sqliteAvailable);

    test('cancelled late: a file a record names stays', () async {
      final service = await actingLate(
        (service) async => service.cancelQueueItem((await queue()).single.id),
      );
      // The song's own download comes back where the new one goes.
      await eventually(() async => audioFiles().isNotEmpty);
      final part = audioFiles().single;
      final target = part.substring(0, part.length - downloadPartSuffix.length);
      expect(part, endsWith(downloadPartSuffix));
      File(target).writeAsBytesSync([9, 9, 9]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-0',
          filePath: target,
          fileSize: 3,
          format: 'mp3',
          lastAccessedAt: DateTime.now(),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        ),
      );
      server.release('song-0');
      await eventually(() async => (await queue()).isEmpty);
      await service.dispose();
      expect(File(target).existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    for (final downloaded in [false, true]) {
      test('a finished file found at start, new song '
          '${downloaded ? 'already downloaded' : 'not downloaded'}', () async {
        final file = File(
          p.join(supportDir.path, 'audio', 'permanent', 'finished.mp3'),
        )..createSync(recursive: true);
        file.writeAsBytesSync([1, 2, 3, 4]);
        final id = await enqueue('song-0', status: DownloadStatus.downloading);
        await database.downloadQueueDao.writeFinishJournal(
          id,
          jsonEncode({
            'phase': 'verified',
            'path': file.path,
            'size': 4,
            'sha256': sha256.convert([1, 2, 3, 4]).toString(),
            'format': 'mp3',
          }),
        );
        final kept = downloaded ? await putDownload('song-1') : null;
        await join();
        final service = buildService();
        await service.start();
        await finished(service);
        await expectOnlyDownload();
        // The start may file it under another name.
        final row = await database.cacheDao.getCachedTrack('song-1');
        expect(
          File(row!.filePath).readAsBytesSync(),
          downloaded ? [9, 9, 9] : [1, 2, 3, 4],
          reason: kept,
        );
        expect(server.requests, isEmpty);
      }, skip: !sqliteAvailable);
    }
  });

  group('without a sweep of unknown files', () {
    File file(String path) => File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);

    Directory appRoot() =>
        Directory(p.join(supportDir.path, 'audio', 'permanent'));

    test('a file and a folder Navis does not know survive a start', () async {
      final unknown = file(p.join(appRoot().path, 'Mine', 'Song.mp3'));
      final side = file('${unknown.path}.mime');
      final empty = Directory(p.join(appRoot().path, 'Empty'))
        ..createSync(recursive: true);

      await buildService().start();

      expect(unknown.existsSync(), isTrue);
      expect(side.existsSync(), isTrue);
      expect(empty.existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    test(
      'a download stored under another spelling of its folder survives a start',
      () async {
        final real = file(p.join(appRoot().path, 'Real', 'Song.flac'));
        final link = Link(p.join(appRoot().path, 'Linked'))
          ..createSync(real.parent.path);
        final stored = p.join(link.path, 'Song.flac');
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-0',
            filePath: stored,
            fileSize: 3,
            format: 'flac',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );

        await buildService().start();

        // The start may move it to its usual name; the row must still have it.
        final row = await database.cacheDao.getCachedTrack('song-0');
        expect(File(row!.filePath).readAsBytesSync(), [1, 2, 3]);
      },
      skip: !sqliteAvailable || Platform.isWindows,
    );

    // The record named the old file, so it goes like any replaced download.
    test(
      'an ordinary repeated download in another quality removes the old file, '
      'and the new one survives a restart',
      () async {
        server.releaseAll();
        await addSongs(1, suffix: 'flac');
        server.contentType = 'audio/flac';
        final service = buildService();
        await service.start();
        await service.enqueueSong('song-0');
        await service.processQueuedDownloads();
        final old = (await database.cacheDao.getCachedTrack('song-0'))!
            .filePath;

        server.contentType = 'audio/ogg';
        await service.enqueueSongs(['song-0'], quality: '192', format: 'opus');
        await service.processQueuedDownloads();
        final replaced = (await database.cacheDao.getCachedTrack('song-0'))!;
        expect(replaced.format, 'opus');
        expect(replaced.filePath, isNot(old));
        expect(File(old).existsSync(), isFalse);

        await service.stop();
        await buildService().start();
        expect(File(old).existsSync(), isFalse);
        expect(File(replaced.filePath).existsSync(), isTrue);
      },
      skip: !sqliteAvailable,
    );
  });
}

class _MockApi extends Mock implements SubsonicApiClient;

class _RecordingArtworkStore extends _OfflineArtworkStore {
  new(super.root);

  final apis = <SubsonicApiClient>[];

  @override
  Future<bool> ensure(String? coverArtId, SubsonicApiClient source) async {
    apis.add(source);
    return false;
  }
}

/// A folder on a drive that never answers.
class _HungDirectory extends Fake implements Directory {
  @override
  Future<String> resolveSymbolicLinks() => Completer<String>().future;
}
