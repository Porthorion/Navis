import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/android_cast_route.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart'
    show NavisPlaybackHandler, OutputSwitchingHandler, RemoteVolume;
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../helpers/test_database.dart';

/// Records every setRemoteVolume call (null = local).
class _Handler implements OutputSwitchingHandler, NavisPlaybackHandler {
  _Handler([this.log]);
  final List<String>? log;
  final calls = <RemoteVolume?>[];
  @override
  void setRemoteVolume(RemoteVolume? remote) {
    log?.add('volume');
    calls.add(remote);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Records every route update (null = cleared) and the shared call order.
class _Route implements AndroidCastRoute {
  _Route(this.log);
  final List<String> log;
  final updates = <CastRouteState?>[];
  @override
  void Function(int volume)? onSet;
  @override
  void Function()? onReleased;
  @override
  void update(CastRouteState? state) {
    log.add('route');
    updates.add(state);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Counts disconnects.
class _Cast extends FakeCastController {
  int disconnects = 0;
  @override
  Future<void> disconnect({bool signOut = false}) {
    disconnects++;
    return super.disconnect(signOut: signOut);
  }
}

CastDevice _device(String name) => CastDevice(
  id: name,
  name: name,
  kind: CastDeviceKind.upnp,
  lastSeen: DateTime(2026),
);

CastSessionState _state(
  CastStatus status, {
  double volume = 0.4,
  bool volumeCapable = true,
  String? device,
  String? deviceId,
}) => CastSessionState(
  status: status,
  device: device == null
      ? null
      : deviceId == null
      ? _device(device)
      : CastDevice(
          id: deviceId,
          name: device,
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2026),
        ),
  capabilities: CastCapabilities(volume: volumeCapable),
  volume: volume,
  volumeStep: 5,
  streamMode: null,
  queueOnReceiver: false,
);

void main() {
  late _Cast cast;
  late _Handler handler;
  late _Route route;
  late List<String> log;
  late ({void Function([Object? previous]) apply, void Function() dispose})
  keys;

  List<int?> volumes() => [for (final c in handler.calls) c?.volume];

  Future<void> push(CastSessionState s) async {
    cast.forceSession(s);
    await pumpEventQueue();
  }

  setUp(() {
    cast = _Cast();
    log = [];
    handler = _Handler(log);
    route = _Route(log);
    keys = bindRemoteVolumeKeys(
      cast,
      () => handler,
      isAndroid: true,
      route: route,
    );
    addTearDown(cast.dispose);
  });

  group('cast route (system output chip)', () {
    List<String?> names() => [for (final u in route.updates) u?.name];

    test(
      'idle, connecting, casting: null, null, then the name and volume',
      () async {
        await push(const CastSessionState.idle());
        await push(_state(CastStatus.connecting, device: 'Kitchen'));
        await push(_state(CastStatus.casting, device: 'Kitchen', volume: 0.4));
        expect(route.updates, [null, null, (name: 'Kitchen', volume: 40)]);
      },
    );

    test('the route is updated before setRemoteVolume', () async {
      await push(_state(CastStatus.casting, device: 'Kitchen'));
      expect(log, ['route', 'volume']);
    });

    test('a volume change and a rename update the route', () async {
      await push(_state(CastStatus.casting, device: 'Kitchen', volume: 0.4));
      await push(_state(CastStatus.casting, device: 'Kitchen', volume: 0.7));
      await push(_state(CastStatus.casting, device: 'Den', volume: 0.7));
      expect(route.updates, [
        (name: 'Kitchen', volume: 40),
        (name: 'Kitchen', volume: 70),
        (name: 'Den', volume: 70),
      ]);
    });

    test('an unnamed renderer shows its id', () async {
      await push(_state(CastStatus.casting, device: '', deviceId: 'uuid-1'));
      expect(route.updates, [(name: 'uuid-1', volume: 40)]);
    });

    test('a fixed-volume renderer gets no route', () async {
      await push(
        _state(CastStatus.casting, device: 'Kitchen', volumeCapable: false),
      );
      expect(route.updates, [null]);
    });

    test('a disconnect and a dispose clear the route', () async {
      await push(_state(CastStatus.casting, device: 'Kitchen'));
      await push(const CastSessionState.idle());
      expect(names(), ['Kitchen', null]);
      keys.dispose();
      expect(names(), ['Kitchen', null, null]);
    });

    test('switching renderer: A, cleared, B', () async {
      await push(_state(CastStatus.casting, device: 'A'));
      await push(_state(CastStatus.connecting, device: 'B'));
      await push(_state(CastStatus.casting, device: 'B'));
      expect(names(), ['A', null, 'B']);
    });

    test('off Android the route is never touched', () async {
      keys.dispose();
      route.updates.clear();
      final off = bindRemoteVolumeKeys(
        cast,
        () => handler,
        isAndroid: false,
        route: route,
      );
      await push(_state(CastStatus.casting, device: 'Kitchen'));
      off.dispose();
      expect(route.updates, isEmpty);
    });

    test('without a handler there is no route', () async {
      keys.dispose();
      route.updates.clear();
      final none = bindRemoteVolumeKeys(
        cast,
        () => null,
        isAndroid: true,
        route: route,
      );
      await push(_state(CastStatus.casting, device: 'Kitchen'));
      none.dispose();
      expect(route.updates, [null, null]);
    });

    test('the system volume goes to the controller', () async {
      await push(_state(CastStatus.casting, device: 'Kitchen', volume: 0.4));
      route.onSet!(80);
      await pumpEventQueue();
      expect(cast.session.volume, closeTo(0.8, 1e-9));
    });

    test('released disconnects once', () async {
      await push(_state(CastStatus.casting, device: 'Kitchen'));
      route.onReleased!();
      await pumpEventQueue();
      expect(cast.disconnects, 1);
      expect(cast.session.status, CastStatus.idle);
      expect(names().first, 'Kitchen');
      expect(names().last, isNull);
    });
  });

  test(
    'idle, connecting, casting: local, local, remote at the volume',
    () async {
      await push(const CastSessionState.idle());
      await push(_state(CastStatus.connecting));
      await push(_state(CastStatus.casting, volume: 0.4));
      expect(volumes(), [null, null, 40]);
    },
  );

  test('a volume change updates; the rounding is to the nearest', () async {
    await push(_state(CastStatus.casting, volume: 0.355));
    await push(_state(CastStatus.casting, volume: 1));
    await push(_state(CastStatus.casting, volume: 0));
    expect(volumes(), [36, 100, 0]);
  });

  test('a renderer without volume control stays local', () async {
    await push(_state(CastStatus.casting, volumeCapable: false));
    expect(volumes(), [null]);
  });

  test('a disconnect and a dispose hand the keys back', () async {
    await push(_state(CastStatus.casting));
    await push(const CastSessionState.idle());
    expect(volumes(), [40, null]);
    keys.dispose();
    expect(volumes(), [40, null, null]);
  });

  test('off Android nothing is called', () async {
    keys.dispose();
    handler.calls.clear();
    final off = bindRemoteVolumeKeys(cast, () => handler, isAndroid: false);
    await push(_state(CastStatus.casting));
    off.dispose();
    expect(handler.calls, isEmpty);
  });

  test('apply re-reads the session for a new handler', () async {
    await push(_state(CastStatus.casting, volume: 0.6));
    final next = _Handler();
    final fresh = bindRemoteVolumeKeys(cast, () => next, isAndroid: true);
    fresh.apply();
    expect(next.calls.single?.volume, 60);
    fresh.dispose();
  });

  test('keys go to the controller: set is absolute, adjust steps', () async {
    await push(_state(CastStatus.casting, volume: 0.4));
    final remote = handler.calls.last!;
    remote.onAdjust(1);
    await pumpEventQueue();
    expect(cast.session.volume, closeTo(0.45, 1e-9));
    remote.onSet(80);
    await pumpEventQueue();
    expect(cast.session.volume, closeTo(0.8, 1e-9));
    remote.onAdjust(-1);
    await pumpEventQueue();
    expect(cast.session.volume, closeTo(0.75, 1e-9));
  });

  group('castControllerProvider wiring', () {
    late _Handler a;
    late _Handler b;
    late NavisDatabase db;

    List<Override> overrides(_Handler h, {bool isAndroid = true}) =>
        withTestDatabase(
          db,
          overrides: [
            castingEnabledProvider.overrideWithValue(true),
            castIsAndroidProvider.overrideWithValue(isAndroid),
            audioHandlerProvider.overrideWithValue(h),
          ],
        );

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      a = _Handler();
      b = _Handler();
      db = createTestDatabase();
      addTearDown(db.close);
    });

    List<int?> volumesOf(_Handler h) => [for (final c in h.calls) c?.volume];

    test('casting reports remote, a new handler takes over and the old '
        'one is cleared, a dispose hands the keys back', () async {
      final container = ProviderContainer(overrides: overrides(a));
      addTearDown(container.dispose);
      final real = container.read(castControllerProvider) as UpnpCastController;
      real.debugEmit(_state(CastStatus.casting, volume: 0.4));
      await pumpEventQueue();
      expect(volumesOf(a), [40]);

      container.updateOverrides(overrides(b));
      expect(volumesOf(b), [40]);
      expect(volumesOf(a), [40, null]);

      container.dispose();
      expect(volumesOf(b), [40, null]);
      expect(volumesOf(a), [40, null]);
    });

    test(
      'on Android the cast route channel gets the name, off it nothing',
      () async {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final sent = <String>[];
        messenger.setMockMethodCallHandler(AndroidCastRoute.channel, (
          call,
        ) async {
          sent.add('${call.method}:${call.arguments}');
          return null;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(
            AndroidCastRoute.channel,
            null,
          ),
        );
        final container = ProviderContainer(overrides: overrides(a));
        addTearDown(container.dispose);
        final real =
            container.read(castControllerProvider) as UpnpCastController;
        real.debugEmit(_state(CastStatus.casting, device: 'Kitchen'));
        await pumpEventQueue();
        container.dispose();
        await pumpEventQueue();
        expect(sent, ['update:{name: Kitchen, volume: 40}', 'clear:null']);

        sent.clear();
        final off = ProviderContainer(
          overrides: overrides(b, isAndroid: false),
        );
        addTearDown(off.dispose);
        (off.read(castControllerProvider) as UpnpCastController).debugEmit(
          _state(CastStatus.casting, device: 'Kitchen'),
        );
        await pumpEventQueue();
        off.dispose();
        expect(sent, isEmpty);
      },
    );

    test('off Android the handler is never touched', () async {
      final container = ProviderContainer(
        overrides: overrides(a, isAndroid: false),
      );
      addTearDown(container.dispose);
      final real = container.read(castControllerProvider) as UpnpCastController;
      real.debugEmit(_state(CastStatus.casting));
      await pumpEventQueue();
      container.dispose();
      expect(a.calls, isEmpty);
    });
  }, skip: !sqliteAvailable);
}
