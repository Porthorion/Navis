import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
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
  final calls = <RemoteVolume?>[];
  @override
  void setRemoteVolume(RemoteVolume? remote) => calls.add(remote);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

CastSessionState _state(
  CastStatus status, {
  double volume = 0.4,
  bool volumeCapable = true,
}) => CastSessionState(
  status: status,
  device: null,
  capabilities: CastCapabilities(volume: volumeCapable),
  volume: volume,
  volumeStep: 5,
  streamMode: null,
  queueOnReceiver: false,
);

void main() {
  late FakeCastController cast;
  late _Handler handler;
  late ({void Function([Object? previous]) apply, void Function() dispose})
  keys;

  List<int?> volumes() => [for (final c in handler.calls) c?.volume];

  Future<void> push(CastSessionState s) async {
    cast.forceSession(s);
    await pumpEventQueue();
  }

  setUp(() {
    cast = FakeCastController();
    handler = _Handler();
    keys = bindRemoteVolumeKeys(cast, () => handler, isAndroid: true);
    addTearDown(cast.dispose);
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
