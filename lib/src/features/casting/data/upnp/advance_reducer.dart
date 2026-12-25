import 'package:navis/src/features/casting/data/upnp/last_change.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:upnp_client/upnp_client.dart' show TransportState;

/// How long reports that still look like the old track are ignored after the
/// renderer's current URI flipped to the queued next (tunable, decision 10).
const advanceStaleWindow = Duration(seconds: 5);

/// How long an unrequested STOPPED before the end of the track is tolerated
/// before it counts as another controller taking over (tunable).
const stoppedGrace = Duration(seconds: 3);

/// A position this far above a seek target counts as the old track's position
/// (a stale poll), not as the seek landing (tunable).
const seekTolerance = Duration(seconds: 2);

/// A STOPPED this close to the track's end counts as the track finishing
/// (tunable).
const endTolerance = Duration(seconds: 2);

/// Within this distance of the end a readback with an empty `NextURI` is left
/// to the STOPPED-at-end rule (the renderer probably consumed it; tunable).
const nearEndWindow = Duration(seconds: 5);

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

  /// Set on a `GetMediaInfo` issued after a command: the [AdvanceReducer.epoch]
  /// of the `load`/`setNext` it answers. An empty `NextURI` there can mean the
  /// renderer refused the next; a readback for an older epoch is ignored.
  /// A `ReadMediaInfo` answer is not a readback: feed it as a plain report.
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

/// A readback found `NextURI` empty after a `setNext`: the renderer may have
/// refused it. Informational (B6b marks the session); at most once per epoch.
class NextRefused extends AdvanceOutput {
  const new();
}

/// The renderer stopped at the end of the track without moving on to the
/// queued next (URI unchanged): load the next explicitly. At most once per
/// epoch.
class IgnoredNext extends AdvanceOutput {
  const new();
}

/// The renderer still has a next a newer command replaced queued: overwrite it
/// again. Once per replaced URI.
class ReissueNext extends AdvanceOutput {
  const new();
}

/// The renderer shows the queued next as current but nothing proves it
/// advanced: read `GetMediaInfo` (NextURI) and feed it back as a plain report
/// (no [RendererReport.readbackEpoch]: it never answers a command, so it can
/// never produce [NextRefused]).
class ReadMediaInfo extends AdvanceOutput {
  const new();
}

/// An unrequested STOPPED of a live entry (a station) outlasted the grace and
/// the renderer still names our URI: it dropped the stream, so reload it. At
/// most once per [AdvanceReducer.load] (the reducer is done until then).
class ReloadLive extends AdvanceOutput {
  const new();
}

/// The advance state machine for one renderer session: decides, from polls,
/// GENA events and readbacks, when the renderer moved on to the queued next
/// track, finished, ignored the next or was taken over. Pure and synchronous
/// (no I/O, no timers): time arrives with each report, so an all-null report
/// is a tick. Never emits [RemoteFailed]; the transport's watchdog owns that.
///
/// Contract: the URLs of queue occurrences are distinct (the proxy gives one
/// per occurrence; direct mode must add an occurrence parameter), because the
/// renderer only reports URIs. Two occurrences sharing a URL never advance.
///
/// The commands [load], [setNext], [play] and [stop] tell the reducer what
/// was asked of the renderer; [load] and [setNext] bump [epoch]. An advance is
/// never inferred from `CurrentTrackURI` alone: the queued next (or a next a
/// newer command replaced) must be current and either `NextURI` read empty or
/// the position must have gone back below the old track's last value. A
/// replaced CURRENT (from a [load], which also discards the renderer's queued
/// next and so retires every earlier next) never advances and stays silent; a
/// next replaced by [setNext] still advances (up to [replacedNextCap], like
/// the player) and, while still queued on the renderer, is re-issued once per
/// URI.
class AdvanceReducer {
  var _epoch = 0;
  RemoteEntry? _current;
  RemoteEntry? _next;

  /// Nexts a [setNext] replaced: a flip to one still advances with its own
  /// token (the player honours replaced tokens), and one still queued on the
  /// renderer is re-issued once. Capped at [replacedNextCap] like the player;
  /// the oldest turn silent.
  final _replacedNexts = <Uri, RemoteEntry>{};
  final _reissued = <Uri>{};

  /// Currents a [load] replaced, with the nexts it retired and the nexts that
  /// fell out of the cap (stale reports are silent) and URIs the
  /// session advanced past, with the time of the advance (silent inside
  /// [advanceStaleWindow], foreign after it). Capped at 32 each.
  final _replacedCurrents = <Uri>{};

  /// Nexts the [replacedNextCap] evicted: silent for [advanceStaleWindow]
  /// after their first report (late polls), foreign after it (the renderer
  /// really plays one the player forgot). The value is the first report time.
  final _evicted = <Uri, Duration?>{};
  final _passed = <Uri, Duration>{};

  /// The latest accepted position: the old track's last value at a flip.
  var _lastPosition = Duration.zero;

  /// The highest position observed for the current URI in this epoch: the
  /// load position never counts. Reset on [load] and on an advance.
  var _peak = Duration.zero;

  /// The last [seek] target in this epoch: the only position trusted while
  /// awaiting start (reports may carry a stale RelTime). Zero: no seek.
  var _seekTarget = Duration.zero;
  Duration? _rendererDuration;

  /// `NextURI` as last observed: null unknown, empty nothing queued.
  String? _rendererNext;
  var _awaitingReadback = false;
  var _ignoredEpoch = -1;
  var _askedMediaEpoch = -1;
  var _stopRequested = false;
  var _awaitingStart = true;

  /// After [seek]: positions above target + elapsed + [seekTolerance] are the
  /// old track's until one within range arrives or [advanceStaleWindow]
  /// passed.
  ({Duration target, Duration at})? _seek;
  var _done = false;
  RemotePlayState? _state;
  Duration? _stoppedSince;
  Duration? _strayAt;

  /// The queued next showed up as current: advance once the window passes or
  /// a fresh position confirms it.
  ({RemoteEntry entry, Duration since, Duration oldLast})? _pending;

  int get epoch => _epoch;

  /// The last state before an unrequested STOPPED was a pause.
  bool get paused => _state == RemotePlayState.paused;

  /// The renderer was told to play [current] (with [next] queued) from
  /// [position]. Until its first PLAYING or PAUSED report a STOPPED is
  /// expected; `play: false` also expects STOPPED until [play].
  void load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) {
    _epoch++;
    // The transport clears the renderer's NextURI on load when gapless is on
    // (some keep it across SetAVTransportURI) and the player forgets its
    // replaced nexts: everything before this load is silent.
    _replaceCurrent(_current);
    _replaceCurrent(_next);
    _replaceCurrent(_pending?.entry);
    _replacedNexts.values.forEach(_replaceCurrent);
    _replacedNexts.clear();
    _replacedCurrents.addAll(_evicted.keys);
    _evicted.clear();
    _forget(current.media.url);
    _current = current;
    _setNext(next);
    _pending = null;
    _lastPosition = position;
    _peak = Duration.zero;
    _seekTarget = Duration.zero;
    _seek = null;
    _rendererDuration = null;
    _stopRequested = !play;
    _awaitingStart = true;
    _done = false;
    _state = null;
    _stoppedSince = null;
    _strayAt = null;
  }

  /// The renderer was told to queue [next] (null clears it).
  void setNext(RemoteEntry? next) {
    _epoch++;
    _replaceNext(_next);
    _setNext(next);
  }

  void _setNext(RemoteEntry? next) {
    if (next != null) _forget(next.media.url);
    _next = next;
    _rendererNext = null;
    _awaitingReadback = next != null;
  }

  /// The renderer was told to play: STOPPED counts as a takeover again, but
  /// only once it started (the start phase restarts).
  void play() {
    _stopRequested = false;
    _awaitingStart = true;
  }

  /// The renderer was told to stop: STOPPED is expected, not a takeover, until
  /// [play] (a bare PLAYING report does not clear it).
  void stop() => _stopRequested = true;

  /// The renderer was told to seek at [now]: the peak drops to the target, so
  /// a stop after a seek back from near the end is not read as the track's
  /// end, and stale positions above the target do not raise it again until
  /// one within [seekTolerance] arrives or [advanceStaleWindow] has passed.
  void seek(Duration position, {required Duration now}) {
    _peak = position;
    _seekTarget = position;
    _seek = (target: position, at: now);
  }

  void _forget(Uri uri) {
    _replacedNexts.remove(uri);
    _reissued.remove(uri);
    _replacedCurrents.remove(uri);
    _evicted.remove(uri);
    _passed.remove(uri);
  }

  void _replaceCurrent(RemoteEntry? entry) {
    if (entry == null) return;
    _replacedCurrents.add(entry.media.url);
    if (_replacedCurrents.length > 32) {
      _replacedCurrents.remove(_replacedCurrents.first);
    }
  }

  void _replaceNext(RemoteEntry? entry) {
    if (entry == null) return;
    _replacedNexts[entry.media.url] = entry;
    if (_replacedNexts.length > replacedNextCap) {
      _evicted[_replacedNexts.remove(_replacedNexts.keys.first)!.media.url] =
          null;
      if (_evicted.length > 32) _evicted.remove(_evicted.keys.first);
    }
  }

  /// A next the cap evicted that nothing else explains.
  bool _isEvicted(Uri uri) =>
      _evicted.containsKey(uri) &&
      uri != _current!.media.url &&
      uri != _pending?.entry.media.url &&
      _queuedEntry(uri) == null;

  /// A URI only a replaced current (or a retired next) explains, not the
  /// current, the flip under way, a queued next or an advance already made.
  bool _isReplacedCurrent(Uri uri) =>
      _replacedCurrents.contains(uri) &&
      uri != _current!.media.url &&
      uri != _pending?.entry.media.url &&
      _queuedEntry(uri) == null &&
      !_passed.containsKey(uri);

  RemoteEntry? _queuedEntry(Uri uri) =>
      _next?.media.url == uri ? _next : _replacedNexts[uri];

  /// Feed one observation. One poll is one combined report (GetPositionInfo
  /// and GetTransportInfo merged): a split poll lets a position be judged
  /// against another call's state.
  List<AdvanceOutput> report(RendererReport report) {
    if (_current == null || _done) return const [];
    // An answer to an older command says nothing about the present.
    if (report.readback && report.readbackEpoch != _epoch) return const [];
    final now = report.now;
    final named = _trackUri(report.trackUri);
    if (named != null && _isReplacedCurrent(named)) return const [];
    if (named != null && _isEvicted(named)) {
      final first = _evicted[named] ??= now;
      if (now - first < advanceStaleWindow) return const [];
      final since = _strayAt ??= now;
      if (now - since < stoppedGrace) return const [];
      _done = true;
      return [const AdvanceEvent(RemoteExternalTakeover(ownContent: true))];
    }
    // A flip under way that only old-URI reports have followed for longer
    // than the window did not happen (checked before any early return).
    if (_pending case final p?
        when named != null &&
            named != p.entry.media.url &&
            now - p.since >= advanceStaleWindow) {
      _pending = null;
    }
    final out = <AdvanceOutput>[];
    final nextUri = report.nextUri;
    if (nextUri != null) {
      _rendererNext = nextUri;
      final queued = Uri.tryParse(nextUri);
      if (queued != null &&
          nextUri.isNotEmpty &&
          _replacedNexts.containsKey(queued) &&
          _reissued.add(queued)) {
        out.add(const ReissueNext());
      }
    }

    var positionTrusted = true;
    var unproven = false;
    final uri = _trackUri(report.trackUri);
    if (uri != null) {
      final queued = _queuedEntry(uri);
      if (uri == _current!.media.url) {
        _strayAt = null;
      } else if (uri == _pending?.entry.media.url) {
        // The flip under way: resolved below.
      } else if (queued != null) {
        if (_pending != null) return out;
        final position = report.position;
        final fresh = position != null && position < _lastPosition;
        if (fresh || _rendererNext == '') {
          _pending = (entry: queued, since: now, oldLast: _lastPosition);
        } else {
          // Looks advanced but nothing proves it: ask once per epoch, unless
          // this very report says the renderer still has the next queued.
          unproven = true;
          positionTrusted = false;
          if (nextUri == null && _askedMediaEpoch != _epoch) {
            _askedMediaEpoch = _epoch;
            out.add(const ReadMediaInfo());
          }
        }
      } else if (_passed[uri] case final at?) {
        if (now - at < advanceStaleWindow) return out;
        // Foreign once the window is over; a stray report may be a late poll.
        final since = _strayAt ??= now;
        if (now - since < stoppedGrace) return out;
        _done = true;
        return [const AdvanceEvent(RemoteExternalTakeover(ownContent: true))];
      } else {
        _done = true;
        return [const AdvanceEvent(RemoteExternalTakeover())];
      }
    }

    final pending = _pending;
    if (pending != null) {
      // A report naming the old track while a flip is open is stale.
      if (uri != null && uri != pending.entry.media.url) return out;
      final position = report.position;
      final fresh = position != null && position < pending.oldLast;
      if (fresh || now - pending.since >= advanceStaleWindow) {
        out.add(AdvanceEvent(RemoteAdvanced(pending.entry.token)));
        _advance(pending.entry, now);
      }
      positionTrusted = fresh;
    }

    if (_pending == null && !unproven) {
      final duration = report.duration;
      if (duration != null && duration > Duration.zero) {
        _rendererDuration = duration;
      }
    }

    final state = report.state;
    if (state != null) {
      _onState(state, report, out, unproven: unproven);
    } else if (_stoppedSince != null && _pending == null && !unproven) {
      // A tick: the grace of an earlier unrequested STOPPED may be up.
      _checkGrace(now, out);
    }
    if (_done) return out;

    // A stopped renderer resets RelTime: that is not the track's position.
    final position = report.position;
    final stopped =
        state == TransportState.stopped ||
        state == TransportState.noMediaPresent;
    if (positionTrusted && !stopped && position != null) {
      if (_seek case final seek?) {
        if (position <= seek.target + (now - seek.at) + seekTolerance ||
            now - seek.at >= advanceStaleWindow) {
          _seek = null;
        }
      }
      if (_seek == null) {
        if (position > _peak) _peak = position;
        if (position != _lastPosition) {
          _lastPosition = position;
          out.add(AdvanceEvent(RemotePositionChanged(position)));
        }
      }
    }

    // A readback finding NextURI empty: refused, unless the renderer shows it
    // consumed it (a flip) or the track is about to end, where the STOPPED
    // rule reports it.
    if (report.readback && nextUri != null && _awaitingReadback) {
      _awaitingReadback = false;
      final consumed = _sameUri(report.avTransportUri, _next?.media.url);
      if (nextUri.isEmpty &&
          _next != null &&
          _pending == null &&
          !consumed &&
          !_nearEnd()) {
        out.add(const NextRefused());
      }
    }
    return out;
  }

  void _advance(RemoteEntry entry, Duration now) {
    _passed[_current!.media.url] = now;
    if (_passed.length > 32) _passed.remove(_passed.keys.first);
    _replacedNexts.remove(entry.media.url);
    _current = entry;
    if (_next?.token == entry.token) {
      _next = null;
      _awaitingReadback = false;
    }
    _pending = null;
    _lastPosition = Duration.zero;
    _peak = Duration.zero;
    _seekTarget = Duration.zero;
    _seek = null;
    _rendererDuration = null;
    _stoppedSince = null;
    _strayAt = null;
  }

  void _onState(
    TransportState raw,
    RendererReport report,
    List<AdvanceOutput> out, {
    required bool unproven,
  }) {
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
      final reported = _trackUri(report.trackUri);
      // A station on a renderer that never names its track (empty,
      // NOT_IMPLEMENTED) is started once it plays: nothing to compare.
      if (state != RemotePlayState.transitioning &&
          (reported == _current!.media.url ||
              (reported == null && _current!.media.live))) {
        _awaitingStart = false;
      }
    } else if (!_stopRequested) {
      // After a load STOPPED is expected; mid-flip the URI is still being
      // settled and the window resolves it.
      if (_pending == null && !unproven) {
        if (!_awaitingStart) {
          _onUnrequestedStop(report, out);
        } else if (!_current!.media.live) {
          // A hand-off or resume in the last seconds can end before any
          // report saw PLAYING; only a seek target counts (a reported
          // position may be a stale one; no seek = a fresh start, even on a
          // 2 s track), so a STOPPED around a load stays silent. No grace, no
          // takeover.
          // ponytail: a stop 2 s or more before the end with no PLAYING
          // report yet stays unseen (the watchdog catches it ~15 s late);
          // upgrade: pause-aware seek extrapolation.
          if (_seekTarget > Duration.zero) {
            _endIfAtEnd(report, _seekTarget, out);
          }
        }
      }
      return;
    }
    if (state != _state) {
      _state = state;
      out.add(AdvanceEvent(RemoteStateChanged(state)));
    }
  }

  void _onUnrequestedStop(RendererReport report, List<AdvanceOutput> out) {
    if (_current!.media.live) {
      // A station never ends: skip the end-of-track rules.
      _stoppedSince ??= report.now;
      return _checkGrace(report.now, out);
    }
    // A stopped renderer often resets RelTime (or the duration) to zero, so
    // the peak position observed counts too.
    final reported = report.position ?? Duration.zero;
    // After a seek the renderer has played on since: target + elapsed.
    final peak = switch (_seek) {
      (:final target, :final at) => target + (report.now - at),
      _ => _peak,
    };
    if (_endIfAtEnd(report, reported > peak ? reported : peak, out)) return;
    _stoppedSince ??= report.now;
    _checkGrace(report.now, out);
  }

  /// A stop at [position] within [endTolerance] of the track's end is its end:
  /// the next track starts, or the queue is done. Returns whether it was.
  bool _endIfAtEnd(
    RendererReport report,
    Duration position,
    List<AdvanceOutput> out,
  ) {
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
      } else if (_ignoredEpoch != _epoch) {
        _ignoredEpoch = _epoch;
        out.add(const IgnoredNext());
      }
      return true;
    }
    return false;
  }

  void _checkGrace(Duration now, List<AdvanceOutput> out) {
    if (now - _stoppedSince! >= stoppedGrace) {
      _done = true;
      out.add(
        _current!.media.live
            ? const ReloadLive()
            : const AdvanceEvent(RemoteExternalTakeover(stopped: true)),
      );
    }
  }

  bool _nearEnd() {
    final duration = _rendererDuration ?? _current!.media.duration;
    return duration != null &&
        duration > Duration.zero &&
        duration - _lastPosition <= nearEndWindow;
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
