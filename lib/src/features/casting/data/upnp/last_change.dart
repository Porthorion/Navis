import 'package:upnp_client/upnp_client.dart' show TransportState;
import 'package:xml/xml.dart';

/// A NOTIFY body that is not a parseable AVTransport event.
class LastChangeFormatException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'LastChangeFormatException($message)';
}

/// The fields one AVTransport `LastChange` event carried. An event is a
/// delta: null means the field was not in it, an empty string means the
/// renderer cleared it (a consumed `NextAVTransportURI`).
class AvTransportChange {
  const new({
    this.transportState,
    this.currentTrackUri,
    this.nextUri,
    this.avTransportUri,
    this.trackDuration,
    this.actions,
  });

  /// Null when absent or a vendor value outside the UPnP set.
  final TransportState? transportState;
  final String? currentTrackUri;
  final String? nextUri;
  final String? avTransportUri;
  final Duration? trackDuration;

  /// `CurrentTransportActions` as the renderer spelled them.
  final List<String>? actions;
}

/// Parses a GENA NOTIFY body (`e:propertyset`). The event is XML escaped
/// into the `LastChange` property text, so it is parsed twice. A property set
/// with no `LastChange` is an empty change; anything else that is not an
/// AVTransport event throws [LastChangeFormatException].
AvTransportChange parseAvTransportNotify(String body) {
  final XmlElement lastChange;
  try {
    final root = XmlDocument.parse(body).rootElement;
    if (root.name.local != 'propertyset') {
      throw const LastChangeFormatException('not a propertyset');
    }
    final found = root.descendantElements
        .where((e) => e.name.local == 'LastChange')
        .firstOrNull;
    if (found == null) return const AvTransportChange();
    lastChange = found;
  } on XmlException catch (e) {
    throw LastChangeFormatException('NOTIFY body: ${e.message}');
  }

  final XmlElement event;
  try {
    // Some renderers nest the Event as real XML instead of escaping it.
    event =
        lastChange.childElements.firstOrNull ??
        XmlDocument.parse(lastChange.innerText).rootElement;
  } on XmlException catch (e) {
    throw LastChangeFormatException('LastChange: ${e.message}');
  }
  if (event.name.local != 'Event') {
    throw const LastChangeFormatException('LastChange is not an Event');
  }

  final instances = event.childElements.where(
    (e) => e.name.local == 'InstanceID',
  );
  final instance =
      instances.where((e) => e.getAttribute('val') == '0').firstOrNull ??
      instances.firstOrNull;
  if (instance == null) return const AvTransportChange();

  String? val(String name) => instance.childElements
      .where((e) => e.name.local == name)
      .firstOrNull
      ?.getAttribute('val');

  final state = val('TransportState');
  return AvTransportChange(
    transportState: TransportState.values
        .where((s) => s.value == state?.trim().toUpperCase())
        .firstOrNull,
    currentTrackUri: val('CurrentTrackURI'),
    nextUri: val('NextAVTransportURI'),
    avTransportUri: val('AVTransportURI'),
    trackDuration: parseUpnpTime(val('CurrentTrackDuration')),
    actions: val('CurrentTransportActions')
        ?.split(',')
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList(),
  );
}

final _time = RegExp(r'^\+?(\d{1,3}):(\d{2}):(\d{2})(?:\.(\d+))?(?:/|$)');

/// `H+:MM:SS[.F+]` (UPnP AV time, hours capped at three digits); null for
/// `NOT_IMPLEMENTED`, negatives and anything else unusable.
Duration? parseUpnpTime(String? value) {
  final m = value == null ? null : _time.firstMatch(value);
  if (m == null) return null;
  return Duration(
    hours: int.parse(m[1]!),
    minutes: int.parse(m[2]!),
    seconds: int.parse(m[3]!),
    milliseconds: int.parse((m[4] ?? '0').padRight(3, '0').substring(0, 3)),
  );
}
