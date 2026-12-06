import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/utils/app_logger.dart';

/// Whether [address] is on a private or link-local network (RFC 1918, CGNAT,
/// loopback, link-local, ULA). Manual addresses and NOTIFY locations must pass.
bool isLocalAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal) return true;
  final b = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  }
  return (b[0] & 0xfe) == 0xfc; // fc00::/7
}

/// Maps a socket error to a block, or null when it is not one. Errnos
/// (b4p3-notes.md): EPERM 1, EACCES 13 everywhere; ENETDOWN/ENETUNREACH/
/// EHOSTUNREACH are 100/101/113 on Linux/Android and 50/51/65 on Darwin. A
/// denied iOS Local Network permission surfaces as EHOSTUNREACH (65) or EPERM
/// on the send. Multicast failures are [CastDiscoveryBlock.multicastUnavailable],
/// unicast ones [CastDiscoveryBlock.localNetworkDenied]; "address in use"
/// (98 / 48) is no block.
CastDiscoveryBlock? classifyDiscoveryError(
  Object error, {
  required bool unicast,
}) {
  final errno = error is SocketException ? error.osError?.errorCode : null;
  const denied = {1, 13, 65, 113};
  const unreachable = {50, 51, 100, 101};
  if (errno == null) return null;
  if (denied.contains(errno)) {
    return unicast
        ? CastDiscoveryBlock.localNetworkDenied
        : CastDiscoveryBlock.multicastUnavailable;
  }
  if (!unicast && unreachable.contains(errno)) {
    return CastDiscoveryBlock.multicastUnavailable;
  }
  return null;
}

/// UPnP renderer discovery: periodic multicast M-SEARCH, alive/byebye
/// listening and manual add. Not wired into the controller yet (B7a).
class UpnpDiscovery {
  new({
    required this._io,
    required this._connectivity,
    required this._lock,
    this.scanInterval = const Duration(seconds: 15),
    this.scanTimeout = const Duration(seconds: 4),
    this.unicastTimeout = const Duration(seconds: 3),
    this.missedScansToExpire = 3,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final SsdpIo _io;
  final Future<List<ConnectivityResult>> Function() _connectivity;
  final MulticastLock _lock;
  final Duration scanInterval;
  final Duration scanTimeout;
  final Duration unicastTimeout;
  final int missedScansToExpire;
  final DateTime Function() _now;

  final _changes = StreamController<CastDiscoveryState>.broadcast();
  final _devices = <String, CastDevice>{};
  final _locations = <String, Uri>{};
  final _missed = <String, int>{};
  Timer? _timer;
  StreamSubscription<SsdpNotify>? _notifySub;
  bool _running = false;
  bool _scanning = false;
  bool _disposed = false;
  int _run = 0;
  CastDiscoveryBlock _block = CastDiscoveryBlock.none;

  CastDiscoveryState get state => CastDiscoveryState(
    devices: _devices.values.toList(growable: false),
    scanning: _scanning,
    block: _block,
  );
  Stream<CastDiscoveryState> get changes => _changes.stream;

  /// The description URL last seen for [id].
  Uri? locationOf(String id) => _locations[id];

  void _emit() {
    if (!_disposed) _changes.add(state);
  }

  /// Starts discovery, or rescans at once when already running.
  Future<void> start() async {
    if (_disposed) return;
    if (_running) {
      await _scan(_run);
      return;
    }
    _running = true;
    final run = ++_run;
    final nets = await _connectivity();
    if (!_running || run != _run) return;
    if (!nets.contains(ConnectivityResult.wifi) &&
        !nets.contains(ConnectivityResult.ethernet)) {
      _running = false;
      _block = CastDiscoveryBlock.noWifi;
      _emit();
      return;
    }
    _lock.acquire();
    try {
      _notifySub = (await _io.listenNotify()).listen(
        _onNotify,
        onError: (Object _) {},
      );
    } on Object catch (e) {
      // Search still works; alive/byebye are a bonus.
      AppLogger.debug('SSDP notify listener unavailable: $e');
    }
    if (!_running || run != _run) {
      unawaited(_notifySub?.cancel());
      return;
    }
    _timer = Timer.periodic(scanInterval, (_) => _scan(run));
    await _scan(run);
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _run++;
    _timer?.cancel();
    _timer = null;
    unawaited(_notifySub?.cancel());
    _notifySub = null;
    _scanning = false;
    _lock.release();
    _emit();
  }

  void dispose() {
    unawaited(stop());
    _disposed = true;
    unawaited(_changes.close());
  }

  Future<void> _scan(int run) async {
    if (_scanning || !_running || run != _run) return;
    _scanning = true;
    _emit();
    List<FoundRenderer>? found;
    CastDiscoveryBlock? failure;
    try {
      found = await _io.search(scanTimeout);
    } on Object catch (e) {
      failure = classifyDiscoveryError(e, unicast: false);
      AppLogger.debug('SSDP search failed: $e');
    }
    if (run != _run) return;
    _scanning = false;
    if (found != null) {
      _block = CastDiscoveryBlock.none;
      final seen = <String>{};
      for (final r in found) {
        seen.add(r.udn);
        _upsert(r);
      }
      for (final id in _devices.keys.toList()) {
        if (seen.contains(id) || _devices[id]!.manual) continue;
        final misses = (_missed[id] ?? 0) + 1;
        if (misses >= missedScansToExpire) {
          _remove(id);
        } else {
          _missed[id] = misses;
        }
      }
    } else if (failure != null) {
      _block = failure;
    }
    _emit();
  }

  void _upsert(FoundRenderer r, {bool manual = false}) {
    final old = _devices[r.udn];
    _devices[r.udn] = CastDevice(
      id: r.udn,
      name: r.name,
      kind: CastDeviceKind.upnp,
      lastSeen: _now(),
      manual: manual || (old?.manual ?? false),
    );
    _locations[r.udn] = r.location;
    _missed.remove(r.udn);
  }

  void _remove(String id) {
    _devices.remove(id);
    _locations.remove(id);
    _missed.remove(id);
  }

  Future<void> _onNotify(SsdpNotify n) async {
    final location = n.location;
    switch (n.nts) {
      case 'ssdp:byebye':
        // A byebye never ends a session; it only leaves the list.
        if (_devices.containsKey(n.udn)) {
          _remove(n.udn);
          _emit();
        }
      case 'ssdp:alive' || 'ssdp:update':
        // The announced host must be the sender and on the local network.
        if (location == null ||
            (location.scheme != 'http' && location.scheme != 'https') ||
            location.host != n.source.address ||
            !isLocalAddress(n.source)) {
          return;
        }
        final known = _devices[n.udn];
        if (known != null) {
          _locations[n.udn] = location;
          _devices[n.udn] = CastDevice(
            id: known.id,
            name: known.name,
            kind: known.kind,
            lastSeen: _now(),
            manual: known.manual,
          );
          _missed.remove(n.udn);
          _emit();
          return;
        }
        final run = _run;
        try {
          final r = await _io
              .fetchRenderer(location)
              .timeout(unicastTimeout * 2);
          if (r != null && run == _run && _running) {
            _upsert(r);
            _emit();
          }
        } on Object catch (e) {
          AppLogger.debug('SSDP alive description failed: $e');
        }
    }
  }

  /// Adds a renderer by IP, `host[:port]` (the port is the SSDP port, default
  /// 1900) or description URL. Never throws.
  Future<ManualDeviceResult> addManual(String text) async {
    final input = text.trim();
    final Uri? descriptionUrl;
    InternetAddress? target;
    var port = 1900;
    final String host;
    if (input.contains('://')) {
      final uri = Uri.tryParse(input);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        return ManualDeviceResult.invalidAddress;
      }
      descriptionUrl = uri;
      host = uri.host;
    } else {
      descriptionUrl = null;
      final parsed = _parseHostPort(input);
      if (parsed == null) return ManualDeviceResult.invalidAddress;
      host = parsed.host;
      port = parsed.port;
    }
    try {
      final addresses = InternetAddress.tryParse(host) != null
          ? [InternetAddress(host)]
          : await _io.resolve(host).timeout(unicastTimeout);
      if (addresses.any((a) => a.isMulticast)) {
        return ManualDeviceResult.invalidAddress;
      }
      target = addresses.where(isLocalAddress).firstOrNull;
      if (target == null) {
        return addresses.isEmpty
            ? ManualDeviceResult.unreachable
            : ManualDeviceResult.notLocal;
      }
    } on Object catch (_) {
      return ManualDeviceResult.unreachable;
    }
    Uri location;
    if (descriptionUrl != null) {
      location = descriptionUrl;
    } else {
      try {
        final found = await _io
            .unicastSearch(target, port, unicastTimeout)
            .timeout(unicastTimeout);
        if (found == null) return ManualDeviceResult.unreachable;
        location = found;
      } on Object catch (e) {
        final block = classifyDiscoveryError(e, unicast: true);
        if (block != null) {
          _block = block;
          _emit();
        }
        return ManualDeviceResult.unreachable;
      }
    }
    // The answer may name another host: it must be local too.
    try {
      final locHost = InternetAddress.tryParse(location.host);
      final addrs = locHost != null
          ? [locHost]
          : await _io.resolve(location.host).timeout(unicastTimeout);
      if (!addrs.any(isLocalAddress)) return ManualDeviceResult.notLocal;
      final r = await _io.fetchRenderer(location).timeout(unicastTimeout * 2);
      if (r == null) return ManualDeviceResult.notARenderer;
      _upsert(r, manual: true);
      _emit();
      return ManualDeviceResult.ok;
    } on Object catch (_) {
      return ManualDeviceResult.unreachable;
    }
  }
}

({String host, int port})? _parseHostPort(String input) {
  if (input.isEmpty || input.contains(RegExp(r'\s'))) return null;
  var host = input;
  var port = 1900;
  if (input.startsWith('[')) {
    final end = input.indexOf(']');
    if (end < 0) return null;
    host = input.substring(1, end);
    final rest = input.substring(end + 1);
    if (rest.isNotEmpty) {
      if (!rest.startsWith(':')) return null;
      final p = _port(rest.substring(1));
      if (p == null) return null;
      port = p;
    }
    return InternetAddress.tryParse(host) == null
        ? null
        : (host: host, port: port);
  }
  if (InternetAddress.tryParse(input) == null) {
    final colon = input.indexOf(':');
    if (colon >= 0) {
      if (input.indexOf(':', colon + 1) >= 0) return null;
      final p = _port(input.substring(colon + 1));
      if (p == null) return null;
      host = input.substring(0, colon);
      port = p;
    }
  }
  if (InternetAddress.tryParse(host) != null) return (host: host, port: port);
  // A dotted number that is no address (192.168.1.) is not a hostname either.
  final name = RegExp(r'^[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?$');
  if (RegExp(r'^[0-9.]+$').hasMatch(host) || !name.hasMatch(host)) return null;
  return (host: host, port: port);
}

int? _port(String s) {
  final p = int.tryParse(s);
  return p != null && p >= 1 && p <= 65535 ? p : null;
}
