import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/database_repair/database_repair_provider.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../helpers/damaged_database_fakes.dart';

class _RecordingSignOut implements SignOutService {
  new(this.calls, {this.fail = false});

  final List<String> calls;
  final bool fail;

  @override
  Future<void> get pendingSignOut async {}

  @override
  Future<void> signOut({required bool wipeLocalData}) async {
    calls.add('signOut(wipe=$wipeLocalData)');
    if (fail) throw StateError('teardown failed');
  }
}

class _RecordingServerConfig extends ServerConfigNotifier {
  new(this.calls);

  final List<String> calls;

  @override
  Future<ServerConfigModel?> build() async => null;

  @override
  Future<void> refresh() async => calls.add('refresh');
}

class _RecordingBootstrap extends AudioBootstrapController {
  new(this.calls);

  final List<String> calls;

  @override
  AudioBootstrapState build() => const AudioBootstrapState.initializing();

  @override
  Future<void> retry() async => calls.add('bootstrapRetry');
}

ProviderContainer _container(
  DamagedDatabaseFake database,
  List<String> calls, {
  bool signOutFails = false,
}) {
  final container = ProviderContainer(
    overrides: <Override>[
      navisDatabaseProvider.overrideWithValue(database),
      signOutServiceProvider.overrideWithValue(
        _RecordingSignOut(calls, fail: signOutFails),
      ),
      serverConfigProvider.overrideWith(() => _RecordingServerConfig(calls)),
      audioBootstrapControllerProvider.overrideWith(
        () => _RecordingBootstrap(calls),
      ),
    ],
  );
  // The bootstrap exists in the running app; the repair restarts it.
  container.read(audioBootstrapControllerProvider);
  addTearDown(container.dispose);
  return container;
}

void main() {
  test(
    'repair runs re-verify, sign-out, repair, refresh in that order',
    () async {
      final calls = <String>[];
      final database = DamagedDatabaseFake(calls: calls);
      final container = _container(database, calls);

      await container.read(databaseRepairControllerProvider.notifier).repair();

      expect(calls, <String>[
        'reverify',
        'signOut(wipe=false)',
        'repair',
        'refresh',
        'bootstrapRetry',
      ]);
      expect(
        container.read(databaseRepairControllerProvider),
        DatabaseRepairStatus.idle,
      );
    },
  );

  test('a clean re-verify returns to the app without signing out', () async {
    final calls = <String>[];
    final database = DamagedDatabaseFake(
      calls: calls,
      verdict: DamageVerdict.clean,
    );
    final container = _container(database, calls);
    container.listen(databaseDamageProvider, (_, _) {});

    await container.read(databaseRepairControllerProvider.notifier).repair();

    expect(calls, <String>['reverify', 'invalidate', 'bootstrapRetry']);
    expect(container.read(databaseDamageProvider), isNull);
    expect(
      container.read(databaseRepairControllerProvider),
      DatabaseRepairStatus.idle,
    );
  });

  test(
    'an inconclusive re-verify destroys nothing and offers a retry',
    () async {
      final calls = <String>[];
      final database = DamagedDatabaseFake(
        calls: calls,
        verdict: DamageVerdict.unknown,
      );
      final container = _container(database, calls);

      await container.read(databaseRepairControllerProvider.notifier).repair();

      expect(calls, <String>['reverify']);
      expect(calls, isNot(contains('bootstrapRetry')));
      expect(
        container.read(databaseRepairControllerProvider),
        DatabaseRepairStatus.failed,
      );
    },
  );

  test(
    'a failed teardown still repairs: every repair ends signed out',
    () async {
      final calls = <String>[];
      final container = _container(
        DamagedDatabaseFake(calls: calls),
        calls,
        signOutFails: true,
      );

      await container.read(databaseRepairControllerProvider.notifier).repair();

      expect(
        calls,
        containsAllInOrder(<String>['signOut(wipe=false)', 'repair']),
      );
      expect(
        container.read(databaseRepairControllerProvider),
        DatabaseRepairStatus.idle,
      );
    },
  );

  test(
    'a failed repair keeps the block; the next tap retries from the top',
    () async {
      final calls = <String>[];
      final database = DamagedDatabaseFake(calls: calls)
        ..repairFailures.add(const FileSystemException('locked'));
      final container = _container(database, calls);
      container.listen(databaseDamageProvider, (_, _) {});
      final controller = container.read(
        databaseRepairControllerProvider.notifier,
      );

      await controller.repair();

      expect(
        container.read(databaseRepairControllerProvider),
        DatabaseRepairStatus.failed,
      );
      expect(container.read(databaseDamageProvider), isNotNull);
      expect(calls, isNot(contains('refresh')));
      expect(calls, isNot(contains('bootstrapRetry')));

      calls.clear();
      await controller.repair();

      expect(calls, <String>[
        'reverify',
        'signOut(wipe=false)',
        'repair',
        'refresh',
        'bootstrapRetry',
      ]);
      expect(container.read(databaseDamageProvider), isNull);
      expect(
        container.read(databaseRepairControllerProvider),
        DatabaseRepairStatus.idle,
      );
    },
  );

  test('a second tap while repairing does not start another repair', () async {
    final calls = <String>[];
    final gate = Completer<void>();
    final database = DamagedDatabaseFake(calls: calls)
      ..reverifyGate = gate.future;
    final container = _container(database, calls);
    final controller = container.read(
      databaseRepairControllerProvider.notifier,
    );

    final first = controller.repair();
    final second = controller.repair();
    gate.complete();
    await Future.wait([first, second]);

    expect(calls.where((c) => c == 'repair'), hasLength(1));
  });

  test('the damage provider mirrors the database and clears with it', () async {
    final database = DamagedDatabaseFake(damaged: false);
    final container = _container(database, <String>[]);
    final seen = <DatabaseDamage?>[];
    container.listen(databaseDamageProvider, (_, next) => seen.add(next));
    expect(container.read(databaseDamageProvider), isNull);

    final damage = DamagedDatabaseFake.testDamage();
    database.damageValue = damage;
    expect(container.read(databaseDamageProvider), same(damage));

    database.damageValue = null;
    expect(seen, <DatabaseDamage?>[damage, null]);
  });
}
