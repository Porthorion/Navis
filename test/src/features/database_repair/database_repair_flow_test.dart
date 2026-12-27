import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/database_repair/database_repair_provider.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:path/path.dart' as p;

import '../../../helpers/corrupt_database_fixture.dart';

class _Credentials implements SecureCredentialStore {
  @override
  Future<void> clearPassword({String idKey = ''}) async {}

  @override
  Future<String?> readPassword({String idKey = ''}) async => null;

  @override
  Future<void> savePassword(String password, {String idKey = ''}) async {}
}

class _ServerConfig extends ServerConfigNotifier {
  new(this.events);

  final List<String> events;

  @override
  Future<ServerConfigModel?> build() async => null;

  @override
  Future<void> refresh() async => events.add('refresh');
}

void main() {
  test(
    'a really blocked database: sign-out fails fast, then the file is swapped, '
    'in that order',
    () async {
      final directory = await Directory.systemTemp.createTemp('navis-flow-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, 'navis.sqlite'));
      healthyDatabase(file);
      final first = NavisDatabase.atPath(file.path);
      await first.customSelect('SELECT 1').get();
      await first.close();
      garbagePage(file, 'items');

      final events = <String>[];
      final database = NavisDatabase.atPath(
        file.path,
        renameFile: (source, destination) async {
          events.add('rename');
          await source.rename(destination);
        },
      );
      addTearDown(database.close);
      await expectLater(
        database.customSelect('SELECT * FROM items').get(),
        throwsA(anything),
      );
      for (var i = 0; i < 100 && database.damage.value == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(database.damage.value, isNotNull);

      final container = ProviderContainer(
        overrides: <Override>[
          navisDatabaseProvider.overrideWithValue(database),
          // The real teardown against the blocked database, with its step
          // bounds scaled down so a hang fails fast.
          signOutServiceProvider.overrideWithValue(
            SessionLifecycleService(
              credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
              serverConfigRepository: ServerConfigRepository(
                database,
                credentials: _Credentials(),
              ),
              database: database,
              timeoutScale: 0.02,
              onTransition: (transition) {
                if (transition == SessionTransition.idle) {
                  events.add('signedOut');
                }
              },
            ),
          ),
          serverConfigProvider.overrideWith(() => _ServerConfig(events)),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(databaseRepairControllerProvider.notifier)
          .repair()
          .timeout(const Duration(seconds: 60));

      expect(
        container.read(databaseRepairControllerProvider),
        DatabaseRepairStatus.idle,
      );
      expect(events.first, 'signedOut');
      expect(events.indexOf('signedOut'), lessThan(events.indexOf('rename')));
      expect(events.last, 'refresh');
      expect(File('${file.path}.corrupt').existsSync(), isTrue);
      expect(damageMarkerFile(file).existsSync(), isFalse);
      expect(readoptMarkerFile(file).existsSync(), isTrue);
      expect(database.damage.value, isNull);
      expect(
        await database.customSelect('SELECT COUNT(*) c FROM songs').get(),
        isNotEmpty,
      );
    },
  );
}
