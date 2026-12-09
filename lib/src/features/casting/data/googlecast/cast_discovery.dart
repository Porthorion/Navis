import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_message.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_receiver_channel.dart';
import 'package:navis/src/features/casting/data/googlecast/castv2_channel.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_discovery.dart'
    show isLocalAddress;
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/utils/app_logger.dart';

/// One event of a `_googlecast._tcp` browse.
sealed class CastMdnsEvent {
  const new();
}

/// A resolved instance. [host] is an IP literal or a `.local` name.
class CastMdnsFound extends CastMdnsEvent {
  const new({
    required this.name,
    required this.host,
    required this.port,
    required this.txt,
  });

  final String name;
  final String host;
  final int port;
  final Map<String, String> txt;
}

class CastMdnsLost extends CastMdnsEvent {
  const new(this.name);

  final String name;
}

/// The mDNS seam: a browse runs while its stream is listened to; cancelling
/// the subscription stops it. Errors (no avahi, no permission) are stream
/// errors or a throw from [browse].
abstract interface class CastMdnsIo {
  Stream<CastMdnsEvent> browse();
}

/// Each OS's own DNS-SD resolver through bonsoir (Android NSD, Apple Bonjour,
/// Windows DNS-SD, Linux avahi over D-Bus).
class BonsoirCastMdnsIo implements CastMdnsIo {
  const new();

  @override
  Stream<CastMdnsEvent> browse() {
    BonsoirDiscovery? discovery;
    StreamSubscription<BonsoirDiscoveryEvent>? events;
    var cancelled = false;
    late final StreamController<CastMdnsEvent> out;

    void onEvent(BonsoirDiscoveryEvent event) {
      switch (event) {
        case BonsoirDiscoveryServiceFoundEvent(:final service):
          unawaited(
            Future<void>.sync(
              () => discovery?.serviceResolver.resolveService(service),
            ).catchError(
              (Object e) => AppLogger.debug('Cast mDNS resolve failed: $e'),
            ),
          );
        case BonsoirDiscoveryServiceResolvedEvent(:final service) ||
            BonsoirDiscoveryServiceUpdatedEvent(:final service):
          final addresses = service.hostAddresses;
          final host =
              addresses
                  .where(
                    (a) =>
                        InternetAddress.tryParse(a)?.type ==
                        InternetAddressType.IPv4,
                  )
                  .firstOrNull ??
              service.hostname ??
              addresses.firstOrNull;
          if (host != null) {
            out.add(
              CastMdnsFound(
                name: service.name,
                host: host,
                port: service.port,
                txt: service.attributes,
              ),
            );
          }
        case BonsoirDiscoveryServiceLostEvent(:final service):
          out.add(CastMdnsLost(service.name));
        default:
      }
    }

    out = StreamController<CastMdnsEvent>(
      onListen: () async {
        try {
          final d = discovery = BonsoirDiscovery(
            type: '_googlecast._tcp',
            printLogs: false,
          );
          await d.initialize();
          if (cancelled) return;
          events = d.eventStream?.listen(onEvent, onError: out.addError);
          await d.start();
          if (cancelled) await d.stop();
        } on Object catch (e, s) {
          out.addError(e, s);
        }
      },
      onCancel: () async {
        cancelled = true;
        await events?.cancel();
        try {
          await discovery?.stop();
        } on Object catch (e) {
          AppLogger.debug('Cast mDNS stop failed: $e');
        }
      },
    );
    return out.stream;
  }
}

/// Google Cast discovery over mDNS plus a manual probe, shaped like
/// `UpnpDiscovery` so the controller can merge the two. Devices are keyed by
/// the TXT `id`; their location is a synthetic `cast://<ipv4>:<port>`.
/// Failures are silent (decision 1): no avahi means an empty list and manual
/// add still works.
class CastDiscovery {
  new({
    required this._io,
    this.allowLoopback = false,
    Future<List<InternetAddress>> Function(String host)? lookup,
    Future<CastChannel> Function(String host, int port)? dial,
    DateTime Function()? now,
  }) : _lookup =
           lookup ??
           ((host) =>
               InternetAddress.lookup(host, type: InternetAddressType.IPv4)),
       _dial =
           dial ?? ((host, port) => CastV2Channel.connect(host, port: port)),
       // A stalled TLS must fail inside _probeCap to read as notARenderer.
       _probeDial =
           dial ??
           ((host, port) => CastV2Channel.connect(
             host,
             port: port,
             tlsTimeout: _probeTlsCap,
           )),
       _now = now ?? DateTime.now;

  /// A restart drops the devices that no browse re-found within this time.
  static const _expiry = Duration(seconds: 4);
  static const _lookupCap = Duration(seconds: 2);
  static const _probeCap = Duration(seconds: 3);
  static const _probeTlsCap = Duration(seconds: 2);
  static const _defaultPort = 8009;

  final CastMdnsIo _io;

  /// mDNS finds on loopback or link-local addresses are refused unless this is
  /// set (clone diagnostics builds only, like `allowLoopbackSonos`).
  final bool allowLoopback;
  final Future<List<InternetAddress>> Function(String host) _lookup;
  final Future<CastChannel> Function(String host, int port) _dial;
  final Future<CastChannel> Function(String host, int port) _probeDial;
  final DateTime Function() _now;

  final _changes = StreamController<CastDiscoveryState>.broadcast();
  final _devices = <String, CastDevice>{};
  final _locations = <String, Uri>{};
  // Ids whose TXT `md` is "Google Cast Group" (a speaker group).
  final _groups = <String>{};
  // Service name -> device id: one device may announce under several names.
  final _names = <String, String>{};
  // Ids carried over a restart that the new browse has not re-found yet.
  final _stale = <String>{};
  StreamSubscription<CastMdnsEvent>? _sub;
  Timer? _timer;
  var _disposed = false;

  /// Scanning is the restart window: devices not re-found by its end expire.
  CastDiscoveryState get state => CastDiscoveryState(
    devices: _devices.values.toList(growable: false),
    scanning: _timer != null,
  );

  Stream<CastDiscoveryState> get changes => _changes.stream;

  Uri? locationOf(String id) => _locations[id];

  /// Whether [id] is a Google Cast speaker group (TXT `md`); manual entries
  /// never are.
  bool isGroup(String id) => _groups.contains(id);

  /// Opens a channel to the receiver at [location] (`cast://ip:port`): the
  /// same seam as the manual probe, so a session and tests share one dial.
  Future<CastChannel> dial(Uri location) =>
      _dial(location.host, location.hasPort ? location.port : _defaultPort);

  void _emit() {
    if (!_disposed) _changes.add(state);
  }

  /// Starts the browse; a no-op while one runs.
  Future<void> start() async {
    if (_disposed || _sub != null) return;
    _stale
      ..clear()
      ..addAll(_devices.values.where((d) => !d.manual).map((d) => d.id));
    _timer = Timer(_expiry, _expire);
    try {
      // ignore: cancel_subscriptions, cancelled in stop().
      final sub = _io.browse().listen(
        _onEvent,
        onError: (Object e) {
          AppLogger.debug('Cast mDNS browse failed: $e');
          _dropStale();
          unawaited(stop());
        },
        onDone: () => _sub = null,
      );
      _sub = sub;
    } on Object catch (e) {
      AppLogger.debug('Cast mDNS browse unavailable: $e');
      _dropStale();
      _timer?.cancel();
      _timer = null;
    }
    _emit();
  }

  /// Stops the browse and keeps the list.
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _stale.clear();
    final sub = _sub;
    _sub = null;
    try {
      await sub?.cancel();
    } on Object catch (e) {
      AppLogger.debug('Cast mDNS stop failed: $e');
    }
    _emit();
  }

  void dispose() {
    unawaited(stop());
    _disposed = true;
    unawaited(_changes.close());
  }

  /// Drops a device (a manual add that another discovery already lists).
  void forget(String id) {
    _remove(id);
    _emit();
  }

  void _expire() {
    _timer = null;
    _dropStale();
    _emit();
  }

  /// Removes the devices a restart carried over that no browse re-found.
  void _dropStale() {
    for (final id in _stale.toList()) {
      if (!(_devices[id]?.manual ?? false)) _remove(id);
    }
  }

  void _remove(String id) {
    _devices.remove(id);
    _locations.remove(id);
    _groups.remove(id);
    _stale.remove(id);
    _names.removeWhere((_, v) => v == id);
  }

  void _put(String id, String name, Uri location, {required bool manual}) {
    _devices[id] = CastDevice(
      id: id,
      name: name,
      kind: CastDeviceKind.cast,
      lastSeen: _now(),
      manual: manual,
    );
    _locations[id] = location;
  }

  void _onEvent(CastMdnsEvent event) {
    switch (event) {
      case CastMdnsFound():
        unawaited(_onFound(event));
      case CastMdnsLost(:final name):
        final id = _names.remove(name);
        // Another name may still announce it; a manual entry is the owner's.
        if (id == null || _names.containsValue(id)) return;
        if (_devices[id]?.manual ?? true) return;
        _remove(id);
        _emit();
    }
  }

  Future<void> _onFound(CastMdnsFound f) async {
    final id = f.txt['id'];
    if (id == null || id.isEmpty || f.port < 1 || f.port > 65535) return;
    _names[f.name] = id;
    final ip = await _ipv4(f.host);
    // A lost (or a dispose) during the lookup wins.
    if (ip == null || !isLocalAddress(ip) || _disposed) return;
    if (!allowLoopback && (ip.isLoopback || ip.isLinkLocal)) return;
    if (_names[f.name] != id) return;
    final location = Uri(scheme: 'cast', host: ip.address, port: f.port);
    var manual = _devices[id]?.manual ?? false;
    // The same receiver added by address earlier: the mDNS entry replaces it.
    for (final m in _devices.values.toList()) {
      if (m.manual &&
          m.id.startsWith('cast:') &&
          _locations[m.id] == location) {
        manual = true;
        _remove(m.id);
      }
    }
    _stale.remove(id);
    final fn = f.txt['fn'];
    if (f.txt['md'] == 'Google Cast Group') {
      _groups.add(id);
    } else {
      _groups.remove(id);
    }
    _put(id, fn == null || fn.isEmpty ? f.name : fn, location, manual: manual);
    _emit();
  }

  /// The IPv4 address of [host]; null for IPv6-only or unresolvable names.
  Future<InternetAddress?> _ipv4(String host) async {
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      return literal.type == InternetAddressType.IPv4 ? literal : null;
    }
    try {
      final found = await _lookup(host).timeout(_lookupCap);
      return found.where((a) => a.type == InternetAddressType.IPv4).firstOrNull;
    } on Object catch (e) {
      AppLogger.debug('Cast host $host not resolved: $e');
      return null;
    }
  }

  /// Adds a receiver by `host[:port]` (port default 8009) when it answers a
  /// CONNECT + GET_STATUS within 3 s. Never throws, never launches an app.
  Future<ManualDeviceResult> probe(String address) async {
    final input = address.trim();
    final parts = input.split(':');
    final host = parts.first;
    final port = parts.length == 2 ? int.tryParse(parts[1]) : _defaultPort;
    if (host.isEmpty ||
        RegExp(r'[\s\[\]]').hasMatch(input) ||
        parts.length > 2 ||
        port == null ||
        port < 1 ||
        port > 65535) {
      return ManualDeviceResult.invalidAddress;
    }
    final ip = await _ipv4(host);
    if (ip == null) return ManualDeviceResult.unreachable;
    if (!isLocalAddress(ip) ||
        (!allowLoopback && (ip.isLoopback || ip.isLinkLocal))) {
      return ManualDeviceResult.notLocal;
    }

    final dialing = _probeDial(ip.address, port);
    var connected = false;
    try {
      final answered = await (() async {
        final channel = await dialing;
        connected = true;
        final status = channel.inbound.firstWhere(
          _isReceiverStatus,
          orElse: () => _closed,
        );
        channel
          ..send(
            CastMessage.json(
              sourceId: 'sender-0',
              destinationId: 'receiver-0',
              namespace: CastReceiverChannel.connectionNamespace,
              payload: CastReceiverChannel.buildConnect(),
            ),
          )
          ..send(
            CastMessage.json(
              sourceId: 'sender-0',
              destinationId: 'receiver-0',
              namespace: CastReceiverChannel.receiverNamespace,
              payload: CastReceiverChannel(ids: CastRequestIds())
                  .buildGetStatus(),
            ),
          );
        return _isReceiverStatus(await status);
      })().timeout(_probeCap);
      // The link closed without a status.
      if (!answered) return ManualDeviceResult.notARenderer;
    } on TimeoutException {
      return connected
          ? ManualDeviceResult.notARenderer
          : ManualDeviceResult.unreachable;
    } on TlsException {
      // The port accepted TCP but did not answer TLS: not a Cast receiver.
      return ManualDeviceResult.notARenderer;
    } on Object catch (e) {
      AppLogger.debug('Cast probe of $address failed: $e');
      return ManualDeviceResult.unreachable;
    } finally {
      // Also closes a socket that connected after the cap.
      unawaited(dialing.then((c) => c.close(), onError: (Object _) {}));
    }
    final location = Uri(scheme: 'cast', host: ip.address, port: port);
    final known = _devices.values
        .where((d) => _locations[d.id] == location)
        .firstOrNull;
    if (known != null) {
      _stale.remove(known.id);
      _put(known.id, known.name, location, manual: true);
    } else {
      _put('cast:$host:$port', host, location, manual: true);
    }
    _emit();
    return ManualDeviceResult.ok;
  }

  static const _closed = CastMessage(
    sourceId: '',
    destinationId: '',
    namespace: '',
  );

  static bool _isReceiverStatus(CastMessage m) {
    final json = m.json;
    return m.namespace == CastReceiverChannel.receiverNamespace &&
        json != null &&
        json['type'] == 'RECEIVER_STATUS' &&
        CastReceiverChannel.parseReceiverStatus(json) != null;
  }
}
