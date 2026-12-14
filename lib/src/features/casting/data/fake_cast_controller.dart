import 'dart:async';

import 'package:navis/src/features/casting/data/drift_cast_device_settings_store.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:rxdart/rxdart.dart';

/// In-memory stand-in for the real cast stack; tests script it through the
/// public fields and methods. Streams are synchronous broadcasts so providers
/// reflect changes immediately.
class FakeCastController
    implements CastController, CastDeviceSettingsStore, CastApiKeyController {
  new();

  final _sessionStream = StreamController<CastSessionState>.broadcast(
    sync: true,
  );
  final _discoveryStream = StreamController<CastDiscoveryState>.broadcast(
    sync: true,
  );
  final _noticeStream = StreamController<CastNotice>.broadcast(sync: true);
  final _keyStreams = <String, StreamController<CastApiKeyState>>{};
  final _keyStates = <String, CastApiKeyState>{};
  final _settings = <String, CastDeviceSettings>{};
  final _known = BehaviorSubject<List<CastDevice>>.seeded(const []);

  CastSessionState _session = const CastSessionState.idle();
  CastDiscoveryState _discovery = const CastDiscoveryState();
  bool _directTokenNoticeShown = false;

  /// Capabilities the next [connect] reports.
  CastCapabilities connectCapabilities = const CastCapabilities(
    seek: true,
    volume: true,
  );
  CastStreamMode connectStreamMode = CastStreamMode.proxy;

  /// How often [applyProcessingNow] ran while the session had `applyNow`.
  int applyProcessingNowCalls = 0;

  /// Makes [connect] fail: back to idle with [HandedBackAfterFailure].
  bool failConnect = false;

  /// What [addManualDevice] returns; only [ManualDeviceResult.ok] adds one.
  ManualDeviceResult manualResult = ManualDeviceResult.ok;
  bool disposed = false;

  // Cast scripting.
  static const castTv = 'cast:living-room-tv';
  static const castGroup = 'cast:home-group';

  /// One TV answering both protocols (BE-26): the Cast id is the row's, the
  /// UPnP id its `alt`; the ids differ on purpose.
  static const castShield = 'cast:living-room-shield';
  static const upnpShield = 'uuid:living-room-shield';

  /// Capabilities a Cast [connect] reports.
  CastCapabilities castCapabilities = const CastCapabilities(
    seek: true,
    volume: true,
    speed: true,
  );

  /// Emitted on connect to a Cast device (null = none).
  CastNotice? castNoticeOnConnect;

  /// What [revokeCastKeys] returns, and the server ids it was called with.
  int revokedCastKeyCount = 0;
  final revokeCastKeysCalls = <String>[];

  /// What [sweepSessionKeys] returns, and the server ids it was called with.
  bool sweepSessionKeysResult = true;
  final sweepSessionKeysCalls = <String>[];

  // Sonos scripting.
  static const sonosLiving = 'uuid:RINCON_LIVING01400';
  static const sonosKitchen = 'uuid:RINCON_KITCHEN01400';
  static const sonosBedroom = 'uuid:RINCON_BEDROOM01400';
  static const sonosOffice = 'uuid:RINCON_OFFICE01400';

  /// Capabilities a Sonos [connect] reports.
  CastCapabilities sonosCapabilities = const CastCapabilities(
    seek: true,
    gapless: true,
    volume: true,
    groups: true,
    memberVolume: true,
  );

  /// Rooms whose [CastGroupMember.fixedVolume] is true.
  final fixedVolumeRooms = <String>{};
  final _memberVolumes = <String, double>{};

  @override
  CastSessionState get session => _session;
  @override
  Stream<CastSessionState> get sessionChanges => _sessionStream.stream;
  @override
  CastDiscoveryState get discovery => _discovery;
  @override
  Stream<CastDiscoveryState> get discoveryChanges => _discoveryStream.stream;
  @override
  Stream<CastNotice> get notices => _noticeStream.stream;

  // Scripting helpers.

  void addDevice(CastDevice device) => _setDiscovery(
    devices: [..._discovery.devices.where((d) => d.id != device.id), device],
  );

  void removeDevice(String id) => _setDiscovery(
    devices: _discovery.devices.where((d) => d.id != id).toList(),
  );

  /// A Sonos household: Living Room + Kitchen grouped (Living coordinates),
  /// Bedroom alone, Office with UPnP switched off.
  void addSonosFixtures() {
    CastDevice room(
      String id,
      String name, {
      String? groupId,
      List<String>? members,
      String? coordinator,
      CastDeviceIssue? issue,
    }) => CastDevice(
      id: id,
      name: name,
      kind: CastDeviceKind.sonos,
      lastSeen: DateTime(2026),
      issue: issue,
      group: issue != null
          ? null
          : CastGroupInfo(
              id: groupId ?? id,
              coordinatorId: coordinator ?? id,
              memberIds: members ?? [id],
            ),
    );
    const pair = [sonosLiving, sonosKitchen];
    final rooms = [
      room(
        sonosLiving,
        'Living Room',
        groupId: 'RINCON_LIVING01400:1',
        members: pair,
        coordinator: sonosLiving,
      ),
      room(
        sonosKitchen,
        'Kitchen',
        groupId: 'RINCON_LIVING01400:1',
        members: pair,
        coordinator: sonosLiving,
      ),
      room(sonosBedroom, 'Bedroom'),
      room(sonosOffice, 'Office', issue: CastDeviceIssue.upnpDisabled),
    ];
    rooms.forEach(addDevice);
  }

  /// A Cast TV and a Cast group (a plain device, no [CastDevice.group]), and
  /// a dual-protocol TV (Cast row with a UPnP [CastDevice.alt]).
  void addCastFixtures() {
    addDevice(
      CastDevice(
        id: castShield,
        name: 'Living Room Shield',
        kind: CastDeviceKind.cast,
        lastSeen: DateTime(2026),
        mergeKey: '192.168.1.50',
        alt: CastDevice(
          id: upnpShield,
          name: 'SHIELD',
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2026),
        ),
      ),
    );
    for (final (id, name) in [
      (castTv, 'Living Room TV'),
      (castGroup, 'Home group'),
    ]) {
      addDevice(
        CastDevice(
          id: id,
          name: name,
          kind: CastDeviceKind.cast,
          lastSeen: DateTime(2026),
        ),
      );
    }
  }

  void setBlock(CastDiscoveryBlock block) => _setDiscovery(block: block);

  void forceSession(CastSessionState state) => _setSession(state);

  void emitNotice(CastNotice notice) {
    if (!disposed) _noticeStream.add(notice);
  }

  void _setSession(CastSessionState state) {
    if (disposed) return;
    _session = state;
    _sessionStream.add(state);
  }

  void _setDiscovery({
    List<CastDevice>? devices,
    bool? scanning,
    CastDiscoveryBlock? block,
  }) {
    if (disposed) return;
    _discovery = CastDiscoveryState(
      devices: devices ?? _discovery.devices,
      scanning: scanning ?? _discovery.scanning,
      block: block ?? _discovery.block,
    );
    _discoveryStream.add(_discovery);
  }

  CastSessionState _with({
    CastStatus? status,
    CastDevice? device,
    bool clearDevice = false,
    CastCapabilities? capabilities,
    double? volume,
    CastStreamMode? streamMode,
    List<CastGroupMember>? members,
  }) => CastSessionState(
    status: status ?? _session.status,
    device: clearDevice ? null : device ?? _session.device,
    capabilities: capabilities ?? _session.capabilities,
    volume: volume ?? _session.volume,
    volumeStep: _session.volumeStep,
    streamMode: clearDevice ? null : streamMode ?? _session.streamMode,
    queueOnReceiver: _session.queueOnReceiver,
    members: members ?? _session.members,
  );

  CastDevice? _room(String id) =>
      _discovery.devices.where((d) => d.id == id).firstOrNull;

  /// The session's members and device record, rebuilt from the session
  /// device's current group.
  void _syncSessionGroup({String? follow}) {
    final device = _session.device;
    if (device == null) return;
    // S5a: rooms and per-room volume are reported before join/leave (groups)
    // lands, so memberVolume alone still rebuilds the members.
    if (!(_session.capabilities.groups || _session.capabilities.memberVolume)) {
      return;
    }
    final current = _room(follow ?? device.id) ?? device;
    _setSession(
      _with(
        device: current,
        members: [
          for (final id in current.group?.memberIds ?? [current.id])
            if (_room(id) case final m?)
              CastGroupMember(
                deviceId: id,
                name: m.name,
                volume: _memberVolumes[id] ?? 0.5,
                fixedVolume: fixedVolumeRooms.contains(id),
              ),
        ],
      ),
    );
  }

  /// Moves [id] into the group [groupId] (null: its own group), reassigning
  /// the coordinator of the group it leaves.
  void _regroup(String id, String? groupId, {String? follow}) {
    final moving = _room(id);
    final from = moving?.group;
    if (moving == null || from == null) return;
    final target = groupId == null
        ? null
        : _discovery.devices
              .map((d) => d.group)
              .firstWhere((g) => g?.id == groupId);
    final updates = <String, CastGroupInfo>{};
    final left = [
      for (final m in from.memberIds)
        if (m != id) m,
    ];
    for (final m in left) {
      updates[m] = CastGroupInfo(
        id: from.id,
        coordinatorId: from.coordinatorId == id
            ? left.first
            : from.coordinatorId,
        memberIds: left,
      );
    }
    updates[id] = target == null
        ? CastGroupInfo(id: id, coordinatorId: id, memberIds: [id])
        : CastGroupInfo(
            id: target.id,
            coordinatorId: target.coordinatorId,
            memberIds: [...target.memberIds, id],
          );
    if (target != null) {
      for (final m in target.memberIds) {
        updates[m] = updates[id]!;
      }
    }
    _setDiscovery(
      devices: [
        for (final d in _discovery.devices)
          if (updates[d.id] case final g?)
            CastDevice(
              id: d.id,
              name: d.name,
              kind: d.kind,
              manual: d.manual,
              lastSeen: d.lastSeen,
              group: g,
              issue: d.issue,
            )
          else
            d,
      ],
    );
    _syncSessionGroup(follow: follow);
  }

  @override
  Future<void> startDiscovery() async => _setDiscovery(scanning: true);

  @override
  Future<void> stopDiscovery() async => _setDiscovery(scanning: false);

  @override
  Future<ManualDeviceResult> addManualDevice(String address) async {
    if (manualResult == ManualDeviceResult.ok) {
      addDevice(
        CastDevice(
          id: 'manual:$address',
          name: address,
          kind: CastDeviceKind.upnp,
          manual: true,
          lastSeen: DateTime.now(),
        ),
      );
    }
    return manualResult;
  }

  @override
  Future<void> connect(String deviceId) async {
    final row = _discovery.devices
        .where((d) => d.matches(deviceId))
        .firstOrNull;
    if (row == null) throw StateError('Unknown cast device $deviceId');
    // Either id of a dual row connects that entry, the other as its alt.
    final device = row.id == deviceId
        ? row
        : row.alt!.withAlt(row.withAlt(null));
    _setSession(
      _with(
        status: CastStatus.connecting,
        device: device,
        streamMode: connectStreamMode,
      ),
    );
    await Future<void>.value();
    // A disconnect or another connect during the await wins.
    if (_session.status != CastStatus.connecting ||
        _session.device?.id != deviceId) {
      return;
    }
    if (device.issue == CastDeviceIssue.upnpDisabled) {
      _setSession(_with(status: CastStatus.handingBack));
      _setSession(const CastSessionState.idle());
      emitNotice(SonosUpnpDisabled(device.name));
      return;
    }
    if (failConnect) {
      _setSession(_with(status: CastStatus.handingBack));
      _setSession(const CastSessionState.idle());
      emitNotice(HandedBackAfterFailure(device.name));
      return;
    }
    final sonos = device.kind == CastDeviceKind.sonos;
    final cast = device.kind == CastDeviceKind.cast;
    if (sonos && connectStreamMode == CastStreamMode.directToken) {
      _setSession(_with(streamMode: CastStreamMode.proxy));
      emitNotice(SonosDirectTokenRefused(device.name));
    }
    _setSession(
      _with(
        status: CastStatus.casting,
        capabilities: sonos
            ? sonosCapabilities
            : cast
            ? castCapabilities
            : connectCapabilities,
      ),
    );
    _syncSessionGroup();
    if (cast && castNoticeOnConnect != null) emitNotice(castNoticeOnConnect!);
    // Sonos and Cast never send the account token (their own notices apply).
    if (!sonos &&
        !cast &&
        connectStreamMode == CastStreamMode.directToken &&
        !_directTokenNoticeShown) {
      _directTokenNoticeShown = true;
      emitNotice(const FirstDirectTokenCast());
    }
  }

  @override
  Future<void> disconnect({bool signOut = false}) async {
    if (_session.status == CastStatus.idle) return;
    _setSession(_with(status: CastStatus.handingBack));
    await Future<void>.value();
    _setSession(const CastSessionState.idle());
  }

  @override
  Future<void> setVolume(double volume) async =>
      _setSession(_with(volume: volume.clamp(0.0, 1.0)));

  @override
  Future<void> stepVolume(int direction) =>
      setVolume(_session.volume + direction.sign * _session.volumeStep / 100);

  @override
  Future<void> joinGroup(String deviceId) async {
    final group = _session.device == null
        ? null
        : _room(_session.device!.id)?.group;
    if (group == null || !_session.capabilities.groups) return;
    if (group.memberIds.contains(deviceId)) return;
    _regroup(deviceId, group.id);
  }

  @override
  Future<void> leaveGroup(String deviceId) async {
    // Only a room of the session's group, and never the last one.
    final device = _session.device;
    final group = device == null ? null : _room(device.id)?.group;
    if (group == null || !_session.capabilities.groups) return;
    if (!group.memberIds.contains(deviceId) || group.memberIds.length < 2) {
      return;
    }
    // The session follows the music: the room it was on left, so it moves to
    // what is left of the group (as the real controller does), in one emit.
    final next = group.coordinatorId == deviceId
        ? group.memberIds.firstWhere((m) => m != deviceId)
        : group.coordinatorId;
    _regroup(deviceId, null, follow: device!.id == deviceId ? next : null);
  }

  @override
  Future<void> applyProcessingNow() async {
    if (_session.capabilities.applyNow) applyProcessingNowCalls++;
  }

  @override
  Future<void> setMemberVolume(String deviceId, double volume) async {
    if (fixedVolumeRooms.contains(deviceId)) return;
    // Only rooms in the session's group take a member volume.
    if (!_session.members.any((m) => m.deviceId == deviceId)) return;
    _memberVolumes[deviceId] = volume.clamp(0.0, 1.0);
    _syncSessionGroup();
  }

  @override
  Future<CastDeviceSettings> read(
    String deviceId, {
    CastDeviceKind? kind,
  }) async {
    final known = _known.value.where((d) => d.id == deviceId).firstOrNull;
    final s = _settings[deviceId] ?? CastDeviceSettings(deviceId: deviceId);
    // Flags stay as scripted; only an unscripted read that names a [kind]
    // gets the real store's list (a known device's own kind wins).
    return CastDeviceSettings(
      deviceId: deviceId,
      gapless: s.gapless,
      enabledFlagIds: s.enabledFlagIds,
      volumeStep: s.volumeStep.clamp(1, 25),
      streamMode: s.streamMode,
      supportsSetNext: s.supportsSetNext,
      audioProcessing: s.audioProcessing,
      noRendered: s.noRendered,
      noCrossfade: s.noCrossfade,
      crossfadeStall: s.crossfadeStall,
      availableFlags: s.availableFlags.isNotEmpty || kind == null
          ? s.availableFlags
          : compatibilityFlagsFor(known?.kind ?? kind),
    );
  }

  @override
  Future<void> write(CastDeviceSettings settings) async {
    final old = _settings[settings.deviceId];
    final auto = settings.audioProcessing == CastAudioProcessing.auto;
    // Like the real store: only the stored flags count, never the caller's.
    _settings[settings.deviceId] = _derive(
      settings,
      noRendered: auto && (old?.noRendered ?? false),
      noCrossfade: auto && (old?.noCrossfade ?? false),
      crossfadeStall: auto && (old?.crossfadeStall ?? false),
    );
  }

  CastDeviceSettings _stored(String id) =>
      _settings[id] ?? CastDeviceSettings(deviceId: id);

  @override
  Future<void> markNoRendered(String deviceId) async =>
      _settings[deviceId] = _derive(_stored(deviceId), noRendered: true);

  @override
  Future<void> markNoCrossfade(String deviceId) async =>
      _settings[deviceId] = _derive(_stored(deviceId), noCrossfade: true);

  @override
  Future<void> markCrossfadeStall(String deviceId) async =>
      _settings[deviceId] = _derive(_stored(deviceId), crossfadeStall: true);

  /// [s] with the read-only flags set as given (kept from [s] when omitted).
  CastDeviceSettings _derive(
    CastDeviceSettings s, {
    bool? noRendered,
    bool? noCrossfade,
    bool? crossfadeStall,
  }) => CastDeviceSettings(
    deviceId: s.deviceId,
    gapless: s.gapless,
    enabledFlagIds: s.enabledFlagIds,
    volumeStep: s.volumeStep,
    streamMode: s.streamMode,
    supportsSetNext: s.supportsSetNext,
    availableFlags: s.availableFlags,
    audioProcessing: s.audioProcessing,
    noRendered: noRendered ?? s.noRendered,
    noCrossfade: noCrossfade ?? s.noCrossfade,
    crossfadeStall: crossfadeStall ?? s.crossfadeStall,
  );

  @override
  Stream<List<CastDevice>> watchKnownDevices() =>
      _known.stream.distinct(listEquals);

  @override
  Future<void> forget(String id) async {
    _settings.remove(id);
    _setKnown(_known.value.where((d) => d.id != id).toList());
  }

  @override
  Future<void> remember(CastDevice device, {String? location}) async {
    final old = _known.value.where((d) => d.id == device.id).firstOrNull;
    final named = CastDevice(
      id: device.id,
      name: resolveCastDeviceName(
        device,
        location: location,
        stored: old?.name,
      ),
      kind: device.kind,
      manual: device.manual || (old?.manual ?? false),
      lastSeen: old != null && old.lastSeen.isAfter(device.lastSeen)
          ? old.lastSeen
          : device.lastSeen,
    );
    _setKnown(
      [..._known.value.where((d) => d.id != device.id), named]..sort((a, b) {
        final byTime = b.lastSeen.compareTo(a.lastSeen);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      }),
    );
  }

  void _setKnown(List<CastDevice> devices) {
    if (!disposed) _known.add(devices);
  }

  @override
  CastApiKeyState stateFor(String serverId) =>
      _keyStates[serverId] ?? CastApiKeyState.unsupported;

  @override
  bool canCreateNavisKey(String serverId) => true;

  @override
  Stream<CastApiKeyState> changesFor(String serverId) =>
      (_keyStreams[serverId] ??= StreamController<CastApiKeyState>.broadcast(
        sync: true,
      )).stream;

  void _setKey(String serverId, CastApiKeyState state) {
    if (disposed) return;
    _keyStates[serverId] = state;
    _keyStreams[serverId]?.add(state);
  }

  @override
  Future<void> createNavisCastKey(String serverId) async =>
      _setKey(serverId, CastApiKeyState.navisManaged);

  @override
  Future<void> pasteKey(String serverId, String key) async =>
      _setKey(serverId, CastApiKeyState.navisManaged);

  @override
  Future<void> revokeKey(String serverId) async =>
      _setKey(serverId, CastApiKeyState.pasteRequired);

  @override
  Future<int> revokeCastKeys(String serverId) async {
    revokeCastKeysCalls.add(serverId);
    return revokedCastKeyCount;
  }

  @override
  Future<bool> sweepSessionKeys(String serverId) async {
    sweepSessionKeysCalls.add(serverId);
    return sweepSessionKeysResult;
  }

  @override
  void dispose() {
    if (disposed) return;
    disposed = true;
    unawaited(_sessionStream.close());
    unawaited(_discoveryStream.close());
    unawaited(_noticeStream.close());
    unawaited(_known.close());
    for (final s in _keyStreams.values) {
      unawaited(s.close());
    }
  }
}
