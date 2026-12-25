// ignore_for_file: type_annotate_public_apis, the scripted fakes are test-local.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/upnp/didl.dart';
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:navis/src/features/casting/data/upnp/gena_subscriber.dart';
import 'package:navis/src/features/casting/data/upnp/last_change.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:upnp_client/upnp_client.dart'
    show ProtocolInfo, TransportInfo, TransportState;
import 'package:xml/xml.dart';

const _s = Duration(seconds: 1);
const _polls = {'positionInfo', 'transportInfo', 'mediaInfo'};

RendererException _fault(String action, RendererErrorKind kind, [int? code]) =>
    RendererException(kind, action, code: code);

/// A renderer scripted by the test; every call is recorded with its time.
class ScriptedRenderer implements RendererClient {
  Duration Function() clock = () => Duration.zero;
  final calls = <String>[];
  final callTimes = <String, List<Duration>>{};
  final faults = <String, List<RendererException>>{};
  var state = TransportState.stopped;
  var trackUri = '';
  var currentUri = '';
  var nextUri = '';

  /// What GetMediaInfo reports as NextURI instead of [nextUri] (null: the real one).
  String? mediaNext;
  var position = Duration.zero;
  Duration? duration = const Duration(seconds: 180);

  /// The renderer keeps a SetNext (false: it answers 200 and forgets it).
  var acceptNext = true;

  /// gmrender: CurrentTrackURI follows a SetAVTransportURI only on the next
  /// Play from STOPPED (GetMediaInfo's CurrentURI follows it at once).
  var trackUriOnPlay = false;

  /// SetAVTransportURI keeps the queued NextURI (gmrender; the spec leaves it
  /// open). Default false: the renderer wipes it.
  var keepNextOnSetUri = false;

  /// While true the position does not move even when PLAYING.
  var stalled = false;

  /// Results of the next Play calls (default PLAYING).
  final playResults = <TransportState>[];

  /// After a Play the renderer reports TRANSITIONING for this long.
  Duration? playingAfter;
  Duration? _playAt;

  /// Runs on every Stop call (to script events around a recovery).
  void Function()? onStop;

  /// A call's answer takes this long (fake time).
  final delays = <String, Duration>{};

  /// A call does not answer until its gate completes.
  final gates = <String, Completer<void>>{};

  /// The next this-many Seeks answer success but are dropped (gmrender right
  /// after Play: PLAYING before it can seek).
  var dropSeeks = 0;

  /// GetPositionInfo always reads 0:00:00 though Seeks are honored.
  var zeroPosition = false;

  /// GetPositionInfo answers NOT_IMPLEMENTED RelTime: no position.
  var nullPosition = false;

  /// The next this-many GetPositionInfo reads after a SetURI still report the
  /// previous track's position and URI (a renderer mid-switch).
  var staleReadsAfterSetUri = 0;
  var _staleReads = 0;
  RendererPosition? _stale;

  /// GetPositionInfo reports no TrackURI (renderers that omit it).
  var omitTrackUri = false;

  /// A vendor state string the client library maps to null.
  String? rawState;

  @override
  Duration get timeout => const Duration(seconds: 3);
  @override
  Uri? get eventSubUrl => null;

  Future<void> _act(String name, [String? detail]) async {
    calls.add(detail == null ? name : '$name:$detail');
    (callTimes[name] ??= []).add(clock());
    if (delays[name] case final wait?) await Future<void>.delayed(wait);
    if (gates[name] case final gate?) await gate.future;
    final queued = faults[name];
    if (queued != null && queued.isNotEmpty) throw queued.removeAt(0);
  }

  void tick() {
    if (state == TransportState.playing && !stalled) position += _s;
  }

  /// The DIDL of every SetURI / SetNext call, in order.
  final setUriDidls = <String>[];
  final setNextDidls = <String>[];

  /// A renderer that rejects (code 714) any DIDL containing this text.
  String? rejectDidlWith;

  void _checkDidl(String action, String didl) {
    final bad = rejectDidlWith;
    if (bad != null && didl.contains(bad)) {
      throw _fault(action, RendererErrorKind.rejected, 714);
    }
  }

  @override
  Future<void> setUri(String uri, String didl) async {
    setUriDidls.add(didl);
    await _act('setUri', uri);
    _checkDidl('SetAVTransportURI', didl);
    if (staleReadsAfterSetUri > 0) {
      _staleReads = staleReadsAfterSetUri;
      _stale = (position: position, duration: duration, trackUri: trackUri);
    }
    currentUri = uri;
    if (!trackUriOnPlay) trackUri = uri;
    if (!keepNextOnSetUri) nextUri = '';
    state = TransportState.stopped;
    position = Duration.zero;
  }

  @override
  Future<void> setNext(String uri, String didl) async {
    setNextDidls.add(didl);
    await _act('setNext', uri);
    _checkDidl('SetNextAVTransportURI', didl);
    if (acceptNext) nextUri = uri;
  }

  @override
  Future<void> play() async {
    await _act('play');
    if (trackUriOnPlay && state == TransportState.stopped) {
      trackUri = currentUri;
    }
    if (playingAfter case final wait?) {
      state = TransportState.transitioning;
      _playAt = clock() + wait;
    } else {
      state = playResults.isEmpty
          ? TransportState.playing
          : playResults.removeAt(0);
    }
  }

  @override
  Future<void> pause() async {
    await _act('pause');
    if (state == TransportState.playing) state = TransportState.pausedPlayback;
  }

  @override
  Future<void> stop() async {
    await _act('stop');
    onStop?.call();
    state = TransportState.stopped;
    position = Duration.zero;
  }

  @override
  Future<void> seek(Duration p) async {
    await _act('seek', '${p.inSeconds}');
    if (dropSeeks > 0) {
      dropSeeks--;
      return;
    }
    position = p;
  }

  @override
  Future<RendererPosition> positionInfo() async {
    await _act('positionInfo');
    if (_staleReads > 0) {
      _staleReads--;
      return _stale!;
    }
    return (
      position: nullPosition ? null : (zeroPosition ? Duration.zero : position),
      duration: duration,
      trackUri: omitTrackUri ? null : trackUri,
    );
  }

  @override
  Future<TransportInfo> transportInfo() async {
    await _act('transportInfo');
    if (_playAt case final at? when clock() >= at) {
      state = TransportState.playing;
      _playAt = null;
    }
    return TransportInfo(
      currentTransportState: rawState ?? state.value,
      currentTransportStatus: 'OK',
      currentSpeed: '1',
    );
  }

  @override
  Future<RendererMedia> mediaInfo() async {
    await _act('mediaInfo');
    return (currentUri: currentUri, nextUri: mediaNext ?? nextUri);
  }

  @override
  Future<List<String>> actions() async => const [];
  @override
  Future<List<ProtocolInfo>> sinkProtocols() async => const [];
  @override
  Future<double> volume() async => 1;
  @override
  Future<void> setVolume(double fraction) => _act('setVolume', '$fraction');
}

class FakeGena implements GenaSubscriber {
  final controller = StreamController<GenaEvent>.broadcast();
  var starts = 0;
  var stops = 0;

  @override
  Stream<GenaEvent> get events => controller.stream;
  @override
  Future<void> start() async => starts++;
  @override
  Future<void> stop() async => stops++;
  var renewals = 0;
  @override
  Future<void> renewNow() async => renewals++;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Rig {
  new(
    this.async, {
    Set<String> flags = const {},
    bool gapless = true,
    bool? supportsSetNext,
    bool withGena = false,
  }) {
    r.clock = () => async.elapsed;
    t = UpnpTransport(
      client: r,
      present: (entry) async {
        if (presentDelay > Duration.zero) {
          await Future<void>.delayed(presentDelay);
        }
        if (failTokens.contains(entry.token)) {
          throw UnsupportedError('cannot serve ${entry.token}');
        }
        if (rejectTokens.contains(entry.token)) {
          throw _fault('Present', RendererErrorKind.rejected, 716);
        }
        if (entry.media.renderedFile case final f?) presentedFiles.add(f.path);
        final url = Uri.parse('http://lan/${entry.token}/${++_seq}');
        (presented[entry.token] ??= []).add(url.toString());
        if (servedDefault case final bytes?) served[url.toString()] = bytes;
        return (
          url: url,
          didl: rich
              ? buildTrackDidl(
                  id: '${entry.token}',
                  uri: url.toString(),
                  title: 'T',
                  artist: 'A',
                  album: 'B',
                  duration: const Duration(seconds: 180),
                  artUri: null,
                  format: const FormatMatch(
                    mime: 'audio/mpeg',
                    dlnaProfile: 'MP3',
                  ),
                  ranged: true,
                  meta: (
                    albumArtist: 'V',
                    track: 3,
                    disc: null,
                    year: 2001,
                    genre: 'G',
                  ),
                )
              : 'didl${entry.token}',
          art: null,
          meta: null,
          served: null,
        );
      },
      unregister: unregistered.add,
      gena: withGena ? gena : null,
      gapless: gapless,
      supportsSetNext: supportsSetNext,
      flags: flags,
      persistSupportsSetNext: ({required supported}) =>
          persisted.add(supported),
      servedBytes: (url) => served[url.toString()],
      clock: () => async.elapsed,
    );
    t.onStall = ({required paced}) => stalls.add(paced);
    t.onPacedStart = () => pacedStarts++;
    t.onSetNextOff = () => setNextOffs++;
    t.onBakedManualAdvance = () => bakedManual++;
    t.events.listen(events.add);
  }

  final FakeAsync async;

  /// Presented DIDL carries the enrichment (track number, genre, ...).
  var rich = false;
  final r = ScriptedRenderer();
  final gena = FakeGena();
  final events = <RemoteTransportEvent>[];
  final persisted = <bool>[];
  final unregistered = <Uri>[];
  final presentedFiles = <String>[];
  final failTokens = <int>{};
  final rejectTokens = <int>{};

  /// What the relay served per URL (a missing key is an unknown URL: null).
  final served = <String, int>{};

  /// When set, every presented URL starts with this many bytes served.
  int? servedDefault;

  /// Tokens whose entries carry a rendered WAV.
  final rendered = <int>{};

  /// Tokens that are a baked T (head-trimmed, with a tail slot): rendered too.
  final baked = <int>{};
  final stalls = <bool>[];
  var pacedStarts = 0;
  var setNextOffs = 0;
  var bakedManual = 0;

  /// Tokens with a crossfade tail slot but no head trim (a plain boundary).
  final tailed = <int>{};
  var presentDelay = Duration.zero;
  final presented = <int, List<String>>{};
  late final UpnpTransport t;
  var _seq = 0;

  String u(int token) => presented[token]!.last;

  RemoteEntry entry(
    int token, {
    int seconds = 180,
    bool ranged = true,
    bool live = false,
  }) => RemoteEntry(
    token: token,
    source: AudioSource.uri(Uri.parse('http://origin/$token.mp3')),
    media: RemoteMedia(
      url: Uri.parse('placeholder:$token'),
      mime: 'audio/mpeg',
      duration: live ? null : Duration(seconds: seconds),
      ranged: ranged && !live,
      live: live,
      renderedFile: rendered.contains(token) || baked.contains(token)
          ? File('/render/$token.wav')
          : null,
      headTrim: baked.contains(token) ? 220500 : null,
      tail: baked.contains(token) || tailed.contains(token)
          ? RemoteTail(
              startFrame: 1000,
              sampleRate: 44100,
              lock: () async => null,
              allowedEndFrame: (_) => 1 << 30,
              farFromTail: () => true,
              lockTimeout: const Duration(seconds: 5),
            )
          : null,
    ),
  );

  /// Loads a station (live entry, nothing queued).
  void loadLive(int token, {bool play = true}) {
    unawaited(t.load(entry(token, live: true), null, play: play));
    pump();
  }

  void pump([Duration d = const Duration(milliseconds: 1)]) => async.elapse(d);

  void seconds(int n) {
    for (var i = 0; i < n; i++) {
      r.tick();
      async.elapse(_s);
    }
  }

  void load(
    int token, {
    int? next = 2,
    Duration position = Duration.zero,
    bool play = true,
  }) {
    unawaited(
      t.load(
        entry(token),
        next == null ? null : entry(next),
        position: position,
        play: play,
      ),
    );
    pump();
  }

  List<String> get cmds =>
      r.calls.where((c) => !_polls.contains(c.split(':').first)).toList();

  int count(String name) =>
      cmds.where((c) => c == name || c.startsWith('$name:')).length;

  List<T> ev<T extends RemoteTransportEvent>() =>
      events.whereType<T>().toList();

  /// The renderer reaches the end of the current track and goes STOPPED at
  /// 0:00 without moving on.
  void endTrack() {
    r.position = const Duration(seconds: 178);
    seconds(1);
    r.state = TransportState.stopped;
    r.position = Duration.zero;
    seconds(2);
  }

  /// The renderer flips gaplessly to [token]: its position restarts.
  void flip(int token) {
    r.trackUri = u(token);
    r.nextUri = '';
    r.position = Duration.zero;
  }

  void done() {
    unawaited(t.dispose());
    pump();
  }
}

void rigTest(
  String name,
  void Function(Rig rig) body, {
  Set<String> flags = const {},
  bool gapless = true,
  bool? supportsSetNext,
  bool withGena = false,
}) => test(
  name,
  () => fakeAsync((async) {
    final rig = Rig(
      async,
      flags: flags,
      gapless: gapless,
      supportsSetNext: supportsSetNext,
      withGena: withGena,
    );
    body(rig);
    rig.done();
  }),
);

void main() {
  group('a song the renderer cannot play (casting-3)', () {
    void refusedOnly(Rig rig, int token, RefusalKind kind) {
      expect(rig.ev<RemoteLoadRefused>().map((e) => (e.token, e.kind)), [
        (token, kind),
      ]);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    }

    rigTest('a 404 wedge (PLAYING at 0:00) is refused after the recoveries and '
        'never counts as started', (rig) {
      rig.r.stalled = true;
      rig.load(1);
      rig.seconds(60);
      expect(rig.count('stop'), 2);
      expect(rig.ev<RemoteStarted>(), isEmpty);
      refusedOnly(rig, 1, RefusalKind.neverStarted);
      rig.r.stalled = false;
      rig.load(2, next: null);
      rig.seconds(3);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [2]);
    });

    rigTest('a wedge that starts at 1:30 is refused too', (rig) {
      rig.r.stalled = true;
      rig.load(1, position: const Duration(seconds: 90));
      rig.seconds(80);
      expect(rig.ev<RemoteStarted>(), isEmpty);
      refusedOnly(rig, 1, RefusalKind.neverStarted);
    });

    rigTest('a 501 on Play is a refusal that never counts against WAVs', (rig) {
      rig.r.faults['play'] = [_fault('Play', RendererErrorKind.transient, 501)];
      rig.load(1);
      refusedOnly(rig, 1, RefusalKind.neverStarted);
    });

    rigTest('a gapless flip that stops without playing is refused after the '
        'grace', (rig) {
      rig.load(1);
      rig.seconds(5);
      rig.flip(2);
      rig.r.state = TransportState.stopped;
      rig.seconds(6);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      refusedOnly(rig, 2, RefusalKind.neverStarted);
    });

    rigTest('a flip that says PLAYING at 0:00 and then stops is refused', (
      rig,
    ) {
      rig.load(1);
      rig.seconds(5);
      rig.flip(2);
      rig.r.stalled = true;
      rig.seconds(1);
      rig.r.state = TransportState.stopped;
      rig.seconds(6);
      refusedOnly(rig, 2, RefusalKind.neverStarted);
    });

    rigTest('a flip that played and then stops is a takeover', (rig) {
      rig.load(1);
      rig.seconds(5);
      rig.flip(2);
      rig.seconds(4);
      rig.r.state = TransportState.stopped;
      rig.r.position = Duration.zero;
      rig.seconds(6);
      expect(rig.ev<RemoteLoadRefused>(), isEmpty);
      expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
    });

    rigTest('a renderer that drops a pause before the song moved is a '
        'takeover, never a skip', (rig) {
      rig.r.stalled = true;
      rig.load(1, position: const Duration(seconds: 90));
      rig.seconds(2);
      unawaited(rig.t.pause());
      rig.seconds(30);
      rig.r.state = TransportState.stopped;
      rig.r.position = Duration.zero;
      rig.seconds(12);
      expect(rig.ev<RemoteLoadRefused>(), isEmpty);
      expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
    });

    rigTest('a renderer that stops answering during the recovery fails', (rig) {
      rig.r.playResults.addAll(List.filled(8, TransportState.stopped));
      rig.load(1, next: null);
      rig.seconds(16);
      rig.r.faults['stop'] = rig.r.faults['setUri'] = [
        for (var i = 0; i < 4; i++)
          _fault('SetAVTransportURI', RendererErrorKind.timeout),
      ];
      rig.seconds(40);
      expect(rig.ev<RemoteLoadRefused>(), isEmpty);
      expect(rig.ev<RemoteFailed>(), hasLength(1));
    });

    rigTest('a renderer without positions starts at PLAYING', (rig) {
      rig.r.nullPosition = true;
      rig.load(1, next: null);
      rig.seconds(3);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [1]);
    });

    rigTest('a paused station reports paused', (rig) {
      rig.loadLive(1);
      rig.seconds(3);
      unawaited(rig.t.pause());
      rig.seconds(2);
      expect(rig.ev<RemoteStateChanged>().last.state, RemotePlayState.paused);
    });
  });

  group('refusal and started events (B2)', () {
    rigTest(
      'a rejected SetURI on a rendered entry is a refusal, not a failure; '
      'the next load works',
      (rig) {
        rig.rendered.add(1);
        rig.r.faults['setUri'] = [
          _fault('SetAVTransportURI', RendererErrorKind.rejected, 716),
        ];
        Object? error;
        unawaited(
          rig.t.load(rig.entry(1), null).catchError((Object e) {
            error = e;
          }),
        );
        rig.pump();
        expect(error, isNull);
        expect(rig.ev<RemoteFailed>(), isEmpty);
        expect(rig.ev<RemoteLoadRefused>().map((e) => (e.token, e.kind)), [
          (1, RefusalKind.refused),
        ]);
        rig.load(2, next: null);
        rig.seconds(3);
        expect(rig.count('play'), 1, reason: 'the retry load reached the wire');
        expect(rig.ev<RemoteStarted>().map((e) => e.token), [2]);
        expect(rig.ev<RemoteFailed>(), isEmpty);
      },
    );

    rigTest('a reload of the refused token is refused again: load clears the '
        'refusal latch', (rig) {
      rig.rendered.add(1);
      rig.r.faults['setUri'] = [
        _fault('SetAVTransportURI', RendererErrorKind.rejected, 716),
        _fault('SetAVTransportURI', RendererErrorKind.rejected, 716),
      ];
      for (var i = 0; i < 2; i++) {
        unawaited(rig.t.load(rig.entry(1), null));
        rig.pump();
      }
      expect(rig.ev<RemoteLoadRefused>().map((e) => (e.token, e.kind)), [
        (1, RefusalKind.refused),
        (1, RefusalKind.refused),
      ]);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('a rejected advance SetURI on a rendered next is a refusal', (rig) {
      rig.rendered.add(2);
      rig.load(1);
      rig.seconds(3);
      rig.r.faults['setUri'] = [
        _fault('SetAVTransportURI', RendererErrorKind.rejected, 716),
      ];
      rig.endTrack();
      rig.seconds(3);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.ev<RemoteLoadRefused>().map((e) => (e.token, e.kind)), [
        (2, RefusalKind.refused),
      ]);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    }, gapless: false);

    rigTest('a rejected advance SetURI on a passthrough next refuses it', (
      rig,
    ) {
      rig.load(1);
      rig.seconds(3);
      rig.r.faults['setUri'] = [
        _fault('SetAVTransportURI', RendererErrorKind.rejected, 716),
      ];
      rig.endTrack();
      rig.seconds(3);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>().single.kind, RefusalKind.refused);
    }, gapless: false);

    rigTest('never PLAYING on a rendered entry: neverStarted, then a retry '
        'load works', (rig) {
      rig.rendered.add(1);
      rig.r.playResults.addAll(List.filled(8, TransportState.stopped));
      rig.load(1, next: null);
      rig.seconds(54);
      expect(rig.count('stop'), 2, reason: 'both recoveries ran first');
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>().map((e) => (e.token, e.kind)), [
        (1, RefusalKind.neverStarted),
      ]);
      final polls = rig.r.calls.length;
      rig.seconds(20);
      expect(rig.r.calls.length, polls, reason: 'polling stopped');
      rig.r.playResults.clear();
      rig.load(2, next: null);
      rig.seconds(3);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [2]);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      rig.r.stalled = true; // the retry's own watchdog is armed again
      rig.seconds(60);
      expect(rig.ev<RemoteFailed>(), hasLength(1));
    });

    rigTest('never PLAYING on a passthrough entry refuses it', (rig) {
      rig.r.playResults.addAll(List.filled(8, TransportState.stopped));
      rig.load(1, next: null);
      rig.seconds(54);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>().single.kind, RefusalKind.neverStarted);
    });

    rigTest('a stall after PLAYING on a rendered entry is a failure', (rig) {
      rig.rendered.add(1);
      rig.load(1, next: null);
      rig.seconds(3);
      rig.r.stalled = true;
      rig.seconds(60);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [1]);
      expect(rig.ev<RemoteFailed>(), hasLength(1));
      expect(rig.ev<RemoteLoadRefused>(), isEmpty);
    });

    rigTest('three timeouts on a rendered entry are a failure', (rig) {
      rig.rendered.add(1);
      rig.load(1, next: null);
      rig.r.faults['positionInfo'] = [
        for (var i = 0; i < 3; i++)
          _fault('GetPositionInfo', RendererErrorKind.timeout),
      ];
      rig.seconds(6);
      expect(rig.ev<RemoteFailed>(), hasLength(1));
      expect(rig.ev<RemoteLoadRefused>(), isEmpty);
    });

    rigTest('after a neverStarted refusal play() does not re-arm: no second '
        'refusal, no RemoteStarted', (rig) {
      rig.rendered.add(1);
      rig.r.playResults.addAll(List.filled(12, TransportState.stopped));
      rig.load(1, next: null);
      rig.seconds(54);
      expect(rig.ev<RemoteLoadRefused>(), hasLength(1));
      unawaited(rig.t.play());
      rig.seconds(60);
      expect(rig.ev<RemoteLoadRefused>(), hasLength(1));
      rig.r.playResults.clear();
      unawaited(rig.t.play());
      rig.seconds(10);
      expect(rig.ev<RemoteStarted>(), isEmpty);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('a flip that stays TRANSITIONING emits no RemoteStarted; PLAYING '
        'then emits it once, after RemoteAdvanced', (rig) {
      rig.load(1);
      rig.seconds(3);
      rig.flip(2);
      rig.r.state = TransportState.transitioning;
      rig.seconds(3);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [1]);
      rig.r.state = TransportState.playing;
      rig.seconds(3);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [1, 2]);
      final order = [
        for (final e in rig.events) ...[
          if (e is RemoteAdvanced) 'adv:${e.token}',
          if (e is RemoteStarted) 'started:${e.token}',
        ],
      ];
      expect(order, ['started:1', 'adv:2', 'started:2']);
    });

    rigTest('a rendered flip that never reaches PLAYING is neverStarted, not '
        'a failure', (rig) {
      rig.rendered.add(2);
      rig.load(1);
      rig.seconds(3);
      rig.r.playResults.addAll(List.filled(12, TransportState.stopped));
      rig.flip(2);
      rig.r.state = TransportState.transitioning;
      rig.seconds(120);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [1]);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>().map((e) => (e.token, e.kind)), [
        (2, RefusalKind.neverStarted),
      ]);
    });

    rigTest('a SetURI rejected during a recovery ends as neverStarted, never '
        'counted', (rig) {
      rig.rendered.add(1);
      rig.r.playResults.addAll(List.filled(12, TransportState.stopped));
      rig.load(1, next: null);
      rig.r.faults['setUri'] = [
        for (var i = 0; i < 2; i++)
          _fault('SetAVTransportURI', RendererErrorKind.rejected, 716),
      ];
      rig.seconds(60);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>().map((e) => (e.token, e.kind)), [
        (1, RefusalKind.neverStarted),
      ]);
    });

    rigTest('a refusal while presenting the current entry is not a refusal of '
        'the previous rendered one', (rig) {
      rig.rendered.addAll([1, 2]);
      rig.load(1, next: null);
      rig.seconds(3);
      rig.rejectTokens.add(2);
      Object? error;
      unawaited(
        rig.t.load(rig.entry(2), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.seconds(1);
      expect(error, isA<RendererException>());
      expect(rig.ev<RemoteLoadRefused>(), isEmpty);
      expect(rig.ev<RemoteFailed>(), hasLength(1));
    });

    rigTest(
      'a manual advance refusal that lands after a takeover is dropped',
      (rig) {
        rig.rendered.add(2);
        rig.load(1);
        rig.seconds(3);
        final gate = rig.r.gates['setUri'] = Completer<void>();
        rig.r.faults['setUri'] = [
          _fault('SetAVTransportURI', RendererErrorKind.rejected, 716),
        ];
        rig.endTrack();
        expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
        rig.gena.controller.add(
          const GenaEvent(
            GenaEventKind.change,
            AvTransportChange(
              transportState: TransportState.stopped,
              currentTrackUri: 'http://other.invalid/x.mp3',
              nextUri: '',
            ),
          ),
        );
        rig.pump();
        expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
        gate.complete();
        rig.seconds(3);
        expect(rig.ev<RemoteLoadRefused>(), isEmpty);
        expect(rig.ev<RemoteFailed>(), isEmpty);
      },
      gapless: false,
      withGena: true,
    );

    rigTest('RemoteStarted: once per load token, again for the next load', (
      rig,
    ) {
      rig.load(1, next: null);
      rig.seconds(5);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [1]);
      rig.load(2, next: null);
      rig.seconds(5);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [1, 2]);
    });

    rigTest('RemoteStarted: a gapless flip starts the next token, after '
        'RemoteAdvanced', (rig) {
      rig.load(1);
      rig.seconds(3);
      rig.flip(2);
      rig.seconds(3);
      expect(rig.events.whereType<RemoteStarted>().map((e) => e.token), [1, 2]);
      final order = [
        for (final e in rig.events) ...[
          if (e is RemoteAdvanced) 'adv:${e.token}',
          if (e is RemoteStarted) 'started:${e.token}',
        ],
      ];
      expect(order, ['started:1', 'adv:2', 'started:2']);
    });
  });

  group('SetNext support and manual advance', () {
    rigTest('401 on SetNext: manual advance at the end, persisted false', (
      rig,
    ) {
      rig.r.faults['setNext'] = [
        for (var i = 0; i < 2; i++) // the clear, then the real SetNext
          _fault(
            'SetNextAVTransportURI',
            RendererErrorKind.notImplemented,
            401,
          ),
      ];
      rig.load(1);
      rig.seconds(3);
      rig.endTrack();
      rig.seconds(3);
      expect(rig.persisted, [false]);
      expect(rig.count('setNext'), 2);
      expect(rig.cmds.skip(rig.cmds.indexOf('setNext:${rig.u(2)}')), [
        'setNext:${rig.u(2)}',
        'setUri:${rig.u(2)}',
        'play',
      ]);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    });

    rigTest('a manual advance overtaken by a stop during its SetURI sends no '
        'Play', (rig) {
      rig.r.faults['setNext'] = [
        for (var i = 0; i < 2; i++)
          _fault(
            'SetNextAVTransportURI',
            RendererErrorKind.notImplemented,
            401,
          ),
      ];
      rig.load(1);
      rig.seconds(3);
      rig.r.delays['setUri'] = const Duration(seconds: 4);
      rig.endTrack();
      rig.seconds(1);
      expect(rig.cmds, contains('setUri:${rig.u(2)}'));
      unawaited(rig.t.stop());
      rig.seconds(10);
      final after = rig.cmds.skip(rig.cmds.indexOf('setUri:${rig.u(2)}'));
      expect(after, isNot(contains('play')));
      expect(after, contains('stop'));
    });

    rigTest('501 on SetNext: manual advance, not persisted', (rig) {
      rig.r.faults['setNext'] = [
        for (var i = 0; i < 2; i++) // the clear, then the real SetNext
          _fault('SetNextAVTransportURI', RendererErrorKind.transient, 501),
      ];
      rig.load(1);
      rig.seconds(3);
      rig.endTrack();
      rig.seconds(3);
      expect(rig.persisted, isEmpty);
      // Clear + refused push, then the manual advance clears again: a
      // transient refusal does not prove the renderer holds no Next.
      expect(rig.count('setNext'), 3);
      expect(rig.count('setUri'), 2);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    });

    rigTest('empty readback: one manual advance, persisted false', (rig) {
      rig.r.acceptNext = false;
      rig.load(1);
      rig.seconds(4);
      expect(rig.persisted, [false]);
      rig.endTrack();
      rig.seconds(3);
      expect(rig.persisted, [false]);
      expect(rig.count('setUri'), 2);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    });

    rigTest('SetNext 1 s before the end, end-ignored: manual, not persisted', (
      rig,
    ) {
      rig.load(1, next: null);
      rig.r.position = const Duration(seconds: 176);
      rig.seconds(1);
      unawaited(rig.t.setNext(rig.entry(2)));
      rig.seconds(2);
      expect(rig.count('setNext'), 2); // the load's clear + the real one
      rig.endTrack();
      rig.seconds(3);
      expect(rig.persisted, isEmpty);
      expect(rig.count('setUri'), 2);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    });

    rigTest('end-ignored after a readback 10 s+ before the end: persisted', (
      rig,
    ) {
      rig.load(1);
      rig.seconds(4);
      rig.endTrack();
      rig.seconds(3);
      expect(rig.persisted, [false]);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    });

    rigTest('end-ignored on a baked boundary after a readback 10 s+ early: '
        'SetNext stays supported, T is loaded by hand (BE-31 C)', (rig) {
      rig.baked.add(2);
      rig.load(1);
      rig.seconds(4);
      expect(
        rig.t.confirmedRemaining,
        greaterThan(const Duration(seconds: 10)),
      );
      rig.endTrack();
      rig.seconds(3);
      expect(rig.persisted, isEmpty);
      expect(rig.t.setNextSupported, isTrue, reason: 'a miss is only counted');
      expect(rig.setNextOffs, 0);
      expect(rig.bakedManual, 1);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    });

    rigTest('end-ignored on a plain boundary with a tail slot still persists '
        '(BE-31 C fix 2)', (rig) {
      rig.tailed.add(2); // a tail slot, but no head trim: not baked
      rig.load(1);
      rig.seconds(4);
      rig.endTrack();
      rig.seconds(3);
      expect(rig.persisted, [false]);
      expect(rig.t.setNextSupported, isFalse);
      expect(rig.bakedManual, 0);
    });

    rigTest('a transient GetMediaInfo failure never marks readback broken '
        '(BE-31 C fix 4)', (rig) {
      rig.r.faults['mediaInfo'] = [
        _fault('GetMediaInfo', RendererErrorKind.timeout),
      ];
      rig.load(1);
      rig.seconds(4);
      expect(rig.r.faults['mediaInfo'], isEmpty, reason: 'the read failed');
      expect(rig.t.readbackWorks, isTrue);
    });

    rigTest('GetMediaInfo NOT_IMPLEMENTED marks readback broken '
        '(BE-31 C fix 4)', (rig) {
      rig.r.faults['mediaInfo'] = [
        _fault('GetMediaInfo', RendererErrorKind.notImplemented, 401),
      ];
      rig.load(1);
      rig.seconds(4);
      expect(rig.t.readbackWorks, isFalse);
    });

    rigTest('a 401 on SetNext tells the controller at once (BE-31 C fix 5)', (
      rig,
    ) {
      rig.r.faults['setNext'] = [
        for (var i = 0; i < 2; i++)
          _fault(
            'SetNextAVTransportURI',
            RendererErrorKind.notImplemented,
            401,
          ),
      ];
      rig.load(1);
      rig.seconds(3);
      expect(rig.t.setNextSupported, isFalse);
      expect(rig.setNextOffs, 1);
    });

    rigTest('a paced start is counted, a plain one is not (BE-31 C fix 3)', (
      rig,
    ) {
      rig.tailed.add(1);
      rig.load(1, next: null);
      rig.seconds(3);
      expect(rig.pacedStarts, 1);
    });

    rigTest('a plain start is not a paced start (BE-31 C fix 3)', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      expect(rig.pacedStarts, 0);
    });

    rigTest('readbackWorks follows GetMediaInfo (BE-31 C)', (rig) {
      expect(rig.t.readbackWorks, isTrue);
      rig.r.mediaNext = 'NOT_IMPLEMENTED';
      rig.load(1);
      rig.seconds(4);
      expect(rig.t.readbackWorks, isFalse);
      expect(rig.t.confirmedRemaining, Duration.zero);
    });

    rigTest('a flip onto T that never reaches PLAYING refuses T neverStarted '
        '(BE-31 C note 4)', (rig) {
      rig.baked.add(2);
      rig.load(1);
      rig.seconds(3);
      rig.r.playResults.addAll(List.filled(12, TransportState.stopped));
      rig.flip(2);
      rig.r.state = TransportState.transitioning;
      rig.seconds(120);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>().map((e) => (e.token, e.kind)), [
        (2, RefusalKind.neverStarted),
      ]);
      expect(rig.stalls, [true], reason: 'one episode, T is a paced entry');
    });

    rigTest('a stall on a plain entry reports unpaced (BE-31 C)', (rig) {
      rig.load(1);
      rig.seconds(3);
      rig.r.stalled = true;
      rig.seconds(40);
      expect(rig.stalls, isNotEmpty);
      expect(rig.stalls, everyElement(isFalse));
    });

    rigTest('gapless off: no SetNext, manual advance at the end', (rig) {
      rig.load(1);
      rig.seconds(4);
      expect(rig.count('setNext'), 0);
      rig.endTrack();
      rig.seconds(3);
      expect(rig.count('setUri'), 2);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    }, gapless: false);

    rigTest('supportsSetNext false: no SetNext, manual advance', (rig) {
      rig.load(1);
      rig.seconds(4);
      expect(rig.count('setNext'), 0);
      rig.endTrack();
      rig.seconds(3);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    }, supportsSetNext: false);

    rigTest('no SetNext before PLAYING; stop_before_load stops first', (rig) {
      rig.r.playResults.add(TransportState.stopped);
      rig.load(1);
      rig.seconds(3);
      expect(rig.cmds, ['stop', 'setUri:${rig.u(1)}', 'setNext:', 'play']);
      rig.r.state = TransportState.playing;
      rig.seconds(2);
      expect(rig.cmds.last, 'setNext:${rig.u(2)}');
    }, flags: {'stop_before_load'});

    rigTest('paused load: SetNext waits for the first play', (rig) {
      rig.load(1, play: false);
      rig.seconds(3);
      expect(rig.cmds, ['setUri:${rig.u(1)}', 'setNext:']);
      unawaited(rig.t.play());
      rig.seconds(3);
      expect(rig.cmds.last, 'setNext:${rig.u(2)}');
    });
  });

  group('stale NextURI clear', () {
    const stale = 'http://lan/dead/1';
    List<String> clears(Rig rig) =>
        rig.cmds.where((c) => c == 'setNext:').toList();

    rigTest('load clears a stale renderer Next before Play', (rig) {
      rig.r.keepNextOnSetUri = true;
      rig.r.nextUri = stale;
      rig.load(1, next: null);
      rig.seconds(3);
      expect(rig.cmds, ['setUri:${rig.u(1)}', 'setNext:', 'play']);
      expect(rig.r.nextUri, isEmpty, reason: 'nothing stale left to flip to');
      rig.endTrack();
      rig.seconds(3);
      expect(rig.ev<RemoteAdvanced>(), isEmpty);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    rigTest(
      'load with a next: clear precedes Play, real SetNext after PLAYING',
      (rig) {
        rig.r.keepNextOnSetUri = true;
        rig.r.nextUri = stale;
        rig.load(1);
        rig.seconds(3);
        expect(rig.cmds, [
          'setUri:${rig.u(1)}',
          'setNext:',
          'play',
          'setNext:${rig.u(2)}',
        ]);
        expect(rig.r.nextUri, rig.u(2));
      },
    );

    rigTest('load at 1:30: clear precedes the first Play', (rig) {
      rig.r.keepNextOnSetUri = true;
      rig.r.nextUri = stale;
      rig.load(1, next: null, position: const Duration(seconds: 90));
      rig.seconds(3);
      expect(rig.cmds.take(4), [
        'setUri:${rig.u(1)}',
        'setNext:',
        'play',
        'seek:90',
      ]);
      expect(rig.r.nextUri, isEmpty);
    });

    rigTest('manual advance clears before Play', (rig) {
      rig.r.keepNextOnSetUri = true;
      rig.load(1, next: null);
      rig.r.position = const Duration(seconds: 176);
      rig.seconds(1);
      unawaited(rig.t.setNext(rig.entry(2)));
      rig.seconds(2);
      rig.endTrack();
      rig.seconds(3);
      expect(rig.cmds.skip(rig.cmds.indexOf('setNext:${rig.u(2)}')), [
        'setNext:${rig.u(2)}',
        'setUri:${rig.u(2)}',
        'setNext:',
        'play',
      ]);
      expect(rig.r.nextUri, isEmpty);
    });

    rigTest('recovery reload clears before Play', (rig) {
      rig.r.keepNextOnSetUri = true;
      rig.r.playResults.add(TransportState.transitioning);
      rig.load(1, next: null);
      rig.seconds(17);
      final stop = rig.cmds.indexOf('stop');
      expect(rig.cmds.skip(stop).take(4), [
        'stop',
        'setUri:${rig.u(1)}',
        'setNext:',
        'play',
      ]);
    });

    rigTest('gapless off: no SetNext call at all', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      expect(rig.count('setNext'), 0);
    }, gapless: false);

    rigTest('supportsSetNext false: no SetNext call at all', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      expect(rig.count('setNext'), 0);
    }, supportsSetNext: false);

    rigTest(
      'a failing clear: load still plays, flags untouched, real SetNext follows',
      (rig) {
        rig.r.faults['setNext'] = [
          _fault(
            'SetNextAVTransportURI',
            RendererErrorKind.notImplemented,
            401,
          ),
        ];
        rig.load(1);
        rig.seconds(3);
        expect(rig.cmds, [
          'setUri:${rig.u(1)}',
          'setNext:',
          'play',
          'setNext:${rig.u(2)}',
        ]);
        expect(rig.persisted, isEmpty);
        expect(rig.t.setNextSupported, isTrue);
        expect(clears(rig), hasLength(1));
        expect(rig.ev<RemoteFailed>(), isEmpty);
      },
    );

    rigTest('a timing-out clear: load still plays, real SetNext follows', (
      rig,
    ) {
      rig.r.faults['setNext'] = [
        _fault('SetNextAVTransportURI', RendererErrorKind.timeout),
      ];
      rig.load(1);
      rig.seconds(3);
      expect(rig.cmds, [
        'setUri:${rig.u(1)}',
        'setNext:',
        'play',
        'setNext:${rig.u(2)}',
      ]);
      expect(rig.persisted, isEmpty);
      expect(rig.t.setNextSupported, isTrue);
      // A hung clear is not paid again before every Play this session.
      rig.load(3, next: null);
      rig.seconds(3);
      expect(clears(rig), hasLength(1));
    });

    rigTest('a transient SetNext refusal does not stop the clear', (rig) {
      rig.r.keepNextOnSetUri = true;
      rig.load(1);
      rig.seconds(3);
      expect(rig.r.nextUri, rig.u(2));
      rig.r.faults['setNext'] = [
        _fault('SetNextAVTransportURI', RendererErrorKind.transient, 501),
      ];
      unawaited(rig.t.setNext(rig.entry(3)));
      rig.seconds(3);
      rig.load(4, next: null);
      rig.seconds(3);
      expect(rig.cmds.skip(rig.cmds.indexOf('setUri:${rig.u(4)}')).take(3), [
        'setUri:${rig.u(4)}',
        'setNext:',
        'play',
      ]);
      expect(rig.r.nextUri, isEmpty, reason: 'u2 pushed earlier is gone');
    });

    rigTest('a late hand-off near the end advances, never to a stale Next', (
      rig,
    ) {
      rig.r.keepNextOnSetUri = true;
      rig.r.nextUri = stale;
      rig.load(1, position: const Duration(seconds: 176));
      rig.endTrack();
      rig.seconds(3);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.cmds, isNot(contains('setUri:$stale')));
    });
  });

  group('load', () {
    rigTest('start at 1:30 waits for PLAYING before the Seek', (rig) {
      rig.r.playingAfter = const Duration(seconds: 2);
      rig.load(1, next: null, position: const Duration(seconds: 90));
      rig.seconds(5);
      expect(rig.cmds, ['setUri:${rig.u(1)}', 'setNext:', 'play', 'seek:90']);
      final play = rig.r.callTimes['play']!.first;
      expect(
        rig.r.callTimes['seek']!.first - play >= const Duration(seconds: 2),
        isTrue,
      );
    });

    rigTest('a SetNext while the renderer is not playing waits', (rig) {
      rig.load(1, next: null, play: false);
      unawaited(rig.t.setNext(rig.entry(3)));
      rig.seconds(3);
      expect(rig.cmds.where((c) => c.startsWith('setNext')), ['setNext:']);
      unawaited(rig.t.play());
      rig.seconds(3);
      expect(rig.cmds.where((c) => c.startsWith('setNext')), [
        'setNext:',
        'setNext:${rig.u(3)}',
      ]);
    });

    rigTest('start at 1:30 paused: Play, Seek, Pause', (rig) {
      rig.load(
        1,
        next: null,
        position: const Duration(seconds: 90),
        play: false,
      );
      rig.seconds(1);
      expect(rig.cmds, [
        'setUri:${rig.u(1)}',
        'setNext:',
        'play',
        'seek:90',
        'pause',
      ]);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    rigTest('position 0 and paused: SetURI only', (rig) {
      rig.load(1, next: null, play: false);
      rig.seconds(6);
      expect(rig.cmds, ['setUri:${rig.u(1)}', 'setNext:']);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    rigTest('a rejected SetURI refuses the song and does not throw', (rig) {
      rig.r.faults['setUri'] = [
        _fault('SetAVTransportURI', RendererErrorKind.rejected, 716),
      ];
      Object? error;
      unawaited(
        rig.t.load(rig.entry(1), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.pump();
      expect(error, isNull);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>().single.kind, RefusalKind.refused);
    });

    rigTest('pause on a stopped renderer (501) is swallowed', (rig) {
      rig.load(1, next: null);
      rig.r.faults['pause'] = [
        _fault('Pause', RendererErrorKind.transient, 501),
      ];
      Object? error;
      var done = false;
      unawaited(
        rig.t.pause().then(
          (_) {
            done = true;
          },
          onError: (Object e) {
            error = e;
          },
        ),
      );
      rig.pump();
      expect(done, isTrue);
      expect(error, isNull);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('seek goes to the renderer', (rig) {
      rig.load(1, next: null);
      unawaited(rig.t.seek(const Duration(seconds: 30)));
      rig.pump();
      expect(rig.count('seek'), 1);
      expect(rig.r.calls, contains('seek:30'));
    });

    // BE-30 (Samsung Odyssey G9): after SetAVTransportURI on a playing TV the
    // renderer is TRANSITIONING and answers Play with 701 for a moment; a
    // manual skip must not end the cast over it.
    void skipWithPlayRefused(Rig rig, int refusals) {
      rig.load(1, next: null);
      rig.seconds(5);
      rig.r.faults['play'] = [
        for (var i = 0; i < refusals; i++)
          _fault('Play', RendererErrorKind.transient, 701),
      ];
      Object? error;
      unawaited(
        rig.t.load(rig.entry(2), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.seconds(3);
      expect(error, isNull);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.count('play'), 2 + refusals);
      expect(rig.r.currentUri, rig.u(2));
      expect(rig.r.state, TransportState.playing);
    }

    rigTest(
      'a skip whose Play is refused 701 once is retried (BE-30)',
      (rig) => skipWithPlayRefused(rig, 1),
    );

    rigTest(
      'a skip whose Play is refused 701 for ~1 s is retried (BE-30)',
      (rig) => skipWithPlayRefused(rig, 2),
    );

    void refuse(Rig rig, String name, int times, [int code = 701]) {
      rig.r.faults[name] = [
        for (var i = 0; i < times; i++)
          _fault(name, RendererErrorKind.transient, code),
      ];
    }

    rigTest('a 701 that outlasts the budget still hands back (BE-30)', (rig) {
      rig.load(1, next: null);
      rig.seconds(5);
      refuse(rig, 'play', 40);
      Object? error;
      unawaited(
        rig.t.load(rig.entry(2), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.seconds(8);
      expect(error, isA<RendererException>());
      expect(rig.ev<RemoteFailed>(), hasLength(1));
      // 1 earlier Play + a resend every 0.5 s for 5 s.
      expect(rig.count('play'), inInclusiveRange(1 + 10, 1 + 11));
    });

    rigTest('a skip during the 701 retry takes over (BE-30)', (rig) {
      rig.load(1, next: null);
      rig.seconds(5);
      refuse(rig, 'play', 4);
      Object? error;
      unawaited(
        rig.t.load(rig.entry(2), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.pump(const Duration(milliseconds: 700));
      unawaited(
        rig.t.load(rig.entry(3), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.seconds(5);
      expect(error, isNull);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      // Entry 2: Play at 0 and 0.5 s, none after the skip; entry 3 eats the
      // two refusals left, then plays.
      expect(rig.count('play'), 1 + 2 + 3);
      expect(rig.r.currentUri, rig.u(3));
      expect(rig.r.state, TransportState.playing);
    });

    rigTest('stop() during the 701 retry ends it quietly (BE-30)', (rig) {
      rig.load(1, next: null);
      rig.seconds(5);
      refuse(rig, 'play', 40);
      Object? error;
      unawaited(
        rig.t.load(rig.entry(2), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.seconds(1);
      unawaited(rig.t.stop());
      rig.seconds(8);
      expect(error, isNull);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(
        rig.cmds.lastIndexOf('play'),
        lessThan(rig.cmds.lastIndexOf('stop')),
      );
    });

    rigTest('dispose during the 701 retry sends no more Plays (BE-30)', (rig) {
      rig.load(1, next: null);
      rig.seconds(5);
      refuse(rig, 'play', 40);
      Object? error;
      unawaited(
        rig.t.load(rig.entry(2), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.seconds(1);
      rig.done();
      final plays = rig.count('play');
      rig.seconds(8);
      expect(error, isNull);
      expect(rig.count('play'), plays);
    });

    rigTest('a track end with Play refused 701 still advances (BE-30)', (rig) {
      rig.load(1);
      rig.seconds(3);
      refuse(rig, 'play', 2);
      rig.endTrack();
      rig.seconds(4);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.count('play'), 1 + 3);
      expect(rig.r.state, TransportState.playing);
    }, gapless: false);

    for (final (code, kind) in [
      (714, RendererErrorKind.rejected),
      (501, RendererErrorKind.transient),
    ]) {
      rigTest('Play refused $code refuses at once, no resend (BE-30)', (rig) {
        rig.load(1, next: null);
        rig.seconds(3);
        final before = rig.count('play');
        rig.r.faults['play'] = [_fault('Play', kind, code)];
        Object? error;
        unawaited(
          rig.t.load(rig.entry(2), null).catchError((Object e) {
            error = e;
          }),
        );
        rig.seconds(3);
        expect(error, isNull);
        expect(rig.ev<RemoteFailed>(), isEmpty);
        expect(rig.ev<RemoteLoadRefused>().single.token, 2);
        expect(rig.count('play'), before + 1);
      });
    }

    rigTest('pause refused 701 once is resent (BE-30)', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      refuse(rig, 'pause', 1);
      unawaited(rig.t.pause());
      rig.seconds(2);
      expect(rig.count('pause'), 2);
      expect(rig.r.state, TransportState.pausedPlayback);
    });

    rigTest('a persistent 701 on a user pause gives up under 2.8 s', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      refuse(rig, 'pause', 40);
      final before = rig.count('pause');
      unawaited(rig.t.pause());
      rig.seconds(6);
      final sent = rig.count('pause') - before;
      expect(sent, inInclusiveRange(4, 6));
      expect(
        rig.r.callTimes['pause']!.last - rig.r.callTimes['pause']![before],
        lessThan(const Duration(milliseconds: 2800)),
      );
    });

    rigTest('a persistent 701 on a user play gives up under 2.8 s', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      unawaited(rig.t.pause());
      rig.seconds(1);
      refuse(rig, 'play', 40);
      final before = rig.count('play');
      final start = rig.async.elapsed;
      unawaited(rig.t.pause());
      unawaited(rig.t.play());
      rig.seconds(8);
      expect(rig.count('play') - before, inInclusiveRange(2, 6));
      expect(
        rig.r.callTimes['play']!.last - start,
        lessThan(const Duration(milliseconds: 2800)),
      );
    });

    rigTest('a skip during a user pause retry loads within 0.6 s', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      refuse(rig, 'pause', 40);
      unawaited(rig.t.pause());
      rig.pump(const Duration(milliseconds: 700));
      final at = rig.async.elapsed;
      unawaited(rig.t.load(rig.entry(2), null).catchError((_) {}));
      rig.seconds(3);
      final setUris = rig.r.callTimes['setUri']!;
      expect(setUris, hasLength(2));
      expect(setUris.last - at, lessThan(const Duration(milliseconds: 600)));
      expect(rig.r.currentUri, rig.u(2));
    });

    rigTest('a skip during a user play retry loads within 0.6 s', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      unawaited(rig.t.pause());
      rig.seconds(2);
      refuse(rig, 'play', 40);
      final before = rig.count('play');
      unawaited(rig.t.play());
      rig.pump(const Duration(milliseconds: 700));
      expect(rig.count('play') - before, greaterThan(1));
      final at = rig.async.elapsed;
      unawaited(rig.t.load(rig.entry(2), null).catchError((_) {}));
      rig.seconds(3);
      final setUris = rig.r.callTimes['setUri']!;
      expect(setUris, hasLength(2));
      expect(setUris.last - at, lessThan(const Duration(milliseconds: 600)));
    });

    rigTest('a skip during a recovery Play 701 retry loads within 0.6 s', (
      rig,
    ) {
      rig.r.playResults.add(TransportState.transitioning);
      rig.load(1, next: null);
      rig.seconds(14);
      refuse(rig, 'play', 40);
      for (var i = 0; i < 6 && rig.count('stop') == 0; i++) {
        rig.seconds(1);
      }
      expect(rig.count('stop'), 1, reason: 'a recovery started');
      rig.pump(const Duration(milliseconds: 2300));
      expect(rig.count('play'), greaterThan(2), reason: 'Play is retrying');
      final at = rig.async.elapsed;
      unawaited(rig.t.load(rig.entry(2), null).catchError((_) {}));
      rig.seconds(3);
      final setUris = rig.r.callTimes['setUri']!;
      expect(setUris, hasLength(3));
      expect(setUris.last - at, lessThan(const Duration(milliseconds: 600)));
    });

    rigTest('pause refused 501 is sent once (BE-30)', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      refuse(rig, 'pause', 1, 501);
      unawaited(rig.t.pause());
      rig.seconds(2);
      expect(rig.count('pause'), 1);
    });

    rigTest('start paused at 1:30 with Pause refused 701 resends it (BE-30)', (
      rig,
    ) {
      refuse(rig, 'pause', 1);
      rig.load(
        1,
        next: null,
        position: const Duration(seconds: 90),
        play: false,
      );
      rig.seconds(2);
      expect(rig.cmds, [
        'setUri:${rig.u(1)}',
        'setNext:',
        'play',
        'seek:90',
        'pause',
        'pause',
      ]);
      expect(rig.r.state, TransportState.pausedPlayback);
    });

    rigTest('play() refused 701 once is resent (BE-30)', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      unawaited(rig.t.pause());
      rig.seconds(2);
      refuse(rig, 'play', 1);
      final before = rig.count('play');
      unawaited(rig.t.play());
      rig.seconds(2);
      expect(rig.count('play'), before + 2);
      expect(rig.r.state, TransportState.playing);
    });
  });

  group('watchdog', () {
    rigTest('a 404 wedge: two recoveries, then refused', (rig) {
      rig.r.stalled = true;
      rig.load(1, next: null);
      rig.seconds(14);
      expect(rig.count('stop'), 0);
      rig.seconds(40);
      expect(rig.count('stop'), 2);
      expect(rig.count('setUri'), 3);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>().single.kind, RefusalKind.neverStarted);
      final calls = rig.r.calls.length;
      rig.seconds(20);
      expect(rig.r.calls.length, calls, reason: 'no polling after a refusal');
    });

    rigTest('TRANSITIONING for 15 s: recovery', (rig) {
      rig.r.playResults.add(TransportState.transitioning);
      rig.load(1, next: null);
      rig.seconds(14);
      expect(rig.count('stop'), 0);
      rig.seconds(3);
      expect(rig.count('stop'), 1);
      rig.seconds(30);
      expect(rig.count('stop'), 1);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('a 6 s buffering stall does nothing', (rig) {
      rig.load(1, next: null);
      rig.seconds(5);
      rig.r.stalled = true;
      rig.seconds(6);
      rig.r.stalled = false;
      rig.seconds(10);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('a healthy track after an advance is kept', (rig) {
      rig.load(1);
      rig.seconds(100);
      rig.flip(2);
      rig.seconds(20);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('our own STOPPED during a recovery is not a takeover', (rig) {
      rig.load(1, next: null);
      rig.seconds(20);
      rig.r.stalled = true;
      rig.r.playingAfter = const Duration(milliseconds: 4500);
      void stopped() => rig.gena.controller.add(
        const GenaEvent(
          GenaEventKind.change,
          AvTransportChange(transportState: TransportState.stopped),
        ),
      );
      rig.r.onStop = () {
        rig.r.onStop = null;
        Timer(const Duration(milliseconds: 500), stopped);
        Timer(const Duration(seconds: 4), stopped);
      };
      rig.seconds(20);
      expect(rig.count('stop'), 1);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    }, withGena: true);

    rigTest('a dropped start Seek is repeated before the Pause', (rig) {
      rig.r.dropSeeks = 1;
      rig.load(
        1,
        next: null,
        position: const Duration(seconds: 30),
        play: false,
      );
      rig.seconds(3);
      expect(rig.cmds, [
        'setUri:${rig.u(1)}',
        'setNext:',
        'play',
        'seek:30',
        'seek:30',
        'pause',
      ]);
      expect(rig.r.position, const Duration(seconds: 30));
      final seeks = rig.r.callTimes['seek']!;
      expect(seeks[1] - seeks[0], const Duration(milliseconds: 300));
    });

    rigTest('a dropped start Seek while playing lands near the start', (rig) {
      rig.r.dropSeeks = 1;
      rig.load(1, next: null, position: const Duration(seconds: 30));
      rig.pump(const Duration(milliseconds: 400));
      expect(rig.count('seek'), 2);
      expect(rig.r.position, const Duration(seconds: 30));
    });

    rigTest('a dropped recovery Seek is repeated', (rig) {
      rig.load(1, next: null);
      rig.seconds(41);
      rig.r.stalled = true;
      final stalledAt = rig.r.position.inSeconds;
      rig.r.dropSeeks = 1;
      rig.seconds(14);
      expect(rig.count('stop'), 1);
      expect(rig.r.calls.where((c) => c == 'seek:$stalledAt').length, 2);
      expect(rig.r.position.inSeconds, stalledAt);
    });

    rigTest('a Seek that is always dropped: an unchanged readback ends it', (
      rig,
    ) {
      rig.r.stalled = true;
      rig.r.dropSeeks = 100;
      rig.load(
        1,
        next: null,
        position: const Duration(seconds: 30),
        play: false,
      );
      rig.seconds(6);
      expect(rig.count('seek'), 2);
      expect(rig.cmds.last, 'pause');
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('Apply now restart: a dropped start Seek is not verified by a '
        'readback of the old track', (rig) {
      rig.load(1, next: null);
      rig.seconds(30);
      final at = rig.r.position;
      rig.r.staleReadsAfterSetUri = 1;
      rig.r.dropSeeks = 1;
      rig.load(2, next: null, position: at);
      rig.seconds(3);
      expect(
        rig.r.calls.where((c) => c.startsWith('seek:')).length,
        greaterThanOrEqualTo(2),
        reason: 'the readback named the old track: the Seek must be resent',
      );
      expect(rig.r.position.inSeconds, greaterThanOrEqualTo(at.inSeconds));
    });

    rigTest('a readback with no trackUri still verifies', (rig) {
      rig.r.omitTrackUri = true;
      rig.load(1, next: null, position: const Duration(seconds: 30));
      rig.seconds(3);
      expect(rig.count('seek'), 1);
      expect(rig.r.position, greaterThanOrEqualTo(const Duration(seconds: 30)));
    });

    rigTest('a renderer that always reads 0:00:00: two Seeks, then Pause', (
      rig,
    ) {
      rig.r.zeroPosition = true;
      rig.load(
        1,
        next: null,
        position: const Duration(seconds: 30),
        play: false,
      );
      rig.seconds(6);
      expect(rig.count('seek'), 2);
      expect(rig.cmds.last, 'pause');
    });

    rigTest('slow readbacks: the 3 s window stops the retries', (rig) {
      rig.r.dropSeeks = 100;
      rig.r.delays['positionInfo'] = const Duration(milliseconds: 1500);
      rig.load(
        1,
        next: null,
        position: const Duration(seconds: 30),
        play: false,
      );
      rig.seconds(6); // the playing position keeps changing between readbacks
      expect(rig.count('seek'), 2);
      expect(
        rig.r.callTimes['pause']!.first <= const Duration(milliseconds: 3400),
        isTrue,
      );
    });

    rigTest('no position to verify with: one Seek, no retry', (rig) {
      rig.r.nullPosition = true;
      rig.r.dropSeeks = 1;
      rig.load(
        1,
        next: null,
        position: const Duration(seconds: 30),
        play: false,
      );
      rig.seconds(3);
      expect(rig.count('seek'), 1);
      expect(rig.cmds.last, 'pause');
    });

    rigTest('recovery Seek waits for PLAYING; 701 is retried once', (rig) {
      rig.load(1, next: null);
      rig.seconds(41);
      rig.r.stalled = true;
      final stalledAt = rig.r.position.inSeconds;
      rig.r.playingAfter = const Duration(seconds: 2);
      rig.r.faults['seek'] = [_fault('Seek', RendererErrorKind.transient, 701)];
      rig.seconds(14);
      expect(rig.count('stop'), 1);
      expect(rig.count('seek'), 2);
      expect(rig.r.calls, contains('seek:$stalledAt'));
      final play = rig.r.callTimes['play']!.last;
      expect(
        rig.r.callTimes['seek']!.first - play >= const Duration(seconds: 2),
        isTrue,
      );
    });
  });

  group('reachability', () {
    rigTest('one failed call does nothing, three fail the session', (rig) {
      rig.load(1, next: null);
      rig.r.faults['positionInfo'] = [
        _fault('GetPositionInfo', RendererErrorKind.timeout),
      ];
      rig.seconds(4);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      rig.r.faults['positionInfo'] = [
        for (var i = 0; i < 3; i++)
          _fault('GetPositionInfo', RendererErrorKind.timeout),
      ];
      rig.seconds(5);
      expect(rig.ev<RemoteFailed>(), hasLength(1));
    });

    rigTest('a SOAP fault means reachable: three faults do not fail', (rig) {
      rig.load(1, next: null);
      rig.r.faults['positionInfo'] = [
        for (var i = 0; i < 4; i++)
          _fault('GetPositionInfo', RendererErrorKind.transient, 501),
      ];
      rig.seconds(6);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });
  });

  group('advance sources', () {
    rigTest('GENA gave up: polling still advances exactly once', (rig) {
      rig.load(1);
      rig.seconds(5);
      rig.gena.controller.add(const GenaEvent(GenaEventKind.gaveUp));
      rig.seconds(60);
      rig.flip(2);
      rig.seconds(10);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.gena.starts, 1);
    }, withGena: true);

    rigTest('GENA flip and poll flip give one advance', (rig) {
      rig.load(1);
      rig.seconds(100);
      rig.gena.controller.add(
        GenaEvent(
          GenaEventKind.change,
          AvTransportChange(
            transportState: TransportState.playing,
            currentTrackUri: rig.u(2),
            nextUri: '',
          ),
        ),
      );
      rig.flip(2);
      rig.seconds(10);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    }, withGena: true);

    rigTest('a GENA resync polls at once', (rig) {
      rig.load(1);
      rig.seconds(3);
      final before = rig.r.calls.where((c) => c == 'positionInfo').length;
      rig.gena.controller.add(const GenaEvent(GenaEventKind.resync));
      rig.pump();
      expect(rig.r.calls.where((c) => c == 'positionInfo').length, before + 1);
    }, withGena: true);

    GenaEvent staleSnapshot(GenaEventKind kind) => GenaEvent(
      kind,
      const AvTransportChange(
        transportState: TransportState.stopped,
        currentTrackUri: 'http://old-session.invalid/track.mp3',
        nextUri: '',
      ),
    );

    rigTest('a resync snapshot of a stale URI is no takeover, it polls', (rig) {
      rig.load(1);
      final before = rig.r.calls.where((c) => c == 'positionInfo').length;
      rig.gena.controller.add(staleSnapshot(GenaEventKind.resync));
      rig.pump();
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      expect(rig.r.calls.where((c) => c == 'positionInfo').length, before + 1);
    }, withGena: true);

    rigTest(
      'a poll that still shows a foreign URI after a resync is a takeover',
      (rig) {
        rig.load(1);
        rig.gena.controller.add(staleSnapshot(GenaEventKind.resync));
        rig.pump();
        expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
        rig.r.trackUri = 'http://old-session.invalid/track.mp3';
        rig.seconds(2);
        expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
      },
      withGena: true,
    );

    rigTest('a resync during load polls only after SetAVTransportURI', (rig) {
      rig.r.trackUri = 'http://old-session.invalid/track.mp3';
      final gate = rig.r.gates['setUri'] = Completer<void>();
      rig.load(1);
      rig.gena.controller.add(staleSnapshot(GenaEventKind.resync));
      rig.pump();
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      expect(rig.r.calls.where((c) => c == 'positionInfo'), isEmpty);
      gate.complete();
      rig.seconds(2);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      final calls = rig.r.calls;
      final poll = calls.indexOf('positionInfo');
      expect(poll, greaterThan(calls.indexOf('play')));
      expect(calls.indexWhere((c) => c.startsWith('setUri')), lessThan(poll));
    }, withGena: true);

    /// The cast deck's order: load without Play, a resync poll queued ahead of
    /// the separate play() on the lane.
    void pausedLoadThenPlay(Rig rig) {
      rig.r.trackUriOnPlay = true;
      rig.r.trackUri = 'http://old-session.invalid/track.mp3';
      final gate = rig.r.gates['setUri'] = Completer<void>();
      rig.load(1, next: null, play: false);
      rig.gena.controller.add(staleSnapshot(GenaEventKind.resync));
      rig.pump();
      unawaited(rig.t.play());
      gate.complete();
    }

    rigTest('a resync poll between a paused load and play is no takeover '
        '(stale CurrentTrackURI)', (rig) {
      pausedLoadThenPlay(rig);
      rig.seconds(2);
      final calls = rig.r.calls;
      expect(
        calls.indexOf('positionInfo'),
        inInclusiveRange(
          calls.indexWhere((c) => c.startsWith('setUri')),
          calls.indexOf('play'),
        ),
        reason: 'the poll ran between SetURI and Play',
      );
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      expect(rig.r.state, TransportState.playing);
    }, withGena: true);

    rigTest(
      'a STOPPED poll with a foreign track URI and a foreign current URI is '
      'still a takeover',
      (rig) {
        rig.load(1);
        rig.r.state = TransportState.stopped;
        rig.r.trackUri = rig.r.currentUri = 'http://other.invalid/x.mp3';
        rig.seconds(2);
        expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
      },
      withGena: true,
    );

    rigTest(
      'a PLAYING poll with a foreign track URI is a takeover even when the '
      'current URI is ours',
      (rig) {
        rig.load(1);
        rig.r.trackUri = 'http://other.invalid/x.mp3';
        rig.seconds(2);
        expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
      },
      withGena: true,
    );

    rigTest('a plain GENA change of a foreign URI is still a takeover', (rig) {
      rig.load(1);
      rig.gena.controller.add(staleSnapshot(GenaEventKind.change));
      rig.pump();
      expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
    }, withGena: true);

    rigTest('a replaced next still queued on the renderer is re-issued', (rig) {
      rig.load(1);
      rig.seconds(4);
      unawaited(rig.t.setNext(rig.entry(3)));
      rig.seconds(2);
      expect(rig.count('setNext'), 3); // clear, next 2, replaced by next 3
      rig.gena.controller.add(
        GenaEvent(GenaEventKind.change, AvTransportChange(nextUri: rig.u(2))),
      );
      rig.seconds(2);
      expect(rig.count('setNext'), 4);
      expect(rig.cmds.last, 'setNext:${rig.u(3)}');
    }, withGena: true);

    rigTest('an unproven flip reads GetMediaInfo once, advances nothing', (
      rig,
    ) {
      rig.load(1);
      rig.seconds(5);
      final reads = rig.r.calls.where((c) => c == 'mediaInfo').length;
      rig.r.trackUri = rig.u(2); // position keeps counting up: not a flip
      rig.seconds(6);
      expect(rig.r.calls.where((c) => c == 'mediaInfo').length, reads + 1);
      expect(rig.ev<RemoteAdvanced>(), isEmpty);
    });

    rigTest(
      'poll_only never starts GENA',
      (rig) {
        rig.load(1);
        rig.seconds(2);
        expect(rig.gena.starts, 0);
      },
      flags: {'poll_only'},
      withGena: true,
    );

    rigTest('an unrequested STOPPED mid-track is a takeover (polls only)', (
      rig,
    ) {
      rig.load(1, next: null);
      rig.seconds(10);
      rig.r.state = TransportState.stopped;
      rig.r.position = Duration.zero;
      rig.seconds(1);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      rig.seconds(4);
      expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
    });

    rigTest('NO_MEDIA_PRESENT at the end is ended', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      rig.r.position = const Duration(seconds: 178);
      rig.seconds(1);
      rig.r.state = TransportState.noMediaPresent;
      rig.r.position = Duration.zero;
      rig.seconds(3);
      expect(rig.ev<RemoteEnded>(), hasLength(1));
    });
  });

  group('lifecycle', () {
    rigTest('events is broadcast: two listeners, a late one too', (rig) {
      final a = <RemoteTransportEvent>[];
      final b = <RemoteTransportEvent>[];
      final subA = rig.t.events.listen(a.add);
      rig.load(1, next: null);
      rig.seconds(2);
      final subB = rig.t.events.listen(b.add);
      unawaited(subA.cancel());
      rig.seconds(3);
      expect(a, isNotEmpty);
      expect(b, isNotEmpty);
      unawaited(subB.cancel());
    });

    rigTest('older registrations are unregistered beyond two behind', (rig) {
      rig.load(1);
      for (final token in [3, 4, 5]) {
        unawaited(rig.t.setNext(rig.entry(token)));
        rig.seconds(1);
      }
      expect(rig.unregistered.map((u) => u.toString()), [rig.u(2)]);
      unawaited(rig.t.setNext(rig.entry(6)));
      rig.seconds(1);
      expect(rig.unregistered.map((u) => u.toString()), [rig.u(2), rig.u(3)]);
    });

    rigTest('dispose cancels timers, stops GENA and closes events', (rig) {
      rig.load(1);
      rig.seconds(3);
      var closed = false;
      rig.t.events.listen((_) {}, onDone: () => closed = true);
      unawaited(rig.t.dispose());
      rig.pump();
      expect(rig.async.pendingTimers, isEmpty);
      expect(rig.gena.stops, 1);
      expect(closed, isTrue);
      final calls = rig.r.calls.length;
      rig.seconds(10);
      expect(rig.r.calls.length, calls);
      expect(rig.unregistered, isNotEmpty);
    }, withGena: true);

    rigTest('volume goes to the renderer', (rig) {
      rig.load(1, next: null);
      unawaited(rig.t.setVolume(0.5));
      rig.pump();
      expect(rig.r.calls, contains('setVolume:0.5'));
    });

    rigTest('a volume the renderer refused is reported to the caller', (rig) {
      rig.load(1, next: null);
      rig.r.faults['setVolume'] = [
        _fault('SetVolume', RendererErrorKind.rejected),
      ];
      Object? error;
      unawaited(
        rig.t
            .setVolume(0.5)
            .then<void>((_) {}, onError: (Object e) => error = e),
      );
      rig.pump();
      expect(error, isA<RendererException>());
      // The lane goes on.
      unawaited(rig.t.setVolume(0.4));
      rig.pump();
      expect(rig.r.calls, contains('setVolume:0.4'));
    });
  });

  group('review fixes (B6b round 1)', () {
    /// The renderer ignored the queued next at the end of track 1 and the
    /// poll that sees it is held on the lane; [during] queues work behind it.
    void heldEndIgnore(Rig rig, void Function() during) {
      rig.load(1);
      rig.seconds(4);
      rig.r.position = const Duration(seconds: 178);
      rig.seconds(1);
      rig.r.state = TransportState.stopped;
      rig.r.position = Duration.zero;
      rig.r.gates['transportInfo'] = Completer<void>();
      rig.seconds(2);
      during();
      rig.r.gates.remove('transportInfo')!.complete();
      rig.seconds(2);
    }

    rigTest('T1: a manual advance queued before a load never runs', (rig) {
      heldEndIgnore(rig, () {
        rig.r.state = TransportState.stopped;
        unawaited(rig.t.load(rig.entry(3), rig.entry(4)));
        rig.pump();
      });
      final after = rig.cmds.skip(rig.cmds.indexOf('setUri:${rig.u(3)}') + 1);
      expect(after.where((c) => c.startsWith('setUri')), isEmpty);
      expect(rig.cmds.where((c) => c == 'setUri:${rig.u(2)}'), isEmpty);
    }, gapless: false);

    rigTest('T1: a manual advance queued before stop() never runs', (rig) {
      heldEndIgnore(rig, () {
        unawaited(rig.t.stop());
        rig.pump();
      });
      expect(rig.cmds.where((c) => c == 'setUri:${rig.u(2)}'), isEmpty);
    }, gapless: false);

    rigTest('T2: a SetNext queued before a load waits for PLAYING', (rig) {
      rig.r.playingAfter = const Duration(seconds: 2);
      rig.load(1);
      rig.seconds(1);
      rig.r.gates['transportInfo'] = Completer<void>();
      rig.seconds(3);
      unawaited(rig.t.load(rig.entry(3), rig.entry(4)));
      rig.pump();
      rig.r.gates.remove('transportInfo')!.complete();
      rig.pump();
      expect(rig.cmds.where((c) => c.startsWith('setNext:http')), isEmpty);
      expect(rig.persisted, isEmpty);
    });

    rigTest('T10: a recovery queued before a load never runs', (rig) {
      rig.r.stalled = true;
      rig.load(1, next: null);
      rig.seconds(13);
      rig.r.gates['transportInfo'] = Completer<void>();
      rig.seconds(4);
      unawaited(rig.t.load(rig.entry(3), null));
      rig.pump();
      rig.r.gates.remove('transportInfo')!.complete();
      rig.pump();
      expect(rig.count('stop'), 0);
      expect(rig.count('setUri'), 2);
    });

    rigTest('T3: an unsupported source fails the load and rethrows', (rig) {
      rig.failTokens.add(1);
      Object? error;
      unawaited(
        rig.t.load(rig.entry(1), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.pump();
      expect(error, isA<UnsupportedError>());
      expect(rig.ev<RemoteFailed>(), hasLength(1));
    });

    rigTest('BE-37: a next that cannot be held loads the current alone', (rig) {
      final lines = <String>[];
      AppLogger.debugWarningSink = lines.add;
      addTearDown(() => AppLogger.debugWarningSink = null);
      rig.failTokens.add(2);
      Object? error;
      unawaited(
        rig.t.load(rig.entry(1), rig.entry(2)).catchError((Object e) {
          error = e;
        }),
      );
      rig.pump();
      expect(error, isNull);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.count('setUri'), 1);
      expect(rig.presented[1], isNotEmpty);
      expect(rig.presented[2], isNull);
      rig.seconds(4);
      expect(rig.cmds.where((c) => c.startsWith('setNext:http')), isEmpty);
      expect(
        lines.where((l) => l.contains('next not presentable')),
        hasLength(1),
      );
    });

    rigTest('BE-37: a current that cannot be held still fails the load', (rig) {
      rig.failTokens.add(1);
      Object? error;
      unawaited(
        rig.t.load(rig.entry(1), rig.entry(2)).catchError((Object e) {
          error = e;
        }),
      );
      rig.pump();
      expect(error, isA<UnsupportedError>());
      expect(rig.ev<RemoteFailed>(), hasLength(1));
      expect(rig.count('setUri'), 0);
    });

    rigTest('T3: a next that cannot be held clears the queued next', (rig) {
      rig.load(1);
      rig.seconds(4);
      rig.failTokens.add(3);
      Object? error;
      unawaited(
        rig.t.setNext(rig.entry(3)).catchError((Object e) {
          error = e;
        }),
      );
      rig.seconds(3);
      expect(error, isA<UnsupportedError>());
      expect(rig.cmds.last, 'setNext:');
      rig.endTrack();
      rig.seconds(3);
      expect(rig.ev<RemoteAdvanced>(), isEmpty);
      expect(rig.count('setUri'), 1);
    });

    rigTest('T4: a late-race end-ignore keeps SetNext on for the session', (
      rig,
    ) {
      rig.load(1, next: null);
      rig.r.position = const Duration(seconds: 176);
      rig.seconds(1);
      unawaited(rig.t.setNext(rig.entry(2)));
      rig.seconds(2);
      rig.endTrack();
      rig.seconds(3);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      unawaited(rig.t.setNext(rig.entry(3)));
      rig.seconds(4);
      expect(rig.count('setNext'), 4); // two clears, two real
      expect(rig.persisted, isEmpty);
    });

    rigTest('T5: a load disposed mid-SetURI makes no further call', (rig) {
      rig.r.delays['setUri'] = const Duration(seconds: 2);
      rig.load(1, next: null);
      rig.seconds(1);
      unawaited(rig.t.dispose());
      rig.seconds(6);
      expect(rig.cmds, ['setUri:${rig.u(1)}']);
    });

    rigTest('T5: a load disposed mid-registration starts no GENA', (rig) {
      rig.presentDelay = const Duration(seconds: 2);
      rig.load(1, next: null);
      rig.seconds(1);
      unawaited(rig.t.dispose());
      rig.seconds(6);
      expect(rig.cmds, isEmpty);
      expect(rig.gena.starts, 0);
      expect(rig.unregistered.map((u) => u.toString()), [rig.u(1)]);
    }, withGena: true);

    rigTest('R1: a rendered entry reaches the presenter and is released '
        'when disposed mid-registration', (rig) {
      rig.presentDelay = const Duration(seconds: 2);
      final e = rig.entry(1);
      unawaited(
        rig.t.load(
          RemoteEntry(
            token: 1,
            source: e.source,
            media: RemoteMedia(
              url: e.media.url,
              mime: 'audio/wav',
              duration: e.media.duration,
              renderedFile: File('/render/1.wav'),
            ),
          ),
          null,
        ),
      );
      rig.seconds(1);
      unawaited(rig.t.dispose());
      rig.seconds(6);
      expect(rig.presentedFiles, ['/render/1.wav']);
      expect(rig.unregistered.map((u) => u.toString()), [rig.u(1)]);
    });

    rigTest('T6: a recovery forgets the confirmed next', (rig) {
      rig.load(1);
      rig.seconds(4);
      rig.r.stalled = true;
      rig.r.faults['mediaInfo'] = [
        _fault('GetMediaInfo', RendererErrorKind.timeout),
      ];
      rig.seconds(19);
      expect(rig.count('stop'), 1);
      rig.r.stalled = false;
      rig.endTrack();
      rig.seconds(3);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.persisted, isEmpty);
    });

    rigTest('T7: TRANSITIONING without a position still stalls', (rig) {
      rig.r.nullPosition = true;
      rig.r.playResults.add(TransportState.transitioning);
      rig.load(1, next: null);
      rig.seconds(14);
      expect(rig.count('stop'), 0);
      rig.seconds(3);
      expect(rig.count('stop'), 1);
    });

    rigTest('T7: PLAYING without a position is never a stall', (rig) {
      rig.r.nullPosition = true;
      rig.load(1, next: null);
      rig.seconds(40);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('T8: a renderer that sits STOPPED recovers twice, then refuses', (
      rig,
    ) {
      rig.r.playResults.addAll(List.filled(8, TransportState.stopped));
      rig.load(1, next: null);
      rig.seconds(14);
      expect(rig.count('stop'), 0);
      rig.seconds(40);
      expect(rig.count('stop'), 2);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>().single.kind, RefusalKind.neverStarted);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    rigTest('T8: a paused renderer is not waiting for PLAYING', (rig) {
      rig.load(1, next: null, play: false);
      rig.seconds(40);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });
  });

  group('review fixes (B6b round 2)', () {
    rigTest('U1: a paused load with a start position, disposed while '
        'waiting for PLAYING, sends no Pause', (rig) {
      rig.r.playResults.add(TransportState.stopped);
      rig.r.gates['transportInfo'] = Completer<void>();
      rig.load(
        1,
        next: null,
        position: const Duration(seconds: 30),
        play: false,
      );
      rig.seconds(1);
      unawaited(rig.t.dispose());
      rig.pump();
      rig.r.gates.remove('transportInfo')!.complete();
      rig.seconds(2);
      expect(rig.count('play'), 1);
      expect(rig.count('pause'), 0);
    });

    rigTest('U2: a manual advance disposed between SetURI and Play sends no '
        'Play', (rig) {
      rig.load(1);
      rig.seconds(4);
      rig.r.delays['setUri'] = const Duration(seconds: 3);
      rig.r.position = const Duration(seconds: 178);
      rig.seconds(1);
      rig.r.state = TransportState.stopped;
      rig.r.position = Duration.zero;
      for (var i = 0; i < 8 && rig.count('setUri') < 2; i++) {
        rig.seconds(1);
      }
      expect(rig.count('setUri'), 2);
      unawaited(rig.t.dispose());
      rig.seconds(6);
      expect(rig.count('play'), 1);
    }, gapless: false);

    rigTest('U3: a vendor state we cannot map is not a stall', (rig) {
      rig.r.rawState = 'BUFFERING';
      rig.load(1, next: null);
      rig.seconds(40);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });
  });

  group('proxy presenter and mapper', () {
    late Directory tmp;
    late CastMediaSession session;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('upnp_transport_');
      final renderer = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(renderer.close);
      session = await CastMediaServer.openSession(
        renderer: InternetAddress.loopbackIPv4,
        rendererPort: renderer.port,
      );
    });

    tearDown(() async {
      await session.close();
      await tmp.delete(recursive: true);
    });

    RemoteEntry fileEntry(File file, {MediaItem? tag}) {
      final source = AudioSource.uri(Uri.file(file.path), tag: tag);
      return RemoteEntry(
        token: 1,
        source: source,
        media: proxyRemoteSourceMapper(source),
      );
    }

    test('registers the file and builds DIDL with the sink spelling', () async {
      final file = File('${tmp.path}/a.flac')..writeAsBytesSync([1, 2, 3]);
      final present = proxyPresenter(
        session,
        sink: [ProtocolInfo.fromString('http-get:*:audio/x-flac:*')],
      );
      final tag = MediaItem(
        id: 'song-1',
        title: 'Title & Co',
        artist: 'Artist',
        album: 'Album',
        duration: const Duration(minutes: 3),
      );
      final got = await present(fileEntry(file, tag: tag));
      expect(got.url.path, endsWith('.flac'));
      expect(got.didl, contains('audio/x-flac'));
      expect(got.didl, contains('Title &amp; Co'));
      expect(got.didl, contains(got.url.toString()));
    });

    /// The 4th protocolInfo field of the first `res` in [didl].
    String protocolField4(String didl) =>
        XmlDocument.parse(didl)
            .findAllElements('res')
            .single
            .getAttribute('protocolInfo')!
            .split(':')
            .skip(3)
            .join(':');

    Future<Map<String, String>> headersOf(Uri url, String method) async {
      final client = HttpClient();
      try {
        final request = await client.openUrl(method, url);
        final response = await request.close();
        await response.drain<void>();
        return {
          for (final h in ['transfermode.dlna.org', 'contentfeatures.dlna.org'])
            h: ?response.headers.value(h),
        };
      } finally {
        client.close(force: true);
      }
    }

    test('DLNA response headers equal the DIDL protocolInfo field 4: file, '
        'rendered and live entries', () async {
      final file = File('${tmp.path}/a.flac')..writeAsBytesSync([1, 2, 3]);
      final wav = File('${tmp.path}/r.wav')..writeAsBytesSync([1, 2, 3]);
      final sink = [
        ProtocolInfo.fromString('http-get:*:audio/x-flac:DLNA.ORG_PN=FLAC'),
        ProtocolInfo.fromString('http-get:*:audio/wav:DLNA.ORG_PN=WAV'),
        ProtocolInfo.fromString('http-get:*:audio/mpeg:*'),
      ];
      final present = proxyPresenter(session, sink: sink);
      const tag = MediaItem(
        id: 's1',
        title: 'T',
        duration: Duration(minutes: 1),
      );
      final plain = await present(fileEntry(file, tag: tag));
      final rendered = await present(
        RemoteEntry(
          token: 2,
          source: AudioSource.uri(Uri.file(file.path), tag: tag),
          media: RemoteMedia(
            url: Uri.file(file.path),
            mime: 'audio/flac',
            duration: const Duration(minutes: 1),
            renderedFile: wav,
          ),
        ),
      );
      final origin = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => origin.close(force: true));
      origin.listen((r) async {
        r.response.headers.contentType = ContentType('audio', 'mpeg');
        r.response.add([1, 2, 3]);
        await r.response.close();
      });
      final stationSource = AudioSource.uri(
        Uri.parse('http://127.0.0.1:${origin.port}/live'),
        tag: const MediaItem(id: 'radio:7', title: 'r'),
      );
      final live = await present(
        RemoteEntry(
          token: 3,
          source: stationSource,
          media: proxyRemoteSourceMapper(stationSource),
        ),
      );

      for (final (name, got, op) in [
        ('file', plain, '01'),
        ('rendered', rendered, '01'),
        ('live', live, '00'),
      ]) {
        final field = protocolField4(got.didl);
        expect(field, contains('DLNA.ORG_OP=$op'), reason: name);
        for (final method in ['GET', 'HEAD']) {
          expect(await headersOf(got.url, method), {
            'transfermode.dlna.org': 'Streaming',
            'contentfeatures.dlna.org': field,
          }, reason: '$name $method');
        }
      }
      expect(protocolField4(plain.didl), contains('DLNA.ORG_PN=FLAC'));
      expect(protocolField4(rendered.didl), contains('DLNA.ORG_PN=WAV'));
    });

    test('plain protocolInfo sends no DLNA headers', () async {
      final file = File('${tmp.path}/a.flac')..writeAsBytesSync([1, 2, 3]);
      final present = proxyPresenter(
        session,
        sink: [ProtocolInfo.fromString('http-get:*:audio/x-flac:*')],
        plainProtocolInfo: true,
      );
      final got = await present(fileEntry(file));
      expect(await headersOf(got.url, 'GET'), isEmpty);
    });

    test('the art resolver supplies albumArtURI for a tag without '
        'artCacheFile, once per file, and null leaves no art', () async {
      final file = File('${tmp.path}/a.flac')..writeAsBytesSync([1, 2, 3]);
      final art = File('${tmp.path}/c.jpg')..writeAsBytesSync([9]);
      var calls = 0;
      var cover = true;
      final present = proxyPresenter(
        session,
        sink: [ProtocolInfo.fromString('http-get:*:audio/x-flac:*')],
        artFile: (item) async {
          calls++;
          return cover ? art : null;
        },
      );
      const tag = MediaItem(id: 'song-1', title: 'T');
      final a = await present(fileEntry(file, tag: tag));
      final b = await present(fileEntry(file, tag: tag));
      final art1 = RegExp('albumArtURI>([^<]+)<').firstMatch(a.didl)?.group(1);
      expect(art1, isNotNull);
      expect(RegExp('albumArtURI>([^<]+)<').firstMatch(b.didl)?.group(1), art1);
      expect(calls, 2);
      cover = false;
      final none = proxyPresenter(
        session,
        sink: [ProtocolInfo.fromString('http-get:*:audio/x-flac:*')],
        artFile: (item) async => null,
      );
      expect(
        (await none(fileEntry(file, tag: tag))).didl,
        isNot(contains('albumArtURI')),
      );
    });

    test('the trackMeta resolver supplies meta; null, a throw or a stall '
        'leave meta null and the load succeeds', () async {
      final file = File('${tmp.path}/a.flac')..writeAsBytesSync([1, 2, 3]);
      const tag = MediaItem(id: 'song-1', title: 'T');
      const meta = (
        albumArtist: 'AA',
        track: 3,
        disc: 1,
        year: 1999,
        genre: 'Rock',
      );
      final sink = [ProtocolInfo.fromString('http-get:*:audio/x-flac:*')];
      final seen = <String>[];
      final ok = await proxyPresenter(
        session,
        sink: sink,
        trackMeta: (item) async {
          seen.add(item.id);
          return meta;
        },
      )(fileEntry(file, tag: tag));
      expect(ok.meta, meta);
      expect(seen, ['song-1']);
      final missing = await proxyPresenter(
        session,
        sink: sink,
        trackMeta: (item) async => null,
      )(fileEntry(file, tag: tag));
      expect(missing.meta, isNull);
      final thrown = await proxyPresenter(
        session,
        sink: sink,
        trackMeta: (item) async => throw StateError('db closed'),
      )(fileEntry(file, tag: tag));
      expect(thrown.meta, isNull);
      expect(thrown.url.path, endsWith('.flac'));
      final stalled = await proxyPresenter(
        session,
        sink: sink,
        trackMeta: (item) => Completer<TrackMeta?>().future,
      )(fileEntry(file, tag: tag)).timeout(const Duration(seconds: 5));
      expect(stalled.meta, isNull);
    });

    test('the meta lookup and the cover lookup are both under way before '
        'either answers', () async {
      final file = File('${tmp.path}/a.flac')..writeAsBytesSync([1, 2, 3]);
      final art = File('${tmp.path}/c.jpg')..writeAsBytesSync([9]);
      final artGate = Completer<File?>();
      final metaGate = Completer<TrackMeta?>();
      var artAsked = false;
      var metaAsked = false;
      final pending =
          proxyPresenter(
            session,
            sink: [ProtocolInfo.fromString('http-get:*:audio/x-flac:*')],
            artFile: (item) {
              artAsked = true;
              return artGate.future;
            },
            trackMeta: (item) {
              metaAsked = true;
              return metaGate.future;
            },
          )(
            fileEntry(
              file,
              tag: const MediaItem(id: 's', title: 'T'),
            ),
          );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(artAsked, isTrue, reason: 'cover asked while meta is pending');
      expect(metaAsked, isTrue, reason: 'meta asked while cover is pending');
      artGate.complete(art);
      metaGate.complete(null);
      await pending;
    });

    test('a format the renderer cannot play is refused', () async {
      final file = File('${tmp.path}/a.flac')..writeAsBytesSync([1]);
      final present = proxyPresenter(
        session,
        sink: [ProtocolInfo.fromString('http-get:*:audio/mpeg:*')],
      );
      await expectLater(
        present(fileEntry(file)),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('mapper: mime and ranged from the source, radio maps live', () {
      final flac = proxyRemoteSourceMapper(
        AudioSource.uri(
          Uri.file('/m/a.flac'),
          tag: const MediaItem(
            id: '1',
            title: 't',
            duration: Duration(seconds: 90),
          ),
        ),
      );
      expect(flac.mime, 'audio/flac');
      expect(flac.ranged, isTrue);
      expect(flac.duration, const Duration(seconds: 90));
      final transcoded = proxyRemoteSourceMapper(
        AudioSource.uri(Uri.parse('https://s/rest/stream?id=1&format=mp3')),
      );
      expect(transcoded.mime, 'audio/mpeg');
      expect(transcoded.ranged, isFalse);
      final station = proxyRemoteSourceMapper(
        AudioSource.uri(
          Uri.parse('https://radio/live'),
          tag: const MediaItem(id: 'radio:7', title: 'r'),
        ),
      );
      expect(
        (station.live, station.ranged, station.duration),
        (true, false, null),
      );
    });
  });

  group('live entries', () {
    /// The renderer drops the stream: STOPPED, our URI still current.
    void drop(Rig rig) {
      rig.r.state = TransportState.stopped;
      rig.r.position = Duration.zero;
    }

    rigTest('live STOPPED: reloads (Stop, SetURI same URL, Play); STOPPED '
        'again soon after is a takeover, never RemoteEnded', (rig) {
      rig.loadLive(1);
      rig.seconds(5);
      final url = rig.u(1);
      drop(rig);
      rig.seconds(6);
      expect(rig.count('stop'), 1);
      expect(rig.count('setUri'), 2);
      expect(rig.r.calls.where((c) => c == 'setUri:$url'), hasLength(2));
      expect(rig.count('play'), 2);
      expect(rig.presented[1], hasLength(1), reason: 'never re-registered');
      expect(rig.ev<RemoteEnded>(), isEmpty);
      drop(rig);
      rig.seconds(6);
      expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
      expect(rig.count('setUri'), 2);
      expect(rig.ev<RemoteEnded>(), isEmpty);
    });

    rigTest('live: a reload that never reaches PLAYING -> RemoteFailed, at '
        'most the recovery budget', (rig) {
      rig.loadLive(1);
      rig.seconds(5);
      rig.r.playResults.addAll(List.filled(8, TransportState.stopped));
      drop(rig);
      rig.seconds(60);
      expect(rig.count('stop'), lessThanOrEqualTo(2));
      expect(rig.ev<RemoteFailed>(), hasLength(1));
      expect(rig.ev<RemoteEnded>(), isEmpty);
    });

    rigTest('live: PLAYING with RelTime 0:00:00 for 60 s -> no recovery', (
      rig,
    ) {
      rig.r.stalled = true; // position stays 0:00:00
      rig.loadLive(1);
      rig.seconds(60);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('live: PLAYING with NOT_IMPLEMENTED RelTime -> no recovery', (rig) {
      rig.r.nullPosition = true;
      rig.loadLive(1);
      rig.seconds(60);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('live: not PLAYING 15 s after play still recovers', (rig) {
      rig.r.playResults.add(TransportState.stopped);
      rig.loadLive(1);
      rig.seconds(14);
      expect(rig.count('stop'), 0);
      rig.seconds(3);
      expect(rig.count('stop'), 1);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('live: TRANSITIONING 15 s after play recovers', (rig) {
      rig.r.playResults.add(TransportState.transitioning);
      rig.loadLive(1);
      rig.seconds(14);
      expect(rig.count('stop'), 0);
      rig.seconds(3);
      expect(rig.count('stop'), 1);
    });

    rigTest('live reload budget forgiven after 30 s PLAYING without RelTime', (
      rig,
    ) {
      rig.r.nullPosition = true;
      rig.loadLive(1);
      rig.seconds(5);
      drop(rig);
      rig.seconds(6); // reload 1, back to PLAYING
      expect(rig.count('stop'), 1);
      rig.seconds(40); // PLAYING 30 s+: recoveries forgiven
      drop(rig);
      rig.seconds(6);
      expect(rig.count('stop'), 2, reason: 'second drop reloads again');
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('load() unregisters a replaced live entry at once', (rig) {
      rig.loadLive(1);
      rig.loadLive(2);
      expect(rig.unregistered.map((u) => u.toString()), [rig.u(1)]);
    });

    rigTest('live: a load queued before ReloadLive is not reloaded', (rig) {
      rig.loadLive(1);
      rig.seconds(5);
      drop(rig);
      rig.r.gates['transportInfo'] = Completer<void>();
      rig.seconds(2);
      rig.loadLive(2);
      rig.r.gates.remove('transportInfo')!.complete();
      rig.seconds(8);
      expect(rig.r.calls.where((c) => c == 'setUri:${rig.u(1)}'), hasLength(1));
      expect(rig.count('setUri'), 2);
    });

    rigTest('live: pause sends Stop, later STOPPED gives no ReloadLive and no '
        'Play', (rig) {
      rig.loadLive(1);
      rig.seconds(5);
      final plays = rig.count('play');
      unawaited(rig.t.pause());
      rig.pump();
      expect(rig.count('stop'), 1);
      expect(rig.count('pause'), 0);
      rig.seconds(30);
      expect(rig.count('play'), plays);
      expect(rig.count('setUri'), 1);
      expect(rig.events.whereType<RemoteExternalTakeover>(), isEmpty);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      // Its STOPPED is never reported: the pause is.
      expect(rig.ev<RemoteStateChanged>().last.state, RemotePlayState.paused);
    });

    rigTest('live: play after pause reaches PLAYING with at most one SetURI', (
      rig,
    ) {
      rig.loadLive(1);
      rig.seconds(5);
      unawaited(rig.t.pause());
      rig.pump();
      unawaited(rig.t.play());
      rig.seconds(5);
      expect(rig.r.state, TransportState.playing);
      expect(rig.count('setUri'), lessThanOrEqualTo(2));
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('live: a slow first play (recovery) then a drop 10 s later '
        'reloads, not a takeover', (rig) {
      rig.r.playResults.add(TransportState.stopped);
      rig.loadLive(1);
      rig.seconds(17); // recovery #1 by the not-PLAYING rule, now PLAYING
      expect(rig.count('stop'), 1);
      rig.seconds(10);
      drop(rig);
      rig.seconds(6);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      expect(rig.count('setUri'), 3);
    });

    rigTest('live: pause/resume x3 re-sends SetURI directly, no recovery '
        'budget spent', (rig) {
      rig.loadLive(1);
      rig.seconds(5);
      for (var i = 0; i < 3; i++) {
        unawaited(rig.t.pause());
        rig.pump();
        unawaited(rig.t.play());
        rig.seconds(3);
        expect(rig.count('setUri'), 2 + i, reason: 'resume $i');
      }
      drop(rig);
      rig.seconds(6);
      expect(rig.count('setUri'), 5, reason: 'a drop still reloads');
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    rigTest('_hold keeps media.live (the held copy still reloads, no '
        'takeover)', (rig) {
      rig.loadLive(1);
      rig.seconds(5);
      drop(rig);
      rig.seconds(6);
      expect(rig.count('setUri'), 2);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    // BE-17 A: PLAYING with RelTime 0:00:00 and no bytes fetched is the
    // gmrender wedge.
    rigTest('live: PLAYING with 0 bytes served for 15 s -> Stop, SetURI same '
        'URL, Play', (rig) {
      rig.servedDefault = 0;
      rig.loadLive(1);
      rig.seconds(14);
      expect(rig.count('stop'), 0);
      rig.seconds(3);
      expect(rig.count('stop'), 1);
      rig.seconds(2);
      expect(rig.count('setUri'), 2);
      expect(rig.r.calls.where((c) => c == 'setUri:${rig.u(1)}'), hasLength(2));
      expect(rig.presented[1], hasLength(1));
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('live: 0 bytes after each recovery -> RemoteFailed at the cap, no '
        'forgiveness', (rig) {
      rig.servedDefault = 0;
      rig.loadLive(1);
      rig.seconds(70);
      expect(rig.count('stop'), 2);
      expect(rig.ev<RemoteFailed>(), hasLength(1));
      final polls = rig.r.calls.length;
      rig.seconds(30);
      expect(rig.r.calls.length, polls, reason: 'no polling after failing');
    });

    rigTest('live: bytes served -> no recovery for 60 s', (rig) {
      rig.servedDefault = 0;
      rig.loadLive(1);
      for (var i = 0; i < 60; i++) {
        rig.served[rig.u(1)] = rig.served[rig.u(1)]! + 4096;
        rig.seconds(1);
      }
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('live: bytes flowed, then stopped -> no byte recovery', (rig) {
      rig.servedDefault = 0;
      rig.loadLive(1);
      rig.seconds(2);
      rig.served[rig.u(1)] = 4096;
      rig.seconds(60);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('live: an unknown URL (no signal) -> no recovery', (rig) {
      rig.loadLive(1);
      rig.seconds(60);
      expect(rig.count('stop'), 0);
      rig.servedDefault = 0;
      rig.loadLive(2);
      rig.served.remove(rig.u(2)); // the count goes unknown after the SetURI
      rig.seconds(60);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('live: resume after good streaming, then 0 new bytes -> '
        'recovers', (rig) {
      rig.servedDefault = 0;
      rig.loadLive(1);
      rig.seconds(2);
      rig.served[rig.u(1)] = 4096;
      rig.seconds(3);
      unawaited(rig.t.pause());
      rig.pump();
      unawaited(rig.t.play());
      rig.seconds(5);
      final stops = rig.count('stop');
      expect(rig.count('setUri'), 2);
      rig.seconds(20); // the baseline is 4096 again: nothing moved since
      expect(rig.count('stop'), stops + 1);
      expect(rig.count('setUri'), 3);
    });

    rigTest('live: TRANSITIONING then PLAYING with 0 bytes: the window starts '
        'at PLAYING', (rig) {
      rig.servedDefault = 0;
      rig.r.playingAfter = const Duration(seconds: 10);
      rig.loadLive(1);
      rig.seconds(24); // 15 s from SetURI would have fired at ~16 s
      expect(rig.count('stop'), 0);
      rig.seconds(5);
      expect(rig.count('stop'), 1);
    });

    rigTest('live: a foreign trackUri while PLAYING never triggers the byte '
        'rule', (rig) {
      rig.servedDefault = 0;
      rig.loadLive(1);
      rig.r.trackUri = 'http://other/stream';
      rig.seconds(60);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('track: 0 bytes but RelTime moving -> no recovery', (rig) {
      rig.servedDefault = 0;
      rig.load(1);
      rig.seconds(60);
      expect(rig.count('stop'), 0);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('live: a recovery waits at least 1 s between Stop and SetURI', (
      rig,
    ) {
      rig.loadLive(1);
      rig.seconds(5);
      drop(rig);
      rig.seconds(8);
      final stop = rig.r.callTimes['stop']!.last;
      final setUri = rig.r.callTimes['setUri']!.last;
      expect(rig.count('setUri'), 2);
      expect(setUri - stop, greaterThanOrEqualTo(_s));
    });

    rigTest('live: pause then an immediate play waits out the settle', (rig) {
      rig.loadLive(1);
      rig.seconds(5);
      unawaited(rig.t.pause());
      rig.pump();
      unawaited(rig.t.play());
      rig.seconds(3);
      final stop = rig.r.callTimes['stop']!.first;
      expect(rig.count('setUri'), 2);
      expect(rig.r.callTimes['setUri']!.last - stop, greaterThanOrEqualTo(_s));
    });

    rigTest('track: dispose while play() waits out the settle sends no Play', (
      rig,
    ) {
      rig.load(1);
      rig.seconds(2);
      unawaited(rig.t.pause());
      rig.pump();
      unawaited(rig.t.play());
      rig.pump(const Duration(milliseconds: 100));
      final plays = rig.count('play');
      unawaited(rig.t.dispose());
      rig.seconds(3);
      expect(rig.count('play'), plays);
    });

    rigTest('live: slow recoveries (30 s apart) never forgive while 0 bytes '
        'are served', (rig) {
      rig.servedDefault = 0;
      // Each recovery's Stop takes 20 s, so a PLAYING poll lands 30 s+ after
      // the previous recovery began while the byte rule is still armed.
      rig.r.delays['stop'] = const Duration(seconds: 20);
      rig.loadLive(1);
      rig.seconds(200);
      expect(rig.t.watchdogRecoveries, 2);
      expect(rig.ev<RemoteFailed>(), hasLength(1));
    });

    rigTest('plain load sends SetURI with no settle delay', (rig) {
      rig.load(1);
      rig.load(2);
      rig.seconds(1);
      final setUris = rig.r.callTimes['setUri']!;
      expect(setUris, hasLength(2));
      expect(
        setUris.last - rig.r.callTimes['play']!.first,
        lessThan(const Duration(milliseconds: 100)),
      );
    });
  });

  group('resume (the app came back from the background)', () {
    rigTest('one missed advance is mapped to its occurrence: +1, not blind', (
      rig,
    ) {
      rig.load(1);
      rig.seconds(100);
      // The app slept through the flip: only the poll now sees track 2.
      rig.flip(2);
      rig.r.state = TransportState.playing;
      unawaited(rig.t.resume());
      rig.pump();
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    rigTest('a renderer still on the same track advances nothing', (rig) {
      rig.load(1);
      rig.seconds(100);
      unawaited(rig.t.resume());
      rig.pump();
      rig.seconds(10);
      expect(rig.ev<RemoteAdvanced>(), isEmpty);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    rigTest('current and next both ended: index at next, then stopped', (rig) {
      rig.load(1);
      rig.seconds(100);
      // Track 1 ended, flipped to 2, which also ended: STOPPED on track 2.
      rig.r.trackUri = rig.u(2);
      rig.r.nextUri = '';
      rig.r.state = TransportState.stopped;
      rig.r.position = Duration.zero;
      unawaited(rig.t.resume());
      rig.pump();
      rig.seconds(8);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.events.last, isA<RemoteExternalTakeover>());
      expect(rig.ev<RemoteFailed>(), isEmpty);
      // It may have been heard to its end: it counts as started.
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [1, 2]);
    });

    for (final failed in [1, 2]) {
      rigTest('the same with $failed failed first poll(s): the late answer '
          'refuses nothing (casting-3)', (rig) {
        rig.load(1);
        rig.seconds(100);
        rig.async.elapseBlocking(const Duration(minutes: 5));
        rig.r.trackUri = rig.u(2);
        rig.r.nextUri = '';
        rig.r.state = TransportState.stopped;
        rig.r.position = Duration.zero;
        rig.r.faults['positionInfo'] = [
          for (var i = 0; i < failed; i++)
            _fault('GetPositionInfo', RendererErrorKind.timeout),
        ];
        unawaited(rig.t.resume());
        rig.pump();
        rig.seconds(30);
        expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
        expect(rig.events.last, isA<RemoteExternalTakeover>());
        expect(rig.ev<RemoteLoadRefused>(), isEmpty);
        expect(rig.ev<RemoteStarted>().map((e) => e.token), [1, 2]);
      });
    }

    rigTest('once PLAYING was seen after the resume, a next song that never '
        'plays is refused (casting-3)', (rig) {
      rig.load(1);
      rig.seconds(100);
      unawaited(rig.t.resume());
      rig.pump();
      rig.seconds(1);
      rig.r.trackUri = rig.u(2);
      rig.r.nextUri = '';
      rig.r.state = TransportState.stopped;
      rig.r.position = Duration.zero;
      rig.seconds(8);
      expect(rig.ev<RemoteLoadRefused>().map((e) => e.token), [2]);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    rigTest('a song loaded after the resume cannot have ended unseen: a stop '
        'refuses it (casting-3)', (rig) {
      rig.load(1);
      rig.seconds(100);
      unawaited(rig.t.resume());
      rig.pump();
      rig.r.stalled = true;
      rig.load(2, next: null);
      rig.seconds(1);
      rig.r.state = TransportState.stopped;
      rig.seconds(6);
      expect(rig.ev<RemoteLoadRefused>().map((e) => e.token), [2]);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      expect(rig.ev<RemoteStarted>().map((e) => e.token), [1]);
    });

    rigTest('resume renews the event subscription', (rig) {
      rig.load(1);
      rig.seconds(5);
      unawaited(rig.t.resume());
      rig.pump();
      expect(rig.gena.renewals, 1);
    }, withGena: true);
  });
  group('diagnostic counters', () {
    rigTest('advances counts a flip', (rig) {
      rig.load(1);
      rig.seconds(5);
      expect(rig.t.advances, 0);
      rig.flip(2);
      rig.seconds(10);
      expect(rig.t.advances, 1);
    });

    rigTest('advances counts a manual advance too', (rig) {
      rig.load(1);
      rig.seconds(5);
      rig.endTrack();
      expect(rig.t.advances, 1);
    });

    rigTest('polls counts the renderer polls', (rig) {
      rig.load(1, next: null);
      rig.seconds(10);
      expect(rig.t.polls, greaterThan(3));
    });

    rigTest('watchdogRecoveries counts every recovery, not the live streak', (
      rig,
    ) {
      rig.r.stalled = true;
      rig.load(1, next: null);
      rig.seconds(17);
      expect(rig.t.watchdogRecoveries, 1);
      rig.r.stalled = false;
      rig.seconds(40);
      expect(rig.t.watchdogRecoveries, 1);
    });

    rigTest('setNextSupported follows the refusal', (rig) {
      expect(rig.t.setNextSupported, isTrue);
      rig.load(1);
      rig.seconds(5);
      rig.endTrack();
      expect(rig.t.setNextSupported, isFalse);
    });

    rigTest('revokeCurrent unregisters the current and queued next entries', (
      rig,
    ) {
      expect(rig.t.revokeCurrent(), isFalse);
      rig.load(1);
      rig.seconds(2);
      expect(rig.t.revokeCurrent(), isTrue);
      expect(rig.unregistered.map((u) => u.toString()), [rig.u(1), rig.u(2)]);
    });

    rigTest(
      'revokeCurrent without a queued next unregisters the current only',
      (rig) {
        rig.load(1, next: null);
        rig.seconds(2);
        expect(rig.t.revokeCurrent(), isTrue);
        expect(rig.unregistered.map((u) => u.toString()), [rig.u(1)]);
      },
    );
  });

  group('AND3 end before playback is confirmed', () {
    const eight = Duration(seconds: 8);

    // The output switch near the end: paused load, then the player's play().
    void lateHandOff(Rig rig, {int? next = 2}) {
      rig.r.duration = eight;
      unawaited(
        rig.t.load(
          rig.entry(1, seconds: 8),
          next == null ? null : rig.entry(next, seconds: 8),
          position: const Duration(seconds: 7),
          play: false,
        ),
      );
      rig.pump(const Duration(milliseconds: 900));
      unawaited(rig.t.play());
      rig.pump(const Duration(milliseconds: 50));
    }

    rigTest('EOS before any poll saw PLAYING: the next track is loaded', (rig) {
      lateHandOff(rig);
      rig.r.state = TransportState.stopped;
      rig.r.trackUri = '';
      rig.seconds(30);
      expect(rig.count('setUri'), 2);
      expect(rig.cmds.skipWhile((c) => c != 'setUri:${rig.u(2)}'), [
        'setUri:${rig.u(2)}',
        'setNext:',
        'play',
      ]);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.t.watchdogRecoveries, 0);
    });

    rigTest('load(play: true) pushes SetNext once PLAYING was seen', (rig) {
      rig.load(1, position: const Duration(seconds: 30));
      rig.pump(const Duration(milliseconds: 900));
      expect(rig.count('setNext'), 2); // the load's clear + the real one
      expect(rig.cmds.last, 'setNext:${rig.u(2)}');
    });

    rigTest('a stall in the last 5 s advances instead of replaying', (rig) {
      rig.r.duration = eight;
      unawaited(rig.t.load(rig.entry(1, seconds: 8), rig.entry(2, seconds: 8)));
      rig.seconds(2);
      rig.r.position = const Duration(milliseconds: 7500);
      rig.r.stalled = true;
      rig.seconds(40);
      expect(rig.cmds.where((c) => c == 'setUri:${rig.u(1)}'), hasLength(1));
      expect(rig.cmds, contains('setUri:${rig.u(2)}'));
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.persisted, isEmpty);
    });

    rigTest('a track of 5 s or less: a stall is recovered, not skipped', (rig) {
      rig.r.duration = const Duration(seconds: 4);
      unawaited(rig.t.load(rig.entry(1, seconds: 4), rig.entry(2, seconds: 4)));
      rig.seconds(2);
      rig.r.position = const Duration(seconds: 1);
      rig.r.stalled = true;
      rig.seconds(40);
      expect(rig.t.watchdogRecoveries, greaterThan(0));
      expect(rig.ev<RemoteAdvanced>(), isEmpty);
    });

    rigTest('a stall in the last 5 s of the last track ends the queue', (rig) {
      rig.r.duration = eight;
      unawaited(rig.t.load(rig.entry(1, seconds: 8), null));
      rig.seconds(2);
      rig.r.position = const Duration(milliseconds: 7500);
      rig.r.stalled = true;
      rig.seconds(40);
      expect(rig.count('setUri'), 1);
      expect(rig.ev<RemoteEnded>(), hasLength(1));
    });

    rigTest('STOPPED after a recovery: re-checked, then failed', (rig) {
      rig.load(1, next: null);
      rig.seconds(30);
      rig.r.stalled = true;
      // The recovery's 1 s settle ends on a poll tick: a slow Seek keeps its
      // queued poll behind the STOPPED set below.
      rig.r.delays['seek'] = const Duration(milliseconds: 500);
      for (var i = 0; i < 3000 && rig.count('seek') < 1; i++) {
        rig.pump(const Duration(milliseconds: 10));
      }
      expect(rig.count('seek'), 1, reason: 'first recovery reached its Seek');
      rig.r.stalled = false;
      rig.r.state = TransportState.stopped;
      rig.r.playResults.add(TransportState.stopped);
      rig.seconds(60);
      expect(rig.t.watchdogRecoveries, 2);
      expect(rig.ev<RemoteFailed>(), hasLength(1));
    });
  });

  group('enriched DIDL and the lean retry', () {
    const marker = 'originalTrackNumber';
    bool isRich(String didl) => didl.contains(marker);

    rigTest('a rejected enriched SetURI retries lean once, then stays lean', (
      rig,
    ) {
      rig.rich = true;
      rig.r.rejectDidlWith = marker;
      rig.load(1, next: null);
      rig.seconds(3);
      expect(rig.r.setUriDidls.map(isRich), [true, false]);
      expect(rig.count('play'), 1);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteLoadRefused>(), isEmpty);
      rig.load(2, next: null);
      rig.seconds(3);
      expect(rig.r.setUriDidls.map(isRich), [true, false, false]);
    });

    rigTest('a rejection that lean cannot cure refuses once and latches the '
        'retry off', (rig) {
      rig.rich = true;
      rig.r.rejectDidlWith = 'DIDL-Lite';
      Object? error;
      unawaited(
        rig.t.load(rig.entry(1), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.pump();
      expect(error, isNull);
      expect(rig.r.setUriDidls, hasLength(2));
      expect(rig.ev<RemoteLoadRefused>(), hasLength(1));
      unawaited(rig.t.load(rig.entry(2), null).catchError((Object _) {}));
      rig.pump();
      expect(rig.r.setUriDidls, hasLength(3), reason: 'no second retry');
    });

    rigTest('the rendered-WAV refusal still refuses (after one lean retry, '
        'none once latched)', (rig) {
      rig.rich = true;
      rig.rendered.addAll([1, 2]);
      rig.r.rejectDidlWith = 'DIDL-Lite';
      for (final token in [1, 2]) {
        unawaited(rig.t.load(rig.entry(token), null));
        rig.pump();
      }
      expect(rig.ev<RemoteLoadRefused>().map((e) => e.token), [1, 2]);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.r.setUriDidls, hasLength(3), reason: 'rich+lean, then one');
    });

    rigTest('a timeout never retries', (rig) {
      rig.rich = true;
      rig.r.faults['setUri'] = [
        _fault('SetAVTransportURI', RendererErrorKind.timeout),
      ];
      unawaited(rig.t.load(rig.entry(1), null).catchError((Object _) {}));
      rig.pump();
      expect(rig.r.setUriDidls, hasLength(1));
    });

    rigTest('a rich SetNext reject retries lean, keeps SetNext and latches '
        'lean', (rig) {
      rig.rich = true;
      rig.load(1, next: null);
      rig.seconds(3);
      rig.r.rejectDidlWith = marker;
      unawaited(rig.t.setNext(rig.entry(2)));
      rig.seconds(3);
      expect(rig.r.setNextDidls.skip(1).map(isRich), [true, false]);
      expect(rig.r.nextUri, rig.u(2));
      expect(rig.persisted, isEmpty);
      rig.load(3, next: null);
      rig.seconds(3);
      expect(isRich(rig.r.setUriDidls.last), isFalse);
    });

    rigTest('a SetNext rejected lean too disables SetNext and latches nothing '
        'else', (rig) {
      rig.rich = true;
      rig.load(1, next: null);
      rig.seconds(3);
      rig.r.rejectDidlWith = 'DIDL-Lite';
      unawaited(rig.t.setNext(rig.entry(2)));
      rig.seconds(3);
      expect(rig.r.setNextDidls.skip(1).map(isRich), [true, false]);
      expect(rig.r.nextUri, '');
      rig.r.rejectDidlWith = null;
      rig.load(3, next: null);
      rig.seconds(3);
      expect(isRich(rig.r.setUriDidls.last), isTrue, reason: 'not latched');
    });

    rigTest('S1: a rich SetURI rejected after dispose makes no lean retry', (
      rig,
    ) {
      rig.rich = true;
      rig.r.rejectDidlWith = marker;
      rig.r.delays['setUri'] = const Duration(seconds: 2);
      rig.load(1, next: null);
      rig.seconds(1);
      unawaited(rig.t.dispose());
      rig.seconds(6);
      expect(rig.r.setUriDidls, hasLength(1));
    });

    rigTest('S2: a superseded load rejected rich sends no lean SetURI and '
        'latches nothing', (rig) {
      rig.rich = true;
      rig.r.faults['setUri'] = [
        _fault('SetAVTransportURI', RendererErrorKind.rejected, 714),
      ];
      rig.r.delays['setUri'] = const Duration(seconds: 2);
      rig.load(1, next: null);
      rig.seconds(1);
      rig.r.delays.remove('setUri');
      rig.load(2, next: null);
      rig.seconds(6);
      // load 1 rich (rejected, stale: no lean), then load 2 rich (accepted).
      expect(rig.r.setUriDidls.map(isRich), [true, true]);
    });

    rigTest('a lean retry that times out rethrows the timeout and latches '
        'nothing', (rig) {
      rig.rich = true;
      rig.r.rejectDidlWith = marker;
      rig.r.faults['setUri'] = [
        _fault('SetAVTransportURI', RendererErrorKind.rejected, 714),
        _fault('SetAVTransportURI', RendererErrorKind.timeout),
      ];
      Object? error;
      unawaited(
        rig.t.load(rig.entry(1), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.pump();
      expect((error! as RendererException).kind, RendererErrorKind.timeout);
      // Not latched useless: the next load retries lean and succeeds.
      unawaited(rig.t.load(rig.entry(2), null).catchError((Object _) {}));
      rig.pump();
      expect(rig.r.setUriDidls.map(isRich), [true, false, true, false]);
    });

    rigTest('a rejected lean retry rethrows the original error and stack', (
      rig,
    ) {
      rig.rich = true;
      rig.r.faults['setUri'] = [
        _fault('SetAVTransportURI', RendererErrorKind.rejected, 714),
        _fault('SetAVTransportURI', RendererErrorKind.rejected, 715),
      ];
      Object? error;
      unawaited(
        rig.t.load(rig.entry(1, live: true), null).catchError((Object e) {
          error = e;
        }),
      );
      rig.pump();
      expect((error! as RendererException).code, 714);
    });

    rigTest('an io error never retries', (rig) {
      rig.rich = true;
      rig.r.faults['setUri'] = [
        _fault('SetAVTransportURI', RendererErrorKind.io),
      ];
      unawaited(rig.t.load(rig.entry(1), null).catchError((Object _) {}));
      rig.pump();
      expect(rig.r.setUriDidls, hasLength(1));
    });

    rigTest('the manual-advance SetURI retries lean too', (rig) {
      rig.rich = true;
      rig.r.faults['setNext'] = [
        for (var i = 0; i < 2; i++)
          _fault(
            'SetNextAVTransportURI',
            RendererErrorKind.notImplemented,
            401,
          ),
      ];
      rig.load(1);
      rig.seconds(3);
      rig.r.rejectDidlWith = marker;
      rig.endTrack();
      rig.seconds(3);
      expect(rig.r.setUriDidls.skip(1).map(isRich), [true, false]);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
    });

    rigTest('a SetNext rejected on a DIDL with nothing to strip (Sonos '
        'station) neither retries nor latches lean', (rig) {
      rig.load(1, next: null);
      rig.seconds(3);
      rig.r.faults['setNext'] = [
        _fault('SetNextAVTransportURI', RendererErrorKind.rejected, 714),
      ];
      unawaited(rig.t.setNext(rig.entry(2)));
      rig.seconds(3);
      expect(rig.r.setNextDidls.skip(1), hasLength(1), reason: 'no retry');
      rig.rich = true;
      rig.load(3, next: null);
      rig.seconds(3);
      expect(isRich(rig.r.setUriDidls.last), isTrue, reason: 'not latched');
    });
  });
}
