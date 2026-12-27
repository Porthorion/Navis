import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:navis/src/features/integrations/data/integration_guard_interceptor.dart';
import 'package:navis/src/features/settings/data/update_install_mode.dart';
import 'package:navis/src/features/settings/data/update_service.dart';
import 'package:navis/src/features/settings/data/update_scripts.dart';
import 'package:navis/src/features/settings/domain/update_delivery.dart';
import 'package:navis/src/features/settings/domain/update_info.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:navis/src/features/integrations/domain/update_source.dart';
import 'package:path/path.dart' as p;

class _ArtifactAdapter implements HttpClientAdapter {
  new(this.bytes);
  List<int> bytes;
  final List<RequestOptions> requests = [];
  String? redirect;
  int status = 200;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (requests.length == 1 && redirect != null) {
      return ResponseBody.fromBytes(
        [],
        302,
        headers: {
          'location': [redirect!],
        },
      );
    }
    return ResponseBody.fromBytes(
      bytes,
      status,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const url = '${AppConstants.updateBaseUrl}releases/v1.5.1/navis.zip';
  final bytes = List<int>.generate(123, (i) => i);
  late Directory temp;
  late _ArtifactAdapter adapter;
  late Dio dio;
  late UpdateService service;

  UpdateInfo info({String? downloadUrl, String? hash, int? size}) => UpdateInfo(
    tagName: 'v1.5.1',
    htmlUrl: AppConstants.updateManualDownloadUrl,
    delivery: UpdateDelivery.desktopSelfUpdate,
    downloadUrl: downloadUrl ?? url,
    assetFileName: 'navis.zip',
    sha256: hash ?? crypto.sha256.convert(bytes).toString(),
    size: size ?? bytes.length,
  );

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('navis_update_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => temp.path);
    adapter = _ArtifactAdapter(bytes);
    dio = Dio()..httpClientAdapter = adapter;
    service = UpdateService(dio: dio);
  });

  tearDown(() async {
    dio.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  for (final host in [
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  ]) {
    test('GitHub redirect to $host still rejects SHA-256 mismatch', () async {
      adapter.redirect = 'https://$host/artifact?token=fixture';
      service = UpdateService(dio: dio, source: UpdateSource.github);
      await expectLater(
        service.downloadArtifact(
          info(
            downloadUrl: 'https://github.com/Porthorion/Navis/releases/download/v1.5.1/navis.zip',
            hash: '0' * 64,
          ),
        ),
        throwsA(isA<UpdateIntegrityException>()),
      );
      expect(adapter.requests.map((r) => r.uri.host), ['github.com', host]);
      expect(adapter.requests.every((r) => !r.followRedirects), isTrue);
      expect(temp.listSync(recursive: true).whereType<File>(), isEmpty);
    });
  }

  for (final status in [404, 410]) {
    test('a $status surfaces as DioException and leaves no file', () async {
      adapter.status = status;
      await expectLater(
        service.downloadArtifact(info()),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            status,
          ),
        ),
      );
      expect(temp.listSync(recursive: true).whereType<File>(), isEmpty);
    });
  }

  test('redirect to an untrusted host is rejected before contact', () async {
    adapter.redirect = 'https://evil.com/artifact';
    await expectLater(
      service.downloadArtifact(info()),
      throwsA(isA<DioException>()),
    );
    expect(adapter.requests, hasLength(1));
  });

  test('GitHub prefix is rejected by the Porthorion source', () async {
    await expectLater(
      service.downloadArtifact(
        info(
          downloadUrl: 'https://github.com/Porthorion/Navis/releases/download/v1.5.1/navis.zip',
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect(adapter.requests, isEmpty);
  });

  test('desktop downloads reuse a verified private dir instead of shared navis_updates', () async {
    final shared = await Directory(p.join(temp.path, 'navis_updates')).create();
    final chmod = await Process.run('chmod', ['777', shared.path]);
    expect(chmod.exitCode, 0);
    expect(shared.statSync().mode & 0x1ff, 0x1ff);

    final first = await service.downloadArtifact(info());
    expect(adapter.requests, hasLength(1));
    final second = await service.downloadArtifact(info());
    final firstDir = Directory(p.dirname(first));
    expect(second, first);
    expect(adapter.requests, hasLength(1));
    expect(p.dirname(firstDir.path), temp.path);
    expect(p.basename(firstDir.path), startsWith('navis_update_'));
    expect(firstDir.statSync().mode & 0x1ff, 0x1c0);
    expect(shared.listSync(), isEmpty);
    expect(await File(first).readAsBytes(), bytes);
    expect(await File(second).readAsBytes(), bytes);
  }, skip: Platform.isWindows);

  test(
    'reuses a case-insensitive digest with completion and no network usage',
    () async {
      final reportedBytes = <int>[];
      service = UpdateService(
        dio: dio,
        networkUsageReporter: ({required category, required bytes, operation}) {
          reportedBytes.add(bytes);
        },
      );
      final first = await service.downloadArtifact(
        info(hash: crypto.sha256.convert(bytes).toString().toUpperCase()),
      );
      expect(adapter.requests, hasLength(1));
      expect(reportedBytes, [bytes.length]);

      final progress = <double>[];
      final second = await service.downloadArtifact(
        info(),
        onProgress: progress.add,
      );

      expect(second, first);
      expect(adapter.requests, hasLength(1));
      expect(reportedBytes, [bytes.length]);
      expect(progress, [1.0]);
      expect(await File(second).readAsBytes(), bytes);
    },
  );

  test(
    're-downloads when the remembered file has been tampered with',
    () async {
      final first = await service.downloadArtifact(info());
      expect(adapter.requests, hasLength(1));
      await File(first).writeAsBytes(List<int>.filled(bytes.length, 0));

      final second = await service.downloadArtifact(info());

      expect(adapter.requests, hasLength(2));
      expect(File(first).existsSync(), isFalse);
      expect(await File(second).readAsBytes(), bytes);
      await service.verifyArtifact(second, info());
    },
  );

  test('re-downloads when the remembered file has been deleted', () async {
    final first = await service.downloadArtifact(info());
    expect(adapter.requests, hasLength(1));
    await File(first).delete();

    final second = await service.downloadArtifact(info());

    expect(adapter.requests, hasLength(2));
    expect(await File(second).readAsBytes(), bytes);
    await service.verifyArtifact(second, info());
  });

  test(
    'a different digest deletes the old private work dir before downloading',
    () async {
      final first = await service.downloadArtifact(info());
      expect(adapter.requests, hasLength(1));
      final oldDir = File(first).parent;
      await File(p.join(oldDir.path, 'leftover-script.sh'))
          .writeAsString('stale');
      final newerBytes = bytes.reversed.toList();
      final newerInfo = info(
        hash: crypto.sha256.convert(newerBytes).toString(),
      );
      adapter.bytes = newerBytes;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(oldDir.existsSync(), isFalse);
            handler.next(options);
          },
        ),
      );

      final second = await service.downloadArtifact(newerInfo);

      expect(adapter.requests, hasLength(2));
      expect(File(second).parent.path, isNot(oldDir.path));
      expect(oldDir.existsSync(), isFalse);
      expect(await File(second).readAsBytes(), newerBytes);
      await service.verifyArtifact(second, newerInfo);
    },
    skip: Platform.isAndroid,
  );

  test(
    'Linux extraction stages inside the downloaded artifact private dir',
    () async {
      // This deliberately invalid archive fails before any updater launches.
      final downloadedPath = await service.downloadArtifact(info());
      await expectLater(
        service.applyDesktopUpdate(
          downloadedPath,
          UpdateInstallMode.linuxPortable,
        ),
        throwsA(isA<ProcessException>()),
      );
      final workDir = p.dirname(downloadedPath);
      expect(Directory(p.join(workDir, 'staging')).existsSync(), isTrue);
      expect(temp.listSync(), hasLength(1));
    },
    skip: !Platform.isLinux,
  );

  test(
    'cleanup removes stale update work dirs and preserves unrelated dirs',
    () async {
      final stale = await Directory(p.join(temp.path, 'navis_update_stale'))
          .create();
      await File(p.join(stale.path, 'artifact.zip')).writeAsString('stale');
      final legacy = await Directory(
        p.join(temp.path, 'navis_update_staging_123'),
      ).create();
      final unrelated = await Directory(p.join(temp.path, 'unrelated'))
          .create();
      await UpdateService.cleanupStaledUpdates();
      expect(stale.existsSync(), isFalse);
      expect(legacy.existsSync(), isFalse);
      expect(unrelated.existsSync(), isTrue);
    },
  );

  /// Runs the startup cleanup as if Navis were installed in [appDir].
  Future<void> cleanupIn(Directory appDir) {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    return IOOverrides.runZoned(
      UpdateService.cleanupStaledUpdates,
      createDirectory: (path) => IOOverrides.runWithIOOverrides(
        () => Directory(path.replaceFirst(exeDir, appDir.path)),
        _RealIO(),
      ),
      createFile: (path) => IOOverrides.runWithIOOverrides(
        () => File(path.replaceFirst(exeDir, appDir.path)),
        _RealIO(),
      ),
    );
  }

  group('cleanup beside the executable', () {
    late Directory root;
    late Directory apps;
    late Directory own;

    Future<File> file(String path) async {
      final file = File(p.join(root.path, path));
      await file.create(recursive: true);
      return file;
    }

    setUp(() async {
      root = await Directory.systemTemp.createTemp('navis_beside_');
      addTearDown(() => root.delete(recursive: true));
      apps = await Directory(p.join(root.path, 'apps')).create();
      own = Directory(p.join(apps.path, '.navis-update'));
    });

    test('removes only the finished work folder of an update', () async {
      final photo = await file('apps/photos.backup/a.jpg');
      // The old updater renamed the whole folder, user files included.
      final parked = await file('apps.backup/tax-2026.pdf');
      await file('apps/.navis-update/old/navis');
      final list = await file('apps/data/.navis-files');
      await list.writeAsString('navis\u0000lib/libapp.so\u0000');
      await cleanupIn(apps);
      expect(own.existsSync(), isFalse);
      expect(photo.existsSync(), isTrue);
      expect(parked.existsSync(), isTrue);
    });

    test('keeps the work folder of a half-finished update', () async {
      final old = await file('apps/.navis-update/old/navis');
      final list = await file('apps/data/.navis-files');
      await list.writeAsString('navis\u0000.navis-update/swap\u0000');
      await cleanupIn(apps);
      expect(old.existsSync(), isTrue);
    });

    test('keeps the work folder of a running update', () async {
      final lock = await file('apps/.navis-update/pid');
      await lock.writeAsString('$pid\n');
      await cleanupIn(apps);
      expect(lock.existsSync(), isTrue);
    });
  }, skip: !Platform.isLinux);

  group('Linux folder check', () {
    late String exe;

    setUp(() async {
      final root = await Directory.systemTemp.createTemp('navis_folder_');
      addTearDown(() async {
        await Process.run('chmod', ['-R', 'u+w', root.path]);
        await root.delete(recursive: true);
      });
      exe = p.join(root.path, 'navis');
      for (final name in ['lib', 'data']) {
        await Directory(p.join(root.path, name)).create();
      }
    });

    test('accepts a normal unpacked folder', () {
      expect(canReplaceLinuxBundle(exe), isTrue);
    });

    test('refuses a renamed executable', () {
      expect(canReplaceLinuxBundle('$exe-1.5'), isFalse);
    });

    test('refuses a read-only or linked lib folder', () async {
      final lib = p.join(p.dirname(exe), 'lib');
      await Process.run('chmod', ['555', lib]);
      expect(canReplaceLinuxBundle(exe), isFalse);
      await Directory(lib).delete();
      await Link(lib).create(p.join(p.dirname(exe), 'data'));
      expect(canReplaceLinuxBundle(exe), isFalse);
    });
  }, skip: !Platform.isLinux);

  test('cleanup does not follow top-level or nested symlinks', () async {
    final outside = await Directory.systemTemp.createTemp(
      'navis_cleanup_target_',
    );
    addTearDown(() => outside.delete(recursive: true));
    final marker = await File(p.join(outside.path, 'keep'))
        .writeAsString('keep');
    final topLink = await Link(p.join(temp.path, 'navis_update_link'))
        .create(outside.path);
    final stale = await Directory(p.join(temp.path, 'navis_update_stale'))
        .create();
    await Link(p.join(stale.path, 'nested')).create(outside.path);

    await UpdateService.cleanupStaledUpdates();

    expect(topLink.existsSync(), isTrue);
    expect(stale.existsSync(), isFalse);
    expect(await marker.readAsString(), 'keep');
  }, skip: Platform.isWindows);

  test('SHA-256 mismatch throws and deletes downloaded file', () async {
    await expectLater(
      service.downloadArtifact(info(hash: '0' * 64)),
      throwsA(isA<UpdateIntegrityException>()),
    );
    expect(adapter.requests, hasLength(1));
    expect(temp.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('size mismatch throws and deletes downloaded file', () async {
    await expectLater(
      service.downloadArtifact(info(size: bytes.length + 1)),
      throwsA(isA<UpdateIntegrityException>()),
    );
    expect(adapter.requests, hasLength(1));
    expect(temp.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  for (final offHost in [
    'https://evil.com/navis.zip',
    'http://downloads.porthorion.com/navis/navis.zip',
    'https://downloads.porthorion.com.evil/navis/navis.zip',
  ]) {
    test('refuses $offHost before any request', () async {
      await expectLater(
        service.downloadArtifact(info(downloadUrl: offHost)),
        throwsA(isA<StateError>()),
      );
      expect(adapter.requests, isEmpty);
      expect(temp.listSync(), isEmpty);
    });
  }

  test(
    'matching size and SHA-256 returns verified file, including small files',
    () async {
      final progress = <double>[];
      final path = await service.downloadArtifact(
        info(),
        onProgress: progress.add,
      );
      expect(await File(path).readAsBytes(), bytes);
      expect(
        adapter.requests.single.extra,
        containsPair(navisUserInitiatedExtraKey, true),
      );
      expect(progress.last, 1);
    },
  );

  test('SHA-256 comparison is case insensitive', () async {
    final path = await service.downloadArtifact(
      info(hash: crypto.sha256.convert(bytes).toString().toUpperCase()),
    );
    expect(await File(path).readAsBytes(), bytes);
  });

  test('missing integrity metadata refuses download', () async {
    await expectLater(
      service.downloadArtifact(
        const UpdateInfo(
          tagName: 'v1.5.1',
          htmlUrl: AppConstants.updateManualDownloadUrl,
          delivery: UpdateDelivery.desktopSelfUpdate,
          downloadUrl: url,
          sha256: null,
          size: null,
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect(adapter.requests, isEmpty);
  });

  group('Linux package apply', () {
    const hash =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const artifact = r'/tmp/package $(literal) name.deb';

    for (final mode in [
      UpdateInstallMode.linuxDeb,
      UpdateInstallMode.linuxRpm,
    ]) {
      test(
        '$mode checks elevator availability instead of directory writes',
        () async {
          final bin = await Directory(p.join(temp.path, 'bin')).create();
          final elevator = File(p.join(bin.path, 'pkexec'));
          final updater = UpdateService(executableSearchPath: bin.path);
          expect(updater.canApplyUpdate(mode), isFalse);
          await elevator.writeAsString('#!/bin/sh\nexit 0\n');
          expect(
            (await Process.run('chmod', ['700', elevator.path])).exitCode,
            0,
          );
          expect(updater.canApplyUpdate(mode), isTrue);
          expect(
            updater.canApplyUpdate(UpdateInstallMode.linuxPackageManaged),
            isFalse,
          );
        },
        skip: !Platform.isLinux,
      );

      test(
        '$mode invokes one positional-argument root script and relaunches',
        () async {
          var relaunched = false;
          var savedFirst = false;
          var calls = 0;
          final updater = UpdateService(
            processRunner: (exe, args) async {
              calls++;
              expect(exe, 'pkexec');
              expect(args, [
                '/bin/sh',
                '-c',
                linuxPackageInstallScript,
                'navis-update',
                artifact,
                hash,
                if (mode == UpdateInstallMode.linuxDeb) 'deb' else 'rpm',
              ]);
              return ProcessResult(1, 0, '', '');
            },
            relaunchAndExit: () => relaunched = true,
            beforeExit: () async {
              await Future<void>.delayed(Duration.zero);
              savedFirst = !relaunched;
            },
          );
          await updater.applyDesktopUpdate(
            artifact,
            mode,
            expectedSha256: hash,
          );
          expect(calls, 1);
          expect(relaunched, isTrue);
          expect(savedFirst, isTrue);
        },
      );
    }

    for (final code in [126, 127, 10, 11, 23]) {
      test(
        'exit $code maps to the expected failure without relaunch',
        () async {
          var relaunched = false;
          final logs = <LogEvent>[];
          void recordLog(LogEvent event) => logs.add(event);
          Logger.addLogListener(recordLog);
          addTearDown(() => Logger.removeLogListener(recordLog));
          final updater = UpdateService(
            processRunner: (_, _) async =>
                ProcessResult(1, code, '', 'installer stderr $code'),
            relaunchAndExit: () => relaunched = true,
          );
          final matcher = switch (code) {
            126 => isA<UpdateCancelledException>(),
            127 || 11 => isA<UpdateElevationUnavailableException>(),
            10 => isA<UpdateIntegrityException>(),
            _ => isA<ProcessException>().having(
              (e) => e.errorCode,
              'code',
              code,
            ),
          };
          await expectLater(
            updater.applyDesktopUpdate(
              artifact,
              UpdateInstallMode.linuxDeb,
              expectedSha256: hash,
            ),
            throwsA(matcher),
          );
          expect(relaunched, isFalse);
          if (code == 126 || code == 127) {
            expect(
              logs.any(
                (event) =>
                    event.message.toString().contains('installer stderr $code'),
              ),
              isTrue,
            );
          }
        },
      );
    }

    test(
      'normalizes the signed digest to lowercase for the root script',
      () async {
        final updater = UpdateService(
          processRunner: (_, args) async {
            expect(args[5], hash);
            return ProcessResult(1, 0, '', '');
          },
          relaunchAndExit: () {},
        );
        await updater.applyDesktopUpdate(
          artifact,
          UpdateInstallMode.linuxDeb,
          expectedSha256: hash.toUpperCase(),
        );
      },
    );

    test('missing elevator is unavailable', () async {
      final updater = UpdateService(
        processRunner: (exe, args) async {
          throw ProcessException(exe, args);
        },
      );
      await expectLater(
        updater.applyDesktopUpdate(
          artifact,
          UpdateInstallMode.linuxDeb,
          expectedSha256: hash,
        ),
        throwsA(isA<UpdateElevationUnavailableException>()),
      );
    });

    for (final mode in UpdateInstallMode.values.where(
      isLinuxSystemPackageMode,
    )) {
      for (final missingHash in <String?>[null, '']) {
        test('$mode refuses hash=$missingHash before elevation', () async {
          final updater = UpdateService(
            processRunner: (_, _) async => fail('Elevated without hash'),
          );
          await expectLater(
            updater.applyDesktopUpdate(
              artifact,
              mode,
              expectedSha256: missingHash,
            ),
            throwsA(isA<UpdateIntegrityException>()),
          );
        });
      }
    }

    test('unknown package owner never invokes elevation', () async {
      final updater = UpdateService(
        processRunner: (_, _) async => fail('Unknown owner elevated'),
      );
      expect(
        updater.canApplyUpdate(UpdateInstallMode.linuxPackageManaged),
        isFalse,
      );
      await expectLater(
        updater.applyDesktopUpdate(
          artifact,
          UpdateInstallMode.linuxPackageManaged,
          expectedSha256: hash,
        ),
        throwsUnsupportedError,
      );
    });
  });

  for (final defines in <String?>[null, '']) {
    test('release accepts empty/unset inherited defines: $defines', () async {
      final environment = Map<String, String>.of(Platform.environment)
        ..remove('NAVIS_TEST_UPDATE_ELEVATOR')
        ..remove('DART_DEFINES');
      if (defines != null) environment['DART_DEFINES'] = defines;
      final result = await Process.run(
        'bash',
        ['tool/release.sh'],
        environment: environment,
        includeParentEnvironment: false,
      );
      expect(result.exitCode, 1);
      expect(result.stdout, contains('Usage: ./tool/release.sh'));
      expect(result.stderr, isNot(contains('unbound variable')));
    }, skip: Platform.isWindows);
  }

  for (final encoded in [false, true]) {
    test(
      'release refuses test elevator with encoded define=$encoded',
      () async {
        final result = await Process.run(
          'bash',
          ['tool/release.sh'],
          environment: {
            if (encoded)
              'DART_DEFINES': base64Encode(
                utf8.encode('NAVIS_TEST_UPDATE_ELEVATOR=/test/elevator'),
              )
            else
              'NAVIS_TEST_UPDATE_ELEVATOR': '/test/elevator',
          },
        );
        expect(result.exitCode, 1);
        expect(
          '${result.stdout}${result.stderr}',
          contains('NAVIS_TEST_UPDATE_ELEVATOR is test-only'),
        );
      },
      skip: Platform.isWindows,
    );
  }
}

final class _RealIO extends IOOverrides;
