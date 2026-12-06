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
    this.readback = false,
  });

  /// A GENA event ([now] only, no fields, works as a time tick).
  factory RendererReport.fromChange(
    AvTransportChange change, {
    required Duration now,
  }) => RendererReport(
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
  final bool readback;
}

/// What the reducer asks for besides the events the player consumes.
sealed class AdvanceOutput {
  const new();
}

class AdvanceEvent extends AdvanceOutput {
  const new(this.event);

  final RemoteTransportEvent event;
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

class AdvanceReducer {
  int get epoch => 0;

  void load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) {}

  void setNext(RemoteEntry? next) {}

  void stop() {}

  List<AdvanceOutput> report(RendererReport report) => const [];
}
