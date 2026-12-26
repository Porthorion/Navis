import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/data/cast_api_key_store.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/drift_cast_device_settings_store.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/data/navis_cast_api_key_controller.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';

import '../../helpers/test_database.dart';
import 'fake_navidrome.dart';

class _Credentials implements SecureCredentialStore {
  String? password;
  @override
  Future<void> clearPassword({String idKey = ''}) async => password = null;
  @override
  Future<String?> readPassword({String idKey = ''}) async => password;
  @override
  Future<void> savePassword(String password, {String idKey = ''}) async =>
      this.password = password;
}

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
  group('the real controller reaches the real key controller and DAO', () {
    Future<(ProviderContainer, FakeNavidrome, CastDirectAccess, String)> rig({
      bool signedIn = true,
    }) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = null; // the binding would answer 400 to all
      final navidrome = await FakeNavidrome.start();
      addTearDown(navidrome.close);
      final config = ServerConfigModel(
        url: navidrome.base.toString(),
        username: FakeNavidrome.username,
        password: FakeNavidrome.password,
        apiVersion: '1.16.1',
        capabilitiesJson: FakeNavidrome.capabilitiesJson(),
      );
      final db = createTestDatabase();
      addTearDown(db.close);
      final repository = ServerConfigRepository(
        db,
        credentials: _Credentials(),
      );
      await repository.save(config);
      final id = integrationAccountScopeFor(config.url, config.username);
      final container = ProviderContainer(
        overrides: withTestDatabase(
          db,
          overrides: [
            castingEnabledProvider.overrideWithValue(true),
            serverConfigRepositoryProvider.overrideWithValue(repository),
            castApiKeyStoreProvider.overrideWithValue(
              CloneDiagnosticsCastApiKeyStore(),
            ),
            integrationAccountScopeProvider.overrideWithValue(
              signedIn ? id : null,
            ),
          ],
        ),
      );
      addTearDown(container.dispose);
      if (signedIn) {
        final keys = container.read(
          castApiKeyControllerProvider,
        ) as NavisCastApiKeyController;
        await keys.createNavisCastKey(id);
      }
      final cast = container.read(castControllerProvider) as UpnpCastController;
      return (container, navidrome, cast.debugDirect!, id);
    }

    test(
      'mint, revoke and sweep act on the server through the controller',
      () async {
        final (_, navidrome, direct, _) = await rig();
        final stored = navidrome.players.length; // the account's own key
        final key = (await direct.mintCastKey!())!;
        expect(navidrome.players, hasLength(stored + 1));
        await direct.revokeCastKey!(key);
        expect(navidrome.players, hasLength(stored));
        await direct.mintCastKey!();
        expect(navidrome.players, hasLength(stored + 1));
        expect(await direct.sweepCastKeys!(), isTrue);
        expect(navidrome.players, hasLength(stored), reason: 'swept');
      },
      skip: !sqliteAvailable,
    );

    test('signed out: no sweep marks the run, no key is minted', () async {
      final (_, navidrome, direct, _) = await rig(signedIn: false);
      expect(await direct.sweepCastKeys!(), isFalse);
      expect(await direct.mintCastKey!(), isNull);
      expect(navidrome.requests, isEmpty);
    }, skip: !sqliteAvailable);

    test('the key note is claimed once in the settings table', () async {
      final (_, _, direct, _) = await rig();
      expect(await direct.claimCastKeyNote!(), isTrue);
      expect(await direct.claimCastKeyNote!(), isFalse);
    }, skip: !sqliteAvailable);

    test('no key is minted while a sign-out is in progress', () async {
      final (container, navidrome, direct, _) = await rig();
      final stored = navidrome.players.length;
      final transition = container.read(sessionTransitionProvider.notifier);
      for (final phase in [
        SessionTransition.stoppingSync,
        SessionTransition.clearingData,
        SessionTransition.finishing,
      ]) {
        transition.setTransition(phase);
        expect(await direct.mintCastKey!(), isNull, reason: phase.name);
      }
      expect(navidrome.players, hasLength(stored));
      transition.setTransition(SessionTransition.idle);
      expect(await direct.mintCastKey!(), isNotNull);
    }, skip: !sqliteAvailable);
  });
}
