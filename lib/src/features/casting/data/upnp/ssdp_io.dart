import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:navis/src/features/settings/data/battery_optimization_service.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

/// A renderer as discovery needs it: identity, a name for the picker and the
/// description URL.
typedef FoundRenderer = ({String udn, String name, Uri location});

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

  /// Fetches a device description; null when it is not a MediaRenderer with a
  /// UDN. Throws on transport errors, redirects and when [timeout] (covering
  /// connect and body) expires, which also aborts the request. [pinTo] is the
  /// vetted address to connect to, whatever the host name would resolve to.
  Future<FoundRenderer?> fetchRenderer(
    Uri location, {
    InternetAddress? pinTo,
    Duration timeout = const Duration(seconds: 6),
  });
}

const _renderer = 'urn:schemas-upnp-org:device:MediaRenderer:1';
const _maxDescriptionBytes = 1 << 20;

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
      final found = <FoundRenderer>[
        for (final d in devices.whereType<MediaRenderer>()) ?_renderer1(d),
      ];
      final error = firstError;
      if (found.isEmpty && error != null) {
        Error.throwWithStackTrace(error, StackTrace.current);
      }
      return found;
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
      final device = await _fetchDevice(client, location).timeout(timeout);
      return device == null ? null : _renderer1(device);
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
      return await _fetchDevice(client, location).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  Future<MediaRenderer?> _fetchDevice(HttpClient client, Uri location) async {
    try {
      final request = await client.getUrl(location)
        ..followRedirects = false;
      final response = await request.close();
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
      final device = Device.fromXmlTyped(
        deviceXml,
        location.toString(),
        root.getElement('URLBase')?.innerText,
      );
      return device is MediaRenderer ? device : null;
    } on XmlException {
      return null;
    }
  }
}

FoundRenderer? _renderer1(MediaRenderer d) {
  final udn = d.description?.udn;
  final url = d.url == null ? null : Uri.tryParse(d.url!);
  if (udn == null || udn.isEmpty || url == null) return null;
  final name = d.description?.friendlyName?.trim();
  return (
    udn: udn,
    name: name == null || name.isEmpty ? url.host : name,
    location: url,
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
