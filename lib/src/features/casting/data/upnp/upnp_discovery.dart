import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:navis/src/features/casting/data/sonos/zone_group_state.dart';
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

/// A device as discovery lists it, before it gets its `lastSeen`.
class _Room {
  const new({
    required this.id,
    required this.name,
    required this.location,
    this.sonos = false,
    this.group,
    this.issue,
  });

  final String id;
  final String name;
  final Uri location;
  final bool sonos;
  final CastGroupInfo? group;
  final CastDeviceIssue? issue;

  _Room inGroup(CastGroupInfo info) => _Room(
    id: id,
    name: name,
    location: location,
    sonos: sonos,
    group: info,
    issue: issue,
  );
}

_Room _roomOf(FoundRenderer r) => _Room(
  id: r.udn,
  name: r.name,
  location: r.location,
  sonos: r.sonos != null,
);

/// A Sonos speaker also answers NOTIFY and M-SEARCH for its embedded devices
/// as `<root>_MR` / `<root>_MS`; the room's id is the root UDN.
String _rootUdn(String udn) =>
    RegExp(r'^(uuid:RINCON_.+)_M[RS]$').firstMatch(udn)?.group(1) ?? udn;

/// A household never has more rooms than this; a payload with more is capped.
const _maxRooms = 32;

/// Per scan, in total: households asked (`GetZoneGroupState`) and member
/// descriptions fetched; the rest of the speakers are listed alone. Member
/// fetches run [_memberConcurrency] at a time.
const _maxHouseholds = 4;
const _maxMemberFetches = 32;
const _memberConcurrency = 4;

class _ScanBudget {
  int households = _maxHouseholds;
  int fetches = _maxMemberFetches;
}

/// A NOTIFY may only name a Sonos-form root UDN.
final _sonosUdn = RegExp(r'^uuid:RINCON_[0-9A-Za-z]{1,32}$');

/// UPnP renderer discovery: periodic multicast M-SEARCH, alive/byebye
/// listening and manual add. A Sonos speaker also lists the other visible
/// rooms of its household (`GetZoneGroupState`).
class UpnpDiscovery {
  new({
    required this._io,
    required this._connectivity,
    required this._lock,
    this.scanInterval = const Duration(seconds: 15),
    this.scanTimeout = const Duration(seconds: 4),
    this.unicastTimeout = const Duration(seconds: 3),
    this.missedScansToExpire = 3,
    this.allowLoopbackSonos = false,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final SsdpIo _io;
  final Future<List<ConnectivityResult>> Function() _connectivity;
  final MulticastLock _lock;
  final Duration scanInterval;
  final Duration scanTimeout;
  final Duration unicastTimeout;
  final int missedScansToExpire;

  /// Topology member Locations on loopback are refused unless this is set
  /// (tests and the emulator reach speakers through loopback forwards).
  final bool allowLoopbackSonos;
  final DateTime Function() _now;

  final _changes = StreamController<CastDiscoveryState>.broadcast();
  final _devices = <String, CastDevice>{};
  final _locations = <String, Uri>{};
  final _missed = <String, int>{};
  // Invisible members (subs, satellites) of the household topologies of this
  // scan: NOTIFY never lists them.
  final _invisible = <String>{};
  Timer? _timer;
  StreamSubscription<SsdpNotify>? _notifySub;
  // Description fetches triggered by NOTIFY: no parallel fetch per UDN or
  // location, at most [_maxFetches] at once, failures remembered one period.
  static const _maxFetches = 4;
  final _inFlight = <String>{};
  int _fetching = 0;
  final _failedFetches = <String, DateTime>{};
  bool _starting = false;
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
    if (_starting) return; // the first call finishes the start
    _starting = true;
    final run = ++_run;
    final List<ConnectivityResult> nets;
    try {
      nets = await _connectivity();
    } on Object catch (e) {
      AppLogger.debug('SSDP connectivity check failed: $e');
      if (run == _run) _starting = false;
      return;
    }
    if (run != _run) return; // stopped meanwhile; stop() reset _starting
    _starting = false;
    if (!nets.contains(ConnectivityResult.wifi) &&
        !nets.contains(ConnectivityResult.ethernet)) {
      _block = CastDiscoveryBlock.noWifi;
      _emit();
      return;
    }
    _running = true;
    _lock.acquire();
    StreamSubscription<SsdpNotify>? sub;
    try {
      sub = (await _io.listenNotify()).listen(
        _onNotify,
        onError: (Object _) {},
      );
    } on Object catch (e) {
      // Search still works; alive/byebye are a bonus.
      AppLogger.debug('SSDP notify listener unavailable: $e');
    }
    if (run != _run) {
      unawaited(sub?.cancel());
      return;
    }
    _notifySub = sub;
    _timer = Timer.periodic(scanInterval, (_) => _scan(run));
    await _scan(run);
  }

  Future<void> stop() async {
    if (_starting) {
      _starting = false;
      _run++;
      return;
    }
    if (!_running) return;
    _running = false;
    _run++;
    _timer?.cancel();
    _timer = null;
    unawaited(_notifySub?.cancel());
    _notifySub = null;
    _scanning = false;
    _failedFetches.clear();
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
      // A hung search must not block every later scan.
      found = await _io
          .search(scanTimeout)
          .timeout(scanTimeout + const Duration(seconds: 3));
    } on Object catch (e) {
      failure = classifyDiscoveryError(e, unicast: false);
      AppLogger.debug('SSDP search failed: $e');
    }
    if (run != _run) return;
    // Swapped in only after the scan: NOTIFYs arriving meanwhile, or after a
    // failed search, still see the last known invisible members, and a
    // household whose topology was not read keeps its old ones.
    final invisible = <String>{};
    final read = <String>{};
    final rooms = found == null
        ? null
        : await _rooms(
            found.where(_localLocation),
            invisible: invisible,
            read: read,
            refetch: [
              for (final d in _devices.values)
                if (d.manual && d.kind == CastDeviceKind.sonos) d.id,
            ],
          );
    if (run != _run) return;
    _scanning = false;
    if (rooms != null) {
      _invisible
        ..removeAll(read)
        ..addAll(invisible);
      _block = CastDiscoveryBlock.none;
      final seen = <String>{};
      for (final r in rooms) {
        seen.add(r.id);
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
    _failedFetches.removeWhere(
      (_, at) => _now().difference(at) >= scanInterval,
    );
    _emit();
  }

  /// A search answer must name a local IP literal.
  bool _localLocation(FoundRenderer r) {
    final host = InternetAddress.tryParse(r.location.host);
    return host != null && isLocalAddress(host);
  }

  void _upsert(_Room r, {bool manual = false}) {
    final old = _devices[r.id];
    _devices[r.id] = CastDevice(
      id: r.id,
      name: r.name,
      kind: r.sonos ? CastDeviceKind.sonos : CastDeviceKind.upnp,
      lastSeen: _now(),
      manual: manual || (old?.manual ?? false),
      group: r.group,
      issue: r.issue,
    );
    _locations[r.id] = r.location;
    _missed.remove(r.id);
  }

  /// Every find as a room, deduped by UDN (a speaker answers for its root,
  /// renderer and server). A Sonos find asks its speaker for the topology and
  /// adds every visible room, so a household is one `GetZoneGroupState` per
  /// scan; the speakers a topology already covered are not asked again, which
  /// keeps two households apart. A topology failed (501 on large households, a
  /// timeout, junk), over budget or not listing the asked speaker leaves that
  /// speaker a single room. [refetch] are hand-added speakers the search may
  /// not see: their description is fetched (inside the budget) so their
  /// topology is asked again. [invisible] gets the invisible members (subs,
  /// surrounds) and [read] every member of the topologies read. Never throws.
  Future<List<_Room>> _rooms(
    Iterable<FoundRenderer> found, {
    required Set<String> invisible,
    Set<String>? read,
    Iterable<String> refetch = const [],
  }) async {
    final byUdn = {for (final r in found) r.udn: r};
    final budget = _ScanBudget();
    for (final id in refetch) {
      if (byUdn.containsKey(id)) continue;
      final r = await _refetchManual(id, budget);
      if (r != null) byUdn[r.udn] = r;
    }
    final out = <_Room>[];
    final covered = <String>{};
    for (final r in byUdn.values) {
      final sonos = r.sonos;
      if (sonos == null) {
        out.add(_roomOf(r));
        continue;
      }
      if (covered.contains(r.udn)) continue;
      SonosTopology? topology;
      if (budget.households > 0) {
        budget.households--;
        try {
          topology = parseZoneGroupState(
            await _io
                .zoneGroupState(r, timeout: unicastTimeout)
                .timeout(unicastTimeout),
          );
        } on Object catch (e) {
          AppLogger.debug('Sonos topology failed: $e');
        }
      }
      // Any speaker can claim any UUID: a topology counts only when it lists
      // the speaker that was asked.
      if (topology != null &&
          topology.groups.any(
            (g) => g.members.any((m) => m.uuid == sonos.rincon),
          )) {
        out.addAll(
          await _household(
            topology,
            sonos.rincon,
            byUdn,
            covered,
            invisible,
            read ?? {},
            budget,
          ),
        );
      }
      if (covered.add(r.udn)) out.add(_roomOf(r));
    }
    // A plain renderer claiming a Sonos room's UDN never replaces the room.
    final sonosIds = {
      for (final r in out)
        if (r.sonos) r.id,
    };
    return out..removeWhere((r) => !r.sonos && sonosIds.contains(r.id));
  }

  Future<FoundRenderer?> _refetchManual(String id, _ScanBudget budget) async {
    final location = _locations[id];
    final address = location == null
        ? null
        : InternetAddress.tryParse(location.host);
    if (location == null || address == null || budget.fetches <= 0) {
      return null;
    }
    budget.fetches--;
    try {
      final r = await _io
          .fetchRenderer(location, pinTo: address, timeout: unicastTimeout * 2)
          .timeout(unicastTimeout * 2);
      return r != null && r.udn == id && r.sonos != null ? r : null;
    } on Object catch (e) {
      AppLogger.debug('Sonos manual speaker description failed: $e');
      return null;
    }
  }

  /// The visible rooms of [topology] (it lists [queried]), grouped. A room
  /// found by search is used as found; any other is listed only after its own
  /// description, fetched at the member's Sonos Location, answers the same
  /// UDN. [covered] gets the rooms listed and the invisible members of the
  /// queried speaker's own groups, nothing else a topology merely names.
  Future<List<_Room>> _household(
    SonosTopology topology,
    String queried,
    Map<String, FoundRenderer> byUdn,
    Set<String> covered,
    Set<String> invisible,
    Set<String> read,
    _ScanBudget budget,
  ) async {
    final pending = <(SonosGroup, SonosMember)>[
      for (final g in topology.groups)
        for (final m in g.rooms)
          if (_sonosUdn.hasMatch('uuid:${m.uuid}') &&
              !covered.contains('uuid:${m.uuid}'))
            (g, m),
    ].take(_maxRooms).toList();
    final resolved = <_Room?>[];
    for (var i = 0; i < pending.length; i += _memberConcurrency) {
      resolved.addAll(
        await Future.wait([
          for (final (_, m) in pending.skip(i).take(_memberConcurrency))
            _member(m, byUdn, budget),
        ]),
      );
    }
    for (final g in topology.groups) {
      // Hidden whatever the group (search order picks the asked speaker);
      // covered only in the asked speaker's own groups.
      final hidden = [
        for (final m in g.members)
          if (m.invisible) 'uuid:${m.uuid}',
      ];
      invisible.addAll(hidden);
      if (g.members.any((m) => m.uuid == queried)) covered.addAll(hidden);
      read.addAll([for (final m in g.members) 'uuid:${m.uuid}']);
    }
    covered.addAll([
      for (final r in resolved)
        if (r != null) r.id,
    ]);
    final out = <_Room>[];
    for (final g in topology.groups) {
      final rooms = [
        for (final (i, (group, _)) in pending.indexed)
          if (group == g && resolved[i] != null) resolved[i]!,
      ];
      if (rooms.isEmpty) continue;
      final info = CastGroupInfo(
        id: g.id,
        coordinatorId: 'uuid:${g.coordinatorUuid}',
        memberIds: [for (final r in rooms) r.id],
      );
      out.addAll(rooms.map((r) => r.inGroup(info)));
    }
    return out;
  }

  /// A topology member's description URL: plain http to a private IPv4 on
  /// Sonos' own port and path, no credentials; loopback only when allowed.
  InternetAddress? _memberAddress(Uri? location) {
    final address = location == null
        ? null
        : InternetAddress.tryParse(location.host);
    if (location == null ||
        location.scheme != 'http' ||
        location.userInfo.isNotEmpty ||
        !isSonosLocation(location) ||
        address == null ||
        address.type != InternetAddressType.IPv4 ||
        !isLocalAddress(address) ||
        (address.isLoopback && !allowLoopbackSonos)) {
      return null;
    }
    return address;
  }

  Future<_Room?> _member(
    SonosMember m,
    Map<String, FoundRenderer> byUdn,
    _ScanBudget budget,
  ) async {
    final id = 'uuid:${m.uuid}';
    final seen = byUdn[id];
    if (seen != null && seen.sonos != null) {
      return _Room(
        id: id,
        name: m.name.isEmpty ? seen.name : m.name,
        location: seen.location,
        sonos: true,
      );
    }
    final location = m.location;
    final address = _memberAddress(location);
    final key = location.toString();
    if (location == null ||
        address == null ||
        budget.fetches <= 0 ||
        _inFlight.contains(key) ||
        _inFlight.contains(id)) {
      return null;
    }
    budget.fetches--;
    _inFlight.addAll([key, id]);
    try {
      final r = await _io
          .fetchRenderer(location, pinTo: address, timeout: unicastTimeout * 2)
          .timeout(unicastTimeout * 2);
      if (r == null || r.udn != id || r.sonos == null) return null;
      return _Room(
        id: id,
        name: m.name.isEmpty ? r.name : m.name,
        location: location,
        sonos: true,
      );
    } on DescriptionForbiddenException {
      return _Room(
        id: id,
        name: m.name.isEmpty ? location.host : m.name,
        location: location,
        sonos: true,
        issue: CastDeviceIssue.upnpDisabled,
      );
    } on Object catch (e) {
      AppLogger.debug('Sonos member description failed: $e');
      return null;
    } finally {
      _inFlight
        ..remove(key)
        ..remove(id);
    }
  }

  void _remove(String id) {
    _devices.remove(id);
    _locations.remove(id);
    _missed.remove(id);
  }

  Future<void> _onNotify(SsdpNotify n) async {
    final location = n.location;
    final udn = _rootUdn(n.udn);
    final stored = _locations[udn];
    switch (n.nts) {
      case 'ssdp:byebye':
        // A byebye never ends a session; it only leaves the list, and only
        // when the device's own host says so (any LAN host can send one).
        final known = _devices[udn];
        if (known != null &&
            !known.manual &&
            stored?.host == n.source.address) {
          _remove(udn);
          _emit();
        }
      case 'ssdp:alive' || 'ssdp:update':
        // Renderers only; the announced host must be the sender and local.
        if (!(n.nt.contains(':device:MediaRenderer:') ||
                n.nt.contains(':device:ZonePlayer:')) ||
            location == null ||
            (location.scheme != 'http' && location.scheme != 'https') ||
            location.host != n.source.address ||
            !isLocalAddress(n.source)) {
          return;
        }
        if (_invisible.contains(udn)) return;
        final known = _devices[udn];
        // Same sender as the stored host: a refresh (not for a room with an
        // issue: it is looked at again). Anyone else needs the new
        // description to confirm the same UDN.
        if (known != null &&
            known.issue == null &&
            stored?.host == n.source.address) {
          _touch(known, location);
          _emit();
          return;
        }
        // A hand-added address is the user's choice: never repoint it.
        if (known != null && known.manual) return;
        final r = await _fetchNotified(location, udn, n.source);
        if (r == null || !_running || _invisible.contains(r.id)) return;
        // The description must answer the announced UDN, and a Sonos room
        // stays Sonos: anything else is a spoof or another device.
        if (r.id != udn) return;
        if (known == null) {
          _upsert(r);
        } else {
          final current = _devices[udn];
          if (current == null ||
              (current.kind == CastDeviceKind.sonos && !r.sonos)) {
            return;
          }
          if (current.issue != r.issue) {
            _upsert(r);
          } else {
            _touch(current, r.location);
          }
        }
        _emit();
    }
  }

  void _touch(CastDevice known, Uri location) {
    _locations[known.id] = location;
    _devices[known.id] = CastDevice(
      id: known.id,
      name: known.name,
      kind: known.kind,
      lastSeen: _now(),
      manual: known.manual,
      group: known.group,
      issue: known.issue,
    );
    _missed.remove(known.id);
  }

  /// Fetches a NOTIFY's description under the in-flight, concurrency and
  /// failure limits; null when skipped, failed or not a renderer. A Sonos 403
  /// is a room with [CastDeviceIssue.upnpDisabled].
  Future<_Room?> _fetchNotified(
    Uri location,
    String udn,
    InternetAddress from,
  ) async {
    final key = location.toString();
    final failedAt = _failedFetches[key];
    if (failedAt != null && _now().difference(failedAt) < scanInterval) {
      return null;
    }
    if (_inFlight.contains(key) ||
        _inFlight.contains(udn) ||
        _fetching >= _maxFetches) {
      return null;
    }
    final run = _run;
    _fetching++;
    _inFlight.addAll([key, udn]);
    try {
      final r = await _io
          .fetchRenderer(location, pinTo: from, timeout: unicastTimeout * 2)
          .timeout(unicastTimeout * 2);
      if (r == null) _failedFetches[key] = _now();
      return run == _run && r != null ? _roomOf(r) : null;
    } on DescriptionForbiddenException {
      _failedFetches[key] = _now();
      // The 403 is all that is known: a name taken from an unverified USN may
      // only create a room, or refresh the one the same host already holds.
      if (run != _run ||
          location.scheme != 'http' ||
          !isSonosLocation(location) ||
          !_sonosUdn.hasMatch(udn) ||
          (_devices.containsKey(udn) &&
              _locations[udn]?.host != from.address)) {
        return null;
      }
      return _Room(
        id: udn,
        name: location.host,
        location: location,
        sonos: true,
        issue: CastDeviceIssue.upnpDisabled,
      );
    } on Object catch (e) {
      _failedFetches[key] = _now();
      AppLogger.debug('SSDP alive description failed: $e');
      return null;
    } finally {
      _fetching--;
      _inFlight
        ..remove(key)
        ..remove(udn);
    }
  }

  /// Adds a renderer by IP, `host[:port]` (the port is the SSDP port, default
  /// 1900) or description URL. Never throws.
  Future<ManualDeviceResult> addManual(String text) async {
    final input = text.trim();
    final Uri? descriptionUrl;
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
    final InternetAddress target;
    try {
      final vetted = await _vet(host);
      if (vetted.error != null) return vetted.error!;
      target = vetted.address!;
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
    // The answer may name another host: vet it too, then fetch from exactly
    // the address that passed so a re-resolve cannot reach another one.
    try {
      final vetted = location.host == descriptionUrl?.host
          ? (address: target, error: null)
          : await _vet(location.host);
      if (vetted.error != null) return vetted.error!;
      final r = await _io
          .fetchRenderer(
            location,
            pinTo: vetted.address,
            timeout: unicastTimeout * 2,
          )
          .timeout(unicastTimeout * 2);
      if (r == null) return ManualDeviceResult.notARenderer;
      // Keep the vetted address, not the name: a later connect then reaches
      // exactly the host that passed (no re-resolve, no rebinding window).
      final pinned = vetted.address;
      final stored =
          InternetAddress.tryParse(r.location.host) != null || pinned == null
          ? r.location
          : r.location.replace(host: pinned.address);
      // A Sonos speaker brings its household; only the speaker typed in is
      // manual, the rest is found through it each scan and expires like any
      // other room.
      final rooms = await _rooms([
        FoundRenderer(
          udn: r.udn,
          name: r.name,
          location: stored,
          sonos: r.sonos,
        ),
      ], invisible: _invisible);
      for (final room in rooms) {
        _upsert(room, manual: room.id == r.udn);
      }
      _emit();
      return ManualDeviceResult.ok;
    } on DescriptionForbiddenException {
      return isSonosLocation(location)
          ? ManualDeviceResult.upnpDisabled
          : ManualDeviceResult.unreachable;
    } on Object catch (_) {
      return ManualDeviceResult.unreachable;
    }
  }

  /// Resolves [host]; the first address when every one is local, else the
  /// [ManualDeviceResult] to report. Throws when resolution fails.
  Future<({InternetAddress? address, ManualDeviceResult? error})> _vet(
    String host,
  ) async {
    final addresses = InternetAddress.tryParse(host) != null
        ? [InternetAddress(host)]
        : await _io.resolve(host).timeout(unicastTimeout);
    if (addresses.isEmpty) {
      return (address: null, error: ManualDeviceResult.unreachable);
    }
    if (addresses.any((a) => a.isMulticast)) {
      return (address: null, error: ManualDeviceResult.invalidAddress);
    }
    if (!addresses.every(isLocalAddress)) {
      return (address: null, error: ManualDeviceResult.notLocal);
    }
    // x.x.x.255 looks like a subnet broadcast, not a renderer.
    if (addresses.any(
      (a) => a.type == InternetAddressType.IPv4 && a.rawAddress[3] == 255,
    )) {
      return (address: null, error: ManualDeviceResult.invalidAddress);
    }
    return (address: addresses.first, error: null);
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
