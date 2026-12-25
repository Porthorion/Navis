import 'dart:async';
import 'dart:collection';
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/render/crossfade_mix.dart'
    show crossfadeFrames;
import 'package:navis/src/features/casting/data/render/crossfade_transition.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/crossfade_pair_rule.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/credential_redaction.dart';

/// The [NavisPlayer] for a cast renderer. The queue window, index, loop mode
/// and position live here in Dart; only the current and next entries reach the
/// [RemoteTransport] (one entry per occurrence, so loop-one repeats are
/// distinct). Control calls update Dart state and return: transport calls run
/// unawaited on one serial lane with a time cap each, and a hung renderer
/// never stalls the handler.
///
/// With a [RenderCache] the deck also decides what the renderer is given: an
/// entry whose ReplayGain, equalizer or speed would change the samples is
/// rendered to a WAV first (the current one is waited for up to
/// `renderDeadline`, then it plays untouched; the next one is withheld until
/// it is ready). All deck state is in source time: renderer positions and
/// durations are converted with the entry's rate inside the lane.
///
/// The queue is a flat list of [IndexedAudioSource]s (what the handler loads).
/// The renderer's own volume is never touched here: [setVolume] only stores
/// (warm mute, ducking and ramps must not reach the TV), and a deck that is
/// abandoned or disposed only detaches. The cast controller alone stops the
/// renderer and disposes the transport.
class RemoteNavisPlayer implements NavisPlayer {
  new(
    this._transport,
    this._map, {
    CastCapabilities capabilities = const CastCapabilities(seek: true),
    Stream<String>? icyTitles,
    this._callTimeout = const Duration(seconds: 3),
    this._loadTimeout = const Duration(seconds: 45),
    this._render,
    this._renderDeadline = const Duration(seconds: 8),
    this.onPassthroughRetry,
    this.onUnplayable,
    this.onBakedBoundary,
    this._gaplessNow,
    this._readbackConfirmed,
    this._mixer = mixRenderedFiles,
    Duration crossfadeLead = defaultCrossfadeLead,
    this._nextRenderWait = const Duration(seconds: 2),
    Duration? lockTimeout,
    @visibleForTesting this._now = DateTime.now,
  }) : _device = capabilities,
       _crossfadeLead = crossfadeLead,
       _lockTimeout =
           lockTimeout ??
           Duration(
             milliseconds: (crossfadeLead.inMilliseconds - 3000).clamp(
               1000,
               5000,
             ),
           ) {
    _subscription = _transport.events.listen(_onTransportEvent);
    _icySub = icyTitles?.listen((title) {
      if (_detached || _closed) return;
      _icy = IcyMetadata(info: IcyInfo(title: title, url: null), headers: null);
      _icyOut.add(_icy);
    });
  }

  final RemoteTransport _transport;
  final RemoteSourceMapper _map;
  final CastCapabilities _device;
  final Duration _callTimeout;
  final Duration _loadTimeout;
  final RenderCache? _render;
  final Duration _renderDeadline;

  /// A refused rendered current was reloaded as passthrough: (refused token,
  /// why, retry token). The controller matches the retry token against
  /// [RemoteStarted] to count renderers that reject WAVs.
  final void Function(int refused, RefusalKind kind, int retry)?
  onPassthroughRetry;

  /// The current song never started and nothing is left to skip to: the end
  /// of the queue, a station, or [_maxSkips] songs in a row. The controller
  /// ends the cast as it does for a failed renderer.
  final void Function()? onUnplayable;
  final DateTime Function() _now;

  /// A baked (mixed) boundary resolved: true when the renderer landed on T,
  /// false when it flipped to the replaced full next (a miss).
  final void Function(bool landedOnT)? onBakedBoundary;

  /// The renderer gets the next track gaplessly now (a SetNext it honours);
  /// the device's own flag when null. Wired by the controller.
  final bool Function()? _gaplessNow;

  /// The renderer's readback confirmed the queued next, or its readback is
  /// known not to work (true when null).
  final bool Function()? _readbackConfirmed;
  final CrossfadeMixFn _mixer;

  /// How far ahead of the playhead a crossfade entry's bytes are served. The
  /// default is the lead the gmrender full run recommended (10 s); G9 (other
  /// renderers) is unmeasured.
  final Duration _crossfadeLead;

  /// The lock waits this long for the next track's render, then fades plain.
  final Duration _nextRenderWait;

  /// A tail lock (render wait + mix) the session waits for before serving
  /// the plain tail: min(5 s, lead - 3 s) but at least 1 s (a lead under 4 s
  /// gets the 1 s floor, which can outlast a lead under 1 s: that tail is
  /// always plain, the next-render wait never fits in the timeout).
  /// The deck gives up earlier (`_lockTimeout * 0.8`) and never swaps T after.
  final Duration _lockTimeout;
  StreamSubscription<RemoteTransportEvent>? _subscription;

  /// Station titles the relay stripped from the stream (a live entry only);
  /// the last one is kept until another station is loaded.
  StreamSubscription<String>? _icySub;
  final _icyOut = StreamController<IcyMetadata?>.broadcast();
  IcyMetadata? _icy;

  List<AudioSource> _sources = [];
  int? _index;
  RemoteEntry? _current;
  RemoteEntry? _next;
  int _tokens = 0;

  /// The last [replacedNextCap] next entries a queue edit replaced: the renderer may still
  /// advance to one of them before it has seen the new setNext.
  final _replaced = <RemoteEntry>[];

  /// The Apply now entry being rendered: live until it is handed over.
  RemoteEntry? _applying;

  /// Render state per entry token (current, next and the replaced nexts).
  final _renders = <int, _Render>{};

  /// The rate a rendered entry plays at (its spec's speed); absent means 1.
  final _rates = <int, double>{};

  /// A baked entry's head trim (frames of its own file), by token: T.
  final _trims = <int, int>{};

  /// Full entries a mixed lock replaced with T: a flip to one is a miss.
  final _bakedReplaced = <int>{};

  /// The mixed tail bytes of the current entry's lock, while T is the next.
  ({int token, Uint8List bytes})? _mixedFor;

  /// The lock of a token in flight: a second slot for the same current joins
  /// it instead of mixing again.
  ({int token, Future<Uint8List?> bytes})? _locking;

  @visibleForTesting
  int get trimCount => _trims.length;

  /// The crossfade setting pushed by the handler; null = off.
  CrossfadeSpec? _xfade;

  /// The controller switched crossfade off for the session.
  bool _noCrossfade = false;

  /// DSP pushed by the handler: the render spec reads these, not the renderer.
  final _pushedRg = <IndexedAudioSource, double>{};
  EqualizerConfigurationMessage? _eq;

  /// What the user asked for; the published [speed] is the current entry's.
  double _requestedSpeed = 1;

  /// Bumped when the current entry changes or the deck stops: a wait or a
  /// hand-over of an older generation drops itself in the lane.
  int _gen = 0;
  int? _waitingGen;

  /// Songs in a row the renderer never started; the cap is the local
  /// player's automatic failover limit. A start or a user's pick resets it.
  static const _maxSkips = 2;
  int _skips = 0;

  /// The renderer really played the current song (also under an earlier token
  /// of it): it is never skipped, and only now it counts as heard.
  bool _started = false;
  bool get currentStarted => _started;

  /// Where the current song was asked to start. A renderer that cannot play it
  /// may report 0:00, so the clock does not tell.
  Duration _startAt = Duration.zero;

  /// The first song of the run of skips, and what a give-up hands back.
  _Place? _skippedFrom, _givenUpFrom;
  _Place get _skipOrigin =>
      (_skips > 0 ? _skippedFrom : null) ??
      (source: _current!.source, position: _startAt);

  /// The renderer holds [_current] (and [_next]); queue changes must reach it.
  bool _loaded = false;
  bool _playing = false;
  ProcessingState _state = ProcessingState.idle;
  LoopMode _loop = LoopMode.off;
  bool _shuffle = false;
  double _volume = 1;

  /// The rate the renderer plays at; scales the position extrapolation.
  double _speed = 1;
  Duration _anchorPosition = Duration.zero;
  late DateTime _anchorAt = _now();
  PlaybackEvent _event = PlaybackEvent();

  bool _detached = false;
  bool _closed = false;

  /// Completed (and replaced) by every [_gen] bump: ends the lane's wait for a
  /// running load.
  var _superseded = Completer<void>();
  Future<void> _lane = Future<void>.value();

  /// The command window: while a transport call is queued or running, and for
  /// [_window] after the last command (or advance) settled, renderer position
  /// and playing/paused reports are stale news about the old state: ignored.
  static const _window = Duration(milliseconds: 1500);
  int _busy = 0;
  DateTime? _commandAt;

  /// Buffering is shown from a start (load, play, advance) until the window
  /// ends, so a slow renderer startup is not counted as played time.
  bool _starting = false;

  /// Fires when the window ends while [_starting], so ready is emitted even
  /// if the renderer never reports.
  Timer? _settleTimer;

  final _events = StreamController<PlaybackEvent>.broadcast();
  final _indices = StreamController<int?>.broadcast();
  final _discontinuities = StreamController<PositionDiscontinuity>.broadcast();
  final _loops = StreamController<LoopMode>.broadcast();
  final _shuffles = StreamController<bool>.broadcast();

  // -- State getters -------------------------------------------------------

  @override
  bool get isRemote => true;

  @override
  CastCapabilities get capabilities {
    final rendering = _rendering;
    final current = _current;
    final rendered = current?.media.renderedFile != null;
    final native = _transport is RemoteRateControl;
    return CastCapabilities(
      seek: _canSeek,
      gapless: _device.gapless,
      volume: _device.volume,
      speed: _canSpeed || (rendering && !native),
      replayGain: rendering,
      eq: rendering,
      rendered: rendered,
      // The device/session can crossfade; whether the user wants it is the
      // setting (the switch stays enabled either way).
      crossfade: _rendering && !_noCrossfade && _gapless,
      renderable: rendering,
      applyNow: rendering && !native && current != null && _renderable(current),
    );
  }

  /// A cache is held and the controller has not stopped rendering.
  bool get _rendering => _render != null && !_renderOff;

  bool get _gapless => _gaplessNow?.call() ?? _device.gapless;

  /// Crossfade is set, nothing switched it off, and entries are rendered.
  bool get _crossfadeOn => _xfade != null && !_noCrossfade && _rendering;

  /// Every entry is rendered while a crossfade could use it (M10), even one
  /// whose spec changes no sample.
  bool get _forceRender => _crossfadeOn && _gapless;

  /// Crossfade off for the rest of the session (the controller measured too
  /// many misses); unlocked slots lock plain.
  void stopCrossfade() {
    if (_noCrossfade) return;
    _noCrossfade = true;
    _emit();
  }

  /// The renderer rejects rendered files ([stopRendering]): new entries play
  /// untouched. The cache stays: entries already made still release into it.
  bool _renderOff = false;

  /// Stops rendering new entries for the rest of the session and re-publishes
  /// the capabilities (replayGain/eq/speed/applyNow now false).
  void stopRendering() {
    if (_renderOff) return;
    _renderOff = true;
    // A rendered next the renderer already holds goes back to passthrough.
    final held = _next;
    final r = held == null ? null : _renders[held.token];
    if (held != null && r != null && held.media.renderedFile != null) {
      final plain = _next = RemoteEntry(
        token: ++_tokens,
        source: held.source,
        media: r.plain,
      );
      _renders[plain.token] = _renders.remove(held.token)!;
      _rates.remove(held.token);
      if (_loaded) {
        final gen = _gen;
        // Re-read at run time: it supersedes a queued rendered setNext.
        _run(() async {
          if (gen == _gen && identical(_next, plain)) {
            await _transport.setNext(plain);
          }
        });
      }
    }
    // An Apply now render in flight is rejected: release its caller too.
    final applying = _applying;
    if (applying != null) _endApply(applying);
    _emit();
  }

  /// A finished render that may still be presented (none once stopped).
  RenderedTrack? _trackOf(int token) =>
      _renderOff ? null : _renders[token]?.track;

  /// The renderer refused a rate (or lacks the command): speed stays 1.
  bool _rateOff = false;

  bool get _canSpeed =>
      _device.speed && !_rateOff && _transport is RemoteRateControl;

  @override
  List<AudioSource> get audioSources => UnmodifiableListView(_sources);

  @override
  List<IndexedAudioSource> get sequence => [
    for (final source in _sources) ...source.sequence,
  ];

  @override
  int? get currentIndex => _index;

  @override
  List<int> get effectiveIndices => [
    for (var i = 0; i < _sources.length; i++) i,
  ];

  @override
  LoopMode get loopMode => _loop;

  @override
  bool get shuffleModeEnabled => _shuffle;

  @override
  bool get playing => _playing;

  @override
  ProcessingState get processingState {
    _settle();
    return _state;
  }

  @override
  PlaybackEvent get playbackEvent => _event;

  bool get _canSeek => _device.seek && (_current?.media.ranged ?? false);

  @override
  Duration get position {
    _settle();
    var value = _anchorPosition;
    if (_playing && _state == ProcessingState.ready) {
      value += _now().difference(_anchorAt) * _speed;
    }
    final length = duration;
    return length != null && value > length ? length : value;
  }

  @override
  Duration get bufferedPosition => position;

  @override
  Duration? get duration => _sourceDuration(_current);

  @override
  double get volume => _volume;

  @override
  double get speed => _speed;

  @override
  double get pitch => 1;

  @override
  IcyMetadata? get icyMetadata => _icy;

  // -- Streams -------------------------------------------------------------

  @override
  Stream<PlaybackEvent> get playbackEventStream => _events.stream;

  @override
  Stream<int?> get currentIndexStream => _indices.stream;

  @override
  Stream<PositionDiscontinuity> get positionDiscontinuityStream =>
      _discontinuities.stream;

  @override
  Stream<Duration> get bufferedPositionStream =>
      _events.stream.map((event) => event.bufferedPosition).distinct();

  @override
  Stream<LoopMode> get loopModeStream => _loops.stream;

  @override
  Stream<bool> get shuffleModeEnabledStream => _shuffles.stream;

  @override
  Stream<IcyMetadata?> get icyMetadataStream => _icyOut.stream;

  @override
  Stream<Duration> createPositionStream({
    int steps = 800,
    Duration minPeriod = const Duration(milliseconds: 200),
    Duration maxPeriod = const Duration(milliseconds: 200),
  }) {
    late final StreamController<Duration> controller;
    StreamSubscription<PlaybackEvent>? events;
    Timer? timer;
    controller = StreamController<Duration>.broadcast(
      onListen: () {
        events = _events.stream.listen((_) => controller.add(position));
        timer = Timer.periodic(minPeriod, (_) {
          if (_playing) controller.add(position);
        });
      },
      onCancel: () {
        unawaited(events?.cancel());
        timer?.cancel();
      },
    );
    return controller.stream;
  }

  // -- Window --------------------------------------------------------------

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) => setAudioSources(
    [audioSource],
    preload: preload,
    initialIndex: initialIndex,
    initialPosition: initialPosition,
  );

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    final index = audioSources.isEmpty ? null : initialIndex ?? 0;
    if (index != null) RangeError.checkValidIndex(index, audioSources);
    final previous = _sources;
    _sources = List.of(audioSources);
    try {
      _setCurrent(index, initialPosition ?? Duration.zero, preload: preload);
    } on Object {
      _sources = previous; // the mapper refused: the old queue stays whole
      rethrow;
    }
    _forgetUnqueuedLevels();
    _emit();
    return null; // the renderer's duration is not awaited
  }

  @override
  Future<void> addAudioSources(List<AudioSource> audioSources) =>
      insertAudioSources(_sources.length, audioSources);

  @override
  Future<void> insertAudioSources(
    int index,
    List<AudioSource> audioSources,
  ) async {
    _edit(() {
      _sources.insertAll(index, audioSources);
      final current = _index;
      if (current == null) {
        _setCurrent(0, Duration.zero, preload: false);
      } else if (index <= current) {
        _index = current + audioSources.length;
      }
    });
    _queueChanged();
  }

  @override
  Future<void> removeAudioSourceAt(int index) =>
      removeAudioSourceRange(index, index + 1);

  @override
  Future<void> removeAudioSourceRange(int start, int end) async {
    final current = _index;
    _edit(() {
      _sources.removeRange(start, end);
      if (current != null && current >= start && current < end) {
        // The next item takes the removed one's place; removing the last item
        // ends playback (index on the one before) like a native player.
        // Nothing left leaves no current item.
        final ended = _sources.isNotEmpty && start >= _sources.length;
        final index = _sources.isEmpty
            ? null
            : ended
            ? _sources.length - 1
            : start;
        _setCurrent(index, Duration.zero, preload: false, ended: ended);
      } else if (current != null && current >= end) {
        _index = current - (end - start);
      }
    });
    _forgetUnqueuedLevels();
    _queueChanged();
  }

  @override
  Future<void> moveAudioSource(int currentIndex, int newIndex) async {
    RangeError.checkValidIndex(currentIndex, _sources, 'currentIndex');
    RangeError.checkValidIndex(newIndex, _sources, 'newIndex');
    _sources.insert(newIndex, _sources.removeAt(currentIndex));
    final current = _index;
    if (current == currentIndex) {
      _index = newIndex;
    } else if (current != null) {
      if (currentIndex < current && newIndex >= current) _index = current - 1;
      if (currentIndex > current && newIndex <= current) _index = current + 1;
    }
    _queueChanged();
  }

  @override
  Future<void> setLoopMode(LoopMode mode) async {
    _loop = mode;
    if (!_closed) _loops.add(mode);
    _queueChanged();
  }

  // ponytail: native shuffle is never enabled (the handler orders its own
  // window), so the flag is stored and effectiveIndices stays the identity.
  @override
  Future<void> setShuffleModeEnabled(bool enabled) async {
    _shuffle = enabled;
    if (!_closed) _shuffles.add(enabled);
  }

  // -- Transport -----------------------------------------------------------

  @override
  Future<void> play() async {
    // After the queue ended, play starts the current entry over.
    final finished = _state == ProcessingState.completed;
    if (_playing && !finished) return;
    _anchor(finished ? Duration.zero : position);
    _playing = true;
    if (_current != null && (finished || _state == ProcessingState.idle)) {
      _state = ProcessingState.ready;
    }
    _startBuffering();
    _emit();
    if (_current == null) return;
    if (_loaded && !finished) {
      _runCurrent(_transport.play);
    } else {
      _load(_anchorPosition);
    }
  }

  @override
  Future<void> pause() async {
    _anchor(position);
    _playing = false;
    _emit();
    if (_loaded) _runCurrent(_transport.pause);
  }

  @override
  Future<void> stop() async {
    _bump(); // a waiting render must not load after this
    _anchor(position);
    _playing = false;
    _state = ProcessingState.idle;
    _settleTimer?.cancel();
    _emit();
    if (_loaded) {
      _loaded = false;
      _run(_transport.stop);
    }
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    final target = index ?? _index;
    final to = position ?? Duration.zero;
    if (target == null || target < 0 || target >= _sources.length) return;
    if (target != _index) {
      _setCurrent(target, to, preload: false);
      _emit(reason: PositionDiscontinuityReason.seek);
      return;
    }
    // A transcoded (non-ranged) stream or a renderer that cannot seek only
    // restarts: seek(0) reloads, any other position is refused.
    // A pending render will be ranged: the position waits for the hand-over.
    final canSeek = _canSeek || (_device.seek && _pending(_current));
    if (!canSeek && to != Duration.zero) return;
    final finished = _state == ProcessingState.completed;
    _anchor(_startAt = to);
    if (finished) _state = ProcessingState.ready;
    _emit(reason: PositionDiscontinuityReason.seek);
    if (_loaded && (finished || !canSeek || _inHead(to))) {
      _load(to); // a seek into a baked entry's skipped head reloads it whole
    } else if (_loaded) {
      // Decided at run time on the then-current entry (rate, trim, head): an
      // Apply now may have swapped it, and a flip to T may have made it
      // another track.
      final source = _current?.source;
      _runCurrent(() async {
        final entry = _current;
        if (entry == null || !identical(entry.source, source)) return;
        if (_inHead(to)) {
          _anchor(to); // the flip re-anchored the deck at T's start
          _emit();
          return _load(to);
        }
        await _transport.seek(_entryToRenderer(entry, to));
      });
    }
  }

  // Stores only: the TV volume moves through CastController, never through
  // the deck's ramps, warm mute or ReplayGain.
  @override
  Future<void> setVolume(double volume) async => _volume = volume;

  /// The deck was replaced: stop reacting to the renderer and stop talking to
  /// it. Control calls still update Dart state, so a late `pause` is harmless.
  void abandon() {
    _detached = true;
    _gen++;
    _release();
    _renders.values.forEach(_drop);
    _renders.clear();
    _settleTimer?.cancel();
    unawaited(_subscription?.cancel());
    unawaited(_icySub?.cancel());
    _subscription = null;
    _icySub = null;
  }

  @override
  Future<void> dispose() async {
    abandon();
    if (_closed) return;
    _closed = true;
    await Future.wait([
      _events.close(),
      _indices.close(),
      _discontinuities.close(),
      _loops.close(),
      _shuffles.close(),
      _icyOut.close(),
    ]);
  }

  // Only a rate-capable renderer (Cast) changes speed; the position is
  // re-anchored so it never jumps. Pitch is never sent.
  @override
  Future<void> setSpeed(double speed) async {
    final rate = RemoteRateControl.clamp(speed);
    if (_transport is! RemoteRateControl) {
      // No native rate (UPnP): the speed is rendered, from the next track.
      if (!_rendering || rate == _requestedSpeed) return;
      _requestedSpeed = rate;
      _queueChanged();
      return;
    }
    if (!_canSpeed || rate == _speed) return;
    _requestedSpeed = rate;
    _setRate(rate);
    _run(() => (_transport as RemoteRateControl).setSpeed(rate));
  }

  /// Rate 1 comes only from a refusal: speed is off for good, loaded or not,
  /// and listeners re-read the capabilities.
  void _onRate(double rate) {
    final refused = rate == 1;
    if (refused) _rateOff = true;
    if (rate != _speed && _loaded) {
      _setRate(rate);
    } else {
      _speed = rate;
      if (refused) _emit();
    }
  }

  void _setRate(double rate) {
    _settle();
    _anchor(position); // up to now at the old rate
    _speed = rate;
    _emit();
  }

  // -- Refused: the renderer plays the file as it is ------------------------

  @override
  Future<void> setPitch(double pitch) async {}

  static const _noEqualizer = EqualizerStateMessage(
    enabled: false,
    reason: 'Equalizer is unavailable while casting.',
  );

  // The DSP pushes are stored; only a deck that renders acts on them, and only
  // on entries made after (current is never touched, next gets a new token
  // when its spec changed).
  @override
  Future<EqualizerStateMessage> setEqualizer(
    EqualizerConfigurationMessage configuration,
  ) async {
    if (!_rendering) return _noEqualizer;
    _eq = configuration.enabled ? configuration : null;
    _queueChanged();
    return EqualizerStateMessage(enabled: _eq != null);
  }

  @override
  Future<EqualizerStateMessage> getEqualizerState() async =>
      !_rendering ? _noEqualizer : EqualizerStateMessage(enabled: _eq != null);

  // Stored like the EQ; only a deck that renders acts on it, on entries made
  // after (the current is never touched, a next still withheld or plain is
  // re-minted when crossfade needs its render).
  @override
  Future<void> setCrossfade(CrossfadeSpec? spec) async {
    _xfade = spec;
    _queueChanged();
  }

  @override
  Future<void> setReplayGainLevels({
    required Map<IndexedAudioSource, double> bySource,
    bool live = false,
  }) async {
    if (!_rendering) return;
    _forgetUnqueuedLevels();
    _pushedRg.addAll(bySource);
    _queueChanged();
  }

  @override
  Future<void> setReplayGainBoost({
    required double currentDb,
    Map<IndexedAudioSource, double> bySource = const {},
    Map<IndexedAudioSource, int> durationMsBySource = const {},
  }) async {}

  /// Apply now: renders the current track with today's processing and
  /// restarts it at the position it has reached, keeping play/pause. The
  /// track plays on meanwhile; a newer request, a skip, a stop or the track
  /// ending first abandons this one, and a failed render leaves it playing.
  /// Completes when the restart is queued (the UI shows a busy state until).
  Future<void> applyProcessingNow() async {
    final base = _current;
    if (base == null || !capabilities.applyNow) return;
    if (_detached || _closed || !_loaded) return;
    // Only a current change, a stop or a retry bump _gen (and end _applying);
    // a request must not kill the hand-overs queued for the same generation.
    final gen = _gen;
    final older = _applying;
    if (older != null) _endApply(older); // the newer request wins
    final entry = RemoteEntry(
      token: ++_tokens,
      source: base.source,
      // A retry or fallback current may have no entry: its media is plain.
      media: _renders[base.token]?.plain ?? base.media,
    );
    _applying = entry;
    _startRender(entry, true);
    final r = _renders[entry.token]!;
    // An identity spec has no job: the restart plays the track untouched.
    final identity = r.done;
    final track = identity ? null : await r.result.future;
    bool stale() =>
        !identical(_applying, entry) ||
        gen != _gen ||
        _detached ||
        _closed ||
        _renderOff ||
        !_loaded ||
        !identical(_current, base) ||
        _state == ProcessingState.completed;
    if (stale()) return _endApply(entry);
    if (track == null && !identity) {
      AppLogger.warning('Apply now: render failed, the track plays on');
      return _endApply(entry);
    }
    _run(cap: _loadTimeout, () async {
      if (stale()) return _endApply(entry);
      final loaded = track == null ? entry : _withTrack(entry, track);
      _untrimNext();
      _current = loaded;
      _applying = null;
      _gc();
      // A transcoded stream cannot start anywhere but at its beginning.
      final at = loaded.media.ranged ? position : Duration.zero;
      _anchor(at);
      _startBuffering();
      _emit();
      await _handOver(loaded, _handable(_next), at, _playing);
    });
  }

  /// A new generation: queued hand-overs of the old one drop themselves, and
  /// an Apply now render in flight is let go (its caller is released).
  void _bump() {
    _gen++;
    _release();
    final applying = _applying;
    if (applying != null) _endApply(applying);
  }

  /// Lets the lane stop waiting for a running load: whatever bumped [_gen]
  /// (a skip, stop or retry) must not queue behind it. The load itself goes on
  /// in the transport, which serializes its calls.
  void _release() {
    _superseded.complete();
    _superseded = Completer<void>();
  }

  /// Lets go of an Apply now render that will not be used.
  void _endApply(RemoteEntry entry) {
    if (identical(_applying, entry)) _applying = null;
    final r = _renders.remove(entry.token);
    if (r != null) _drop(r);
    _rates.remove(entry.token);
    _retain();
  }

  /// The renderer refused the Navis-rendered current: play the file as it is
  /// (new token, rate 1) where the refused load started. Any kind retries.
  void _retryPassthrough(int token, RefusalKind kind) {
    final current = _current;
    final r = _renders[token];
    if (current == null || r == null) return;
    AppLogger.warning('Remote refused rendered $token (${kind.name}): retry');
    final retry = RemoteEntry(
      token: ++_tokens,
      source: current.source,
      media: r.plain,
    );
    _bump(); // an Apply now waiting would restart the refused file
    _untrimNext(); // the new current has a fresh, unlocked tail
    _current = retry;
    _gc();
    // The refused load never played; a transcoded stream starts at zero.
    final at = !retry.media.ranged
        ? Duration.zero
        : _started
        ? _anchorPosition
        : _startAt;
    _anchor(at);
    _load(at);
    _emit();
    // Last, so a throwing controller callback cannot skip the retry load.
    try {
      onPassthroughRetry?.call(token, kind, retry.token);
    } on Object catch (error) {
      AppLogger.warning('Passthrough retry callback failed: $error');
    }
  }

  /// The renderer answers but cannot play the current song: go on to the next
  /// one, silently like the local player, or give up.
  void _skipUnplayable(int token, RefusalKind kind) {
    final current = _current;
    if (current == null || current.token != token) {
      AppLogger.info('Remote load refusal for $token ignored');
      return;
    }
    if (current.media.renderedFile != null) {
      return _retryPassthrough(token, kind);
    }
    final next = _nextIndex();
    final skips = _skips + 1;
    if (current.media.live || _started || skips > _maxSkips || next == null) {
      return _giveUp();
    }
    AppLogger.warning(
      'Remote cannot play $token (${kind.name}): skip $skips/$_maxSkips',
    );
    final from = _skipOrigin;
    try {
      _setCurrent(next, Duration.zero, preload: false);
    } on Object catch (error) {
      AppLogger.warning('Remote skip failed: $error');
      return _giveUp();
    }
    _skips = skips;
    _skippedFrom = from;
    _emit(reason: PositionDiscontinuityReason.autoAdvance);
  }

  /// Hands the unplayable song to the controller. The clock ran on while the
  /// renderer was silent: back to where the song was to start. The hand-back
  /// goes to the first song skipped on the way here ([handBackPoint]).
  void _giveUp() {
    AppLogger.warning('Remote playback given up after $_skips skips');
    _givenUpFrom = _started ? null : _skipOrigin;
    _starting = false;
    _anchor(_anchorPosition);
    if (_playing) _state = ProcessingState.buffering;
    _emit();
    onUnplayable?.call();
  }

  // -- Internals -----------------------------------------------------------

  RemoteEntry _entry(AudioSource source, {bool urgent = false}) {
    final entry = RemoteEntry(
      token: ++_tokens,
      source: source,
      media: _map(source),
    );
    _startRender(entry, urgent);
    return entry;
  }

  // -- Rendering -----------------------------------------------------------

  Duration _toRenderer(Duration position, double rate) => rate == 1
      ? position
      : Duration(microseconds: (position.inMicroseconds / rate).round());

  Duration _toSource(Duration position, double rate) => rate == 1
      ? position
      : Duration(microseconds: (position.inMicroseconds * rate).round());

  double _rate(RemoteEntry? entry) => _rates[entry?.token] ?? 1;

  /// The one place a baked entry's head trim meets the speed: [entry]'s
  /// renderer time to source time, and back (negative: inside the skipped
  /// head, so the full file is needed).
  Duration _entryToSource(RemoteEntry? entry, Duration renderer) =>
      _toSource(renderer + _trimTime(entry), _rate(entry));

  Duration _entryToRenderer(RemoteEntry? entry, Duration source) =>
      _toRenderer(source, _rate(entry)) - _trimTime(entry);

  /// The head a baked entry skips, in its own (renderer) time.
  Duration _trimTime(RemoteEntry? entry) {
    final frames = _trims[entry?.token];
    final rate = _renders[entry?.token]?.track?.sampleRate;
    return frames == null || rate == null
        ? Duration.zero
        : _framesToTime(frames, rate);
  }

  Duration _framesToTime(int frames, int rate) => Duration(
    microseconds: (frames * Duration.microsecondsPerSecond / rate).round(),
  );

  int _framesOf(RenderedTrack track) =>
      (track.duration.inMicroseconds *
              track.sampleRate /
              Duration.microsecondsPerSecond)
          .round();

  /// A rendered entry's duration is renderer time: back to source time.
  Duration? _sourceDuration(RemoteEntry? entry) {
    final length = entry?.media.duration;
    return length == null ? null : _entryToSource(entry, length);
  }

  /// The spec [source] would be rendered with now; a native-rate transport
  /// (Cast) keeps the speed out of it.
  RenderSpec _specOf(AudioSource source) {
    final indexed = source is IndexedAudioSource ? source : null;
    return RenderSpec(
      rgDb:
          (indexed == null ? null : _pushedRg[indexed]) ??
          indexed?.replayGainDb ??
          0,
      eq: _eq,
      speed: _transport is RemoteRateControl ? 1 : _requestedSpeed,
    );
  }

  /// The renderer is only ever given entries whose render is over (or that
  /// never had one): a pending next is withheld and set when it lands.
  bool _pending(RemoteEntry? entry) =>
      entry != null && !(_renders[entry.token]?.done ?? true);

  RemoteEntry? _handable(RemoteEntry? entry) => _pending(entry) ? null : entry;

  /// Records the entry's spec and starts its job when the spec changes the
  /// samples. [urgent]: the track being waited for.
  void _startRender(RemoteEntry entry, bool urgent) {
    final cache = _render;
    if (cache == null || _renderOff || _detached) return;
    final spec = _specOf(entry.source);
    final r = _renders[entry.token] = _Render(spec, entry.media);
    if (!_renderable(entry)) return;
    if (spec.isIdentity && !_forceRender) {
      r.skipped = true;
      return;
    }
    r.done = false;
    unawaited(
      _runRender(cache, entry, entry.source as IndexedAudioSource, r, urgent),
    );
  }

  /// Only a finite, indexed track has samples to render.
  bool _renderable(RemoteEntry entry) =>
      entry.source is IndexedAudioSource &&
      !entry.media.live &&
      entry.media.duration != null;

  Future<void> _runRender(
    RenderCache cache,
    RemoteEntry entry,
    IndexedAudioSource source,
    _Render r,
    bool urgent,
  ) async {
    RenderedTrack? track;
    try {
      final input = await RenderCache.renderInputOf(source);
      final job = input == null || r.dropped
          ? null
          : await cache.job(
              songId: source.tag is MediaItem
                  ? (source.tag as MediaItem).id
                  : input,
              input: input,
              spec: r.spec,
              duration: entry.media.duration,
              urgent: urgent,
            );
      r.key = job?.key;
      // Keys are known now: cancels what nobody names (also a job made for an
      // entry dropped meanwhile), keeps one an entry shares.
      _retain();
      if (job != null) track = await job.result;
    } on Object catch (error) {
      if (error is! RenderCancelled) {
        AppLogger.warning('Render of ${entry.token} failed: $error');
      }
    }
    if (track != null && (r.dropped || !cache.hold(track.file))) track = null;
    r.track = track;
    r.held = track?.file;
    r.done = true;
    r.result.complete(track);
    if (!r.dropped) _onRenderDone(entry.token);
  }

  /// Keeps only the cache jobs a live entry names. Not while a job is being
  /// made (its key is unknown, it may share a running one): that job's own
  /// completion of the key calls this again.
  void _retain() {
    if (_detached) return; // the deck that replaced this one owns the cache
    if (_renders.values.any((r) => !r.done && r.key == null && !r.dropped)) {
      return;
    }
    unawaited(
      _render?.retain({
            for (final r in _renders.values)
              if (r.key != null) r.key!,
          }) ??
          Future.value(),
    );
  }

  /// Lets go of a render nobody wants: its job is cancelled by the next
  /// retain, its finished file released.
  void _drop(_Render r) {
    r.dropped = true;
    final file = r.held;
    r.held = null;
    if (file != null) unawaited(_render?.release(file) ?? Future.value());
  }

  /// Pushed levels of sources that left the queue; a later push may name
  /// sources not queued yet, so only queue removals prune.
  void _forgetUnqueuedLevels() {
    final queued = Set<Object>.identity()..addAll(sequence);
    _pushedRg.removeWhere((source, _) => !queued.contains(source));
  }

  /// Forgets what left current, next and the replaced nexts; the cache keeps
  /// only the jobs still named.
  void _gc() {
    if (_render == null || _detached) return;
    final live = {
      _current?.token,
      _next?.token,
      _applying?.token,
      for (final e in _replaced) e.token,
    };
    _renders.removeWhere((token, r) {
      if (live.contains(token)) return false;
      _drop(r);
      return true;
    });
    _rates.removeWhere((token, _) => !live.contains(token));
    _trims.removeWhere((token, _) => !live.contains(token));
    if (_mixedFor != null &&
        (_current?.token != _mixedFor!.token ||
            !_trims.containsKey(_next?.token))) {
      _mixedFor = null;
    }
    _retain();
  }

  /// [entry] with its rendered file: renderer-time duration, ranged WAV and,
  /// while crossfade is on, the late-bound tail slot.
  RemoteEntry _withTrack(RemoteEntry entry, RenderedTrack track, {int? token}) {
    final r = _renders[entry.token]!;
    final id = token ?? entry.token;
    final next = RemoteEntry(
      token: id,
      source: entry.source,
      media: entry.media.copyWith(
        duration: track.duration,
        ranged: true,
        renderedFile: track.file,
        tail: _tailFor(id, track),
      ),
    );
    if (next.token != entry.token) {
      _renders[next.token] = _renders.remove(entry.token)!;
    }
    _rates[next.token] = r.spec.speed;
    return next;
  }

  // -- Crossfade: the tail slot, the lock and T ------------------------------

  /// The tail slot of entry [token] (rendered as [track], after [trim] frames
  /// of head trim): null when crossfade is off here or the track is too short
  /// to fade out of (a plain tail).
  RemoteTail? _tailFor(int token, RenderedTrack track, {int trim = 0}) {
    final spec = _xfade;
    if (spec == null || !_crossfadeOn || !_gapless) return null;
    final rate = track.sampleRate;
    final total = _framesOf(track) - trim;
    final fOut = crossfadeFrames(_seconds(spec.duration), rate);
    if (fOut <= 0 || total < 2 * fOut) return null;
    final start = total - fOut;
    return RemoteTail(
      startFrame: start,
      sampleRate: rate,
      lock: () => _lockTail(token, track, spec),
      allowedEndFrame: (request) => _allowedEnd(token, request, start, rate),
      farFromTail: () => _farFromTail(token, start, rate),
      lockTimeout: _lockTimeout,
    );
  }

  double _seconds(Duration d) =>
      d.inMicroseconds / Duration.microsecondsPerSecond;

  int _leadFrames(int rate, [Duration extra = Duration.zero]) =>
      ((_crossfadeLead + extra).inMicroseconds *
              rate /
              Duration.microsecondsPerSecond)
          .round();

  /// The renderer's playhead in the frames of the current entry's file.
  int _playheadFrame(int rate) {
    final current = _current;
    final time = _entryToRenderer(current, position);
    if (time <= Duration.zero) return 0;
    return (time.inMicroseconds * rate / Duration.microsecondsPerSecond)
        .round();
  }

  /// Pacing: the current entry may run `lead` ahead of the playhead (or of
  /// where the renderer seeked to); any other (a prefetched next) only a lead
  /// from its start, never into its own tail.
  int _allowedEnd(int token, int requestFrame, int tailStart, int rate) {
    final lead = _leadFrames(rate);
    if (_current?.token != token) return math.min(lead, tailStart);
    return math.max(_playheadFrame(rate), requestFrame) + lead;
  }

  bool _farFromTail(int token, int tailStart, int rate) =>
      _current?.token != token ||
      _playheadFrame(rate) <
          tailStart - _leadFrames(rate, const Duration(seconds: 2));

  /// The lock gate's readback half (true without a callback).
  @visibleForTesting
  bool get readbackConfirmedNow => _readbackConfirmed?.call() ?? true;

  /// Whether [token] may still decide its tail now.
  bool _mayBake(int token) =>
      !_detached &&
      !_closed &&
      _current?.token == token &&
      _crossfadeOn &&
      _gapless &&
      readbackConfirmedNow;

  /// Where a hand-back to the phone resumes (row 14): the index and source
  /// time the local deck loads. Before the midpoint of a baked fade it is the
  /// current track where the renderer is; past it, the next track at the
  /// elapsed fade time (its head is what is heard), with no fade of its own.
  /// On T this is just the deck's index and position. After a mid-fade queue
  /// edit (T moved to `_replaced`, the next is full again) it returns N even
  /// past the midpoint, by design: the renderer may still play the old next.
  /// After a give-up it is the place the user cast from, not the last song
  /// tried.
  ({int? index, Duration position}) get handBackPoint {
    if (_givenUpFrom case (:final source, :final position)) {
      final index = _sources.indexWhere((s) => identical(s, source));
      if (index >= 0) return (index: index, position: position);
    }
    final here = (index: _index, position: position);
    final current = _current;
    final tail = current?.media.tail;
    final next = _next;
    final length = current?.media.duration;
    final following = _nextIndex();
    if (tail == null ||
        length == null ||
        following == null ||
        next == null ||
        !_trims.containsKey(next.token)) {
      return here;
    }
    final rate = tail.sampleRate;
    final start = tail.startFrame;
    final fade =
        (length.inMicroseconds * rate / Duration.microsecondsPerSecond)
            .round() -
        start;
    final elapsed = _playheadFrame(rate) - start;
    if (elapsed * 2 <= fade) return here;
    return (
      index: following,
      position: _toSource(
        _framesToTime(math.min(elapsed, fade), rate),
        _rate(next),
      ),
    );
  }

  String? _albumOf(AudioSource source) {
    final tag = source is IndexedAudioSource ? source.tag : null;
    return tag is MediaItem ? (tag.extras?['albumId'] as String?) : null;
  }

  /// The tail slot's lock (M6): the mixed bytes when the next track is
  /// eligible, rendered and the renderer will take T, else null (plain tail).
  /// Never throws: the session serves plain on any failure.
  Future<Uint8List?> _lockTail(
    int token,
    RenderedTrack out,
    CrossfadeSpec spec,
  ) {
    final running = _locking;
    if (running != null && running.token == token) return running.bytes;
    late final Future<Uint8List?> bytes;
    bytes = _lockNow(token, out, spec).whenComplete(() {
      if (identical(_locking?.bytes, bytes)) _locking = null;
    });
    _locking = (token: token, bytes: bytes);
    return bytes;
  }

  Future<Uint8List?> _lockNow(
    int token,
    RenderedTrack out,
    CrossfadeSpec spec,
  ) async {
    final started = Stopwatch()..start();
    try {
      if (!_mayBake(token)) return null;
      var full = _next;
      if (full == null) return null;
      // A re-lock of the same current (the session built a new slot): the
      // bytes T was minted for, never a second mix into T.
      if (_trims.containsKey(full.token)) {
        return _mixedFor?.token == token ? _mixedFor!.bytes : null;
      }
      final pending = _renders[full.token];
      if (pending != null && !pending.done) {
        try {
          await pending.result.future.timeout(_nextRenderWait);
        } on TimeoutException {
          AppLogger.info('Crossfade lock: next render too slow, plain tail');
          return null;
        }
        if (!_mayBake(token)) return null;
        full = _next; // the finished render re-tokened it
      }
      final incoming = full == null ? null : _renders[full.token]?.track;
      final current = _current;
      if (full == null ||
          current == null ||
          incoming == null ||
          full.media.renderedFile == null) {
        return null;
      }
      final allowed = crossfadePairAllowed(
        fade: spec.duration,
        type: spec.type,
        loopMode: _loop,
        currentDuration: out.duration,
        currentAlbumId: _albumOf(current.source),
        nextAlbumId: _albumOf(full.source),
        nextOffset: Duration.zero,
      );
      if (!allowed || incoming.duration < spec.duration * 2) return null;
      final bytes = await _mixer(out, incoming, spec.duration);
      // A queue edit or a skip during the mix: the mix is for nothing.
      if (bytes == null || !_mayBake(token) || !identical(_next, full)) {
        return null;
      }
      // The slot gave up (or is about to): it serves plain, so T must not go.
      if (started.elapsed >= _lockTimeout * 0.8) {
        AppLogger.info('Crossfade lock: too slow, plain tail');
        return null;
      }
      final trimmed = _mintTrimmed(full, incoming, spec);
      if (trimmed == null) return null;
      _swapNext(trimmed, full);
      // Mixed bytes only once the renderer holds T: if presenting T fails the
      // bridge must not have served a tail that already carries N+1's head.
      final deadline = _lockTimeout * 0.8;
      // setNext clears the renderer's readback gate and T's own readback
      // lands ~1 s later: wait for it inside the same budget, so a renderer
      // that kept the full next still gets a plain tail.
      if (await _setNextWithin(trimmed, deadline - started.elapsed) &&
          await _readbackWithin(deadline - started.elapsed) &&
          identical(_next, trimmed) &&
          _mayBake(token)) {
        _mixedFor = (token: token, bytes: bytes);
        return bytes;
      }
      AppLogger.info(
        'Crossfade lock: next not presentable in time, plain tail',
      );
      if (identical(_next, trimmed)) {
        // T never reached the renderer, which still holds the full next.
        _bakedReplaced.remove(full.token);
        _untrimNext();
        final next = _handable(_next);
        _runCurrent(() => _transport.setNext(next));
      } else {
        // A queue edit replaced T while we waited: the edit's own setNext
        // follows. A flip to T is now a miss, a flip to the full next plain.
        _bakedReplaced
          ..remove(full.token)
          ..add(trimmed.token);
      }
      return null;
    } on Object catch (error) {
      AppLogger.warning('Crossfade lock failed, plain tail: $error');
      return null;
    }
  }

  /// T: the next track from frame F_in on, as a deck entry of its own (own
  /// token, render row, rate, trim and cache hold, so it outlives the full
  /// entry it replaces) with a tail slot for the following boundary.
  RemoteEntry? _mintTrimmed(
    RemoteEntry full,
    RenderedTrack track,
    CrossfadeSpec spec,
  ) {
    final fIn = crossfadeFrames(_seconds(spec.duration), track.sampleRate);
    final token = ++_tokens;
    if (!_cloneRow(full.token, token, track)) {
      return null;
    }
    _rates[token] = _rates[full.token] ?? 1;
    _trims[token] = fIn;
    final tail = _tailFor(token, track, trim: fIn);
    return RemoteEntry(
      token: token,
      source: full.source,
      media: full.media.copyWith(
        duration: _framesToTime(_framesOf(track) - fIn, track.sampleRate),
        headTrim: fIn,
        tail: tail,
        clearTail: tail == null, // never the full entry's slot
      ),
    );
  }

  /// A render row for [token] sharing [from]'s spec, finished with [track]
  /// and holding the file on its own. False when the cache lost the file.
  bool _cloneRow(int from, int token, RenderedTrack track) {
    final cache = _render;
    final source = _renders[from];
    if (cache == null || source == null || !cache.hold(track.file)) {
      return false;
    }
    _renders[token] = _Render(source.spec, source.plain)
      ..done = true
      ..track = track
      ..held = track.file
      ..result.complete(track);
    return true;
  }

  /// A mixed lock: [trimmed] is the next now, the full entry it replaces
  /// stays remembered (the renderer may still flip to it).
  void _swapNext(RemoteEntry trimmed, RemoteEntry full) {
    _next = trimmed;
    _remember(full);
    _bakedReplaced.add(full.token);
    _gc();
  }

  /// Hands [entry] to the renderer through the lane and reports whether that
  /// worked within [budget]. A call that gave up (budget over, or still queued
  /// behind a hung one) never runs late: the caller put the full next back,
  /// so the identity guard skips it.
  Future<bool> _setNextWithin(RemoteEntry entry, Duration budget) {
    if (!_loaded) return Future.value(true); // the hand-over reads _next
    final done = Completer<bool>();
    final gen = _gen;
    _run(() async {
      if (gen != _gen || !identical(_next, entry)) return done.complete(false);
      try {
        await _transport.setNext(entry);
        if (!done.isCompleted) done.complete(true);
      } on Object {
        if (!done.isCompleted) done.complete(false);
        rethrow; // the lane logs it, as for every other call
      }
    });
    final timer = Timer(budget, () {
      if (!done.isCompleted) done.complete(false);
    });
    return done.future.whenComplete(timer.cancel);
  }

  /// Whether the renderer's readback confirms its next within [budget]
  /// (true at once without a readback; gives up when the deck goes away).
  Future<bool> _readbackWithin(Duration budget) async {
    final waited = Stopwatch()..start();
    while (!readbackConfirmedNow) {
      final left = budget - waited.elapsed;
      if (_detached || _closed || left <= Duration.zero) return false;
      // The last sleep stops at the budget: nothing past it is accepted.
      await Future<void>.delayed(
        left < const Duration(milliseconds: 50)
            ? left
            : const Duration(milliseconds: 50),
      );
    }
    return true;
  }

  void _remember(RemoteEntry entry) {
    _replaced.add(entry);
    if (_replaced.length > replacedNextCap) {
      _bakedReplaced.remove(_replaced.removeAt(0).token);
    }
  }

  /// The current gets a new token: T would play N+1's tail-less remainder
  /// after a fade nobody hears, so the full next goes back in (T stays
  /// remembered for a renderer that flips to it anyway). The caller hands the
  /// next to the renderer.
  void _untrimNext() {
    final trimmed = _next;
    if (trimmed == null || !_trims.containsKey(trimmed.token)) return;
    _remember(trimmed);
    // A flip to T now is a miss: the current plays a plain tail, F s lost.
    _bakedReplaced.add(trimmed.token);
    _next = _fullOf(trimmed);
    _gc();
  }

  /// The full entry of [trimmed]'s source under a fresh token: its rendered
  /// file (held again) with an unlocked tail, or a new render when the cache
  /// lost the file.
  RemoteEntry _fullOf(RemoteEntry trimmed, {bool urgent = false}) {
    final track = _renders[trimmed.token]?.track;
    if (track != null) {
      final fresh = RemoteEntry(
        token: ++_tokens,
        source: trimmed.source,
        media: _map(trimmed.source),
      );
      if (_cloneRow(trimmed.token, fresh.token, track)) {
        return _withTrack(fresh, track);
      }
    }
    return _entry(trimmed.source, urgent: urgent);
  }

  /// A render finished: only a next entry has work (the current one is
  /// waited for in [_finishWait]). It keeps its place under a new token when
  /// rendered; a failed one plays untouched under the old one.
  void _onRenderDone(int token) {
    if (_detached || _closed) return;
    final before = _next;
    if (before == null || before.token != token) return;
    final track = _trackOf(token);
    final next = track == null
        ? before
        : _next = _withTrack(before, track, token: ++_tokens);
    if (!_loaded) return; // the hand-over reads _next when it runs
    final gen = _gen;
    _run(() async {
      if (gen == _gen && identical(_next, next)) {
        await _transport.setNext(next);
      }
    });
  }

  int? _nextIndex() {
    final index = _index;
    if (index == null) return null;
    if (_loop == LoopMode.one) return index;
    if (index + 1 < _sources.length) return index + 1;
    return _loop == LoopMode.all ? 0 : null;
  }

  /// Recomputes [_next], keeping the existing entry (and its token) while it
  /// still names the same source. Returns whether it changed.
  bool _refreshNext() {
    final before = _next;
    final index = _nextIndex();
    if (index == null) {
      _next = null;
    } else if (before == null ||
        !identical(before.source, _sources[index]) ||
        _specChanged(before) ||
        _needsForcedRender(before)) {
      try {
        _next = _entry(_sources[index]);
      } on Object catch (error) {
        AppLogger.warning('Remote next entry cannot be mapped: $error');
        _next = null;
      }
    }
    final changed = !identical(before, _next);
    // A pending next was never handed over: nothing can advance to it.
    if (before != null && changed && !_pending(before)) {
      _remember(before);
    }
    _gc();
    return changed;
  }

  /// Crossfade came on after [entry] was made: its identity spec had no
  /// render, which the next track now needs (M10). Never the current.
  bool _needsForcedRender(RemoteEntry entry) =>
      !_trims.containsKey(entry.token) &&
      _forceRender &&
      _renderable(entry) &&
      (_renders[entry.token]?.skipped ?? false);

  /// A DSP push changed what [entry] would be rendered with.
  /// Never T: once the tail is baked the boundary is committed, the new
  /// processing applies from the track after.
  bool _specChanged(RemoteEntry entry) =>
      !_trims.containsKey(entry.token) &&
      _rendering &&
      _renderable(entry) &&
      _specOf(entry.source) != _renders[entry.token]?.spec;

  /// Applies a queue edit; a refusing mapper rolls the list back in place.
  void _edit(void Function() apply) {
    final before = List.of(_sources);
    try {
      apply();
    } on Object {
      _sources
        ..clear()
        ..addAll(before);
      rethrow;
    }
  }

  /// Makes [index] current at [to] (zero when it cannot be sought). Maps first,
  /// so a refusing mapper leaves the state untouched. The renderer is told
  /// when it already holds the queue, is playing, or [preload] asks; [ended]
  /// (the playing last item was removed) stops it instead.
  void _setCurrent(
    int? index,
    Duration to, {
    required bool preload,
    bool ended = false,
  }) {
    final ready = _next;
    final entry = index == null
        ? null
        : ready != null &&
              !_renderOff &&
              identical(ready.source, _sources[index]) &&
              _specOf(ready.source) == _renders[ready.token]?.spec
        // A skip to the next reuses its render; T (head cut) goes back whole.
        // The spec is compared outright: _specChanged exempts T.
        ? _fullOf(ready, urgent: true)
        : _entry(_sources[index], urgent: true);
    _bump();
    // A station's title would otherwise outlive it until the next ICY block
    // (a new station's present() bumps the relay token, so a late title from
    // the old registration is dropped upstream); clear it on the stream too.
    if (_icy != null) {
      _icy = null;
      if (!_icyOut.isClosed) _icyOut.add(null);
    }
    _index = index;
    _current = entry;
    _started = false;
    _skips = 0;
    _givenUpFrom = null;
    _next = null;
    _replaced.clear();
    _bakedReplaced.clear();
    _refreshNext();
    _anchor(
      ended
          ? _sourceDuration(entry) ?? Duration.zero
          : entry != null &&
                (entry.media.ranged || _pending(entry)) &&
                _device.seek
          ? to
          : Duration.zero,
    );
    _state = entry == null
        ? ProcessingState.idle
        : ended
        ? ProcessingState.completed
        : ProcessingState.ready;
    if (entry == null || ended) {
      if (_loaded) _run(_transport.stop);
      _loaded = false;
    } else if (preload || _loaded || _playing) {
      _load(_anchorPosition);
    } else {
      _loaded = false;
    }
  }

  void _load(Duration position) {
    _startAt = position;
    if (_inHead(position)) _fullCurrent();
    _untrimNext(); // the renderer gets the full next; a lock makes T again
    final current = _current;
    if (current == null) return;
    if (_waitingGen == _gen || _pending(current)) return _wait(current);
    _loaded = true;
    final play = _playing;
    final gen = _gen;
    _startBuffering();
    _run(cap: _loadTimeout, () async {
      // A skip or stop queued behind a hung call wins.
      if (gen != _gen) return;
      // An Apply now ahead of this call may have swapped the entry.
      final held = _current;
      final entry = held != null && identical(held.source, current.source)
          ? held
          : current;
      // Re-read at run time: a stop of rendering may have swapped the next.
      await _handOver(_swapped(entry), _handable(_next), position, play);
    });
  }

  /// [current] with its finished render, if it has one (same token: the
  /// renderer has not seen it yet).
  RemoteEntry _swapped(RemoteEntry current) {
    final track = _trackOf(current.token);
    if (track == null || current.media.renderedFile != null) return current;
    _current = _withTrack(current, track);
    _emit(); // the rendered flag flips: listeners re-read the capabilities
    return _current!;
  }

  Duration _atLeastZero(Duration d) => d < Duration.zero ? Duration.zero : d;

  /// [position] (source time) lies in the head the current baked entry (T)
  /// skips: only the full file can play it.
  bool _inHead(Duration position) =>
      _trims.containsKey(_current?.token) &&
      _entryToRenderer(_current, position) < Duration.zero;

  /// The current is T and the listener went back into the head it skips: the
  /// full entry takes its place under a new token (the `_retryPassthrough`
  /// shape) with a fresh unlocked tail. The caller loads it.
  void _fullCurrent() {
    final trimmed = _current;
    if (trimmed == null) return;
    // An Apply now in flight promised today's processing: render that, not
    // T's old file (the bump below ends the Apply now).
    final applying = _applying != null;
    _bump(); // queued hand-overs of the old entry drop themselves
    _untrimNext(); // T's own next was baked for T's tail
    _current = applying
        ? _entry(trimmed.source, urgent: true)
        : _fullOf(trimmed, urgent: true);
    _gc();
  }

  /// The renderer takes [current] at the source-time [position]; the rate of
  /// the entry actually handed converts it.
  Future<void> _handOver(
    RemoteEntry current,
    RemoteEntry? next,
    Duration position,
    bool play,
  ) {
    final rate = _rate(current);
    if (_transport is! RemoteRateControl && rate != _speed) _setRate(rate);
    // A position in T's skipped head is the caller's to catch (_inHead): it
    // would land at 0 here, F late, without an error.
    return _transport.load(
      current,
      next,
      position: _atLeastZero(_entryToRenderer(current, position)),
      play: play,
    );
  }

  /// The current entry is still rendering: the renderer is stopped (so the
  /// old track is not heard and its Ended/Advanced are dropped by [_loaded])
  /// and the deck buffers until the render lands or [_renderDeadline]. Commands
  /// meanwhile change deck state only; the hand-over reads it when it runs.
  void _wait(RemoteEntry current) {
    final gen = _gen;
    _startBuffering();
    if (_waitingGen == gen) return;
    _waitingGen = gen;
    if (_loaded) {
      _loaded = false;
      _run(_transport.stop);
    }
    _busy++; // by hand: _run's call cap must not cut the wait
    _commandAt = _now();
    unawaited(_finishWait(current, gen));
  }

  Future<void> _finishWait(RemoteEntry current, int gen) async {
    final r = _renders[current.token]!;
    try {
      await r.result.future.timeout(_renderDeadline);
    } on TimeoutException {
      // A deadline from a wait that a stop or skip ended acts on nothing.
      if (gen == _gen && !_detached && !_closed) {
        AppLogger.warning('Render of ${current.token} too slow: passthrough');
        _drop(r);
        _renders[current.token] = _Render(r.spec, r.plain);
        _retain();
      }
    }
    try {
      if (gen != _gen || _detached || _closed) return;
      _waitingGen = null;
      final entry = _swapped(current);
      if (!entry.media.ranged && _anchorPosition != Duration.zero) {
        _anchor(Duration.zero); // a seek during the wait cannot apply to it
        _emit();
      }
      _loaded = true;
      _run(cap: _loadTimeout, () async {
        // Re-read at run time: a skip or stop queued behind a hung call wins.
        if (gen != _gen) return;
        _untrimNext(); // guard: _fullCurrent and _load have already done it
        await _handOver(entry, _handable(_next), _anchorPosition, _playing);
      });
    } finally {
      _busy--;
      _commandAt = _now();
      _armSettle();
    }
  }

  /// After a window or loop change: re-issues setNext only if next changed.
  void _queueChanged() {
    if (_refreshNext() && _loaded) {
      final next = _handable(_next);
      _runCurrent(() => _transport.setNext(next));
    }
    _emit();
  }

  bool get _inWindow {
    final at = _commandAt;
    return _busy > 0 || (at != null && _now().difference(at) < _window);
  }

  void _startBuffering() {
    if (!_playing || _current == null) return;
    _state = ProcessingState.buffering;
    _starting = true;
    _commandAt = _now(); // the window opens here, before the call is queued
    _armSettle();
  }

  void _armSettle() {
    _settleTimer?.cancel();
    final at = _commandAt;
    final left = _busy > 0 || at == null
        ? _window
        : _window - _now().difference(at);
    _settleTimer = _starting && !_detached
        ? Timer(left > Duration.zero ? left : Duration.zero, _onSettleTimer)
        : null;
  }

  void _onSettleTimer() {
    if (_inWindow) return _armSettle(); // a call is running or just ended
    _settle();
    // A getter may have settled first without emitting.
    if (_event.processingState != _state) _emit();
  }

  /// Ends the startup buffering once the window is over, counting the played
  /// time from there.
  void _settle() {
    if (!_starting || _inWindow) return;
    _starting = false;
    if (_state != ProcessingState.buffering) return;
    _state = ProcessingState.ready;
    _anchor(_anchorPosition);
  }

  void _anchor(Duration position) {
    _anchorPosition = position;
    _anchorAt = _now();
  }

  /// Publishes the state. The index is already updated, so a listener of the
  /// discontinuity stream reads the new [currentIndex]; the playback event
  /// and the index stream follow, as just_audio orders them.
  void _emit({PositionDiscontinuityReason? reason}) {
    _settle();
    final previous = _event;
    _event = PlaybackEvent(
      processingState: _state,
      updateTime: _anchorAt,
      updatePosition: _anchorPosition,
      bufferedPosition: _anchorPosition,
      duration: duration,
      currentIndex: _index,
    );
    if (_closed) return;
    if (reason != null) {
      _discontinuities.add(PositionDiscontinuity(reason, previous, _event));
    }
    _events.add(_event);
    if (previous.currentIndex != _index) _indices.add(_index);
  }

  /// One serial lane, a time cap per call. A failed or timed-out call is
  /// logged and the lane moves on; the transport reports a dead renderer as
  /// a [RemoteFailed] event. A load passes [cap] (a TV may fetch the track
  /// before it answers) and also ends its wait when a newer generation
  /// supersedes it.
  void _run(Future<void> Function() call, {Duration? cap}) {
    if (_detached) return;
    _settle();
    _busy++;
    _commandAt = _now();
    _lane = _lane
        .then((_) async {
          // A call queued behind a hung one must not run after the deck was
          // abandoned.
          if (_detached) return;
          if (cap == null) {
            await call().timeout(_callTimeout);
          } else {
            await _awaitLoad(call, cap);
          }
        })
        .catchError((Object error) {
          AppLogger.warning('Remote transport call failed: $error');
        })
        .whenComplete(() {
          _busy--;
          _commandAt = _now();
          _armSettle();
        });
  }

  Future<void> _awaitLoad(Future<void> Function() call, Duration cap) async {
    var released = false;
    final running = call();
    try {
      await Future.any([
        running.timeout(cap),
        _superseded.future.then((_) => released = true),
      ]);
    } on TimeoutException {
      AppLogger.warning('Remote load still running after ${cap.inSeconds} s');
    }
    if (released) {
      unawaited(
        running.catchError(
          (Object e) => AppLogger.warning(
            'Released remote load failed: '
            '${redactCredentialQueryParameters('$e')}',
          ),
        ),
      );
    }
  }

  /// A control call (play, pause, seek, setNext) of the current generation: a
  /// skip, stop or retry after it carries the state itself, so a stale one
  /// does nothing when its turn comes.
  void _runCurrent(Future<void> Function() call) {
    final gen = _gen;
    _run(() async {
      if (gen == _gen) await call();
    });
  }

  void _onTransportEvent(RemoteTransportEvent event) {
    if (event case RemoteRateChanged(:final rate)) return _onRate(rate);
    if (!_loaded) return; // after stop() the renderer is not ours to follow
    _settle();
    switch (event) {
      case RemoteAdvanced(:final token):
        _advance(token);
      case RemotePositionChanged(:final position):
        if (_inWindow) return;
        _anchor(_entryToSource(_current, position));
        if (_state == ProcessingState.buffering) _state = ProcessingState.ready;
        _emit();
      case RemoteStateChanged(:final state):
        switch (state) {
          case RemotePlayState.playing || RemotePlayState.paused:
            if (_inWindow) return;
            _anchor(position);
            _playing = state == RemotePlayState.playing;
            _state = ProcessingState.ready;
          case RemotePlayState.transitioning:
            if (_inWindow) return;
            _anchor(position);
            _state = ProcessingState.buffering;
          case RemotePlayState.stopped:
            return; // the controller decides what an unrequested stop means
        }
        _emit();
      case RemoteEnded():
        // Heard, also when the app slept through it and saw no start.
        _started = true;
        _skips = 0;
        _starting = false;
        _anchor(duration ?? position);
        _state = ProcessingState.completed;
        _emit();
      case RemoteRateChanged():
        break; // handled before the loaded check
      case RemoteFailed() || RemoteExternalTakeover():
        break; // the cast controller hands playback back
      case RemoteLoadRefused(:final token, :final kind):
        _skipUnplayable(token, kind);
      case RemoteStarted(:final token):
        if (_current?.token != token) return;
        _started = true;
        _skips = 0;
        _emit();
    }
  }

  void _advance(int token) {
    var entry = _next;
    int? index;
    var replaced = false;
    if (entry?.token == token) {
      index = _nextIndex();
    } else {
      // The renderer advanced to a next that a queue edit just replaced:
      // honour it while its source is still queued, once per token.
      entry = _replaced.where((e) => e.token == token).firstOrNull;
      final found = entry == null
          ? -1
          : _sources.indexWhere((s) => identical(s, entry!.source));
      if (found < 0) {
        AppLogger.warning('Remote advance to unknown entry $token dropped');
        return;
      }
      _replaced.remove(entry);
      index = found;
      replaced = true;
    }
    if (entry == null || index == null) return;
    // A renderer that moves past what it cannot play counts as skips too.
    if (!_started) {
      _skippedFrom = _skipOrigin;
      _skips++;
    }
    _started = false;
    _index = index;
    _current = entry;
    _next = null;
    // The old track ended: an Apply now render for it has nothing to restart.
    final applying = _applying;
    if (applying != null) _endApply(applying);
    _refreshNext();
    if (_transport is! RemoteRateControl) _speed = _rate(entry);
    // A baked boundary lands past the fade the mixed tail already played.
    final baked = _trims.containsKey(entry.token);
    _anchor(_startAt = _entryToSource(entry, Duration.zero));
    if (_bakedReplaced.remove(entry.token)) {
      onBakedBoundary?.call(false);
    } else if (baked) {
      onBakedBoundary?.call(true);
    }
    _starting = false;
    // The renderer is already playing the next track: no buffering flicker on
    // a gapless change, only the stale-report window.
    _state = ProcessingState.ready;
    _commandAt = _now();
    _emit(reason: PositionDiscontinuityReason.autoAdvance);
    final following = _handable(_next);
    // The renderer still holds the replaced next: always overwrite it.
    if (following != null || replaced) {
      _run(() => _transport.setNext(following));
    }
    if (_skips > _maxSkips) _giveUp();
  }
}

typedef _Place = ({AudioSource source, Duration position});

/// What one entry's render is doing. A spec with nothing to apply (or a job
/// that could not be made) is [done] from the start with no [track].
class _Render {
  new(this.spec, this.plain);
  final RenderSpec spec;

  /// The entry's untouched media: what a passthrough retry plays.
  final RemoteMedia plain;
  bool done = true;

  /// The spec changes no sample, so no job was made (crossfade may force one
  /// later, see `_needsForcedRender`).
  bool skipped = false;
  bool dropped = false;
  String? key;
  RenderedTrack? track;
  File? held;
  final result = Completer<RenderedTrack?>();
}

/// Mixes the end of [out] with the head of [incoming] for [fade] into the
/// bytes of [out]'s tail slot; null or a throw means a plain tail.
typedef CrossfadeMixFn = Future<Uint8List?> Function(
  RenderedTrack out,
  RenderedTrack incoming,
  Duration fade,
);
