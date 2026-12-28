library just_audio_media_kit;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart';
import 'src/audio_request_batch.dart';
import 'src/deferred_seek.dart';
import 'src/icy_metadata.dart';
import 'src/icy_property_source.dart';
import 'src/mpv_errors.dart';
import 'src/set_property.dart';
import 'src/tls_options.dart';
import 'src/equalizer_chain.dart';
import 'src/replay_gain_boost.dart';

/// A load ended with [MediaKitPlayer.kUnopenedFileErrorCode].
class UnopenedFileException implements Exception {}

/// An [AudioPlayerPlatform] which wraps `package:media_kit`'s [Player]
class MediaKitPlayer extends AudioPlayerPlatform {
  MediaKitPlayer(super.id,
      {EqualizerConfigurationMessage? equalizer,
      IcyPropertySource? icyPropertySource,
      Player? player,
      Duration? Function(Player)? positionReader,
      Duration? Function(Player)? durationReader,
      int? Function(Player, [int? row])? entryIdReader,
      int? Function(Player)? playingRowReader,
      OpenFallback? Function(
              Player,
              Future<String?> Function(String, bool Function()),
              void Function({required bool? opened}))?
          openFallback,
      bool Function(String)? commandSync,
      bool Function(String, String)? setPropertySync,
      bool? replayGainFilter,
      bool? limiterSupported})
      : _positionReader = positionReader ?? nativePosition,
        _durationReader = durationReader ?? nativeDuration,
        _entryIdReader = entryIdReader ?? nativeEntryId,
        _playingRowReader = playingRowReader ?? nativePlayingRow,
        _configureOpenFallback = openFallback ?? configureOpenFallback,
        _replayGainFilter = replayGainFilter ?? true,
        _limiterOverride = limiterSupported {
    _commandSync = commandSync ?? ((line) => nativeCommandSync(_player, line));
    _setPropertySync = setPropertySync ??
        ((name, value) => nativeSetPropertySync(_player, name, value));
    _equalizer = equalizer;
    _player = player ??
        Player(
            configuration: PlayerConfiguration(
          pitch: JustAudioMediaKit.pitch,
          protocolWhitelist: JustAudioMediaKit.protocolWhitelist,
          title: JustAudioMediaKit.title,
          bufferSize: JustAudioMediaKit.bufferSize,
          logLevel: JustAudioMediaKit.mpvLogLevel,
          ready: _readyCompleter.complete,
        ));

    if (player != null) _readyCompleter.complete();

    // Navis: Subsonic progressive streams are often not marked seekable by
    // lavf/libmpv (especially opus transcodes). Without this, seeks hang or
    // no-op with "Cannot seek in this stream".
    unawaited(setProperty(_player, 'force-seekable', 'yes'));

    // Navis: libmpv's built-in ytdl hook retries any http(s) URL that fails to
    // open through a yt-dlp/youtube-dl found on PATH. Subsonic stream URLs
    // carry the account's salt and token, which would then sit in that
    // subprocess's argv and be requested again. Navis never needs the hook.
    unawaited(setProperty(_player, 'ytdl', 'no'));

    // Navis: media_kit sets a 5 s network timeout. A server that prepares the
    // file before answering (a remote song fetched on first play) needs
    // longer for its first byte, and libmpv then fails the whole stream
    // (`tls: IO error: Connection timed out`). The handler's load and stall
    // deadlines decide when to give up instead.
    unawaited(setProperty(_player, 'network-timeout', '60'));

    // Navis: media_kit enables an on-disk demuxer cache that libmpv cannot
    // create without a cache directory ("Failed to create file cache" for
    // every file), so the memory cache was the only one in use. The sidecar
    // download already keeps the file on disk.
    unawaited(setProperty(_player, 'cache-on-disk', 'no'));

    // Navis: stream URLs carry the account's salt and token, so the server
    // certificate must be checked before they are sent.
    tlsProperties(verify: JustAudioMediaKit.tlsVerify).forEach(
      (name, value) => unawaited(setProperty(_player, name, value)),
    );

    if (JustAudioMediaKit.prefetchPlaylist) {
      setProperty(_player, 'prefetch-playlist', 'yes');
    }

    _nativeStartSupported = configureStartPosition(_player, (index) {
      final start = _nativeStart;
      if (start == null || start.index != index) return null;
      // One load only: a later load of this entry starts from its beginning.
      _nativeStart = null;
      return start.position;
    });

    // Navis: ReplayGain rides the `@navis_rg` filter at the head of mpv's
    // `af` chain; the `on_load` hook builds each file's chain with its own
    // level, so it applies from the file's first sample.
    if (_replayGainFilter) {
      configureReplayGainFilter(
          _player, (path, index) => writeLoadChain(path, index: index));
    }

    _nativeSeekingReady = configureNativeSeeking(_player, (seeking) {
      _nativeSeeking = seeking;
      // mpv reports `seeking` only once a file's playback is initialized;
      // before that it rejects seeks. The song a jump leaves can still finish
      // a seek of its own.
      final initialized = !_playbackInitialized && !_stillLeaving;
      if (initialized) _playbackInitialized = true;
      if (!_mediaOpened) return;
      if (initialized && _deferredSeek.isPending) _flushDeferredSeekLater();
      if (_processingState == ProcessingStateMessage.loading) {
        _finishLoadLater();
      } else if (_processingState != ProcessingStateMessage.idle &&
          _processingState != ProcessingStateMessage.completed) {
        _processingState = seeking || _player.state.buffering
            ? ProcessingStateMessage.buffering
            : ProcessingStateMessage.ready;
      }
      _updatePlaybackEvent();
    });

    final properties = icyPropertySource ?? createIcyPropertySource(_player);
    _icyMetadata = IcyMetadataObserver(
      source: properties,
      onChanged: (_) {
        if (!_released) _updatePlaybackEvent();
      },
    );
    _icyMetadataReady = _icyMetadata.start();

    _streamSubscriptions = [
      _player.stream.audioParams.listen((params) {
        final rate = params.sampleRate?.toDouble();
        if (rate != _sampleRate) {
          _sampleRate = rate;
          if (_equalizer != null) {
            unawaited(_serializeAudio(_applyAudio).catchError((Object error) {
              _eqState = EqualizerStateMessage(
                  enabled: false,
                  sampleRate: _sampleRate,
                  reason: 'Audio processing failed: $error');
            }));
          }
        }
      }),
      _player.stream.duration.listen((duration) {
        if (_stillLeaving) return;
        if (duration > Duration.zero) _playbackInitialized = true;
        if (_currentMedia?.extras?['overrideDuration'] == null) {
          _updateDuration(duration);
        }
        _finishLoadLater();
        _updatePlaybackEvent();
      }),
      _player.stream.position.listen((position) {
        if (!_mediaOpened || _stillLeaving) return;
        _opening = null;
        _position = _withinMedia(position);
        _updatePlaybackEvent();
      }),
      _player.stream.buffering.listen((isBuffering) {
        final start = _currentMedia?.start;
        if (!isBuffering && start != null && _bufferedPosition <= start) {
          // Not ready yet, will be triggered by _player.stream.buffer
          return;
        }
        if (_processingState == ProcessingStateMessage.loading) {
          if (!isBuffering && _mediaOpened) {
            _finishLoadLater();
          }
        } else if (_processingState != ProcessingStateMessage.completed ||
            isBuffering) {
          _processingState = isBuffering
              ? ProcessingStateMessage.buffering
              : ProcessingStateMessage.ready;
          // media_kit does not repeat a duration equal to the last song's, and
          // its own state keeps the last one until mpv has opened the next.
          if (_duration == null && !_stillLeaving) _readDuration();
        }
        _errorCode = null;
        _errorMessage = null;
        _updatePlaybackEvent();
      }),
      _player.stream.buffer.listen((buffer) {
        if (_stillLeaving) return;
        _bufferedPosition = buffer;
        // Detect ready for clipping audio source
        final start = _currentMedia?.start;
        if (!_player.state.buffering &&
            _mediaOpened &&
            start != null &&
            _bufferedPosition > start) {
          _finishLoadLater();
        }
        _updatePlaybackEvent();
      }),
      _player.stream.volume.listen((volume) {
        _dataController.add(PlayerDataMessage(volume: volume / 100.0));
      }),
      _player.stream.completed.listen((completed) {
        if (!completed || !_mediaOpened) return;
        if (!_bulkPlaylistMutation) _completeAtEnd();
        _errorCode = null;
        _errorMessage = null;

        _updatePlaybackEvent();
      }),
      _player.stream.error.listen((error) {
        // Navis: media_kit forwards every decoder error line. libmpv drops
        // the damaged frame and carries on, as it does after a seek lands
        // mid-frame ("Error decoding audio."), so failing the source here
        // made just_audio dispose a player that was still playing.
        if (isRecoverableMpvDecodeError(error)) {
          _logger.warning('Decoder error (recovered by mpv): $error');
          return;
        }
        // mpv asks [_findStandIn] about a local file, which reports a failure.
        if (_standIn != null ||
            (_openFallback?.isOn() == true &&
                _localOpenError.hasMatch(error))) {
          return;
        }
        final errorUri = RegExp(r'Failed to open (.*)\.').firstMatch(error)?[1];
        final opening = _opening;
        if (errorUri == null || errorUri == (opening ?? _currentMedia)?.uri) {
          if (!_bulkPlaylistMutation) {
            _sourceFailed(opening, error);
          } else if (opening != null) {
            _editError ??= (entry: opening, message: error);
          }
          final load = _loadCompleter;
          if (load != null && !load.isCompleted) {
            load.completeError(StateError('Media source failed to load.'));
          }
        }
        _logger.severe('ERROR OCCURRED: $error');
      }),
      _player.stream.playlist.listen((playlist) {
        if (!_bulkPlaylistMutation && _currentIndex != playlist.index) {
          _setRow(playlist.index);
        }
        final uri = _currentMedia?.uri;
        if (_mediaOpened && uri != _icyMetadata.sourceUri) {
          _icyMetadata.setSource(uri);
          unawaited(_icyMetadata.refresh());
        }
        _duration = _currentMedia?.extras?['overrideDuration'] ?? _duration;
        _updatePlaybackEvent();
      }),
      _player.stream.playlistMode.listen((playlistMode) {
        _dataController.add(
            PlayerDataMessage(loopMode: _playlistModeToLoopMode(playlistMode)));
      }),
      _player.stream.pitch.listen((pitch) {
        _dataController.add(PlayerDataMessage(pitch: pitch));
      }),
      _player.stream.rate.listen((rate) {
        _dataController.add(PlayerDataMessage(speed: rate));
      }),
      _player.stream.log.listen((event) {
        print('MPV: [${event.level}] ${event.prefix}: ${event.text}');
      }),
    ];
  }

  /// Null where it cannot be used, and then a file mpv cannot open is known by
  /// mpv's error line alone.
  OpenFallback? _openFallback;

  static final _localOpenError =
      RegExp(r"^(Failed to open (?!\w+://)|Cannot open file ')");

  /// The playlist entry mpv is opening a stream for in place of its file, and
  /// what to call once that is open.
  ({Media? media, void Function() onOpened})? _standIn;

  /// Set once [_entryFailed] reported a failure, until the next load.
  bool _entryHasFailed = false;

  /// mpv could not open [path]: what it opens instead, in the same entry.
  Future<String?> _findStandIn(String path, bool Function() isWanted) async {
    var late = false;
    ({String url, void Function() onOpened})? found;
    try {
      found = await JustAudioMediaKit.standInForFile
          ?.call(path, () => !late && isWanted())
          .timeout(const Duration(seconds: 4), onTimeout: () {
        late = true;
        return null;
      });
    } on Object catch (error) {
      _logger.warning('No stand-in: ${error.runtimeType}');
    }
    // An edit moves the rows, and nothing is reported before it ends. mpv waits.
    await _edit;
    if (!isWanted()) return null;
    final index = _playingRowReader(_player) ?? _currentIndex;
    if (found == null) {
      _entryFailed('Failed to open $path.', index);
      return null;
    }
    _standIn = (
      media: _player.state.playlist.medias.elementAtOrNull(index),
      onOpened: found.onOpened
    );
    return found.url;
  }

  Future<void> _onStandIn({required bool? opened}) async {
    final standIn = _standIn;
    _standIn = null;
    if (standIn == null || _released) return;
    if (opened != false) {
      if (opened != null) standIn.onOpened();
      return _finishLoadLater();
    }
    final generation = _loadGeneration;
    if (_bulkPlaylistMutation) await _edit;
    final index = _player.state.playlist.medias
        .indexWhere((entry) => identical(entry, standIn.media));
    // An edit took the song out: mpv has gone on to the next one.
    if (index < 0 || _released || generation != _loadGeneration) return;
    _entryFailed('The stream in place of a file failed to load.', index);
  }

  /// The song at [index] cannot play. just_audio disposes this player when it
  /// hears that: until then mpv must not start the next song, nor may a line or
  /// an index that comes late change what failed.
  void _entryFailed(String error, int index) {
    _commandSync('stop');
    // A stopped mpv opens nothing more, so a row being left stays unconfirmed.
    _leftEntry = null;
    _currentIndex = index;
    _sourceFailed(null, error, code: kUnopenedFileErrorCode);
    _entryHasFailed = true;
    final load = _loadCompleter;
    if (load != null && !load.isCompleted) {
      load.completeError(UnopenedFileException());
    }
  }

  static const kErrorCode = 1;

  /// A local file did not open, and no stream could stand in for it.
  static const kUnopenedFileErrorCode = 2;

  /// `package:media_kit`'s [Player]
  late final Player _player;
  late final IcyMetadataObserver _icyMetadata;
  late final Future<void> _icyMetadataReady;

  /// The subscriptions that have to be disposed
  late final List<StreamSubscription> _streamSubscriptions;

  final _readyCompleter = Completer<void>();

  /// Completes when the player is ready, and the limiter probe has answered.
  Future<void> ready() => _ready;
  late final Future<void> _ready = _readyCompleter.future.then((_) {
    // No stand-in wanted (phones, macOS): mpv's error line reports as ever.
    if (!_released && JustAudioMediaKit.standInForFile != null) {
      _openFallback = _configureOpenFallback(_player, _findStandIn, _onStandIn);
    }
    if (_replayGainFilter) {
      _limiterOk = _limiterOverride ??
          EqualizerChain.probeLimiter(
              (name, value) => _setPropertySync(name, value));
    }
  });

  /// Whether this libmpv has `alimiter` (probed once, idle, before any load)
  /// and no write of it has been rejected since. Until then, and on a build
  /// without it (a system or older bundled libmpv), a boost never gets a limiter.
  bool get limiterSupported => _limiterOk;
  bool _limiterOk = false;

  /// Set when mpv rejected the limiter stage after it was confirmed. Boosts
  /// already decided for a limited path (queued levels) then play at no more
  /// than 0 dB: [_gain]. Like [_limiterOk] it only ever moves one way, so a
  /// concurrent retry can never undo it.
  bool _limiterLost = false;

  /// [db] as this player may play it: no boost without a limiter once a
  /// limited path was lost. A cut is never touched. (A player that never had
  /// a limiter is not clamped: it cannot tell a boost under the peak ceiling,
  /// which is legal without one, from a limited one; the Dart rule caps that.)
  double _gain(double db) => _limiterLost ? math.min(db, 0) : db;

  void _loseLimiter() {
    _limiterOk = false;
    _limiterLost = true;
  }

  final bool? _limiterOverride;

  static final _logger = Logger('MediaKitPlayer');

  final _eventController = StreamController<PlaybackEventMessage>.broadcast();
  final _dataController = StreamController<PlayerDataMessage>.broadcast();

  ProcessingStateMessage _processingState = ProcessingStateMessage.idle;
  Duration _bufferedPosition = Duration.zero;
  Duration _position = Duration.zero;
  Duration? _duration;
  bool _playing = false;
  bool _mediaOpened = false;
  bool _nativeSeeking = false;

  /// Set once [release] starts. just_audio can still deliver a call that it
  /// routed to this player before a stop retired it; media_kit asserts on a
  /// disposed player, which surfaced as an unhandled exception.
  bool _released = false;

  /// Whether mpv has initialized playback or reported a duration for this file.
  /// Seeks sent before that are rejected, so retained positions wait for it.
  bool _playbackInitialized = false;

  /// The ReplayGain of the playing file and the queue.
  final _levels = ReplayGainLevels();

  /// The source message id of every playlist entry, in mpv's order, so the
  /// `on_load` hook can tell one file queued at two positions apart by the
  /// playlist index it reads. Null for a source without a level.
  var _entryIds = <String?>[];

  /// Synchronous libmpv calls (the hook's kind), replaceable by tests: an
  /// awaited write could land on the file that follows.
  late final bool Function(String) _commandSync;
  late final bool Function(String, String) _setPropertySync;

  /// Whether the `@navis_rg` stage is in `af`. Always on in the app; off (tests
  /// only), the adapter keeps its pre-#392 behaviour: no stage, media_kit's own
  /// speed and pitch setters while the EQ pipeline is off, and levels are
  /// ignored.
  final bool _replayGainFilter;

  /// The entry and position mpv starts the next load of that entry at.
  ({int index, Duration position})? _nativeStart;
  bool _nativeStartSupported = false;
  late final Future<void> _nativeSeekingReady;
  int? _errorCode;
  String? _errorMessage;
  Completer<Duration?>? _loadCompleter;
  int _loadGeneration = 0;

  /// The index that's currently playing
  int _currentIndex = 0;

  /// Reads mpv's own playback position; injectable for tests.
  final Duration? Function(Player) _positionReader;

  /// Reads mpv's length of the open file; injectable for tests.
  final Duration? Function(Player) _durationReader;

  /// Reads mpv's id of the playlist entry at a row, or of the one it plays;
  /// injectable for tests.
  final int? Function(Player, [int? row]) _entryIdReader;

  /// mpv's id of the entry that a jump or a removal is leaving, or null. mpv
  /// reports on it until the next song opens, which it never does after the
  /// last one was removed.
  int? _leftEntry;

  /// Whether what mpv reports still belongs to the entry being left.
  bool get _stillLeaving {
    if (_leftEntry == null) return false;
    final playing = _entryIdReader(_player);
    if (playing == null || playing == _leftEntry) return true;
    _leftEntry = null;
    return false;
  }

  /// Called before mpv is told to leave the entry on [row] for a song that
  /// starts at [start]: from here on the events describe that song.
  void _leaveFile(Duration start, int row) {
    // The row, not what mpv plays: it can have moved on by itself already.
    _leftEntry = _mediaOpened ? _entryIdReader(_player, row) : null;
    _position = start;
    _bufferedPosition = Duration.zero;
    _duration = null;
  }

  /// Reads mpv's row of the entry it plays; injectable for tests.
  final int? Function(Player) _playingRowReader;
  final OpenFallback? Function(
      Player,
      Future<String?> Function(String, bool Function()),
      void Function({required bool? opened})) _configureOpenFallback;

  /// True while [seek] moves a finished queue; see [seek].
  bool _leavingCompleted = false;

  late final DeferredSeek _deferredSeek = DeferredSeek(
    // Progressive streams can become playable without a native duration, so
    // readiness comes from native initialization or a fresh duration event,
    // never the previous entry's cached duration. The buffering flag
    // cannot stand in for it: media_kit resets it while opening, before mpv
    // has loaded the file.
    isReady: () => _mediaOpened && _playbackInitialized,
    // Only native position events report a landed seek. The command's
    // completion can precede decoding or represent a native no-op.
    apply: (position) async {
      final target = position + (_currentMedia?.start ?? Duration.zero);
      // A load's start position is normally applied natively before playback
      // begins; seeking there again would only restart decoding.
      // Leaving completed always seeks: media_kit stays completed otherwise.
      final current = _leavingCompleted ? null : nativePosition(_player);
      if (current != null &&
          (current - target).abs() < const Duration(milliseconds: 500)) {
        return;
      }
      _nativeSeeking = true;
      _updatePlaybackEvent();
      await _player.seek(target);
    },
  );

  void _flushDeferredSeekLater() {
    final generation = _loadGeneration;
    unawaited(_deferredSeek.flush().catchError((Object error) {
      if (generation == _loadGeneration) {
        _logger.warning('Retained seek could not be applied: $error');
      }
    }));
  }

  void _finishLoadLater() {
    final generation = _loadGeneration;
    unawaited(_finishLoad(generation).catchError((Object error) {
      if (generation != _loadGeneration) return;
      final load = _loadCompleter;
      if (load != null && !load.isCompleted) load.completeError(error);
    }));
  }

  Future<void> _finishLoad(int generation) async {
    // What [_onStandIn] calls must know before the caller of [load] does.
    if (!_mediaOpened || _standIn != null || generation != _loadGeneration) {
      return;
    }
    await _deferredSeek.flush();
    if (generation != _loadGeneration || _deferredSeek.isPending) return;
    final start = _currentMedia?.start;
    if (_nativeSeeking ||
        _player.state.buffering ||
        (start != null && _bufferedPosition <= start)) return;
    if (_processingState == ProcessingStateMessage.loading) {
      _processingState = ProcessingStateMessage.ready;
      _updateDuration(_player.state.duration);
      _completeLoad(_duration);
      _updatePlaybackEvent();
    }
  }

  Media? get _currentMedia {
    // The index can be past the end for a moment while rows before it go.
    // It is -1 while nothing plays.
    final playlist = _player.state.playlist;
    if (playlist.index < 0) return null;
    return playlist.medias.elementAtOrNull(playlist.index);
  }

  /// mpv's [position] in the file as a position in the current media, which may
  /// be a clip of it.
  Duration _withinMedia(Duration position) {
    final start = _currentMedia?.start;
    if (start != null) position -= start;
    return position < Duration.zero ? Duration.zero : position;
  }

  /// Diagnostics only: the URI of the media mpv is playing.
  String? get debugCurrentMediaUri => _currentMedia?.uri;

  /// Credential-free native transport state for isolated runtime checks.
  Map<String, Object?> get debugTransportState => {
        'positionMs': _player.state.position.inMilliseconds,
        'durationMs': _player.state.duration.inMilliseconds,
        'playing': _player.state.playing,
        'buffering': _player.state.buffering,
        'requestedPlaying': _playing,
        'processingState': _processingState.name,
        'pendingPosition': _deferredSeek.isPending,
        'seeking': _nativeSeeking,
        'leavingEntry': _leftEntry != null,
        // What the adapter meant the loaded file to play at, then what mpv
        // itself reports.
        'replayGainDb': _gain(_levels.current),
        'limiterSupported': _limiterOk,
        'audioFilters': nativeAudioFilters(_player),
      };

  EqualizerConfigurationMessage? _equalizer;
  EqualizerStateMessage _eqState = const EqualizerStateMessage(enabled: false);
  Future<void> _audioLane = Future<void>.value();
  double _rate = 1;
  double _pitch = 1;
  double? _sampleRate;

  /// The chain behind the ReplayGain stage that the `on_load` hook and a live
  /// level change write; [_applyAudio] replaces it.
  late EqualizerChain _chain = _compile(_equalizer, 1, 1);

  void _updateDuration(Duration duration) {
    final start = _currentMedia?.start;
    final end = _currentMedia?.end;
    if (end != null) duration = end;
    if (start != null) duration -= start;
    _duration = duration;
  }

  void _readDuration() {
    final duration = _durationReader(_player);
    if (duration != null) _updateDuration(duration);
  }

  void _completeLoad(Duration? duration) {
    final load = _loadCompleter;
    if (load != null && !load.isCompleted) load.complete(duration);
  }

  PlaylistMode _loopModeToPlaylistMode(LoopModeMessage loopMode) {
    return switch (loopMode) {
      LoopModeMessage.off => PlaylistMode.none,
      LoopModeMessage.one => PlaylistMode.single,
      LoopModeMessage.all => PlaylistMode.loop,
    };
  }

  LoopModeMessage _playlistModeToLoopMode(PlaylistMode playlistMode) {
    return switch (playlistMode) {
      PlaylistMode.none => LoopModeMessage.off,
      PlaylistMode.single => LoopModeMessage.one,
      PlaylistMode.loop => LoopModeMessage.all,
    };
  }

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream =>
      _eventController.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream =>
      _dataController.stream;

  /// True while [_editPlaylist] runs: playback events wait for its end.
  bool _bulkPlaylistMutation = false;

  /// The last [_editPlaylist]; done once its closing event is out.
  Future<void> _edit = Future<void>.value();

  /// The first entry mpv opened since a song last played: the one an error
  /// line means. Rows cannot tell, mpv is often on the next one by then.
  Media? _opening;

  /// The first source that failed during an edit, reported at its end unless
  /// mpv went on to another song.
  ({Media entry, String message})? _editError;

  /// The `on_load` hook: mpv opens [path], its row [index].
  void _noteOpening(String path, int? index) {
    final medias = _player.state.playlist.medias;
    if (index == null ||
        index < 0 ||
        medias.any((media) => identical(media, _opening))) {
      return;
    }
    final uri = replayGainBoostKey(path);
    // During an edit media_kit's list can be one step ahead of mpv's.
    _opening = [index, index + 1, if (index > 0) index - 1]
        .map(medias.elementAtOrNull)
        .nonNulls
        .where((media) => media.uri == uri)
        .firstOrNull;
  }

  /// Reports that [entry] failed, null for the current one. False without a
  /// report when an edit has removed it.
  bool _sourceFailed(Media? entry, String message, {int code = kErrorCode}) {
    if (entry != null) {
      // By identity: one song can be queued twice.
      final row = _player.state.playlist.medias
          .indexWhere((media) => identical(media, entry));
      if (row < 0) {
        _opening = null;
        return false;
      }
      _currentIndex = row;
      _bufferedPosition = Duration.zero;
      _position = _deferredSeek.position ?? Duration.zero;
      _duration = null;
    }
    _processingState = ProcessingStateMessage.idle;
    _errorCode = code;
    _errorMessage = message;
    _updatePlaybackEvent();
    return true;
  }

  /// Runs [edit] and then sends one playback event. just_audio already holds
  /// the edited list, so every row mpv passes through on the way names a wrong
  /// song there. [kept] is where the playing entry ends up, null when it goes.
  Future<void> _editPlaylist(Future<void> Function() edit, int? kept) async {
    final done = Completer<void>();
    _edit = done.future;
    _bulkPlaylistMutation = true;
    final ({Media entry, String message})? error;
    try {
      await edit();
    } finally {
      _bulkPlaylistMutation = false;
      error = _editError;
      _editError = null;
      done.complete();
    }
    if (_released) return;
    // mpv names no row once its last song ended: that entry then stays the
    // current one. media_kit's own row is still one short after an insert in
    // front.
    final playing = _playingRowReader(_player);
    final row = playing ?? kept ?? _player.state.playlist.index;
    if (row == kept) {
      _currentIndex = row;
      if (_player.state.completed) _completeAtEnd();
    } else {
      _setRow(row);
    }
    if (error != null) {
      final medias = _player.state.playlist.medias;
      // Where mpv went on to another song by itself, that song just plays: a
      // recovery would reload the queue while the app still edits it.
      final wentOn = playing != null &&
          (!identical(medias.elementAtOrNull(playing), error.entry) ||
              _positionReader(_player) != null);
      if (!wentOn && _sourceFailed(error.entry, error.message)) return;
      if (identical(_opening, error.entry)) _opening = null;
    }
    _updatePlaybackEvent();
  }

  void _completeAtEnd() {
    if (
        // is at the end of the [Playlist]
        _currentIndex == _player.state.playlist.medias.length - 1 &&
            // is not looping (technically this shouldn't be fired if the player is looping)
            _player.state.playlistMode == PlaylistMode.none) {
      _processingState = ProcessingStateMessage.completed;
    }
  }

  /// Another file plays, or the same one on another row.
  void _setRow(int row) {
    _currentIndex = row;
    // Until mpv plays the song that [_leaveFile] announced, the values are
    // that song's already.
    if (_stillLeaving) return;
    // Shuffle, inserts and moves shift the playing file to another row.
    // mpv plays on and, paused, reports no further position or duration, so
    // ask it. Not once completed: that file is over.
    final at = _mediaOpened && !_player.state.completed
        ? _positionReader(_player)
        : null;
    _duration = null;
    if (at != null) {
      _position = _withinMedia(at);
      _readDuration();
    } else {
      _bufferedPosition = Duration.zero;
      _position = _deferredSeek.position ?? Duration.zero;
    }
  }

  /// Updates the playback event
  void _updatePlaybackEvent() {
    if (_bulkPlaylistMutation || _entryHasFailed) return;
    _eventController.add(PlaybackEventMessage(
      processingState: _nativeSeeking &&
              _processingState != ProcessingStateMessage.loading &&
              _processingState != ProcessingStateMessage.idle
          ? ProcessingStateMessage.buffering
          : _processingState,
      updateTime: DateTime.now(),
      updatePosition: _position,
      bufferedPosition: _bufferedPosition,
      duration: _duration,
      icyMetadata: _icyMetadata.value,
      currentIndex: _currentIndex,
      androidAudioSessionId: null,
      errorCode: _errorCode,
      errorMessage: _errorMessage,
    ));
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    _logger.finest('load(${request.toMap()})');
    // A later load supersedes the old wait. The previous caller must settle
    // even if libmpv never emits a ready event for its retired source.
    _completeLoad(null);
    final generation = ++_loadGeneration;
    _entryHasFailed = false;
    final load = Completer<Duration?>();
    unawaited(
        load.future.then<void>((_) {}, onError: (Object _, StackTrace __) {}));
    _mediaOpened = false;
    _leftEntry = null;
    _icyMetadata.setSource(null);
    _playbackInitialized = false;
    _loadCompleter = load;
    _deferredSeek.beginLoad(request.initialPosition);
    _currentIndex = request.initialIndex ?? 0;
    _levels.clear();
    _entryIds = [];
    _editError = null;
    final initialPosition = request.initialPosition;
    _nativeStart = _nativeStartSupported &&
            initialPosition != null &&
            initialPosition > Duration.zero
        ? (index: _currentIndex, position: initialPosition)
        : null;
    _bufferedPosition = Duration.zero;
    _position = Duration.zero;
    _duration = null;
    _processingState = ProcessingStateMessage.loading;
    _errorCode = null;
    _errorMessage = null;
    _updatePlaybackEvent();

    try {
      await ready();
      await _nativeSeekingReady;
      await _icyMetadataReady;
      if (request.audioSourceMessage is ConcatenatingAudioSourceMessage) {
        final audioSource =
            request.audioSourceMessage as ConcatenatingAudioSourceMessage;
        final playable = Playlist(
            audioSource.children.map(_convertAudioSourceIntoMediaKit).toList(),
            index: _currentIndex);
        _entryIds = audioSource.children.map(_levelIdOf).toList();

        _icyMetadata.setSource(playable.medias.isEmpty
            ? null
            : playable.medias[_currentIndex].uri);
        await _player.open(playable, play: _playing);
      } else {
        final playable =
            _convertAudioSourceIntoMediaKit(request.audioSourceMessage);
        _entryIds = [_levelIdOf(request.audioSourceMessage)];
        _logger.finest('playable is $playable');
        _icyMetadata.setSource(playable.uri);
        await _player.open(playable, play: _playing);
      }
      if (generation != _loadGeneration) return LoadResponse(duration: null);
      _mediaOpened = true;
      await _icyMetadata.refresh();
      if (_equalizer != null) await _serializeAudio(_applyAudio);

      await _finishLoad(generation);
      _updatePlaybackEvent();
      return LoadResponse(duration: await load.future);
    } finally {
      if (identical(_loadCompleter, load)) _loadCompleter = null;
    }
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    _playing = true;
    if (_mediaOpened && !_released) {
      await _player.play();
    }
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    _playing = false;
    if (_mediaOpened && !_released) {
      await _player.pause();
    }
    return PauseResponse();
  }

  Future<void> setAudioDevice(String device) async {
    await setProperty(_player, 'audio-device', device);
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) {
    if (_released) return Future.value(SetVolumeResponse());
    return _player
        .setVolume(request.volume * 100.0)
        .then((value) => SetVolumeResponse());
  }

  Future<T> _serializeAudio<T>(Future<T> Function() operation) {
    final result = _audioLane.then((_) => operation());
    _audioLane =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  /// The configuration the chain is built from while the EQ pipeline is off.
  static final _noEqualizer = EqualizerConfigurationMessage(
      enabled: false, preampDb: 0, autoHeadroom: false, filters: const []);

  /// The chain for [eq] (null: no EQ pipeline) at [rate] and [pitch]. Without
  /// the EQ pipeline and at 1x there is nothing to stretch: the chain is empty,
  /// as it was before the ReplayGain stage.
  EqualizerChain _compile(
          EqualizerConfigurationMessage? eq, double rate, double pitch) =>
      eq == null && rate == 1 && pitch == 1
          ? EqualizerChain(
              filters: '',
              state: EqualizerStateMessage(
                  enabled: false, sampleRate: _sampleRate))
          : EqualizerChain.compile(eq ?? _noEqualizer,
              speed: rate, pitch: pitch, sampleRate: _sampleRate);

  /// [chain] as the `af` string: behind the ReplayGain stage of the loaded
  /// file, unless the stage is off.
  String _stages(EqualizerChain chain, {bool limiter = true}) =>
      _replayGainFilter
          ? _withGain(chain, _levels.current, limiter: limiter)
          : chain.filters;

  /// [chain] behind the ReplayGain stage of [db]. [limiter] false is the
  /// fallback for a rejected limiter stage: no limiter, so no boost.
  String _withGain(EqualizerChain chain, double db, {bool limiter = true}) =>
      limiter
          ? chain.withReplayGain(_gain(db), limiterSupported: _limiterOk)
          : chain.withReplayGain(math.min(db, 0));

  /// The only writer of mpv's `af` besides the `on_load` hook and a live
  /// ReplayGain change: speed, pitch and EQ edits all compose their chain
  /// here, behind the ReplayGain stage of the loaded file. media_kit's own
  /// speed and pitch setters write `af` themselves and would drop that stage.
  Future<void> _applyAudio(
      {double? rate,
      double? pitch,
      EqualizerConfigurationMessage? equalizer}) async {
    await ready();
    if (_released) return;
    final nextRate = rate ?? _rate;
    final nextPitch = pitch ?? _pitch;
    final nextEq = equalizer ?? _equalizer;
    final chain = _compile(nextEq, nextRate, nextPitch);
    try {
      await setProperty(_player, 'audio-pitch-correction', 'no');
      await setProperty(_player, 'speed', nextPitch.toString());
      // Read when written: a live change in between must not be undone.
      final filters = _stages(chain);
      await setProperty(_player, 'af', filters);
      try {
        await verifyOwnedAudioChain(_player, filters, nextPitch);
      } on StateError {
        // A rejected write leaves the old chain (and level) in place: once
        // more without the limiter, and without the boost it was meant for.
        // If that fails too, it was not the limiter and the flag stays as it
        // is: restoring it here could undo a loss found meanwhile.
        if (!filters.contains(EqualizerChain.limiterStage)) rethrow;
        final unlimited = _stages(chain, limiter: false);
        await setProperty(_player, 'af', unlimited);
        await verifyOwnedAudioChain(_player, unlimited, nextPitch);
        _loseLimiter();
      }
    } catch (_) {
      // Only needed to roll back, and compiling a chain with the EQ on is
      // not free.
      final previous = _compile(_equalizer, _rate, _pitch);
      try {
        final filters = _stages(previous);
        await setProperty(_player, 'speed', _pitch.toString());
        await setProperty(_player, 'af', filters);
        await verifyOwnedAudioChain(_player, filters, _pitch);
      } catch (rollbackError) {
        _eqState = EqualizerStateMessage(
            enabled: false,
            sampleRate: _sampleRate,
            reason: 'Audio processing could not be restored: $rollbackError');
      }
      rethrow;
    }
    _rate = nextRate;
    _pitch = nextPitch;
    _chain = chain;
    if (equalizer != null) _equalizer = equalizer;
    _eqState = chain.state;
    _dataController.add(PlayerDataMessage(speed: _rate, pitch: _pitch));
  }

  late final AudioRequestBatch<EqualizerConfigurationMessage> _audioRequests =
      AudioRequestBatch<EqualizerConfigurationMessage>(
          ({rate, pitch, equalizer}) => _serializeAudio(() =>
              _applyAudio(rate: rate, pitch: pitch, equalizer: equalizer)));

  @override
  Future<EqualizerStateMessage> setEqualizer(
      EqualizerConfigurationMessage configuration) async {
    if (_equalizer == null) throw UnsupportedError('EQ pipeline unavailable');
    await _audioRequests.request(equalizer: configuration);
    return _eqState;
  }

  /// The `af` chain for the file mpv is about to load from [path]: its own
  /// ReplayGain level ahead of the current speed, pitch and EQ stages. The
  /// `on_load` hook writes it; the level is the file's own whether it follows
  /// by a natural join, a jump or a seek.
  @visibleForTesting
  String replayGainFiltersForLoad(String path, {int? index}) =>
      _withGain(_chain, _loadLevel(path, index));

  double _loadLevel(String path, int? index) => _levels.onLoad(path,
      id: index != null && index >= 0 && index < _entryIds.length
          ? _entryIds[index]
          : null);

  /// The `on_load` hook's write of [replayGainFiltersForLoad]; false when mpv
  /// rejected it (see [_writeAf]), and then the level stays at what mpv holds.
  @visibleForTesting
  bool writeLoadChain(String path, {int? index}) {
    _noteOpening(path, index);
    final before = _levels.current;
    if (_writeAf(_loadLevel(path, index))) return true;
    // mpv keeps the chain of [before]; the level must say so, or a live step
    // would `af-command` a boost into a chain without a limiter.
    _levels.current = before;
    return false;
  }

  /// Writes the chain for [db] with a synchronous call. A rejected chain with
  /// the limiter is written once more at no boost and without it (a rejected
  /// write would also leave the file at the old level). Only when that one
  /// lands was it the limiter: the limiter is then off for good and boosts
  /// are clamped ([_gain]). If it fails too, the limiter stays.
  bool _writeAf(double db) {
    if (_setPropertySync('af', _withGain(_chain, db))) return true;
    if (!_limiterOk || _gain(db) <= 0) return false;
    if (!_setPropertySync('af', _withGain(_chain, db, limiter: false))) {
      return false;
    }
    _loseLimiter();
    _logger.warning('af with the limiter rejected by mpv; limiter off');
    return true;
  }

  /// Stores the level of every queued URI for the `on_load` hook. Only a
  /// [SetReplayGainLevelsRequest.live] update changes the playing file, and
  /// then in two steps: `af-command` steps the running filter without a gap,
  /// and the `af` property carries the value too because mpv rebuilds the
  /// chain from it on every seek.
  @override
  Future<void> setReplayGainLevels(SetReplayGainLevelsRequest request) async {
    if (_released || !_replayGainFilter) return;
    final before = _levels.current;
    final db =
        _levels.update(request.byUri, byId: request.byId, live: request.live);
    if (db == null) return;
    // A limiter that is not in the running chain cannot be added by
    // `af-command`: the level would sound before the limiter exists, so only
    // the `af` write goes out (it carries both).
    if (_limiterOk && db > 0 && before <= 0) {
      // Both writes failed: mpv keeps the chain of [before], so the level
      // stays there (else the next push would step an unlimited chain up).
      if (!_writeAf(db)) _levels.current = before;
      return;
    }
    // Not "unavailable": it also fails while no chain exists yet (before the
    // output opens, between files), and the `af` write below still lands.
    if (!_commandSync('af-command navis_rg volume '
        '${_gain(db).toStringAsFixed(3)}dB volume')) {
      _logger.warning('af-command navis_rg failed (no chain yet, or libmpv '
          'without af-command); the af write carries the level');
    }
    if (!_writeAf(db)) _levels.current = before;
  }

  @override
  Future<EqualizerStateMessage> getEqualizerState() async {
    await _audioLane;
    return _eqState;
  }

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async {
    if (!_replayGainFilter && _equalizer == null) {
      await _player.setRate(request.speed);
    } else {
      await _audioRequests.request(rate: request.speed);
    }
    return SetSpeedResponse();
  }

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async {
    if (!_replayGainFilter && _equalizer == null) {
      await _player.setPitch(request.pitch);
      await verifyPlaybackAdjustments(_player);
    } else {
      await _audioRequests.request(pitch: request.pitch);
    }
    return SetPitchResponse();
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    await _player.setPlaylistMode(_loopModeToPlaylistMode(request.loopMode));
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
      SetShuffleModeRequest request) async {
    final shuffling = request.shuffleMode != ShuffleModeMessage.none;
    await _player.setShuffle(shuffling);

    _dataController.add(PlayerDataMessage(
        shuffleMode:
            shuffling ? ShuffleModeMessage.all : ShuffleModeMessage.none));
    return SetShuffleModeResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    _logger.finest('seek(${request.toMap()})');
    if (_released) return SeekResponse();
    // mpv ignores a jump to the entry that is already playing, so seeking to
    // the current index (Previous restarting a song) is a plain seek.
    final sameEntry = request.index != null &&
        _player.state.playlist.medias.isNotEmpty &&
        request.index ==
            (_playingRowReader(_player) ?? _player.state.playlist.index);
    // A seek within the file, as opposed to a jump, cannot resume mpv itself
    // when it leaves a finished queue (see below). mpv never reports the end
    // again after a seek to within 100 ms of it, so such a seek stays
    // completed, as it always did. The end is mpv's own position at EOF; the
    // adapter's duration (possibly overstated for transcodes) only stands in
    // when that is unavailable, and an unknown duration then means no resume.
    final target = request.position ?? (sameEntry ? Duration.zero : null);
    var leavingCompleted =
        _processingState == ProcessingStateMessage.completed &&
            (request.index == null || sameEntry) &&
            target != null;
    if (leavingCompleted) {
      final end =
          _positionReader(_player) ?? _duration ?? _player.state.duration;
      leavingCompleted = end > Duration.zero &&
          end - target > const Duration(milliseconds: 500);
    }
    if (request.index != null && !sameEntry) {
      final position = request.position;
      _playbackInitialized = false;
      _opening = null;
      _editError = null;
      // A fresh entry starts at zero; only non-zero positions need a seek.
      _deferredSeek.beginLoad(position);
      _nativeStart =
          _nativeStartSupported && position != null && position > Duration.zero
              ? (index: request.index!, position: position)
              : null;
      // media_kit's row, which [sameEntry] excluded: a failed song leaves
      // [_currentIndex] on its own row, and waiting for mpv to leave the very
      // song it is told to play would never end.
      _leaveFile(position ?? Duration.zero, _player.state.playlist.index);
      await _player.jump(request.index!);
      if (!_playing) await _player.pause();
    }

    final position = request.position ?? (sameEntry ? Duration.zero : null);
    _leavingCompleted = leavingCompleted;
    try {
      if (position != null) {
        if (request.index == null || sameEntry) {
          _deferredSeek.request(position);
        }
        await _deferredSeek.flush();
      } else {
        _position = Duration.zero;
      }
    } finally {
      _leavingCompleted = false;
    }

    // keep-open leaves mpv paused at the end of the last file. A jump resumes
    // it, but a seek within the file only clears media_kit's completed flag,
    // and just_audio's play() is a no-op while it already reports playing.
    // Resume here whenever playback is wanted, whatever event arrived during
    // the seek.
    // A seek still waiting for the file would let media_kit's own completed
    // branch in play() jump to the first entry.
    if (leavingCompleted && !_released && !_deferredSeek.isPending) {
      if (_processingState == ProcessingStateMessage.completed) {
        _processingState = _nativeSeeking || _player.state.buffering
            ? ProcessingStateMessage.buffering
            : ProcessingStateMessage.ready;
      }
      if (_playing) await _player.play();
    }

    // reset position on seek
    _updatePlaybackEvent();
    return SeekResponse();
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
      ConcatenatingInsertAllRequest request) async {
    // _logger.fine('concatenatingInsertAll(${request.toMap()})');
    // Each add/move re-emits the playlist. Emit one playback event after the
    // whole insert instead of two per child, so a large queue fill does not
    // flood just_audio (and its listeners) with intermediate states.
    final playing =
        _player.state.playlist.medias.isEmpty ? null : _currentIndex;
    await _editPlaylist(() async {
      for (var offset = 0; offset < request.children.length; offset++) {
        await _player
            .add(_convertAudioSourceIntoMediaKit(request.children[offset]));

        // Mirrors `add` (append) and the move below, so the ids follow the
        // playlist.
        _entryIds.add(_levelIdOf(request.children[offset]));
        final length = _player.state.playlist.medias.length;

        if (length == 0 || length == 1) continue;

        // Children keep their order: child N belongs at index + N.
        final target = request.index + offset;
        if (target < (length - 1) && target >= 0) {
          // `add` appends at length - 1. Passing length asks libmpv to move a
          // nonexistent entry, leaving its playlist out of sync with
          // just_audio.
          await _player.move(length - 1, target);
          if (_entryIds.length == length) {
            _entryIds.insert(target, _entryIds.removeLast());
          }
        }
      }
    },
        playing != null && request.index <= playing
            ? playing + request.children.length
            : playing);

    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
      ConcatenatingRemoveRangeRequest request) async {
    // Not media_kit's row: that is one short for a moment after an insert.
    final playing = _currentIndex;
    if (playing >= request.startIndex && playing < request.endIndex) {
      _leaveFile(Duration.zero, playing);
    }
    // One playback event for the range, as for inserts, rather than one per
    // removed child.
    await _editPlaylist(() async {
      for (var i = request.startIndex; i < request.endIndex; i++) {
        await _player.remove(request.startIndex);
        if (request.startIndex < _entryIds.length) {
          _entryIds.removeAt(request.startIndex);
        }
      }
    },
        playing < request.startIndex
            ? playing
            : playing < request.endIndex
                ? null
                : playing - (request.endIndex - request.startIndex));

    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(
      ConcatenatingMoveRequest request) {
    final ids = _entryIds;
    if (request.currentIndex >= 0 &&
        request.currentIndex < ids.length &&
        request.newIndex >= 0 &&
        request.newIndex < ids.length) {
      ids.insert(request.newIndex, ids.removeAt(request.currentIndex));
    }
    final ConcatenatingMoveRequest(currentIndex: from, newIndex: to) = request;
    final playing = _currentIndex;
    return _editPlaylist(
            () => _player.move(
                from,
                // not sure why, but apparently there's an underlying difference between just_audio's move implementation
                // and media_kit, so let's fix it
                from > to ? to : to + 1),
            playing == from
                ? to
                : playing > from && playing <= to
                    ? playing - 1
                    : playing < from && playing >= to
                        ? playing + 1
                        : playing)
        .then((_) => ConcatenatingMoveResponse());
  }

  /// Release the resources used by this player.
  Future<void> release() async {
    _logger.info('releasing player resources');
    _released = true;
    ++_loadGeneration;
    _completeLoad(null);
    _loadCompleter = null;
    _mediaOpened = false;
    _leftEntry = null;
    _nativeStart = null;
    _openFallback?.end();
    await _icyMetadata.dispose();
    await _player.dispose();
    // cancel all stream subscriptions
    for (final subscription in _streamSubscriptions) {
      unawaited(subscription.cancel());
    }
    _streamSubscriptions.clear();
  }

  /// A source's first level arrives with its message, before mpv loads it.
  void _seedLevel(UriAudioSourceMessage source) {
    final db = source.replayGainDb;
    if (db != null && _replayGainFilter) {
      _levels.seed(source.uri, db, id: source.id);
    }
  }

  /// The id [_levels] knows [audioSource]'s entry by (a clipping wrapper's
  /// child, as the levels push keys it).
  static String? _levelIdOf(AudioSourceMessage audioSource) =>
      switch (audioSource) {
        UriAudioSourceMessage(:final id) => id,
        ClippingAudioSourceMessage(:final child) => child.id,
        _ => null,
      };

  /// Converts an [AudioSourceMessage] into a [Media] for playback
  Media _convertAudioSourceIntoMediaKit(AudioSourceMessage audioSource) {
    switch (audioSource) {
      case final UriAudioSourceMessage uriSource:
        _seedLevel(uriSource);
        return Media(mediaAddress(uriSource.uri),
            httpHeaders: audioSource.headers);

      // removed because it doesn't seem to be actually working.
      // Related media-kit issue: https://github.com/media-kit/media-kit/issues/28
      // case final SilenceAudioSourceMessage silenceSource:
      //   // from https://github.com/bleonard252/just_audio_mpv/blob/main/lib/src/mpv_player.dart#L137
      //   return Media(
      //     'av://lavfi:anullsrc=d=${silenceSource.duration.inMilliseconds}ms',
      //     extras: {'overrideDuration': silenceSource.duration},
      //   );

      case final ClippingAudioSourceMessage clippingSource:
        _seedLevel(clippingSource.child);
        return Media(mediaAddress(clippingSource.child.uri),
            start: clippingSource.start, end: clippingSource.end);

      default:
        throw UnsupportedError(
            '${audioSource.runtimeType} is currently not supported');
    }
  }
}
