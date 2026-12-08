import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

const zgtType = 'urn:schemas-upnp-org:service:ZoneGroupTopology:1';

String _service(String type, String name) =>
    '<service><serviceType>$type</serviceType>'
    '<serviceId>urn:upnp-org:serviceId:$name</serviceId>'
    '<controlURL>/$name/Control</controlURL>'
    '<eventSubURL>/$name/Event</eventSubURL>'
    '<SCPDURL>/xml/$name.xml</SCPDURL></service>';

/// A Sonos `device_description.xml` as the speaker serves it: a ZonePlayer
/// root (UDN `uuid:<rincon>`, ZoneGroupTopology) embedding a MediaServer and
/// the room's MediaRenderer (`<rincon>_MR`).
String sonosDescription(String rincon, String room) =>
    '''<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
 <specVersion><major>1</major><minor>0</minor></specVersion>
 <device>
  <deviceType>urn:schemas-upnp-org:device:ZonePlayer:1</deviceType>
  <friendlyName>192.168.1.5 - Sonos Play:1 - $rincon</friendlyName>
  <manufacturer>Sonos, Inc.</manufacturer>
  <modelName>Sonos Play:1</modelName>
  <UDN>uuid:$rincon</UDN>
  <serviceList>
   ${_service('urn:schemas-upnp-org:service:AlarmClock:1', 'AlarmClock')}
   ${_service(zgtType, 'ZoneGroupTopology')}
  </serviceList>
  <deviceList>
   <device>
    <deviceType>urn:schemas-upnp-org:device:MediaServer:1</deviceType>
    <friendlyName>$room</friendlyName>
    <UDN>uuid:${rincon}_MS</UDN>
    <serviceList>
     ${_service('urn:schemas-upnp-org:service:ContentDirectory:1', 'ContentDirectory')}
    </serviceList>
   </device>
   <device>
    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
    <friendlyName>$room</friendlyName>
    <UDN>uuid:${rincon}_MR</UDN>
    <serviceList>
     ${_service('urn:schemas-upnp-org:service:AVTransport:1', 'AVTransport')}
     ${_service('urn:schemas-upnp-org:service:RenderingControl:1', 'RenderingControl')}
     ${_service('urn:schemas-upnp-org:service:ConnectionManager:1', 'ConnectionManager')}
     ${_service('urn:schemas-upnp-org:service:GroupRenderingControl:1', 'GroupRenderingControl')}
    </serviceList>
   </device>
  </deviceList>
 </device>
</root>''';

/// The typed root device behind [location], parsed like `DartSsdpIo` does.
Device sonosRoot(String rincon, String room, Uri location) =>
    Device.fromXmlTyped(
      XmlDocument.parse(sonosDescription(rincon, room)).rootElement
          .getElement('device')!,
      location.toString(),
    );

/// A Sonos speaker as discovery finds it at `http://[ip]:1400`.
FoundRenderer sonosFound(String rincon, String ip, {String room = 'Room'}) =>
    foundRendererOf(
      sonosRoot(
        rincon,
        room,
        Uri.parse('http://$ip:1400/xml/device_description.xml'),
      ),
    )!;

/// A `GetZoneGroupState` payload for [groups]: coordinator, then members as
/// `(rincon, room, ip)`; a room named `~x` is invisible; rooms in [s1] are
/// the first Sonos generation.
String zgsPayload(
  List<({String coordinator, List<(String, String, String)> members})> groups, {
  Set<String> s1 = const {},
}) =>
    '<ZoneGroupState><ZoneGroups>${[
      for (final (i, g) in groups.indexed) '<ZoneGroup Coordinator="${g.coordinator}" ID="${g.coordinator}:$i">${[for (final (rincon, room, ip) in g.members) '<ZoneGroupMember UUID="$rincon" ZoneName="${room.replaceFirst('~', '')}" '
              '${room.startsWith('~') ? 'Invisible="1" ' : ''}SWGen="${s1.contains(rincon) ? 1 : 2}" '
              'Location="http://$ip:1400/xml/device_description.xml"/>'].join()}</ZoneGroup>',
    ].join()}</ZoneGroups></ZoneGroupState>';
