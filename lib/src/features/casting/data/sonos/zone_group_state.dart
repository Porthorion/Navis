import 'package:xml/xml.dart';

/// A `GetZoneGroupState` payload that is not usable (not XML, no `ZoneGroups`,
/// or a group/member without its id).
class SonosTopologyException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'SonosTopologyException: $message';
}

/// One speaker of the household. [uuid] is the bare `RINCON_...` id.
class SonosMember {
  const new({
    required this.uuid,
    required this.name,
    required this.location,
    required this.invisible,
    required this.s1,
  });

  final String uuid;

  /// `ZoneName`: the room name, shared by the members of a bonded room.
  final String name;

  /// The member's own description URL; null when the payload has none.
  final Uri? location;

  /// A sub, surround, bonded right channel or Boost/Bridge: never a room.
  final bool invisible;

  /// `SWGen="1"`: the only generation field in public real-device data. A
  /// payload without it counts as not S1.
  final bool s1;
}

class SonosGroup {
  const new({
    required this.id,
    required this.coordinatorUuid,
    required this.members,
  });

  final String id;
  final String coordinatorUuid;

  /// Every `ZoneGroupMember`, invisible ones included.
  final List<SonosMember> members;

  /// The members a user can pick: a room each.
  Iterable<SonosMember> get rooms => members.where((m) => !m.invisible);
}

class SonosTopology {
  const new(this.groups);

  final List<SonosGroup> groups;

  Iterable<SonosMember> get rooms => groups.expand((g) => g.rooms);
}

/// Parses the `ZoneGroupState` value of `GetZoneGroupState`. Some firmwares
/// escape it twice (the SOAP layer already unescaped once), so a payload that
/// still starts with `&lt;` is unescaped once more. Unknown elements and
/// attributes are ignored; nested `Satellite` elements are not rooms.
SonosTopology parseZoneGroupState(String payload) {
  try {
    var text = payload.trim();
    if (text.startsWith('&lt;')) {
      text = XmlDocument.parse('<r>$text</r>').rootElement.innerText.trim();
    }
    final doc = XmlDocument.parse(text);
    final root = doc.rootElement.name.local == 'ZoneGroups'
        ? doc.rootElement
        : doc.rootElement.findAllElements('ZoneGroups').firstOrNull;
    if (root == null) throw const SonosTopologyException('no ZoneGroups');
    final seen = <String>{};
    return SonosTopology([
      for (final g in root.findElements('ZoneGroup')) ?_group(g, seen),
    ]);
  } on XmlException catch (e) {
    throw SonosTopologyException('not XML: ${e.message}');
  }
}

/// Null for a group whose coordinator is not one of its members. A UUID
/// already in [seen] stays in the first group that listed it.
SonosGroup? _group(XmlElement g, Set<String> seen) {
  final id = g.getAttribute('ID');
  final coordinator = g.getAttribute('Coordinator');
  if (id == null || id.isEmpty || coordinator == null || coordinator.isEmpty) {
    throw const SonosTopologyException('ZoneGroup without ID or Coordinator');
  }
  final members = [
    for (final m in g.findElements('ZoneGroupMember')) _member(m),
  ].where((m) => seen.add(m.uuid)).toList();
  if (!members.any((m) => m.uuid == coordinator)) return null;
  return SonosGroup(id: id, coordinatorUuid: coordinator, members: members);
}

SonosMember _member(XmlElement m) {
  final uuid = m.getAttribute('UUID');
  if (uuid == null || uuid.isEmpty) {
    throw const SonosTopologyException('ZoneGroupMember without UUID');
  }
  final location = m.getAttribute('Location');
  return SonosMember(
    uuid: uuid,
    name: _roomName(m.getAttribute('ZoneName') ?? ''),
    location: location == null ? null : Uri.tryParse(location),
    invisible: m.getAttribute('Invisible') == '1',
    s1: m.getAttribute('SWGen') == '1',
  );
}

/// Room names come off the LAN: no control characters, at most 64 characters.
String _roomName(String raw) => String.fromCharCodes(
  raw.replaceAll(RegExp(r'\p{Cc}', unicode: true), '').trim().runes.take(64),
);
