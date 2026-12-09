import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:navis/src/utils/app_logger.dart';

/// The [NavisPlayer] for a cast renderer. The queue window, index, loop mode
/// and position live here in Dart; only the current and next entries reach the
/// [RemoteTransport] (one entry per occurrence, so loop-one repeats are
/// distinct). Control calls update Dart state and return: transport calls run
/// unawaited on one serial lane with a time cap each, and a hung renderer
/// never stalls the handler.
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
  CastCapabilities get capabilities => CastCapabilities(
    seek: _canSeek,
    gapless: _device.gapless,
    volume: _device.volume,
    speed: _canSpeed,
  );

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
  Duration? get duration => _current?.media.duration;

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
      _run(_transport.play);
    } else {
      _load(_anchorPosition);
    }
  }

  @override
  Future<void> pause() async {
    _anchor(position);
    _playing = false;
    _emit();
    if (_loaded) _run(_transport.pause);
  }

  @override
  Future<void> stop() async {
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
    final canSeek = _canSeek;
    if (!canSeek && to != Duration.zero) return;
    final finished = _state == ProcessingState.completed;
    _anchor(to);
    if (finished) _state = ProcessingState.ready;
    _emit(reason: PositionDiscontinuityReason.seek);
    if (_loaded && (finished || !canSeek)) {
      _load(to);
    } else if (_loaded) {
      _run(() => _transport.seek(to));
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
    if (!_canSpeed || rate == _speed) return;
    final control = _transport as RemoteRateControl;
    _setRate(rate);
    _run(() => control.setSpeed(rate));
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

  @override
  Future<EqualizerStateMessage> setEqualizer(
    EqualizerConfigurationMessage configuration,
  ) async => _noEqualizer;

  @override
  Future<EqualizerStateMessage> getEqualizerState() async => _noEqualizer;

  @override
  Future<void> setReplayGainLevels({
    required Map<IndexedAudioSource, double> bySource,
    bool live = false,
  }) async {}

  @override
  Future<void> setReplayGainBoost({
    required double currentDb,
    Map<IndexedAudioSource, double> bySource = const {},
    Map<IndexedAudioSource, int> durationMsBySource = const {},
  }) async {}

  // -- Internals -----------------------------------------------------------

  RemoteEntry _entry(AudioSource source) =>
      RemoteEntry(token: ++_tokens, source: source, media: _map(source));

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
    } else if (before == null || !identical(before.source, _sources[index])) {
      try {
        _next = _entry(_sources[index]);
      } on Object catch (error) {
        AppLogger.warning('Remote next entry cannot be mapped: $error');
        _next = null;
      }
    }
    final changed = !identical(before, _next);
    if (before != null && changed) {
      _replaced.add(before);
      if (_replaced.length > replacedNextCap) _replaced.removeAt(0);
    }
    return changed;
  }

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
    final entry = index == null ? null : _entry(_sources[index]);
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
          ? entry?.media.duration ?? Duration.zero
          : entry != null && entry.media.ranged && _device.seek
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
    _loaded = true;
    final next = _next;
    final play = _playing;
    _startBuffering();
    _run(() => _transport.load(current, next, position: position, play: play));
  }

  /// After a window or loop change: re-issues setNext only if next changed.
  void _queueChanged() {
    if (_refreshNext() && _loaded) {
      final next = _next;
      _run(() => _transport.setNext(next));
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
  /// a [RemoteFailed] event.
  void _run(Future<void> Function() call) {
    if (_detached) return;
    _settle();
    _busy++;
    _commandAt = _now();
    _lane = _lane
        .then((_) async {
          // A call queued behind a hung one must not run after the deck was
          // abandoned.
          if (!_detached) await call().timeout(_callTimeout);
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

  void _onTransportEvent(RemoteTransportEvent event) {
    if (event case RemoteRateChanged(:final rate)) return _onRate(rate);
    if (!_loaded) return; // after stop() the renderer is not ours to follow
    _settle();
    switch (event) {
      case RemoteAdvanced(:final token):
        _advance(token);
      case RemotePositionChanged(:final position):
        if (_inWindow) return;
        _anchor(position);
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
        // ponytail: the passthrough retry arrives with the deck's DSP (C2).
        AppLogger.info('Remote load refused: token $token (${kind.name})');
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
    _refreshNext();
    _anchor(Duration.zero);
    _starting = false;
    // The renderer is already playing the next track: no buffering flicker on
    // a gapless change, only the stale-report window.
    _state = ProcessingState.ready;
    _commandAt = _now();
    _emit(reason: PositionDiscontinuityReason.autoAdvance);
    final following = _next;
    // The renderer still holds the replaced next: always overwrite it.
    if (following != null || replaced) {
      _run(() => _transport.setNext(following));
    }
  }
}
