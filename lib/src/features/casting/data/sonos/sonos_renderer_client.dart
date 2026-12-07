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
  final embedded = root.devices.whereType<MediaRenderer>().first;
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

typedef _Queue = ({List<String> items, int updateId});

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

  RendererClient get _coord => _speaker(coordinator);

  @override
  Duration get timeout => _coord.timeout;

  @override
  Uri? get eventSubUrl => _coord.eventSubUrl;

  @override
  Future<void> setUri(String uri, String didl) async {
    final c = _coord;
    try {
      await c.avAction('RemoveAllTracksFromQueue', const {});
    } on RendererException catch (e) {
      // 804: the queue was already empty.
      if (e.code != 804) rethrow;
    }
    await c.avAction('AddURIToQueue', {
      'EnqueuedURI': uri,
      'EnqueuedURIMetaData': didl,
      'DesiredFirstTrackNumberEnqueued': '1',
      'EnqueueAsNext': '0',
    });
    await c.setUri('x-rincon-queue:$coordinator#0', '');
    await c.avAction('Seek', const {'Unit': 'TRACK_NR', 'Target': '1'});
    _onlyCurrent = true;
  }

  /// Queue [uri] behind the playing item (empty: nothing queued). A refusal
  /// the transport would answer by switching SetNext off is kept for real
  /// refusals; whatever a retry could fix (the speaker moved on between two of
  /// our calls, a stale `UpdateID`: 701/501) surfaces as `io`, which the
  /// transport retries on its next poll.
  @override
  Future<void> setNext(String uri, String didl) async {
    if (uri.isEmpty && _onlyCurrent) return;
    _onlyCurrent = false;
    try {
      await _setNext(_coord, uri, didl);
    } on RendererException catch (e) {
      if (e.kind != RendererErrorKind.transient) rethrow;
      throw RendererException(
        RendererErrorKind.io,
        e.action,
        code: e.code,
        message: 'queue edit: retry',
      );
    }
  }

  Future<void> _setNext(RendererClient c, String uri, String didl) async {
    final queue = await _queue(c);
    final at = await _where(c);
    final n = at.track;
    if (n < 1 || n > queue.items.length) {
      throw RendererException(
        RendererErrorKind.io,
        'SetNext',
        message: 'the playing track is not in the queue',
      );
    }
    // The reducer calls a readback with an empty NextURI this close to the end
    // a finish, not a refusal; the track ends as a manual load.
    final duration = at.duration;
    final position = at.position;
    if (uri.isNotEmpty &&
        duration != null &&
        position != null &&
        duration > Duration.zero &&
        duration - position <= nearEndWindow) {
      return;
    }
    final tail = queue.items.sublist(n);
    var updateId = queue.updateId;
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
      updateId = await _remove(c, updateId, n + 1, tail.length);
    }
    var current = n;
    if (n > 1) {
      await still(n);
      try {
        updateId = await _remove(c, updateId, 1, n - 1);
        current = 1;
      } on RendererException catch (e) {
        // Trimming before the playing item is inferred, not captured: a
        // speaker that refuses keeps its head and the add lands behind the
        // playing item all the same.
        if (e.code == null) rethrow;
      }
    }
    final queued = tail.length == 1 && tail[0] == uri;
    if (uri.isNotEmpty && !queued) {
      await still(current);
      await c.avAction('AddURIToQueue', {
        'EnqueuedURI': uri,
        'EnqueuedURIMetaData': didl,
        'DesiredFirstTrackNumberEnqueued': '${current + 1}',
        'EnqueueAsNext': '0',
      });
    }
    _onlyCurrent = uri.isEmpty && current == 1;
  }

  Future<int> _remove(
    RendererClient c,
    int updateId,
    int from,
    int count,
  ) async {
    final out = await c.avAction('RemoveTrackRangeFromQueue', {
      'UpdateID': '$updateId',
      'StartingIndex': '$from',
      'NumberOfTracks': '$count',
    });
    return int.tryParse(out['NewUpdateID'] ?? '') ?? updateId;
  }

  /// `Browse Q:0` from 0-based [start], at most [count] items (0: all).
  Future<_Queue> _queue(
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
    return (
      items: [
        for (final item in didl.findAllElements('item'))
          item.findElements('res').firstOrNull?.innerText.trim() ?? '',
      ],
      updateId: int.tryParse(out['UpdateID'] ?? '') ?? 0,
    );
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

  @override
  Future<RendererPosition> positionInfo() => _coord.positionInfo();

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
        : (await _queue(c, start: at.track, count: 1)).items;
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
