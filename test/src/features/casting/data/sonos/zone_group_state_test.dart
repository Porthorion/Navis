import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/sonos/zone_group_state.dart';

String _fixture(String path) =>
    File('test/fixtures/casting/sonos/$path').readAsStringSync();

String _escape(String xml) => xml
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

void main() {
  test('HA group of two: one group, coordinator, both rooms, S2', () {
    final t = parseZoneGroupState(_fixture('ha/zgs_group.xml'));
    expect(t.groups, hasLength(1));
    final g = t.groups.single;
    expect(g.id, 'RINCON_test:1384750254');
    expect(g.coordinatorUuid, 'RINCON_test_10.10.10.1');
    expect(g.rooms.map((m) => m.name), ['Living Room', 'Bedroom']);
    expect(g.rooms.first.uuid, 'RINCON_test_10.10.10.1');
    expect(
      g.rooms.first.location.toString(),
      'http://192.168.4.2:1400/xml/device_description.xml',
    );
    expect(g.rooms.every((m) => !m.s1), isTrue);
  });

  test('two singles and a lone room parse', () {
    expect(
      parseZoneGroupState(_fixture('ha/zgs_two_single.xml')).groups,
      hasLength(2),
    );
    expect(
      parseZoneGroupState(_fixture('ha/zgs_discovery.xml')).groups.single.rooms,
      hasLength(1),
    );
  });

  test('SoCo docstring: the bridge group names a stranger as coordinator', () {
    final t = parseZoneGroupState(
      _fixture('soco/zonegroupstate_docstring_payload.xml'),
    );
    // The docstring's bridge group has a coordinator that is no member of
    // it: such a group is skipped, the real rooms stay.
    expect(t.groups, hasLength(1));
    expect(t.rooms.map((m) => m.name), ['Living Room', 'Kitchen']);
    expect(t.groups.single.coordinatorUuid, 'RINCON_000XXX1400');
  });

  test('a payload without the ZoneGroupState wrapper parses', () {
    final t = parseZoneGroupState(
      _fixture('soco/test_zonegroupstate_payload.xml'),
    );
    expect(t.rooms.single.name, 'Living Room');
  });

  test('a double-escaped payload parses like the plain one', () {
    final plain = parseZoneGroupState(_fixture('ha/zgs_group.xml'));
    final escaped = parseZoneGroupState(_escape(_fixture('ha/zgs_group.xml')));
    expect(escaped.rooms.map((m) => m.uuid), plain.rooms.map((m) => m.uuid));
    expect(escaped.groups.single.id, plain.groups.single.id);
  });

  test('SWGen 1 marks an S1 room; unknown attributes are ignored', () {
    final t = parseZoneGroupState(
      '<ZoneGroups><ZoneGroup Coordinator="RINCON_A" ID="RINCON_A:1" Future="x">'
      '<ZoneGroupMember UUID="RINCON_A" ZoneName="Old" SWGen="1" Wow="1" '
      'Location="http://10.0.0.2:1400/xml/device_description.xml">'
      '<Satellite UUID="RINCON_S" Invisible="1"/></ZoneGroupMember>'
      '</ZoneGroup></ZoneGroups>',
    );
    expect(t.rooms.single.s1, isTrue);
    // A nested satellite is not a room of its own.
    expect(t.groups.single.members, hasLength(1));
  });

  test('a member without a Location keeps a null location', () {
    final t = parseZoneGroupState(
      '<ZoneGroups><ZoneGroup Coordinator="RINCON_A" ID="g">'
      '<ZoneGroupMember UUID="RINCON_A" ZoneName="A"/>'
      '</ZoneGroup></ZoneGroups>',
    );
    expect(t.rooms.single.location, isNull);
  });

  for (final bad in [
    '',
    'not xml',
    '<ZoneGroupState><Other/></ZoneGroupState>',
    '<ZoneGroups><ZoneGroup ID="g"/></ZoneGroups>',
    '<ZoneGroups><ZoneGroup Coordinator="RINCON_A"/></ZoneGroups>',
    '<ZoneGroups><ZoneGroup Coordinator="A" ID="g"><ZoneGroupMember/></ZoneGroup></ZoneGroups>',
    '<ZoneGroups><ZoneGroup Coordinator="A" ID="g">',
  ]) {
    test('malformed payload throws SonosTopologyException: "$bad"', () {
      expect(
        () => parseZoneGroupState(bad),
        throwsA(isA<SonosTopologyException>()),
      );
    });
  }

  test('an empty household is no error', () {
    expect(parseZoneGroupState('<ZoneGroups/>').groups, isEmpty);
  });

  String member(String uuid, {String name = 'Room'}) =>
      '<ZoneGroupMember UUID="$uuid" ZoneName="$name"/>';

  test('a group whose coordinator is not a member is skipped', () {
    final t = parseZoneGroupState(
      '<ZoneGroups>'
      '<ZoneGroup Coordinator="RINCON_X" ID="g1">${member('RINCON_A')}</ZoneGroup>'
      '<ZoneGroup Coordinator="RINCON_B" ID="g2">${member('RINCON_B')}</ZoneGroup>'
      '</ZoneGroups>',
    );
    expect(t.groups.map((g) => g.id), ['g2']);
  });

  test('a UUID listed twice stays in its first group only', () {
    final t = parseZoneGroupState(
      '<ZoneGroups>'
      '<ZoneGroup Coordinator="RINCON_A" ID="g1">${member('RINCON_A')}${member('RINCON_B')}${member('RINCON_B')}</ZoneGroup>'
      '<ZoneGroup Coordinator="RINCON_C" ID="g2">${member('RINCON_C')}${member('RINCON_A')}</ZoneGroup>'
      '</ZoneGroups>',
    );
    expect(t.groups[0].members.map((m) => m.uuid), ['RINCON_A', 'RINCON_B']);
    expect(t.groups[1].members.map((m) => m.uuid), ['RINCON_C']);
  });

  test('a room name is trimmed, stripped of control characters, capped', () {
    final t = parseZoneGroupState(
      '<ZoneGroups><ZoneGroup Coordinator="A" ID="g">'
      '${member('A', name: '  Kit&#x7;chen&#x85;  ')}'
      '</ZoneGroup><ZoneGroup Coordinator="B" ID="h">'
      '${member('B', name: 'x' * 100)}</ZoneGroup></ZoneGroups>',
    );
    expect(t.groups[0].members.single.name, 'Kitchen');
    expect(t.groups[1].members.single.name, 'x' * 64);
  });
}
