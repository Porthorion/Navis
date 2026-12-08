import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/drift_cast_device_settings_store.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/data/navis_cast_api_key_controller.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';

import '../../helpers/test_database.dart';

void main() {
  test('castingEnabledProvider defaults to false', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(castingEnabledProvider), isFalse);
  });

  test('loopback Sonos rooms are refused outside a clone build', () {
    expect(castAllowsLoopbackSonos, isFalse);
  });

  test(
    'the real controller refuses loopback Sonos rooms in a normal build',
    () {
      TestWidgetsFlutterBinding.ensureInitialized();
      final db = createTestDatabase();
      addTearDown(db.close);
      final container = ProviderContainer(
        overrides: withTestDatabase(
          db,
          overrides: [castingEnabledProvider.overrideWithValue(true)],
        ),
      );
      addTearDown(container.dispose);
      final controller = container.read(castControllerProvider);
      expect(controller, isA<UpnpCastController>());
      expect(
        (controller as UpnpCastController).debugAllowsLoopbackSonos,
        isFalse,
      );
    },
    skip: !sqliteAvailable,
  );

  test('the settings store is the fake when off, drift when on', () {
    final off = ProviderContainer();
    addTearDown(off.dispose);
    expect(
      off.read(castDeviceSettingsStoreProvider),
      same(off.read(castControllerProvider)),
    );
    final db = createTestDatabase();
    addTearDown(db.close);
    final on = ProviderContainer(
      overrides: withTestDatabase(
        db,
        overrides: [castingEnabledProvider.overrideWithValue(true)],
      ),
    );
    addTearDown(on.dispose);
    expect(
      on.read(castDeviceSettingsStoreProvider),
      isA<DriftCastDeviceSettingsStore>(),
    );
  }, skip: !sqliteAvailable);

  test(
    'castSessionProvider reflects controller changes synchronously',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final fake = container.read(castControllerProvider) as FakeCastController;
      container.listen(castSessionProvider, (_, _) {});
      expect(container.read(castSessionProvider).status, CastStatus.idle);
      await fake.setVolume(0.3);
      expect(container.read(castSessionProvider).volume, 0.3);
    },
  );

  test('castDiscoveryProvider reflects controller changes synchronously', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final fake = container.read(castControllerProvider) as FakeCastController;
    container.listen(castDiscoveryProvider, (_, _) {});
    fake.addDevice(
      CastDevice(
        id: 'a',
        name: 'A',
        kind: CastDeviceKind.cast,
        lastSeen: DateTime(2026),
      ),
    );
    expect(container.read(castDiscoveryProvider).devices.single.id, 'a');
  });

  test('castNoticesProvider streams notices', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final fake = container.read(castControllerProvider) as FakeCastController;
    final seen = <AsyncValue<CastNotice>>[];
    container.listen(castNoticesProvider, (_, next) => seen.add(next));
    fake.emitNotice(const FirstDirectTokenCast());
    await Future<void>.delayed(Duration.zero);
    expect(seen.last.value, isA<FirstDirectTokenCast>());
  });

  test('the controller is disposed with the container', () {
    final container = ProviderContainer();
    final fake = container.read(castControllerProvider) as FakeCastController;
    expect(fake.disposed, isFalse);
    container.dispose();
    expect(fake.disposed, isTrue);
  });

  test(
    'the settings store defaults to the fake; the key controller is standalone',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        container.read(castDeviceSettingsStoreProvider),
        same(container.read(castControllerProvider)),
      );
      expect(
        container.read(castApiKeyControllerProvider),
        isA<NavisCastApiKeyController>(),
      );
    },
  );

  test('an overridden controller drives the session provider', () async {
    final real = FakeCastController();
    addTearDown(real.dispose);
    final container = ProviderContainer(
      overrides: [castControllerProvider.overrideWithValue(real)],
    );
    addTearDown(container.dispose);
    container.listen(castSessionProvider, (_, _) {});
    await real.setVolume(0.4);
    expect(container.read(castControllerProvider), same(real));
    expect(container.read(castSessionProvider).volume, 0.4);
  });

  group('Revoke Cast Keys hands a live Cast session back first', () {
    Future<(FakeCastController, Future<void> Function())> rig(
      CastDeviceKind kind,
    ) async {
      final fake = FakeCastController()
        ..addDevice(
          CastDevice(id: 'd', name: 'D', kind: kind, lastSeen: DateTime(2026)),
        );
      addTearDown(fake.dispose);
      final container = ProviderContainer(
        overrides: [castControllerProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);
      final keys = container.read(
        castApiKeyControllerProvider,
      ) as NavisCastApiKeyController;
      await fake.connect('d');
      expect(fake.session.status, CastStatus.casting);
      return (fake, keys.beforeRevokeAll!);
    }

    test('a Cast session is disconnected', () async {
      final (fake, before) = await rig(CastDeviceKind.cast);
      await before();
      expect(fake.session.status, CastStatus.idle);
    });

    test('a UPnP session is left alone', () async {
      final (fake, before) = await rig(CastDeviceKind.upnp);
      await before();
      expect(fake.session.status, CastStatus.casting);
    });
  });
}
