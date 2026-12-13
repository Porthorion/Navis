import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/performance/data/performance_channel.dart';
import 'package:navis/src/features/performance/domain/performance_mode.dart';
import 'package:navis/src/features/performance/presentation/performance_mode_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/sync_diagnostics_overrides.dart';

import '../../../../helpers/test_database.dart';

const _gib = 1024 * 1024 * 1024;

DeviceProfile _weakProfile() => DeviceProfile.fromMap(const <Object?, Object?>{
  'isLowRamDevice': true,
  'totalMemBytes': 2 * _gib,
  'cores': 8,
  'sdkInt': 34,
});

DeviceProfile _capableProfile() => DeviceProfile.fromMap(
  const <Object?, Object?>{'totalMemBytes': 8 * _gib, 'cores': 8, 'sdkInt': 34},
);

class _FakeChannel extends PerformanceChannel {
  new({this.profile, this.power});

  Future<DeviceProfile?>? profile;
  ({ThermalLevel thermal, bool powerSave})? power;
  int profileCalls = 0;
  int powerCalls = 0;
  Exception? profileError;
  bool powerMissing = false;

  @override
  Future<DeviceProfile?> getPerformanceProfile() {
    profileCalls++;
    if (profileError != null) throw profileError!;
    return profile ?? Future<DeviceProfile?>.value();
  }

  @override
  Future<({ThermalLevel thermal, bool powerSave})?> getPowerState() async {
    powerCalls++;
    if (powerMissing) throw MissingPluginException();
    return power;
  }

  @override
  Future<void> setRefreshRateCap({required bool capped}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NavisDatabase database;
  late DateTime clock;

  setUp(() {
    database = createTestDatabase();
    clock = DateTime(2026, 12, 13, 12);
    addTearDown(database.close);
  });

  ProviderContainer containerFor(
    _FakeChannel channel, {
    List<Override> extra = const <Override>[],
  }) {
    final container = ProviderContainer(
      overrides: [
        navisDatabaseProvider.overrideWith((ref) => database),
        performanceChannelProvider.overrideWithValue(channel),
        nowProvider.overrideWithValue(() => clock),
        ...extra,
      ],
    );
    addTearDown(container.dispose);
    // Riverpod 3 pauses unlistened providers.
    container.listen(performanceModeProvider, (_, _) {});
    return container;
  }

  Future<int?> row(int id) => database.cacheSystemStateDao.getVersion(id: id);

  test('an absent row is Auto, and the preference round-trips row 4', () async {
    final container = containerFor(_FakeChannel());
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.ready;
    expect(
      container.read(performanceModeProvider).preference,
      PerformanceModePreference.auto,
    );

    await notifier.setPreference(PerformanceModePreference.on);
    expect(await row(CacheSystemStateDao.performanceModeId), 1);
    await notifier.setPreference(PerformanceModePreference.off);
    expect(await row(CacheSystemStateDao.performanceModeId), 2);

    final restarted = containerFor(_FakeChannel());
    await restarted.read(performanceModeProvider.notifier).ready;
    expect(
      restarted.read(performanceModeProvider).preference,
      PerformanceModePreference.off,
    );

    await notifier.setPreference(PerformanceModePreference.auto);
    expect(await row(CacheSystemStateDao.performanceModeId), isNull);
  });

  test('toggling the mode leaves the stored settings untouched', () async {
    await AppSettingsDao(database)
        .updateDynamicAlbumColorEnabled(enabled: true);
    Future<String> stored() async =>
        (await database.select(database.appSettingsTable).get())
            .map((r) => r.toJson().toString())
            .join();
    final before = await stored();
    expect(before, contains('dynamicAlbumColorEnabled: true'));

    final container = containerFor(_FakeChannel());
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.setPreference(PerformanceModePreference.on);
    expect(container.read(performanceModeActiveProvider), isTrue);
    await notifier.setPreference(PerformanceModePreference.off);
    expect(container.read(performanceModeActiveProvider), isFalse);

    expect(await stored(), before);
  });

  test('an Auto verdict never touches row 4', () async {
    final container = containerFor(
      _FakeChannel(profile: Future.value(_weakProfile())),
    );
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.runCheck();

    final state = container.read(performanceModeProvider);
    expect(state.active, isTrue);
    expect(state.reason, PerformanceModeReason.weakDevice);
    expect(await row(CacheSystemStateDao.performanceModeId), isNull);
    expect(
      await row(CacheSystemStateDao.performanceTierId),
      encodeTierVerdict(DeviceTier.weak),
    );
  });

  test('a cached weak verdict is active before the check resolves', () async {
    await database.cacheSystemStateDao.markVersion(
      encodeTierVerdict(DeviceTier.weak),
      id: CacheSystemStateDao.performanceTierId,
    );
    final pending = Completer<DeviceProfile?>();
    final channel = _FakeChannel(profile: pending.future);
    final container = containerFor(channel);
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.ready;

    expect(container.read(performanceModeActiveProvider), isTrue);
    final check = notifier.runCheck();
    await pumpEventQueue();
    expect(channel.profileCalls, 1);
    expect(container.read(performanceModeActiveProvider), isTrue);
    pending.complete(_weakProfile());
    await check;
  });

  test('row 5 is rewritten only when the verdict or version changes', () async {
    final dao = database.cacheSystemStateDao;
    await dao.markVersion(
      encodeTierVerdict(DeviceTier.weak),
      id: CacheSystemStateDao.performanceTierId,
    );
    var writes = 0;
    final subscription = database
        .tableUpdates(TableUpdateQuery.onTable(database.cacheSystemStateTable))
        .listen((_) => writes++);
    addTearDown(subscription.cancel);

    final same = containerFor(
      _FakeChannel(profile: Future.value(_weakProfile())),
    );
    await same.read(performanceModeProvider.notifier).runCheck();
    await pumpEventQueue();
    expect(writes, 0);

    final flipped = containerFor(
      _FakeChannel(profile: Future.value(_capableProfile())),
    );
    await flipped.read(performanceModeProvider.notifier).runCheck();
    await pumpEventQueue();
    expect(writes, 1);
    expect(
      await row(CacheSystemStateDao.performanceTierId),
      encodeTierVerdict(DeviceTier.capable),
    );

    // An older check version is rewritten even when the tier is the same.
    await dao.markVersion(0, id: CacheSystemStateDao.performanceTierId);
    final upgraded = containerFor(
      _FakeChannel(profile: Future.value(_capableProfile())),
    );
    await upgraded.read(performanceModeProvider.notifier).runCheck();
    expect(
      await row(CacheSystemStateDao.performanceTierId),
      encodeTierVerdict(DeviceTier.capable),
    );
  });

  test('a missing profile keeps the cached tier and writes nothing', () async {
    await database.cacheSystemStateDao.markVersion(
      encodeTierVerdict(DeviceTier.weak),
      id: CacheSystemStateDao.performanceTierId,
    );
    final container = containerFor(_FakeChannel());
    await container.read(performanceModeProvider.notifier).runCheck();
    expect(container.read(performanceModeProvider).tier, DeviceTier.weak);
    expect(
      await row(CacheSystemStateDao.performanceTierId),
      encodeTierVerdict(DeviceTier.weak),
    );

    final fresh = containerFor(_FakeChannel());
    await database.cacheSystemStateDao.clearVersion(
      id: CacheSystemStateDao.performanceTierId,
    );
    await fresh.read(performanceModeProvider.notifier).runCheck();
    expect(fresh.read(performanceModeActiveProvider), isFalse);
    expect(await row(CacheSystemStateDao.performanceTierId), isNull);
  });

  test('thermal goes hot at moderate and clears 120 s after cooling', () async {
    final channel = _FakeChannel(
      power: (thermal: ThermalLevel.moderate, powerSave: false),
    );
    final container = containerFor(channel);
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.refreshSignals();
    expect(
      container.read(performanceModeProvider).reason,
      PerformanceModeReason.thermal,
    );

    channel.power = (thermal: ThermalLevel.none, powerSave: false);
    clock = clock.add(const Duration(seconds: 10));
    await notifier.refreshSignals();
    clock = clock.add(const Duration(seconds: 119));
    await notifier.refreshSignals();
    expect(container.read(performanceModeActiveProvider), isTrue);
    clock = clock.add(const Duration(seconds: 1));
    await notifier.refreshSignals();
    expect(container.read(performanceModeActiveProvider), isFalse);
  });

  test('battery saver follows the OS switch at once, both ways', () async {
    final channel = _FakeChannel(
      power: (thermal: ThermalLevel.none, powerSave: true),
    );
    final container = containerFor(channel);
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.refreshSignals();
    expect(
      container.read(performanceModeProvider).reason,
      PerformanceModeReason.batterySaver,
    );
    channel.power = (thermal: ThermalLevel.none, powerSave: false);
    await notifier.refreshSignals();
    expect(container.read(performanceModeActiveProvider), isFalse);
  });

  test('Off beats every signal and On beats a capable device', () async {
    final channel = _FakeChannel(
      profile: Future.value(_weakProfile()),
      power: (thermal: ThermalLevel.critical, powerSave: true),
    );
    final container = containerFor(channel);
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.runCheck();
    expect(container.read(performanceModeActiveProvider), isTrue);

    await notifier.setPreference(PerformanceModePreference.off);
    expect(container.read(performanceModeActiveProvider), isFalse);
    container.read(syncDiagnosticsOverridesProvider.notifier).patch(
      <String, Object?>{'performanceTier': 'weak', 'powerSave': true},
    );
    await pumpEventQueue();
    expect(container.read(performanceModeActiveProvider), isFalse);

    await notifier.setPreference(PerformanceModePreference.on);
    container.read(syncDiagnosticsOverridesProvider.notifier).reset();
    await pumpEventQueue();
    expect(
      container.read(performanceModeProvider).reason,
      PerformanceModeReason.userOn,
    );
  });

  test(
    'diagnostics overrides replace the signals and are never stored',
    () async {
      final container = containerFor(_FakeChannel());
      final notifier = container.read(performanceModeProvider.notifier);
      await notifier.runCheck();
      final overrides = container.read(
        syncDiagnosticsOverridesProvider.notifier,
      );

      overrides.patch(<String, Object?>{'performanceTier': 'weak'});
      await pumpEventQueue();
      expect(
        container.read(performanceModeProvider).reason,
        PerformanceModeReason.weakDevice,
      );
      expect(await row(CacheSystemStateDao.performanceTierId), isNull);

      overrides.reset();
      overrides.patch(<String, Object?>{'thermal': 'moderate'});
      await pumpEventQueue();
      expect(
        container.read(performanceModeProvider).reason,
        PerformanceModeReason.thermal,
      );
    },
  );

  test('Dynamic Album Colour is off only while the mode is active', () async {
    final container = containerFor(
      _FakeChannel(),
      extra: [dynamicAlbumColorEnabledProvider.overrideWithValue(true)],
    );
    container.listen(effectiveDynamicAlbumColorProvider, (_, _) {});
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.ready;
    expect(container.read(effectiveDynamicAlbumColorProvider), isTrue);

    await notifier.setPreference(PerformanceModePreference.on);
    expect(container.read(effectiveDynamicAlbumColorProvider), isFalse);
    expect(container.read(dynamicAlbumColorEnabledProvider), isTrue);

    await notifier.setPreference(PerformanceModePreference.off);
    expect(container.read(effectiveDynamicAlbumColorProvider), isTrue);
  });

  test('one transient null power read does not stop later reads', () async {
    final channel = _FakeChannel();
    final container = containerFor(channel);
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.runCheck();
    expect(channel.powerCalls, 1);
    expect(container.read(performanceModeActiveProvider), isFalse);

    channel.power = (thermal: ThermalLevel.critical, powerSave: true);
    await notifier.refreshSignals();
    expect(channel.powerCalls, 2);
    expect(container.read(performanceModeActiveProvider), isTrue);
  });

  test('a failed power read keeps the last reading', () async {
    final channel = _FakeChannel(
      power: (thermal: ThermalLevel.moderate, powerSave: true),
    );
    final container = containerFor(channel);
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.refreshSignals();
    expect(container.read(performanceModeProvider).powerSave, isTrue);
    channel.power = null;
    await notifier.refreshSignals();
    expect(container.read(performanceModeProvider).powerSave, isTrue);
    expect(container.read(performanceModeProvider).thermalHot, isTrue);
  });

  test('an absent channel stops the power reads', () async {
    final channel = _FakeChannel()..powerMissing = true;
    final container = containerFor(channel);
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.refreshSignals();
    await notifier.refreshSignals();
    expect(channel.powerCalls, 1);
    expect(container.read(performanceModeActiveProvider), isFalse);
  });

  test('a throwing profile read still reads the power signals', () async {
    final channel = _FakeChannel(
      power: (thermal: ThermalLevel.none, powerSave: true),
    )..profileError = Exception('boom');
    final container = containerFor(channel);
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.runCheck();
    expect(channel.profileCalls, 1);
    expect(channel.powerCalls, 1);
    expect(container.read(performanceModeActiveProvider), isTrue);
  });

  test(
    'unreadable rows mean Auto, capable, and the check still runs',
    () async {
      await database.close();
      final container = containerFor(
        _FakeChannel(profile: Future.value(_weakProfile())),
      );
      final notifier = container.read(performanceModeProvider.notifier);
      await notifier.ready;
      expect(
        container.read(performanceModeProvider).preference,
        PerformanceModePreference.auto,
      );
      expect(container.read(performanceModeActiveProvider), isFalse);
      await notifier.runCheck();
      // The failed row-5 write is swallowed; the verdict still applies.
      expect(container.read(performanceModeActiveProvider), isTrue);
    },
  );

  test('a failed row 5 write stays silent and the verdict applies', () async {
    final container = containerFor(
      _FakeChannel(profile: Future.value(_weakProfile())),
    );
    final notifier = container.read(performanceModeProvider.notifier);
    await notifier.ready;
    await database.close();
    await notifier.runCheck();
    expect(container.read(performanceModeActiveProvider), isTrue);
  });

  group('polling', () {
    testWidgets('ticks while resumed, pauses in the background, resumes '
        'with an immediate read and stops on dispose', (tester) async {
      final channel = _FakeChannel(
        power: (thermal: ThermalLevel.none, powerSave: false),
      );
      final container = containerFor(channel);
      final notifier = container.read(performanceModeProvider.notifier);
      await tester.runAsync(() => notifier.ready);
      tester.binding.scheduleFrame();
      await tester.pump();
      expect(channel.powerCalls, 1);

      await tester.pump(const Duration(seconds: 31));
      expect(channel.powerCalls, 2);
      await tester.pump(const Duration(seconds: 30));
      expect(channel.powerCalls, 3);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(seconds: 300));
      expect(channel.powerCalls, 3);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(channel.powerCalls, 4);
      await tester.pump(const Duration(seconds: 30));
      expect(channel.powerCalls, 5);

      container.dispose();
      await tester.pump(const Duration(seconds: 120));
      expect(channel.powerCalls, 5);
    });

    testWidgets('a throwing check still starts polling', (tester) async {
      final channel = _FakeChannel(
        power: (thermal: ThermalLevel.none, powerSave: false),
      )..profileError = Exception('boom');
      final container = containerFor(channel);
      final notifier = container.read(performanceModeProvider.notifier);
      await tester.runAsync(() => notifier.ready);
      tester.binding.scheduleFrame();
      await tester.pump();
      expect(channel.powerCalls, 1);
      await tester.pump(const Duration(seconds: 31));
      expect(channel.powerCalls, 2);
      container.dispose();
    });
  });
}
