import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/cast_proxy_diagnostics.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';

void main() {
  late FakeCastController fake;
  setUp(() => fake = FakeCastController()..addSonosFixtures());
  tearDown(() => fake.dispose());

  Map<String, Object?> session(Map<String, Object?> state) =>
      state['session']! as Map<String, Object?>;

  test('a casting Sonos group: session.group, capabilities, devices', () async {
    await fake.connect(FakeCastController.sonosKitchen);
    final state = castStateJson(fake);

    final group = session(state)['group']! as Map<String, Object?>;
    expect(group['id'], 'RINCON_LIVING01400:1');
    expect(group['coordinatorId'], FakeCastController.sonosLiving);
    final members = group['members']! as List;
    expect(members.map((m) => (m as Map)['id']), [
      FakeCastController.sonosLiving,
      FakeCastController.sonosKitchen,
    ]);
    expect((members.first as Map).keys, {'id', 'volume', 'fixed'});
    expect((members.first as Map)['fixed'], isFalse);

    final caps = session(state)['capabilities']! as Map<String, Object?>;
    expect(caps['groups'], isTrue);
    expect(caps['seek'], isTrue);
    expect(caps.keys, {
      'seek',
      'gapless',
      'volume',
      'crossfade',
      'replayGain',
      'eq',
      'speed',
      'groups',
      'memberVolume',
      'rendered',
      'applyNow',
      'renderable',
    });

    final devices = (state['devices']! as List).cast<Map<String, Object?>>();
    Map<String, Object?> d(String id) =>
        devices.firstWhere((x) => x['id'] == id);
    expect(d(FakeCastController.sonosKitchen)['group'], {
      'coordinatorId': FakeCastController.sonosLiving,
      'memberIds': [
        FakeCastController.sonosLiving,
        FakeCastController.sonosKitchen,
      ],
    });
    expect(d(FakeCastController.sonosKitchen)['issue'], isNull);
    expect(d(FakeCastController.sonosOffice)['group'], isNull);
    expect(d(FakeCastController.sonosOffice)['issue'], 'upnpDisabled');
    expect(state['notices'], isEmpty);
  });

  test('idle: no group', () {
    final state = castStateJson(fake);
    expect(session(state)['group'], isNull);
    expect(session(state)['status'], 'idle');
    expect(state['notices'], isEmpty);
  });

  test('a dual device lists its alt (id, kind); others list null', () {
    fake.addCastFixtures();
    final devices = (castStateJson(fake)['devices']! as List)
        .cast<Map<String, Object?>>();
    Map<String, Object?> d(String id) =>
        devices.firstWhere((x) => x['id'] == id);
    expect(d(FakeCastController.castShield)['alt'], {
      'id': FakeCastController.upnpShield,
      'name': 'SHIELD',
      'kind': 'upnp',
    });
    expect(d(FakeCastController.castTv)['alt'], isNull);
    expect(d(FakeCastController.sonosLiving)['alt'], isNull);
  });
}
