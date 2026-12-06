import 'package:navis/src/features/casting/data/upnp/last_change.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:upnp_client/upnp_client.dart' show TransportState;

/// How long reports that still look like the old track are ignored after the
/// renderer's current URI flipped to the queued next (tunable, decision 10).
const advanceStaleWindow = Duration(seconds: 5);

/// How long an unrequested STOPPED before the end of the track is tolerated
/// before it counts as another controller taking over (tunable).
const stoppedGrace = Duration(seconds: 3);

/// A STOPPED this close to the track's end counts as the track finishing
/// (tunable).
const endTolerance = Duration(seconds: 2);

/// One observation of the renderer, from a poll, a GENA event or a readback.
/// A null field was not observed (GENA events are deltas); [nextUri] empty
/// means the renderer reports nothing queued. [now] is monotonic time.
class RendererReport {
  const new({
    required this.now,
    this.state,
    this.trackUri,
    this.avTransportUri,
    this.position,
    this.duration,
    this.nextUri,
    this.readbackEpoch,
  });

  /// A GENA event (a report with only [now] works as a time tick).
  factory fromChange(AvTransportChange change, {required Duration now}) =>
      RendererReport(
        now: now,
        state: change.transportState,
        trackUri: change.currentTrackUri,
        avTransportUri: change.avTransportUri,
        duration: change.trackDuration,
        nextUri: change.nextUri,
      );

  final Duration now;
  final TransportState? state;

  /// `CurrentTrackURI`. Empty or `NOT_IMPLEMENTED` counts as unknown.
  final String? trackUri;

  /// `AVTransportURI`: some renderers never update it at a gapless flip, so
  /// it is only a guard, never the evidence for an advance.
  final String? avTransportUri;
  final Duration? position;
  final Duration? duration;
  final String? nextUri;

  /// A `GetMediaInfo` after a `setNext`: its empty `NextURI` can mean ignored.
  final int? readbackEpoch;
  bool get readback => readbackEpoch != null;
}

/// What the reducer asks for besides the events the player consumes.
sealed class AdvanceOutput {
  const new();
}

class AdvanceEvent extends AdvanceOutput {
  const new(this.event);

  final RemoteTransportEvent event;
}

class NextRefused extends AdvanceOutput {
  const new();
}

/// The renderer dropped the queued next (it stopped at the end of the track
/// without moving on, or a readback found it empty): load next explicitly.
class IgnoredNext extends AdvanceOutput {
  const new();
}

/// The renderer reports a URI a newer command replaced: re-issue the next.
class ReissueNext extends AdvanceOutput {
  const new();
}

/// The renderer shows the queued next as current but nothing proves it
/// advanced: read `GetMediaInfo` (NextURI) and feed it back as a report.
class ReadMediaInfo extends AdvanceOutput {
  const new();
}

/// The advance state machine for one renderer session: decides, from polls,
/// GENA events and readbacks, when the renderer moved on to the queued next
/// track, finished, ignored the next or was taken over. Pure and synchronous
/// (no I/O, no timers): time arrives with each report, so an all-null report
/// is a tick. Never emits [RemoteFailed]; the transport's watchdog owns that.
///
/// The commands [load] and [setNext] bump [epoch]. A report naming a URI an
/// older command queued is reconciled ([ReissueNext]), never an advance. An
/// advance is never inferred from `CurrentTrackURI` alone: the queued next
/// must be current and either `NextURI` read empty or the position must have
/// gone back below the old track's last value.
class AdvanceReducer {
  var _epoch = 0;
  RemoteEntry? _current;
  RemoteEntry? _next;

  /// URIs a newer command replaced (reconcile) and URIs the session already
  /// advanced past (stale, silent). ponytail: 32 each, then the oldest drop
  /// out and an ancient URI reads as foreign.
  final _replaced = <Uri>{};
  final _passed = <Uri>{};

  /// The latest accepted position: the old track's last value at a flip.
  var _lastPosition = Duration.zero;
  Duration? _rendererDuration;

  /// `NextURI` as last observed: null unknown, empty nothing queued.
  String? _rendererNext;
  var _awaitingReadback = false;
  var _ignoredNextSent = false;
  var _reconciledEpoch = -1;
  var _askedMediaEpoch = -1;
  var _stopRequested = false;
  var _done = false;
  RemotePlayState? _state;
  Duration? _stoppedSince;

  /// The queued next showed up as current: advance once the window passes or
  /// a fresh position confirms it.
  ({RemoteEntry entry, Duration since, Duration oldLast})? _pending;

  int get epoch => _epoch;

  /// The renderer was told to play [current] (with [next] queued) from
  /// [position]. A load with `play: false` expects STOPPED until it plays.
  void load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) {
    _epoch++;
    _replace(_current);
    _replace(_next);
    _replace(_pending?.entry);
    _current = current;
    _next = next;
    _pending = null;
    _lastPosition = position;
    _rendererDuration = null;
    _rendererNext = null;
    _awaitingReadback = next != null;
    _ignoredNextSent = false;
    _stopRequested = !play;
    _done = false;
    _state = null;
    _stoppedSince = null;
  }

  /// The renderer was told to queue [next] (null clears it).
  void setNext(RemoteEntry? next) {
    _epoch++;
    _replace(_next);
    _next = next;
    _rendererNext = null;
    _awaitingReadback = next != null;
    _ignoredNextSent = false;
  }

  /// The renderer was told to stop: STOPPED is expected, not a takeover.
  void stop() => _stopRequested = true;

  void play() {}

  void _replace(RemoteEntry? entry) {
    if (entry != null) _remember(_replaced, entry.media.url);
  }

  static void _remember(Set<Uri> set, Uri uri) {
    set.add(uri);
    if (set.length > 32) set.remove(set.first);
  }

  List<AdvanceOutput> report(RendererReport report) {
    if (_current == null || _done) return const [];
    final out = <AdvanceOutput>[];
    final now = report.now;
    final nextUri = report.nextUri;
    if (nextUri != null) _rendererNext = nextUri;

    final uri = _trackUri(report.trackUri);
    final next = _next;
    if (uri != null) {
      final isNext = next != null && uri == next.media.url;
      final isCurrent = uri == _current!.media.url;
      final isPending = uri == _pending?.entry.media.url;
      if (isNext && _pending == null) {
        final position = report.position;
        final fresh = position != null && position < _lastPosition;
        // The same URL queued twice cannot be told apart by NextURI.
        final proven = isCurrent ? fresh : fresh || _rendererNext == '';
        if (proven) {
          _pending = (entry: next, since: now, oldLast: _lastPosition);
        } else if (!isCurrent) {
          // Looks advanced but nothing proves it: ask once per epoch, unless
          // this very report says the renderer still has the next queued.
          if (nextUri == null && _askedMediaEpoch != _epoch) {
            _askedMediaEpoch = _epoch;
            out.add(const ReadMediaInfo());
          }
          return out;
        }
      } else if (!isNext && !isCurrent && !isPending) {
        if (_passed.contains(uri)) return out;
        if (_replaced.contains(uri)) {
          if (_reconciledEpoch != _epoch) {
            _reconciledEpoch = _epoch;
            out.add(const ReissueNext());
          }
          return out;
        }
        _done = true;
        return [const AdvanceEvent(RemoteExternalTakeover())];
      }
    }

    var positionTrusted = true;
    final pending = _pending;
    if (pending != null) {
      // A report naming the old track while a flip is open is stale.
      if (uri != null && uri != pending.entry.media.url) return out;
      final position = report.position;
      final fresh = position != null && position < pending.oldLast;
      if (fresh || now - pending.since >= advanceStaleWindow) {
        out.add(AdvanceEvent(RemoteAdvanced(pending.entry.token)));
        _advance(pending.entry);
      }
      positionTrusted = fresh;
    }

    if (_pending == null) {
      final duration = report.duration;
      if (duration != null && duration > Duration.zero) {
        _rendererDuration = duration;
      }
    }

    final state = report.state;
    if (state != null) _onState(state, report, out);
    if (_done) return out;

    // A stopped renderer resets RelTime: that is not the track's position.
    final position = report.position;
    final stopped =
        state == TransportState.stopped ||
        state == TransportState.noMediaPresent;
    if (positionTrusted &&
        !stopped &&
        position != null &&
        position != _lastPosition) {
      _lastPosition = position;
      out.add(AdvanceEvent(RemotePositionChanged(position)));
    }

    // A readback finding NextURI empty: ignored, unless the renderer shows
    // it consumed it (a flip) or the track is about to end, where the
    // STOPPED rule reports it.
    if (report.readback && nextUri != null && _awaitingReadback) {
      _awaitingReadback = false;
      final consumed = _sameUri(report.avTransportUri, _next?.media.url);
      if (nextUri.isEmpty &&
          _next != null &&
          _pending == null &&
          !consumed &&
          !_nearEnd() &&
          !_ignoredNextSent) {
        _ignoredNextSent = true;
        out.add(const IgnoredNext());
      }
    }
    return out;
  }

  void _advance(RemoteEntry entry) {
    _remember(_passed, _current!.media.url);
    _current = entry;
    if (_next?.token == entry.token) {
      _next = null;
      _awaitingReadback = false;
    }
    _pending = null;
    _lastPosition = Duration.zero;
    _rendererDuration = null;
    _stoppedSince = null;
  }

  void _onState(
    TransportState raw,
    RendererReport report,
    List<AdvanceOutput> out,
  ) {
    final state = switch (raw) {
      TransportState.playing ||
      TransportState.recording => RemotePlayState.playing,
      TransportState.pausedPlayback ||
      TransportState.pausedRecording => RemotePlayState.paused,
      TransportState.transitioning => RemotePlayState.transitioning,
      TransportState.stopped ||
      TransportState.noMediaPresent => RemotePlayState.stopped,
    };
    final stopped = state == RemotePlayState.stopped;
    if (!stopped) {
      _stoppedSince = null;
      if (state != RemotePlayState.transitioning) _stopRequested = false;
    }
    if (stopped && !_stopRequested) {
      // Mid-flip the URI is still being settled: the window resolves it.
      if (_pending == null) _onUnrequestedStop(report, out);
      return;
    }
    if (state != _state) {
      _state = state;
      out.add(AdvanceEvent(RemoteStateChanged(state)));
    }
  }

  void _onUnrequestedStop(RendererReport report, List<AdvanceOutput> out) {
    // A stopped renderer often resets RelTime (or the duration) to zero, so
    // the last good position counts too.
    final reported = report.position ?? Duration.zero;
    final position = reported > _lastPosition ? reported : _lastPosition;
    final duration = [
      report.duration,
      _rendererDuration,
      _current!.media.duration,
    ].where((d) => d != null && d > Duration.zero).firstOrNull;
    if (duration != null && position >= duration - endTolerance) {
      _stoppedSince = null;
      if (_next == null) {
        _done = true;
        out.add(const AdvanceEvent(RemoteEnded()));
      } else if (!_ignoredNextSent) {
        _ignoredNextSent = true;
        out.add(const IgnoredNext());
      }
      return;
    }
    final since = _stoppedSince ??= report.now;
    if (report.now - since >= stoppedGrace) {
      _done = true;
      out.add(const AdvanceEvent(RemoteExternalTakeover()));
    }
  }

  bool _nearEnd() {
    final duration = _rendererDuration ?? _current!.media.duration;
    return duration != null &&
        duration > Duration.zero &&
        duration - _lastPosition <= advanceStaleWindow;
  }

  /// Empty and `NOT_IMPLEMENTED` mean the renderer did not say, not foreign.
  static Uri? _trackUri(String? value) {
    final v = value?.trim();
    return v == null || v.isEmpty || v == 'NOT_IMPLEMENTED'
        ? null
        : Uri.tryParse(v);
  }

  static bool _sameUri(String? reported, Uri? expected) =>
      expected != null && _trackUri(reported) == expected;
}
