import 'dart:async';

import 'package:navis/src/features/casting/data/sonos/zone_group_state.dart';
import 'package:navis/src/features/casting/data/station_stream_resolver.dart'
    show StationNotCastable;
import 'package:navis/src/features/casting/data/upnp/advance_reducer.dart'
    show nearEndWindow;
import 'package:navis/src/features/casting/data/upnp/last_change.dart'
    show parseUpnpTime;
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:upnp_client/upnp_client.dart'
    show
        Device,
        MediaRenderer,
        MediaServer,
        ProtocolInfo,
        TransportInfo,
        TransportState;
import 'package:xml/xml.dart';

/// The inner client of one speaker built from its description [root] (a
/// `ZonePlayer`): the embedded `MediaRenderer` rebuilt with the root's URL
/// (embedded devices come with none, and the origin rule needs it) and the
/// embedded `MediaServer`'s `ContentDirectory` for `Browse Q:0`.
RendererClient sonosSpeakerClient(
  Device root, {
  Duration timeout = const Duration(seconds: 3),
}) {
  final embedded = root.devices.whereType<MediaRenderer>().firstOrNull;
  if (embedded == null) {
    throw const RendererException(
      RendererErrorKind.io,
      'Device',
      message: 'no MediaRenderer in the description',
    );
  }
  final renderer = Device.fromXmlTyped(
    embedded.xml,
    root.url,
    root.urlBase,
  ) as MediaRenderer;
  return RendererClient(
    renderer,
    timeout: timeout,
    // Sonos fetches asynchronously (queue / radio URIs): no long load cap.
    loadTimeout: timeout,
    contentDirectory: root.devices
        .whereType<MediaServer>()
        .firstOrNull
        ?.contentDirectory,
  );
}

typedef _Where = ({
  int track,
  String uri,
  Duration? position,
  Duration? duration,
});

typedef _View = ({RendererClient c, _Where at, int gen});

/// `RINCON_...` without the `uuid:` of a device UDN (the form of the wire,
/// the topology and `x-rincon:` pointers).
String _bare(String id) => id.startsWith('uuid:') ? id.substring(5) : id;

typedef _Setting = ({
  String get,
  String key,
  String set,
  String arg,
  String target,
});

/// The speaker settings that must not break the two-slot queue, in the order
/// they are normalised and restored.
const _settings = <_Setting>[
  (
    get: 'GetTransportSettings',
    key: 'PlayMode',
    set: 'SetPlayMode',
    arg: 'NewPlayMode',
    target: 'NORMAL',
  ),
  (
    get: 'GetCrossfadeMode',
    key: 'CrossfadeMode',
    set: 'SetCrossfadeMode',
    arg: 'CrossfadeMode',
    target: '0',
  ),
];

const _pointer = 'x-rincon:';
const _radioScheme = 'x-rincon-mp3radio://';

/// The `x-rincon-mp3radio://` form of a relay URL (plan decision 7). Sonos
/// plays the relay as plain http; anything else is not a Navis relay.
String sonosRadioUri(String relay) {
  if (!relay.startsWith('http://')) {
    throw const StationNotCastable('the relay is not an http url');
  }
  return '$_radioScheme${relay.substring(7)}';
}

/// A speaker of one Sonos generation cannot join a group of the other (S1 and
/// S2 do not mix): refused before any SOAP call.
void requireSameSonosGeneration(SonosMember joiner, SonosGroup group) {
  if (group.rooms.any((m) => m.s1 != joiner.s1)) {
    throw RendererException(
      RendererErrorKind.rejected,
      'Join',
      message: 'S1 and S2 speakers cannot be grouped',
    );
  }
}

/// The queue of a Sonos coordinator as the reducer sees a UPnP renderer
/// (plan decisions 2 and 4, "Reducer contract"): a [RendererClient] over a
/// two-slot queue, always `[current, next]`, which Navis owns. `setUri` is a
/// fresh queue of one, `setNext` trims it and appends, and every read reports
/// plain item URLs, with `mediaInfo.nextUri` read from `Browse Q:0` and
/// `currentUri` the playing item rather than `x-rincon-queue:...#0`.
///
/// Everything goes to the [coordinator] (a bare `RINCON_...` id, the form of
/// the wire: `x-rincon-queue:<id>#0`); [_speaker] gives the inner per-speaker
/// client, so the origin rule and the capped call path are the ones of
/// [RendererClient].
///
/// The coordinator is followed (decision 4): an `x-rincon:` pointer is
/// followed to its target, and an empty or foreign `TrackURI`, an unrequested
/// STOPPED, or a coded fault (a member answering for the group) re-reads the
/// [topology] and moves to the coordinator that has our queue. A move resets
/// everything tied to the old speaker's queue. Radio entries (decision 7) skip
/// the queue. Group volume (5) and the play mode/crossfade that [prepare] and
/// [restore] manage (6) live here too; the controller (S5a) calls
/// [prepare] at connect and [restore] on hand-back and wires [topology] to
/// `parseZoneGroupState(await SsdpIo.zoneGroupState(found))`.
class SonosRendererClient implements RendererClient {
  new({
    required String coordinator,
    required RendererClient Function(String rincon) speaker,
    this.topology,
    this._now = DateTime.now,
    this._handOverCap = const Duration(seconds: 4),
  }) : coordinator = _bare(coordinator),
       _resolve = speaker,
       _known = {_bare(coordinator)};

  /// The bare id of the group's coordinator. Not final: it moves when the
  /// topology says the group's coordinator changed.
  String coordinator;

  /// How often the session moved to another coordinator (clone diagnostics).
  int coordinatorChanges = 0;
  final RendererClient Function(String rincon) _resolve;
  final DateTime Function() _now;

  /// The whole of a hand-over (`Delegate` and the follow) is bounded by this
  /// and releases the chain.
  final Duration _handOverCap;

  /// The inner client of [rincon]; whatever the resolver throws surfaces as a
  /// [RendererException] (an unknown speaker is an `io` error, not a crash).
  RendererClient _speaker(String rincon) {
    try {
      return _resolve(rincon);
    } on RendererException {
      rethrow;
    } on Object catch (e) {
      throw RendererException(
        RendererErrorKind.io,
        'Device',
        message: 'no client for $rincon: $e',
      );
    }
  }

  /// A fresh `GetZoneGroupState`; null: no coordinator follow beyond
  /// `x-rincon:` pointers.
  final Future<SonosTopology> Function()? topology;

  /// Every speaker seen in our group: where the queue can have gone when the
  /// coordinator leaves it.
  final Set<String> _known;

  /// The queue is known to hold the current item only (right after a load):
  /// `setNext('')` has nothing to do and asks nothing.
  var _onlyCurrent = false;

  /// The freshest `UpdateID` any queue reply carried (Browse, and the
  /// `NewUpdateID` of a remove or an add); null until one was seen.
  int? _updateId;

  /// Consecutive `setNext` calls that ended transient (701/501): the third
  /// surfaces as transient so the transport switches SetNext off.
  var _transients = 0;

  /// The speaker refused to remove items before the playing one.
  var _headTrimRefused = false;

  /// Coded faults on head trims in a row (setNext or poll); two = refused.
  var _headTrimFaults = 0;

  /// URLs this client put in the queue: the head is only trimmed when the
  /// playing item is one of them, never in a queue someone else loaded.
  final _ours = <String>{};

  /// A `setNext` is editing the queue / a poll's head trim is in flight: the
  /// other waits or skips, so two trims never remove the same items.
  var _editing = false;
  Future<void>? _trim;

  /// The settings writes in flight: [restore] waits for them, so a write that
  /// overtook it is given back before the restore (and the controller's
  /// settling that covers it) is over.
  Future<void>? _normalising;

  /// Bumped by every coordinator move and by [restore]: an edit that started
  /// under an older one sends nothing more.
  var _gen = 0;

  /// After [restore]: no trim starts any more.
  var _closed = false;

  /// The coordinator moved to a queue that is not ours: `setNext` edits
  /// nothing there until a `setUri` or a read proves the playing item ours.
  var _unverified = false;

  /// The last position read followed a member's pointer to `id`, a speaker
  /// that plays something that is not ours: the transport state of the same
  /// poll is read there too (a member always answers PLAYING), in the
  /// generation `gen` it was resolved in. Set once per [_view], never cleared
  /// by a move (a state read then drops the poll instead of asking the member).
  ({String id, int gen})? _stateFrom;

  /// `x-rincon-mp3radio://` URI -> the relay URL as given to `setUri`.
  final _radio = <String, String>{};

  /// A `stop()` of ours is outstanding: STOPPED is not a speaker that left.
  var _wantStopped = false;

  /// Topology probes on a foreign or empty `TrackURI` / an unrequested
  /// STOPPED, by reason: on each of the first [_probeBurst] reads of a
  /// condition (the reducer's 3 s grace at one poll a second: the report that
  /// ends it is judged after its own read), then every [_probeEvery] reads.
  /// A condition that ended is forgotten, so the next one starts a new burst.
  final _probes = <String, ({String value, int since})>{};
  static const _probeBurst = 4;
  static const _probeEvery = 5;

  /// Output-fixed rooms by bare id (a speaker's setting: asked once).
  final _fixed = <String, bool>{};

  /// Play mode and crossfade as each speaker had them before this client
  /// changed them, by setter action, then bare id: [restore] writes every
  /// speaker its own value back, and only the ones this client changed.
  final _saved = <String, Map<String, String>>{};

  /// [prepare] ran: a coordinator we move to is normalised too.
  var _prepared = false;

  /// Queue loads, queue edits and [handOver] run one at a time on this chain
  /// (the transport lane already serialises the first two; a hand-over comes
  /// from the controller). The tail never carries an error.
  Future<void> _exclusive = Future<void>.value();

  /// A [handOver] is between its `Delegate` and the end of its follow: every
  /// command waits for it (and goes to wherever the queue ended up).
  Future<void>? _handing;

  /// The coordinator is not proven to hold our queue: no group operation.
  bool get unverified => _unverified || _stateFrom != null;

  RendererClient get _coord => _speaker(coordinator);

  bool _isOurs(String uri) => _ours.contains(uri) || _radio.containsKey(uri);

  @override
  Duration get timeout => _coord.timeout;

  @override
  Uri? get eventSubUrl => _coord.eventSubUrl;

  // ---- following the coordinator -------------------------------------------

  /// [op] on the coordinator. A coded fault is what a member answers when it
  /// is no longer (or never was) the coordinator (701 on Seek, 712, 800...):
  /// the topology is re-read and, when the group's coordinator is another
  /// speaker, [op] runs once more there. The coordinator's own fault is not
  /// retried: the transport has its own retries. A coordinator that is not
  /// proven ours (a group the old one joined, someone else's queue) gets no
  /// command, retried or later: only reads and casts ([safe]: `setUri`,
  /// [prepare]); the poll that proves the playing item ours lifts it.
  Future<T> _on<T>(
    Future<T> Function(RendererClient c) op, {
    bool safe = false,
  }) async {
    await _handing; // never throws: a command goes where the queue went
    if (unverified && !safe) {
      throw const RendererException(
        RendererErrorKind.io,
        'Device',
        message: 'the coordinator is not proven ours',
      );
    }
    try {
      return await op(_coord);
    } on RendererException catch (e) {
      if (e.code == null || topology == null || !await _refresh()) rethrow;
      if (unverified && !safe) rethrow;
      return await op(_coord);
    }
  }

  /// Re-reads the topology; true when the client moved. Moves to the group's
  /// coordinator when it changed, and when ours left its group (or vanished)
  /// to whichever other coordinator of a speaker we have seen is playing one
  /// of our items.
  ///
  /// [live] false (an abandoned hand-over's late follow): nothing moves.
  Future<bool> _refresh({bool Function()? live}) async {
    final SonosTopology topo;
    try {
      topo = await topology!();
    } on Exception {
      return false;
    }
    final mine = coordinator;
    final group = topo.groups
        .where((g) => g.members.any((m) => m.uuid == mine))
        .firstOrNull;
    if (group != null) {
      if (group.coordinatorUuid != mine) {
        if (live?.call() == false) return false;
        await _moveTo(group.coordinatorUuid, live: live);
        return true;
      }
      _known.addAll(group.members.map((m) => m.uuid));
    }
    for (final g in topo.groups) {
      if (g == group || g.coordinatorUuid == mine) continue;
      if (!g.members.any((m) => _known.contains(m.uuid))) continue;
      try {
        final at = await _where(_speaker(g.coordinatorUuid));
        if (_isOurs(at.uri)) {
          if (live?.call() == false) return false;
          await _moveTo(g.coordinatorUuid, at: at, live: live);
          return true;
        }
      } on RendererException {
        continue; // unreachable or unwilling: not where the queue went
      }
    }
    return false;
  }

  /// Makes [id] the coordinator. A trim in flight finishes first and no trim
  /// of the old generation sends anything after the switch. When the playing
  /// item there is one of ours the queue came with the coordinator: ownership
  /// narrows to what is really in its queue and the rest of the state is
  /// read afresh; otherwise the client is [_unverified] (no command goes there)
  /// until a read finds one of our items playing, or a load.
  Future<void> _moveTo(String id, {_Where? at, bool Function()? live}) async {
    _gen++;
    await _trim;
    var seen = at;
    if (seen == null) {
      try {
        seen = await _where(_speaker(id));
      } on RendererException {
        // unreachable: nothing is known to be ours there
      }
    }
    final verified = seen != null && _isOurs(seen.uri);
    Set<String>? queue;
    if (seen != null && verified) {
      try {
        queue = (await _queue(_speaker(id))).toSet();
      } on RendererException {
        queue = {seen.uri};
      }
    }
    if (live?.call() == false) return;
    // Committed in one synchronous step.
    _gen++;
    if (id != coordinator) coordinatorChanges++;
    coordinator = id;
    _known.add(id);
    _onlyCurrent = false;
    _transients = 0;
    _updateId = null;
    _headTrimRefused = false;
    _headTrimFaults = 0;
    _probes.clear();
    _unverified = !verified;
    _lastGroupSet = null;
    // Unproven: what was ours stays known, so the poll that finds one of our
    // items playing there lifts [_unverified] (and a foreign queue never
    // matches our unique URLs).
    if (queue != null) _ours.retainAll(queue);
    // Our queue plays there now: it gets the settings the two-slot queue needs
    // (never a group that is not ours).
    if (verified && _prepared && !_closed) await _normalise(only: id);
  }

  bool _probeDue(String reason, String value) {
    final last = _probes[reason];
    final since = last == null || last.value != value ? 0 : last.since + 1;
    _probes[reason] = (value: value, since: since);
    return since < _probeBurst || since % _probeEvery == 0;
  }

  /// The target of an `x-rincon:` pointer in [at] (a member's `TrackURI`, or
  /// its AVTransportURI when `TrackURI` is empty); null when [at] is no
  /// pointer.
  Future<String?> _pointerOf(RendererClient c, _Where at) async {
    var uri = at.uri;
    if (uri.isEmpty) {
      try {
        uri = (await c.mediaInfo()).currentUri ?? '';
      } on RendererException {
        return null;
      }
    }
    return uri.startsWith(_pointer)
        ? _bare(uri.substring(_pointer.length))
        : null;
  }

  /// A pointer chain longer than this (or a cycle) is not followed.
  // ponytail: real households chain one or two members; upgrade: follow the
  // topology's coordinator instead of the pointers.
  static const _maxHops = 4;

  /// A poll that cannot be resolved (a moved coordinator, a chain without an
  /// end): not an io or timeout, so it never counts toward unreachable, and
  /// the transport skips it; the next poll resolves it.
  static const _dropped = RendererException(
    RendererErrorKind.rejected,
    'GetPositionInfo',
    message: 'the coordinator moved or the pointer chain has no end',
  );

  /// Consecutive polls [_dropped]; a resolved poll resets it.
  var _drops = 0;

  /// Past this many in a row the pointer chain is not going to resolve: an io
  /// error, so the transport's unreachable rule ends the session instead of
  /// dropping silently for ever.
  // ponytail: ten polls is ~a minute idle; upgrade: a dedicated stuck kind.
  static const _maxDrops = 10;

  /// Drops the poll. The first drops re-read the topology first (the group may
  /// have moved while the pointer is stale: the next poll resolves it).
  Future<Never> _drop() async {
    if (++_drops >= _maxDrops) {
      throw const RendererException(
        RendererErrorKind.io,
        'GetPositionInfo',
        message: 'the pointer chain never resolves',
      );
    }
    if (topology != null && _probeDue('dropped', '')) await _refresh();
    throw _dropped;
  }

  /// `GetPositionInfo` of the coordinator, resolved: a pointer chain is
  /// followed (bounded) to its end, and an empty or foreign `TrackURI` first
  /// re-reads the topology (our queue may play on another coordinator now).
  /// The reducer then sees the report of the speaker that really plays. A
  /// chain that ends on a speaker that does not play our queue is not
  /// followed into: the position is read there and [_stateFrom] makes the same
  /// poll's transport state come from there too.
  Future<_View> _view() async {
    final v = await _resolveView();
    _drops = 0;
    _probes.remove('dropped');
    return v;
  }

  Future<_View> _resolveView() async {
    var gen = _gen; // the coordinator `at` was read from
    var at = await _on(_where, safe: true);
    var id = coordinator;
    final seen = {id};
    for (;;) {
      final next = await _pointerOf(_speaker(id), at);
      if (next == null) break;
      if (seen.length > _maxHops || !seen.add(next)) await _drop();
      id = next;
      at = await _where(_speaker(id));
    }
    if (id != coordinator) {
      if (_isOurs(at.uri)) {
        await _moveTo(id, at: at);
        _stateFrom = null;
        return (c: _coord, at: at, gen: _gen);
      }
      // A move committed while this was read: the pointer is stale.
      if (_gen != gen) await _drop();
      _stateFrom = (id: id, gen: _gen);
      return (c: _speaker(id), at: at, gen: _gen);
    }
    if (topology != null &&
        (at.uri.isEmpty || !_isOurs(at.uri)) &&
        _probeDue('uri', at.uri) &&
        await _refresh()) {
      gen = _gen;
      at = await _where(_coord);
    }
    if (_isOurs(at.uri)) {
      _probes.remove('uri');
      // Proven only if no move committed while `at` was being read.
      if (_gen == gen) _unverified = false;
    }
    _stateFrom = null;
    return (c: _coord, at: at, gen: _gen);
  }

  // ---- loading -------------------------------------------------------------

  Future<T> _exclusively<T>(Future<T> Function() op) {
    final run = _exclusive.then((_) => op());
    _exclusive = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  @override
  Future<void> setUri(String uri, String didl) =>
      _exclusively(() => _setUri(uri, didl));

  Future<void> _setUri(String uri, String didl) async {
    // A poll's head trim runs off the transport lane: it must land before
    // the queue is rebuilt, or it removes the new item.
    await _trim;
    _wantStopped = false;
    String? radio;
    if (didl.contains('<upnp:class>object.item.audioItem.audioBroadcast')) {
      try {
        radio = sonosRadioUri(uri);
      } on StationNotCastable catch (e) {
        throw RendererException(
          RendererErrorKind.rejected,
          'SetAVTransportURI',
          message: e.toString(),
        );
      }
    }
    final station = radio;
    // A pointer was seen and the topology may have moved since: the load goes
    // to the coordinator it shows now, never to the member.
    await _handing;
    if (topology != null && _stateFrom?.gen == _gen) await _refresh();
    await _on(
      (c) => station == null
          ? _load(c, uri, didl)
          : _loadRadio(c, station, uri, didl),
      safe: true,
    );
  }

  void _resetQueueState() {
    _onlyCurrent = false;
    _transients = 0;
    _headTrimRefused = false;
    _headTrimFaults = 0;
    _updateId = null;
    _unverified = false;
    _stateFrom = null;
    _ours.clear();
    _radio.clear();
  }

  /// A station skips the queue: `x-rincon-mp3radio://` with the broadcast
  /// metadata, read back as [relay] (the URL the reducer knows).
  Future<void> _loadRadio(
    RendererClient c,
    String radio,
    String relay,
    String didl,
  ) async {
    _resetQueueState();
    _radio[radio] = relay;
    await c.setUri(radio, didl);
    _onlyCurrent = true;
  }

  Future<void> _load(RendererClient c, String uri, String didl) async {
    _resetQueueState();
    try {
      await c.avAction('RemoveAllTracksFromQueue', const {});
    } on RendererException catch (e) {
      // 804: the queue was already empty.
      if (e.code != 804) rethrow;
    }
    _note(
      await c.avAction('AddURIToQueue', {
        'EnqueuedURI': uri,
        'EnqueuedURIMetaData': didl,
        'DesiredFirstTrackNumberEnqueued': '1',
        'EnqueueAsNext': '0',
      }),
    );
    _ours.add(uri);
    await c.setUri('x-rincon-queue:$coordinator#0', '');
    await c.avAction('Seek', const {'Unit': 'TRACK_NR', 'Target': '1'});
    _onlyCurrent = true;
  }

  /// Queue [uri] behind the playing item (empty: nothing queued). A refusal
  /// the transport would answer by switching SetNext off is kept for real
  /// refusals; whatever a retry could fix (the speaker moved on between two of
  /// our calls, a stale `UpdateID`: 701/501) surfaces as `io`, which the
  /// transport retries on its next poll, up to three times in a row: a speaker
  /// that answers 701/501 every time gets SetNext switched off for the session.
  @override
  Future<void> setNext(String uri, String didl) async {
    // A station skips the queue: nothing is queued behind it. A next is a
    // real refusal (SetNext off for the session only), clearing it is a no-op.
    if (_radio.isNotEmpty) {
      if (uri.isEmpty) return;
      throw const RendererException(
        RendererErrorKind.rejected,
        'SetNext',
        message: 'nothing is queued behind a station',
      );
    }
    if (uri.isEmpty && _onlyCurrent) return;
    await _exclusively(() => _setNextNow(uri, didl));
  }

  Future<void> _setNextNow(String uri, String didl) async {
    await _trim;
    _editing = true;
    _onlyCurrent = false;
    try {
      await _setNext(_coord, uri, didl);
      _transients = 0;
    } on RendererException catch (e) {
      // A coded fault may be a coordinator that moved: follow it, and let the
      // transport's next poll edit the queue there (never in this call).
      if (e.code != null && topology != null && await _refresh()) {
        throw RendererException(
          RendererErrorKind.io,
          e.action,
          code: e.code,
          message: 'coordinator moved: retry',
        );
      }
      if (e.kind != RendererErrorKind.transient || ++_transients >= 3) {
        rethrow;
      }
      throw RendererException(
        RendererErrorKind.io,
        e.action,
        code: e.code,
        message: 'queue edit: retry',
      );
    } finally {
      _editing = false;
    }
  }

  /// Hands the group to [to] (a bare or `uuid:` id of a verified room): the
  /// current coordinator delegates and leaves the group, and the client follows
  /// the queue to wherever it went. Waits for an in-flight load or edit and
  /// blocks the next until done; every command meanwhile waits for the
  /// follow. Not retried on another speaker ([_on] would send the delegate to
  /// the wrong room); a fault is rethrown after the topology was re-read.
  // ponytail: bounded by [_handOverCap]; a speaker slower than that leaves the
  // outcome unknown (the controller re-reads the topology and decides).
  Future<void> handOver(String to) async {
    final gen = _gen;
    _refuseHandOver(gen);
    await _exclusively(() async {
      await _trim;
      _refuseHandOver(gen);
      final done = Completer<void>();
      _handing = done.future;
      var abandoned = false;
      try {
        await _delegate(_bare(to), () => !abandoned).timeout(
          _handOverCap,
          onTimeout: () {
            // The late follow commits nothing (it would race the commands
            // the freed chain lets in); the poll's `_view` follows later.
            abandoned = true;
            _gen++;
            throw const RendererException(
              RendererErrorKind.timeout,
              'DelegateGroupCoordinationTo',
            );
          },
        );
      } finally {
        if (identical(_handing, done.future)) _handing = null;
        done.complete();
      }
    });
  }

  /// Nothing is sent after [restore], by a client that moved since the
  /// operation was asked, or to a coordinator that is not proven ours.
  void _refuseHandOver(int gen) {
    if (_closed || unverified || _gen != gen) {
      throw RendererException(
        RendererErrorKind.rejected,
        'DelegateGroupCoordinationTo',
        message: _closed
            ? 'the client is closed'
            : unverified
            ? 'the coordinator is not proven ours'
            : 'the coordinator moved',
      );
    }
  }

  Future<void> _delegate(String to, bool Function() live) async {
    Object? fault;
    StackTrace? trace;
    try {
      await _coord.avAction('DelegateGroupCoordinationTo', {
        'NewCoordinator': to,
        'RejoinGroup': '0',
      });
    } on Object catch (e, st) {
      fault = e;
      trace = st;
    }
    var moved = false;
    try {
      moved = topology != null && await _refresh(live: live);
    } on Object {
      if (fault == null) rethrow; // the Delegate's fault is the one to report
    }
    if (fault != null) Error.throwWithStackTrace(fault, trace!);
    if (!live()) return;
    // The topology may lag the reply: look where the queue is (and only move
    // when it plays there; "stays" leaves it, a later read follows it).
    if (!moved && coordinator != to) {
      try {
        final at = await _where(_speaker(to));
        if (_isOurs(at.uri) && live()) await _moveTo(to, at: at, live: live);
      } on RendererException {
        // unreachable: the poll that sees the queue elsewhere follows it
      }
    }
  }

  static const _notOurs = RendererException(
    RendererErrorKind.io,
    'SetNext',
    message: 'not our queue',
  );

  Future<void> _setNext(RendererClient c, String uri, String didl) async {
    final gen = _gen;
    // A pointer was seen: this coordinator is a member, its queue is not ours.
    if (_stateFrom != null) throw _notOurs;
    final queue = await _queue(c);
    // Inherent window: the speaker can move between this read of Track and the
    // first removal (one round trip); `still` guards every edit after it.
    final at = await _where(c);
    final n = at.track;
    if (n < 1 || n > queue.length) {
      throw RendererException(
        RendererErrorKind.io,
        'SetNext',
        message: 'the playing track is not in the queue',
      );
    }
    if (_stateFrom != null) throw _notOurs; // a poll saw one meanwhile
    if (_unverified) {
      // `at` is the old coordinator's answer: a move that committed while the
      // read was out is not proven by it.
      if (_gen != gen || !_isOurs(at.uri)) throw _notOurs;
      _unverified = false;
    }
    // This close to the end nothing new is added (the speaker would stop
    // before it settles): a stale tail still goes, so the speaker never plays
    // it, and the add is retried on a later poll (or the track ends as a
    // manual load).
    final duration = at.duration;
    final position = at.position;
    final nearEnd =
        uri.isNotEmpty &&
        duration != null &&
        position != null &&
        duration > Duration.zero &&
        duration - position <= nearEndWindow;
    final tail = queue.sublist(n);
    var edits = 0;
    // The speaker may have moved on (button, flip, Sonos app) since the last
    // read, or the client moved to another coordinator: before every edit the
    // generation must be ours and, after the first, the pointer where it was,
    // or nothing more is touched.
    void moved() {
      if (_gen != gen) {
        throw const RendererException(
          RendererErrorKind.io,
          'SetNext',
          message: 'the coordinator moved',
        );
      }
    }

    Future<void> still(int expected) async {
      moved();
      if (edits++ == 0) return;
      if ((await _where(c)).track != expected) {
        throw RendererException(
          RendererErrorKind.io,
          'SetNext',
          message: 'the speaker moved on',
        );
      }
      moved();
    }

    if (tail.isNotEmpty &&
        !(uri.isNotEmpty && tail.length == 1 && tail[0] == uri)) {
      await still(n);
      await _remove(c, gen, n + 1, tail.length);
    }
    var current = n;
    if (n > 1 && !_headTrimRefused) {
      await still(n);
      try {
        await _remove(c, gen, 1, n - 1);
        current = 1;
        _headTrimFaults = 0;
      } on RendererException catch (e) {
        // Trimming before the playing item is inferred, not captured: a
        // speaker that refuses keeps its head (and is not asked again) and the
        // add lands behind the playing item all the same.
        if (e.code == null) rethrow;
        _noteHeadTrimFault();
      }
    }
    final queued = tail.length == 1 && tail[0] == uri;
    if (uri.isNotEmpty && !queued) {
      if (nearEnd) {
        throw const RendererException(
          RendererErrorKind.io,
          'SetNext',
          message: 'near end: retry',
        );
      }
      await still(current);
      final reply = await c.avAction('AddURIToQueue', {
        'EnqueuedURI': uri,
        'EnqueuedURIMetaData': didl,
        'DesiredFirstTrackNumberEnqueued': '${current + 1}',
        'EnqueueAsNext': '0',
      });
      // Moved while the add was on the wire: it landed on the old coordinator
      // and says nothing about the new one.
      moved();
      _note(reply);
    }
    if (uri.isNotEmpty) _ours.add(uri);
    _onlyCurrent = uri.isEmpty && current == 1;
  }

  /// Remove `count` items from 1-based `from` under the freshest `UpdateID`;
  /// the reply is dropped (io) when the client moved meanwhile ([gen]).
  /// ponytail: a timed-out remove is abandoned, not cancelled; on a speaker
  /// that does not enforce UpdateID it may still apply late.
  Future<void> _remove(RendererClient c, int gen, int from, int count) async {
    final reply = await c.avAction('RemoveTrackRangeFromQueue', {
      'UpdateID': '${_updateId ?? 0}',
      'StartingIndex': '$from',
      'NumberOfTracks': '$count',
    });
    if (_gen != gen) {
      throw const RendererException(
        RendererErrorKind.io,
        'SetNext',
        message: 'the coordinator moved',
      );
    }
    _note(reply);
  }

  void _note(Map<String, String> reply) {
    final id = int.tryParse(reply['NewUpdateID'] ?? reply['UpdateID'] ?? '');
    if (id != null) _updateId = id;
  }

  /// `Browse Q:0` from 0-based [start], at most [count] items (0: all).
  Future<List<String>> _queue(
    RendererClient c, {
    int start = 0,
    int count = 0,
  }) async {
    final out = await c.browse({
      'ObjectID': 'Q:0',
      'BrowseFlag': 'BrowseDirectChildren',
      'Filter': '*',
      'StartingIndex': '$start',
      'RequestedCount': '$count',
      'SortCriteria': '',
    });
    final XmlDocument didl;
    try {
      didl = XmlDocument.parse(out['Result'] ?? '');
    } on XmlException {
      throw const RendererException(
        RendererErrorKind.io,
        'Browse',
        message: 'queue is not DIDL',
      );
    }
    _note(out);
    return [
      for (final item in didl.findAllElements('item'))
        item.findElements('res').firstOrNull?.innerText.trim() ?? '',
    ];
  }

  Future<_Where> _where(RendererClient c) async {
    final p = await c.avAction('GetPositionInfo', const {});
    return (
      track: int.tryParse(p['Track'] ?? '') ?? 0,
      uri: p['TrackURI'] ?? '',
      position: parseUpnpTime(p['RelTime']),
      duration: parseUpnpTime(p['TrackDuration']),
    );
  }

  // ---- transport -----------------------------------------------------------

  @override
  Future<void> play() {
    _wantStopped = false;
    return _on((c) => c.play());
  }

  @override
  Future<void> pause() => _on((c) => c.pause());

  @override
  Future<void> stop() {
    // Only a stop that will be sent: `_on` refuses on an unverified one.
    if (!unverified) _wantStopped = true;
    return _on((c) => c.stop());
  }

  @override
  Future<void> seek(Duration position) => _on((c) => c.seek(position));

  /// The position as read (`TrackURI` is the identity; a station's
  /// `x-rincon-mp3radio://` is mapped back to its relay URL). When the speaker
  /// plays behind items already passed (the flip to our last track), they are
  /// trimmed in the background so a speaker Previous cannot land on one: best
  /// effort, retried on a later poll, never failing the read.
  @override
  Future<RendererPosition> positionInfo() async {
    final v = await _view();
    final at = v.at;
    if (at.track > 1 &&
        !_headTrimRefused &&
        !_editing &&
        !_closed &&
        _trim == null &&
        _ours.contains(at.uri)) {
      final trim = _trimHead(
        v.c,
        at.track,
        at.uri,
        v.gen,
      ).whenComplete(() => _trim = null);
      _trim = trim;
      unawaited(trim);
    }
    return (
      position: at.position,
      duration: at.duration,
      trackUri: _radio[at.uri] ?? at.uri,
    );
  }

  Future<void> _trimHead(
    RendererClient c,
    int track,
    String uri,
    int gen,
  ) async {
    try {
      // A fresh UpdateID (a queue edit after it faults 701), then Track read
      // again: a speaker move since the poll leaves the head alone.
      await _queue(c, count: 1);
      final now = await _where(c);
      if (now.track != track || now.uri != uri) return;
    } on RendererException {
      return; // a failed read is not a refusal: the next poll tries again
    }
    // Checked in the same step as the send: nothing goes to a coordinator the
    // client has left, or after [restore].
    if (_gen != gen) return;
    try {
      await _remove(c, gen, 1, track - 1);
      _headTrimFaults = 0;
    } on RendererException catch (e) {
      // Timeouts and io: the next poll tries again.
      if (e.code != null) _noteHeadTrimFault();
    }
  }

  /// One stray fault is retried; a second in a row is a refusal.
  void _noteHeadTrimFault() {
    if (++_headTrimFaults >= 2) _headTrimRefused = true;
  }

  /// A STOPPED we did not ask for may be a coordinator that left the group:
  /// the topology is read once, and the client follows the queue if it moved.
  /// (Members always report PLAYING, so only the coordinator's STOPPED means
  /// anything.)
  @override
  Future<TransportInfo> transportInfo() async {
    await _handing;
    // The poll's position came from a pointer's target: a member's PLAYING is
    // never its state. A move since then leaves the pointer stale: drop.
    final from = _stateFrom;
    if (from != null && from.gen != _gen) throw _dropped;
    final info = from != null
        ? await _speaker(from.id).transportInfo()
        : await _on((c) => c.transportInfo(), safe: true);
    final state = info.currentTransportState;
    final stopped =
        state == TransportState.stopped ||
        state == TransportState.noMediaPresent;
    // A pointer's target that is not playing is where a reload must go, too
    // (never to the member): paused or transitioning counts like stopped.
    final idle = stopped || from != null && state != TransportState.playing;
    if (!idle) _probes.remove('stopped');
    if (topology != null &&
        !_wantStopped &&
        idle &&
        _probeDue('stopped', '') &&
        await _refresh()) {
      return await _on((c) => c.transportInfo(), safe: true);
    }
    return info;
  }

  /// `currentUri` is the playing item and `nextUri` the item behind it, both
  /// read from the queue: Sonos names the queue itself as its current URI, and
  /// a readback just after a flip must read as consumed, not refused. A
  /// station is its relay URL with nothing behind it.
  @override
  Future<RendererMedia> mediaInfo() async {
    final v = await _view();
    final radio = _radio[v.at.uri];
    if (radio != null) return (currentUri: radio, nextUri: '');
    final next = v.at.track < 1
        ? const <String>[]
        : await _queue(v.c, start: v.at.track, count: 1);
    return (currentUri: v.at.uri, nextUri: next.firstOrNull ?? '');
  }

  @override
  Future<List<String>> actions() => _on((c) => c.actions(), safe: true);

  @override
  Future<List<ProtocolInfo>> sinkProtocols() =>
      _on((c) => c.sinkProtocols(), safe: true);

  // ---- volume (decision 5) -------------------------------------------------

  /// Throws `notImplemented` for a room with a fixed output (no volume).
  Future<void> _requireVolume(RendererClient c, String id) async {
    var fixed = _fixed[id];
    if (fixed == null) {
      try {
        fixed =
            (await c.rcAction('GetOutputFixed', const {}))['CurrentFixed'] ==
            '1';
      } on RendererException catch (e) {
        if (e.kind != RendererErrorKind.notImplemented) rethrow;
        fixed = false;
      }
      _fixed[id] = fixed;
    }
    if (fixed) {
      throw const RendererException(
        RendererErrorKind.notImplemented,
        'GetVolume',
        message: 'fixed output',
      );
    }
  }

  /// The group's volume as 0..1 (`GetGroupVolume` on the coordinator).
  @override
  Future<double> volume() => _on((c) async {
    await _requireVolume(c, coordinator);
    final out = await c.groupRcAction('GetGroupVolume', const {});
    final raw = int.tryParse(out['CurrentVolume'] ?? '');
    if (raw == null) {
      throw const RendererException(
        RendererErrorKind.io,
        'GetGroupVolume',
        message: 'unparsable volume',
      );
    }
    return (raw / 100).clamp(0.0, 1.0);
  }, safe: true);

  /// When the last `SetGroupVolume` of this client succeeded; null after a
  /// coordinator move or a room's own volume set (the proportions changed).
  DateTime? _lastGroupSet;

  /// Room volume sets started so far.
  var _roomSets = 0;
  static const _snapshotEvery = Duration(seconds: 3);

  /// Sets the group's volume (0..1): a snapshot first, so the speakers keep
  /// their proportions, then `SetGroupVolume`. The snapshot is skipped while a
  /// drag goes on (the last set is under [_snapshotEvery] old): a fresh one
  /// per step would re-baseline a member that was clamped at 0 or 100. A
  /// fixed-output coordinator blocks group volume ([_requireVolume] on the
  /// coordinator).
  @override
  Future<void> setVolume(double fraction) => _on((c) async {
    await _requireVolume(c, coordinator);
    final rooms = _roomSets;
    final last = _lastGroupSet;
    if (last == null || _now().difference(last) >= _snapshotEvery) {
      await c.groupRcAction('SnapshotGroupVolume', const {});
    }
    await c.groupRcAction('SetGroupVolume', {
      'DesiredVolume': '${(fraction.clamp(0.0, 1.0) * 100).round()}',
    });
    // A room set that started meanwhile changed the proportions after the
    // snapshot: the next group set takes a new one.
    if (rooms == _roomSets) _lastGroupSet = _now();
  });

  /// One room's own volume (0..1): its `RenderingControl`, not the group's.
  Future<double> roomVolume(String rincon) async {
    final c = _speaker(_bare(rincon));
    await _requireVolume(c, _bare(rincon));
    return await c.volume();
  }

  Future<void> setRoomVolume(String rincon, double fraction) async {
    final c = _speaker(_bare(rincon));
    await _requireVolume(c, _bare(rincon));
    _roomSets++;
    _lastGroupSet = null;
    await c.setVolume(fraction);
  }

  // ---- speaker state (decision 6) ------------------------------------------

  /// At connect: remembers the group's speakers, then reads the play mode and
  /// crossfade and sets `NORMAL` / off (repeat or shuffle would break the
  /// two-slot queue). Best effort: a read that fails is not restored, a set
  /// that fails is logged. A second call keeps the first snapshot.
  Future<void> prepare() async {
    if (topology case final read?) {
      try {
        final mine = coordinator;
        final group = (await read()).groups
            .where((g) => g.members.any((m) => m.uuid == mine))
            .firstOrNull;
        if (group != null) _known.addAll(group.members.map((m) => m.uuid));
      } on Exception catch (e) {
        AppLogger.warning('Sonos topology: $e');
      }
    }
    _prepared = true;
    await _normalise();
  }

  /// Sets every setting in [_settings] to its target on the coordinator
  /// (followed: a member's refusal retries on the real one), or on exactly
  /// [only]. The old value is remembered for the speaker that was written,
  /// the first time only, and only when it was changed.
  Future<void> _normalise({String? only}) {
    final all = Future.wait([?_normalising, _normaliseRun(only)])
        .then<void>((_) {});
    late final Future<void> tracked;
    tracked = all.whenComplete(() {
      if (identical(_normalising, tracked)) _normalising = null;
    });
    return _normalising = tracked;
  }

  Future<void> _normaliseRun(String? only) async {
    for (final s in _settings) {
      try {
        Future<void> swap(RendererClient c) async {
          final id = only ?? coordinator;
          final gen = _gen;
          final old = (await c.avAction(s.get, const {}))[s.key];
          // A restore or a move overtook this read: the speaker stays as it
          // is (a restore has already given the saved values back).
          if (old == null || old == s.target || _closed || gen != _gen) return;
          await c.avAction(s.set, {s.arg: s.target});
          if (_closed) {
            // The restore ran during the write: nobody else gives it back.
            try {
              await c
                  .avAction(s.set, {s.arg: old})
                  .timeout(const Duration(seconds: 1));
            } on Exception catch (e) {
              AppLogger.warning('Sonos ${s.set} restore: $e');
            }
            return;
          }
          (_saved[s.set] ??= {}).putIfAbsent(id, () => old);
        }

        if (only == null) {
          await _on(swap, safe: true);
        } else {
          await swap(_speaker(only));
        }
      } on RendererException catch (e) {
        AppLogger.warning('Sonos ${s.set} (normalise): $e');
      }
    }
  }

  /// On hand-back: nothing is sent by a trim any more, and every speaker gets
  /// back the play mode and crossfade this client changed on it (best effort,
  /// 1 s each; a speaker that left to be a member may refuse). The client is
  /// finished afterwards; the transport is disposed before, so no queue edit
  /// follows.
  Future<void> restore() async {
    _closed = true;
    _gen++;
    await _trim;
    // A write that overtook this restore gives its old value back itself
    // (best effort; ponytail: 2 s cap, a slower speaker can still land the
    // write-back after this restore). Its failure never stops the restore.
    await _normalising
        ?.catchError((Object _) {})
        .timeout(const Duration(seconds: 2), onTimeout: () {});
    final saved = {
      for (final e in _saved.entries) e.key: {...e.value},
    };
    _saved.clear();
    for (final s in _settings) {
      for (final MapEntry(key: id, value: old)
          in saved[s.set]?.entries ?? const <MapEntry<String, String>>[]) {
        try {
          await _speaker(id)
              .avAction(s.set, {s.arg: old})
              .timeout(const Duration(seconds: 1));
        } on Exception catch (e) {
          AppLogger.warning('Sonos ${s.set} restore: $e');
        }
      }
    }
  }
}
