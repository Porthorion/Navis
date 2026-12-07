import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:navis/src/features/settings/data/battery_optimization_service.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

/// A renderer as discovery needs it: identity, a name for the picker and the
/// description URL. A Sonos speaker is a `ZonePlayer` root whose
/// `MediaRenderer` is embedded: [udn] is then the root's, [name] the room's
/// and [sonos] keeps the root (it alone has the topology service).
class FoundRenderer {
  const new({
    required this.udn,
    required this.name,
    required this.location,
    this.sonos,
  });

  final String udn;
  final String name;
  final Uri location;

  /// `rincon` is the bare `RINCON_...` id; `s1` only reflects a `swGen` the
  /// description may carry, the topology's `SWGen` is what decides S1.
  final ({String rincon, bool s1, Device root})? sonos;
}

/// A device description answered HTTP 403: for Sonos, UPnP is switched off in
/// the app (Privacy).
class DescriptionForbiddenException implements Exception {
  const new(this.location);

  final Uri location;

  @override
  String toString() => 'description 403: $location';
}

/// A Sonos description is always `http://<ip>:1400/xml/device_description.xml`.
bool isSonosLocation(Uri location) =>
    location.port == 1400 && location.path == '/xml/device_description.xml';

/// A parsed SSDP `NOTIFY`; [source] is the datagram's sender.
class SsdpNotify {
  const new({
    required this.nt,
    required this.nts,
    required this.udn,
    required this.location,
    required this.source,
  });

  /// The notification type, e.g. the MediaRenderer device URN.
  final String nt;

  /// `ssdp:alive`, `ssdp:byebye` or `ssdp:update`.
  final String nts;
  final String udn;
  final Uri? location;
  final InternetAddress source;
}

/// Parses a NOTIFY datagram; null for anything else or without a USN.
SsdpNotify? parseSsdpNotify(String text, InternetAddress source) {
  final lines = text.split('\r\n');
  if (!lines.first.toUpperCase().startsWith('NOTIFY ')) return null;
  String? header(String name) {
    for (final line in lines.skip(1)) {
      final i = line.indexOf(':');
      if (i > 0 && line.substring(0, i).trim().toUpperCase() == name) {
        return line.substring(i + 1).trim();
      }
    }
    return null;
  }

  final nts = header('NTS');
  final usn = header('USN');
  if (nts == null || usn == null || usn.isEmpty) return null;
  final location = header('LOCATION');
  return SsdpNotify(
    nt: header('NT') ?? '',
    nts: nts,
    udn: usn.split('::').first,
    location: location == null ? null : Uri.tryParse(location),
    source: source,
  );
}

/// Every socket and HTTP call discovery makes, so tests need no network.
abstract interface class SsdpIo {
  /// One multicast M-SEARCH for [timeout]; throws the first socket error when
  /// nothing answered.
  Future<List<FoundRenderer>> search(Duration timeout);

  /// Joins 239.255.255.250:1900 for alive/byebye; throws when it cannot bind.
  Future<Stream<SsdpNotify>> listenNotify();

  /// Unicast M-SEARCH to [target]:[port]; the LOCATION of the first answer or
  /// null after [timeout].
  Future<Uri?> unicastSearch(
    InternetAddress target,
    int port,
    Duration timeout,
  );

  Future<List<InternetAddress>> resolve(String host);

  /// Fetches a device description; null when it is neither a MediaRenderer nor
  /// a Sonos ZonePlayer with a UDN. Throws [DescriptionForbiddenException] on
  /// 403, on transport errors, redirects and when [timeout] (covering
  /// connect and body) expires, which also aborts the request. [pinTo] is the
  /// vetted address to connect to, whatever the host name would resolve to.
  Future<FoundRenderer?> fetchRenderer(
    Uri location, {
    InternetAddress? pinTo,
    Duration timeout = const Duration(seconds: 6),
  });

  /// The `ZoneGroupState` text of a Sonos speaker's `GetZoneGroupState`; throws
  /// the fault (`UPnPException`, 501 on large households), a transport error
  /// or a timeout.
  Future<String> zoneGroupState(
    FoundRenderer renderer, {
    Duration timeout = const Duration(seconds: 3),
  });
}

const _renderer = 'urn:schemas-upnp-org:device:MediaRenderer:1';
const _maxDescriptionBytes = 1 << 20;

/// ponytail: the package reads the whole SOAP answer before this can look at
/// it; a streaming cap needs our own POST (RendererClient has the same gap).
const _maxZoneGroupStateChars = 256 * 1024;

class DartSsdpIo implements SsdpIo {
  @override
  Future<List<FoundRenderer>> search(Duration timeout) async {
    final discoverer = DeviceDiscoverer();
    Object? firstError;
    // The package reports send failures only here; without this a denied
    // multicast send looks like an empty network.
    discoverer.errors.listen(null, onError: (Object e) => firstError ??= e);
    try {
      // ponytail: IPv4 only; the package's IPv6 bind fails scans on hosts without it.
      await discoverer.start(addressTypes: [InternetAddressType.IPv4]);
      final devices = await discoverer.getDevices(
        timeout: timeout,
        searchTarget: _renderer,
      );
      // A speaker answers for its root, renderer and server: one find each.
      final found = <String, FoundRenderer>{};
      for (final d in devices) {
        final r = foundRendererOf(d);
        if (r != null) found[r.udn] = r;
      }
      final error = firstError;
      if (found.isEmpty && error != null) {
        Error.throwWithStackTrace(error, StackTrace.current);
      }
      return found.values.toList();
    } finally {
      discoverer.dispose();
    }
  }

  @override
  Future<Stream<SsdpNotify>> listenNotify() async {
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      1900,
      reuseAddress: true,
      reusePort: !Platform.isWindows,
    );
    try {
      socket.joinMulticast(InternetAddress('239.255.255.250'));
    } on Object {
      socket.close();
      rethrow;
    }
    late final StreamController<SsdpNotify> out;
    out = StreamController<SsdpNotify>(onCancel: socket.close);
    socket.listen(
      (_) {
        for (
          var packet = socket.receive();
          packet != null;
          packet = socket.receive()
        ) {
          if (packet.data.length > 4096) continue;
          final text = utf8.decode(packet.data, allowMalformed: true);
          final n = parseSsdpNotify(text, packet.address);
          if (n != null && !out.isClosed) out.add(n);
        }
      },
      onError: (Object _) {},
      onDone: () {
        if (!out.isClosed) unawaited(out.close());
      },
    );
    return out.stream;
  }

  @override
  Future<Uri?> unicastSearch(
    InternetAddress target,
    int port,
    Duration timeout,
  ) async {
    final socket = await RawDatagramSocket.bind(
      target.type == InternetAddressType.IPv6
          ? InternetAddress.anyIPv6
          : InternetAddress.anyIPv4,
      0,
    );
    final done = Completer<Uri?>();
    try {
      socket.listen((_) {
        for (
          var packet = socket.receive();
          packet != null;
          packet = socket.receive()
        ) {
          if (done.isCompleted) continue;
          final lines = utf8
              .decode(packet.data, allowMalformed: true)
              .split('\r\n');
          if (!lines.first.contains('200')) continue;
          for (final line in lines.skip(1)) {
            final i = line.indexOf(':');
            if (i > 0 &&
                line.substring(0, i).trim().toUpperCase() == 'LOCATION') {
              final uri = Uri.tryParse(line.substring(i + 1).trim());
              if (uri != null && !done.isCompleted) done.complete(uri);
            }
          }
        }
      });
      final request = [
        'M-SEARCH * HTTP/1.1',
        'HOST: ${target.type == InternetAddressType.IPv6 ? '[${target.address}]' : target.address}:$port',
        'MAN: "ssdp:discover"',
        'MX: 1',
        'ST: upnp:rootdevice',
        'USER-AGENT: Navis UPnP/1.0',
        '',
        '',
      ].join('\r\n');
      socket.send(utf8.encode(request), target, port);
      return await done.future.timeout(timeout, onTimeout: () => null);
    } finally {
      socket.close();
    }
  }

  @override
  Future<List<InternetAddress>> resolve(String host) =>
      InternetAddress.lookup(host);

  @override
  Future<FoundRenderer?> fetchRenderer(
    Uri location, {
    InternetAddress? pinTo,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    // A pinned plain socket can't carry TLS; renderers describe over http.
    if (pinTo != null && location.scheme == 'https') return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    if (pinTo != null) {
      client.findProxy = (_) => 'DIRECT';
      // Connect to the vetted address; the URL host still drives Host.
      client.connectionFactory = (url, _, _) =>
          Socket.startConnect(pinTo, url.port);
    }
    try {
      // One deadline for connect, headers and body; the finally aborts it.
      final root = await _fetchDevice(client, location).timeout(timeout);
      return root == null ? null : foundRendererOf(root);
    } finally {
      client.close(force: true);
    }
  }

  /// The typed renderer behind [location] (for a controller that is about to
  /// use it), or null when it is not one. Same limits as [fetchRenderer].
  Future<MediaRenderer?> fetchMediaRenderer(
    Uri location, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final root = await _fetchDevice(client, location).timeout(timeout);
      return root == null ? null : _mediaRenderer(root);
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<String> zoneGroupState(
    FoundRenderer renderer, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final root = renderer.sonos?.root;
    if (root == null) throw ArgumentError('not a Sonos speaker');
    // Rebuilt on the vetted location: the description's URLBase never decides
    // where the call goes (it may even name the host the user typed, which is
    // not the address that was vetted), and an absolute controlURL must still
    // land on exactly that host and port.
    final base = Device.fromXmlTyped(root.xml, renderer.location.toString());
    final service = base.services.firstWhere(
      (s) => s.type == _zoneGroupTopology,
      orElse: () => throw const HttpException('no ZoneGroupTopology service'),
    );
    final control = Uri.parse(base.urlBase!).resolve(service.controlUrl ?? '');
    final at = renderer.location;
    if (control.scheme != at.scheme ||
        control.host != at.host ||
        control.port != at.port) {
      throw const HttpException('controlURL names another host');
    }
    final out = await service
        .invokeAction('GetZoneGroupState', const {})
        .timeout(timeout);
    final state = out['ZoneGroupState'];
    if (state != null && state.length > _maxZoneGroupStateChars) {
      throw const HttpException('ZoneGroupState too large');
    }
    return state ??
        (throw const HttpException('no ZoneGroupState in the answer'));
  }

  /// The typed root device behind [location]; any device type is returned,
  /// [foundRendererOf] and [_mediaRenderer] decide what it is.
  Future<Device?> _fetchDevice(HttpClient client, Uri location) async {
    try {
      final request = await client.getUrl(location)
        ..followRedirects = false;
      final response = await request.close();
      if (response.statusCode == 403) {
        throw DescriptionForbiddenException(location);
      }
      if (response.statusCode != 200) {
        throw HttpException('description ${response.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > _maxDescriptionBytes) {
          throw const HttpException('description too large');
        }
      }
      final root = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true))
          .rootElement;
      final deviceXml = root.getElement('device');
      if (deviceXml == null) return null;
      return Device.fromXmlTyped(
        deviceXml,
        location.toString(),
        root.getElement('URLBase')?.innerText,
      );
    } on XmlException {
      return null;
    }
  }
}

const _zoneGroupTopology = 'urn:schemas-upnp-org:service:ZoneGroupTopology:1';

bool _isZonePlayer(Device d) =>
    d.description?.deviceType?.contains(':device:ZonePlayer:') ?? false;

/// [root] if it is a MediaRenderer; for a Sonos `ZonePlayer`, its embedded
/// renderer rebuilt with the root's URL (embedded devices are built with
/// `url: null`, which the controller needs); otherwise null.
MediaRenderer? _mediaRenderer(Device root) {
  if (root is MediaRenderer) return root;
  if (!_isZonePlayer(root)) return null;
  final embedded = root.devices.whereType<MediaRenderer>().firstOrNull;
  if (embedded == null) return null;
  final rebuilt = Device.fromXmlTyped(embedded.xml, root.url, root.urlBase);
  return rebuilt is MediaRenderer ? rebuilt : null;
}

/// What discovery keeps of a root device: a MediaRenderer, or a Sonos
/// `ZonePlayer` with its room renderer; null for anything else.
FoundRenderer? foundRendererOf(Device root) {
  final renderer = _mediaRenderer(root);
  final url = root.url == null ? null : Uri.tryParse(root.url!);
  final udn = root.description?.udn;
  if (renderer == null || udn == null || udn.isEmpty || url == null) {
    return null;
  }
  final name = renderer.description?.friendlyName?.trim();
  return FoundRenderer(
    udn: udn,
    name: name == null || name.isEmpty ? url.host : name,
    location: url,
    sonos: renderer == root
        ? null
        : (
            rincon: udn.replaceFirst('uuid:', ''),
            s1: root.xml.getElement('swGen')?.innerText.trim() == '1',
            root: root,
          ),
  );
}

/// The Android multicast lock (`navis:ssdp`), held only while discovering.
/// Does nothing off Android and never throws; calls run in order.
class MulticastLock {
  new({bool? isAndroid}) : _isAndroid = isAndroid ?? Platform.isAndroid;

  final bool _isAndroid;
  Future<void> _tail = Future<void>.value();

  void acquire() => _call('acquireMulticastLock');
  void release() => _call('releaseMulticastLock');

  void _call(String method) {
    if (!_isAndroid) return;
    _tail = _tail.then((_) async {
      try {
        await powerChannel.invokeMethod<bool>(method);
      } on PlatformException catch (error) {
        AppLogger.debug('Multicast lock $method failed: $error');
      } on MissingPluginException catch (error) {
        AppLogger.debug('Multicast lock $method unavailable: $error');
      } on Object catch (error) {
        AppLogger.debug('Multicast lock $method failed unexpectedly: $error');
      }
    });
  }
}
