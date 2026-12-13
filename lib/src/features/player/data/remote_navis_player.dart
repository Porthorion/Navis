import 'dart:async';
import 'dart:collection';
import 'dart:io' show File;

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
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
    @visibleForTesting this._now = DateTime.now,
  }) : _device = capabilities {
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
  final DateTime Function() _now;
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

  /// DSP pushed by the handler: the render spec reads these, not the renderer.
  final _pushedRg = <IndexedAudioSource, double>{};
  EqualizerConfigurationMessage? _eq;

  /// What the user asked for; the published [speed] is the current entry's.
  double _requestedSpeed = 1;

  /// Bumped when the current entry changes or the deck stops: a wait or a
  /// hand-over of an older generation drops itself in the lane.
  int _gen = 0;
  int? _waitingGen;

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
      renderable: rendering,
      applyNow: rendering && !native && current != null && _renderable(current),
    );
  }

  /// A cache is held and the controller has not stopped rendering.
  bool get _rendering => _render != null && !_renderOff;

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
    _anchor(to);
    if (finished) _state = ProcessingState.ready;
    _emit(reason: PositionDiscontinuityReason.seek);
    if (_loaded && (finished || !canSeek)) {
      _load(to);
    } else if (_loaded) {
      // The rate is read in the lane: an Apply now ahead of this seek may
      // have swapped the current entry (and its rate) by then.
      _runCurrent(() => _transport.seek(_toRenderer(to, _rate(_current))));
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
  /// (new token, rate 1) where the refused load started. Any kind retries;
  /// a stale token, or a current that is not rendered, is ignored.
  void _retryPassthrough(int token, RefusalKind kind) {
    final current = _current;
    final r = _renders[token];
    if (current == null ||
        current.token != token ||
        current.media.renderedFile == null ||
        r == null) {
      AppLogger.info('Remote load refusal for $token ignored');
      return;
    }
    AppLogger.warning('Remote refused rendered $token (${kind.name}): retry');
    final retry = RemoteEntry(
      token: ++_tokens,
      source: current.source,
      media: r.plain,
    );
    _bump(); // an Apply now waiting would restart the refused file
    _current = retry;
    _gc();
    // The refused load never played; a transcoded stream starts at zero.
    final at = retry.media.ranged ? _anchorPosition : Duration.zero;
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

  /// A rendered entry's duration is renderer time: back to source time.
  Duration? _sourceDuration(RemoteEntry? entry) {
    final length = entry?.media.duration;
    return length == null ? null : _toSource(length, _rate(entry));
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
    if (!_renderable(entry) || spec.isIdentity) return;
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
    _retain();
  }

  /// [entry] with its rendered file: renderer-time duration, ranged WAV.
  RemoteEntry _withTrack(RemoteEntry entry, RenderedTrack track, {int? token}) {
    final r = _renders[entry.token]!;
    final next = RemoteEntry(
      token: token ?? entry.token,
      source: entry.source,
      media: entry.media.copyWith(
        duration: track.duration,
        ranged: true,
        renderedFile: track.file,
      ),
    );
    if (next.token != entry.token) {
      _renders[next.token] = _renders.remove(entry.token)!;
    }
    _rates[next.token] = r.spec.speed;
    return next;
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
        _specChanged(before)) {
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
      _replaced.add(before);
      if (_replaced.length > replacedNextCap) _replaced.removeAt(0);
    }
    _gc();
    return changed;
  }

  /// A DSP push changed what [entry] would be rendered with.
  bool _specChanged(RemoteEntry entry) =>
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
    final entry = index == null ? null : _entry(_sources[index], urgent: true);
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
    _next = null;
    _replaced.clear();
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
    return _transport.load(
      current,
      next,
      position: _toRenderer(position, rate),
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
        _anchor(_toSource(position, _rate(_current)));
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
        _starting = false;
        _anchor(duration ?? position);
        _state = ProcessingState.completed;
        _emit();
      case RemoteRateChanged():
        break; // handled before the loaded check
      case RemoteFailed() || RemoteExternalTakeover():
        break; // the cast controller hands playback back
      case RemoteLoadRefused(:final token, :final kind):
        _retryPassthrough(token, kind);
      case RemoteStarted():
        break;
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
    _index = index;
    _current = entry;
    _next = null;
    // The old track ended: an Apply now render for it has nothing to restart.
    final applying = _applying;
    if (applying != null) _endApply(applying);
    _refreshNext();
    if (_transport is! RemoteRateControl) _speed = _rate(entry);
    _anchor(Duration.zero);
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
  }
}

/// What one entry's render is doing. A spec with nothing to apply (or a job
/// that could not be made) is [done] from the start with no [track].
class _Render {
  new(this.spec, this.plain);
  final RenderSpec spec;

  /// The entry's untouched media: what a passthrough retry plays.
  final RemoteMedia plain;
  bool done = true;
  bool dropped = false;
  String? key;
  RenderedTrack? track;
  File? held;
  final result = Completer<RenderedTrack?>();
}
