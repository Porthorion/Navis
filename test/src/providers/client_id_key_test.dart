import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../helpers/library_sync_fakes.dart';
import '../../helpers/test_database.dart';

// A client built with a stale key would be refused by every sync of the
// session, so the key must be loaded whenever a profile reaches the client.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final profile = ServerConfigTableCompanion.insert(
    url: 'https://example.com',
    username: 'alice',
    apiVersion: '1.16.1',
    idKey: const Value('bbbbbbbb'),
    isAuthenticated: const Value(true),
  );

  for (final added in ['before the session', 'after the keys were loaded']) {
    test('the client has the key of a profile stored $added', () async {
      final db = createTestDatabase();
      addTearDown(db.close);
      final credentials = FakeSyncCredentialStore();
      await credentials.savePassword('secret');
      if (added == 'before the session') {
        await db.into(db.serverConfigTable).insert(profile);
      } else {
        await db.serverDao.loadIdKeys();
        await db.serverDao.saveServer(profile);
      }
      final container = ProviderContainer(
        overrides: withTestDatabase(
          db,
          overrides: [
            networkTypeProvider.overrideWithValue(NetworkType.wifi),
            serverConfigRepositoryProvider.overrideWithValue(
              ServerConfigRepository(db, credentials: credentials),
            ),
          ],
        ),
      );
      addTearDown(container.dispose);
      await container.read(serverConfigProvider.future);

      expect(container.read(subsonicApiProvider)?.idKey, 'bbbbbbbb');
    });
  }
}
