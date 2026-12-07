import 'dart:async';

import 'package:navis/src/features/casting/data/upnp/advance_reducer.dart'
    show nearEndWindow;
import 'package:navis/src/features/casting/data/upnp/last_change.dart'
    show parseUpnpTime;
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:upnp_client/upnp_client.dart'
    show Device, MediaRenderer, MediaServer, ProtocolInfo, TransportInfo;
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
// ponytail: S4b adds the coordinator follow (`x-rincon:` pointers, STOPPED or
// a Track jump refreshing the topology, member fault/701 retry), group volume,
// radio and restore; they plug in at [_coord] and the read methods.
class SonosRendererClient implements RendererClient {
  new({required this.coordinator, required this._speaker});

  /// The bare id of the group's coordinator. Not final: S4b moves it when the
  /// topology says the group's coordinator changed.
  String coordinator;
  final RendererClient Function(String rincon) _speaker;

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

  RendererClient get _coord => _speaker(coordinator);

  @override
  Duration get timeout => _coord.timeout;

  @override
  Uri? get eventSubUrl => _coord.eventSubUrl;

  @override
  Future<void> setUri(String uri, String didl) async {
    // A poll's head trim runs off the transport lane: it must land before
    // the queue is rebuilt, or it removes the new item.
    await _trim;
    _onlyCurrent = false;
    _transients = 0;
    _headTrimRefused = false;
    _headTrimFaults = 0;
    _updateId = null;
    _ours.clear();
    final c = _coord;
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
    final id = coordinator.startsWith('uuid:')
        ? coordinator.substring(5)
        : coordinator;
    await c.setUri('x-rincon-queue:$id#0', '');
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
    if (uri.isEmpty && _onlyCurrent) return;
    await _trim;
    _editing = true;
    _onlyCurrent = false;
    try {
      await _setNext(_coord, uri, didl);
      _transients = 0;
    } on RendererException catch (e) {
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

  Future<void> _setNext(RendererClient c, String uri, String didl) async {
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
    // read: before every edit after the first, the pointer must be where it
    // was, or nothing more is touched.
    Future<void> still(int expected) async {
      if (edits++ == 0) return;
      if ((await _where(c)).track != expected) {
        throw RendererException(
          RendererErrorKind.io,
          'SetNext',
          message: 'the speaker moved on',
        );
      }
    }

    if (tail.isNotEmpty &&
        !(uri.isNotEmpty && tail.length == 1 && tail[0] == uri)) {
      await still(n);
      await _remove(c, n + 1, tail.length);
    }
    var current = n;
    if (n > 1 && !_headTrimRefused) {
      await still(n);
      try {
        await _remove(c, 1, n - 1);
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
      _note(
        await c.avAction('AddURIToQueue', {
          'EnqueuedURI': uri,
          'EnqueuedURIMetaData': didl,
          'DesiredFirstTrackNumberEnqueued': '${current + 1}',
          'EnqueueAsNext': '0',
        }),
      );
    }
    if (uri.isNotEmpty) _ours.add(uri);
    _onlyCurrent = uri.isEmpty && current == 1;
  }

  /// Remove `count` items from 1-based `from` under the freshest `UpdateID`.
  /// ponytail: a timed-out remove is abandoned, not cancelled; on a speaker
  /// that does not enforce UpdateID it may still apply late.
  Future<void> _remove(RendererClient c, int from, int count) async {
    _note(
      await c.avAction('RemoveTrackRangeFromQueue', {
        'UpdateID': '${_updateId ?? 0}',
        'StartingIndex': '$from',
        'NumberOfTracks': '$count',
      }),
    );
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

  @override
  Future<void> play() => _coord.play();

  @override
  Future<void> pause() => _coord.pause();

  @override
  Future<void> stop() => _coord.stop();

  @override
  Future<void> seek(Duration position) => _coord.seek(position);

  /// The position as read (`TrackURI` is the identity, not rewritten). When
  /// the speaker plays behind items already passed (the flip to our last
  /// track), they are trimmed in the background so a speaker Previous cannot
  /// land on one: best effort, retried on a later poll, never failing the read.
  @override
  Future<RendererPosition> positionInfo() async {
    final c = _coord;
    final at = await _where(c);
    if (at.track > 1 &&
        !_headTrimRefused &&
        !_editing &&
        _trim == null &&
        _ours.contains(at.uri)) {
      final trim = _trimHead(
        c,
        at.track,
        at.uri,
      ).whenComplete(() => _trim = null);
      _trim = trim;
      unawaited(trim);
    }
    return (position: at.position, duration: at.duration, trackUri: at.uri);
  }

  Future<void> _trimHead(RendererClient c, int track, String uri) async {
    try {
      // A fresh UpdateID (a queue edit after it faults 701), then Track read
      // again: a speaker move since the poll leaves the head alone.
      await _queue(c, count: 1);
      final now = await _where(c);
      if (now.track != track || now.uri != uri) return;
    } on RendererException {
      return; // a failed read is not a refusal: the next poll tries again
    }
    try {
      await _remove(c, 1, track - 1);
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

  @override
  Future<TransportInfo> transportInfo() => _coord.transportInfo();

  /// `currentUri` is the playing item and `nextUri` the item behind it, both
  /// read from the queue: Sonos names the queue itself as its current URI, and
  /// a readback just after a flip must read as consumed, not refused.
  @override
  Future<RendererMedia> mediaInfo() async {
    final c = _coord;
    final at = await _where(c);
    final next = at.track < 1
        ? const <String>[]
        : await _queue(c, start: at.track, count: 1);
    return (currentUri: at.uri, nextUri: next.firstOrNull ?? '');
  }

  @override
  Future<List<String>> actions() => _coord.actions();

  @override
  Future<List<ProtocolInfo>> sinkProtocols() => _coord.sinkProtocols();

  // ponytail: S4b makes these the group's volume (GroupRenderingControl).
  @override
  Future<double> volume() => _coord.volume();

  @override
  Future<void> setVolume(double fraction) => _coord.setVolume(fraction);
}
