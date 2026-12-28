library just_audio_media_kit;

import 'dart:async';
import 'dart:ffi';

import 'package:logging/logging.dart';
import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart'
    show
        MPV,
        mpv_end_file_reason,
        mpv_event_end_file,
        mpv_event_hook,
        mpv_event_id,
        mpv_format,
        mpv_handle;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit/src/player/native/core/execmem_restriction.dart';

final _logger = Logger('set_property_io');

Future<void> setProperty(Player player, String key, dynamic value) async {
  if (player.platform is! NativePlayer) return;
  await (player.platform as NativePlayer).setProperty(key, value);
}

/// Reads the actual mpv properties because media_kit logs setter errors without
/// throwing them. This prevents a failed filter change being shown as applied.
Future<void> verifyPlaybackAdjustments(Player player) async {
  final native = player.platform;
  if (native is! NativePlayer) return;
  final actualPitch = double.tryParse(await native.getProperty('speed'));
  final filters = await native.getProperty('af');
  final expectedRatio = player.state.rate / player.state.pitch;
  final scale =
      RegExp(r'scale[=:](?:%[0-9]+%)?"?([0-9.eE+\-]+)').firstMatch(filters);
  final actualScale = scale == null ? null : double.tryParse(scale.group(1)!);
  if (actualPitch == null ||
      (actualPitch - player.state.pitch).abs() > 0.000001 ||
      actualScale == null ||
      (actualScale - expectedRatio).abs() >
          0.000001 * expectedRatio.abs().clamp(1, double.infinity)) {
    throw StateError(
        'The audio backend did not apply the requested speed/pitch pair');
  }
}

Future<void> verifyOwnedAudioChain(
    Player player, String expected, double pitch) async {
  final native = player.platform;
  if (native is! NativePlayer) throw UnsupportedError('Native audio required');
  final actualPitch = double.tryParse(await native.getProperty('speed'));
  final actualFilters = await native.getProperty('af');
  final expectedScale = RegExp(r'scale=([0-9.eE+\-]+)').firstMatch(expected);
  final actualScale = RegExp(r'scale[=:](?:%[0-9]+%)?"?([0-9.eE+\-]+)')
      .firstMatch(actualFilters);
  final requested = double.tryParse(expectedScale?.group(1) ?? '');
  final actual = double.tryParse(actualScale?.group(1) ?? '');
  final expectsGain = expected.contains('@navis_rg');
  const marker = '@navis_eq:lavfi=[';
  final equalizerStart = expected.indexOf(marker);
  final expectsEqualizer = equalizerStart >= 0;
  // The graph ends at the first `]` (it holds none); the limiter may follow.
  final graph = expectsEqualizer
      ? expected.substring(
          equalizerStart + marker.length, expected.indexOf(']', equalizerStart))
      : null;
  if (actualPitch == null ||
      (actualPitch - pitch).abs() > .000001 ||
      // No tempo expected (no EQ pipeline at 1x): none may be left over.
      (requested == null
          ? actualFilters.contains('navis_tempo')
          : actual == null || (actual - requested).abs() > .000001) ||
      actualFilters.contains('navis_eq') != expectsEqualizer ||
      // The label only: the level changes under live updates between the
      // write and this read.
      actualFilters.contains('navis_rg') != expectsGain ||
      (graph != null && !actualFilters.contains(graph))) {
    throw StateError(
        'The audio backend did not apply the requested filter chain');
  }
}

/// Enables MP3 table-of-contents seeks and observes native seek completion.
///
/// FFmpeg otherwise builds a precise MP3 index by reading from the beginning,
/// which can stall an uncached HTTP seek. This option belongs only to its MP3
/// demuxer; the existing protocol and streaming options remain intact.
Future<void> configureNativeSeeking(
    Player player, void Function(bool) onSeeking) async {
  final native = player.platform;
  if (native is! NativePlayer) return;
  // Mutate the native list directly. String round-tripping loses escaping in
  // values such as the comma-separated protocol whitelist.
  await native.command(['change-list', 'demuxer-lavf-o', 'append', 'usetoc=1']);
  await native.observeProperty('seeking', (value) async {
    onSeeking(value == 'yes');
  });
}

/// Starts the playlist entry mpv is about to load at the position [startFor]
/// returns for its index, through mpv's `start` option.
///
/// mpv applies `start` before playback begins, so nothing from the beginning
/// of the song is heard first and the position cannot be lost the way a
/// `seek` sent before the file has loaded is (mpv rejects those, and media_kit
/// only logs the error). media_kit's `on_unload` hook resets `start`, so other
/// entries still begin at zero. Returns whether the backend supports it.
bool configureStartPosition(
    Player player, Duration? Function(int index) startFor) {
  final native = player.platform;
  if (native is! NativePlayer) return false;
  native.onLoadHooks.add(() async {
    // Hooks run inside media_kit's serialized event handler: only synchronous
    // libmpv calls are safe here, as awaiting a reply event would deadlock.
    final index = int.tryParse(_readString(native, 'playlist-pos') ?? '');
    final position = index == null ? null : startFor(index);
    if (position == null) return;
    final name = 'start'.toNativeUtf8();
    final value = (position.inMicroseconds / Duration.microsecondsPerSecond)
        .toStringAsFixed(3)
        .toNativeUtf8();
    native.mpv.mpv_set_property_string(native.ctx, name.cast(), value.cast());
    calloc.free(name);
    calloc.free(value);
  });
  return true;
}

/// Calls [write] with the `path` and playlist index of every playlist entry
/// mpv is about to load, so the entry's chain, with its own ReplayGain level,
/// is written from the first sample. Returns whether the backend supports it.
bool configureReplayGainFilter(
    Player player, bool Function(String path, int? index) write) {
  final native = player.platform;
  if (native is! NativePlayer) return false;
  native.onLoadHooks.add(() async {
    // Synchronous libmpv calls only, as in [configureStartPosition].
    final path = _readString(native, 'path');
    if (path == null) return;
    final index =
        int.tryParse(_readString(native, 'playlist-playing-pos') ?? '');
    if (!write(path, index)) {
      // The file would play at the previous file's level; nothing else shows it.
      _logger.warning('on_load af write rejected by mpv for $path');
    }
  });
  return true;
}

/// Writes [value] to the mpv property [name] with a synchronous libmpv call,
/// so a write cannot land on a later file the way an awaited property set
/// can. Returns whether mpv accepted it.
bool nativeSetPropertySync(Player player, String name, String value) {
  final native = player.platform;
  if (native is! NativePlayer) return false;
  final key = name.toNativeUtf8();
  final text = value.toNativeUtf8();
  final result =
      native.mpv.mpv_set_property_string(native.ctx, key.cast(), text.cast());
  calloc.free(key);
  calloc.free(text);
  return result >= 0;
}

/// Runs the mpv command [line] with a synchronous libmpv call. Returns
/// whether mpv accepted it.
bool nativeCommandSync(Player player, String line) {
  final native = player.platform;
  if (native is! NativePlayer) return false;
  final text = line.toNativeUtf8();
  final result = native.mpv.mpv_command_string(native.ctx, text.cast());
  calloc.free(text);
  return result >= 0;
}

/// mpv's own audio filter chain right now, or null when unreadable.
String? nativeAudioFilters(Player player) {
  final native = player.platform;
  // Diagnostics ask at any time, also before media_kit has made the player.
  if (native is! NativePlayer || native.ctx == nullptr) return null;
  return _readString(native, 'af');
}

/// mpv's current playback position, or null while no file is initialized.
Duration? nativePosition(Player player) => _readSeconds(player, 'time-pos');

/// The length of the file mpv has open, or null when it has none to tell.
Duration? nativeDuration(Player player) => _readSeconds(player, 'duration');

/// mpv's id of the playlist entry at [row], or of the entry it plays. An id
/// belongs to one entry for good, through moves and next to a copy of its file.
/// Null while mpv plays none, or once the entry it plays was removed.
int? nativeEntryId(Player player, [int? row]) {
  final native = player.platform;
  if (native is! NativePlayer) return null;
  final at = row ?? _readString(native, 'playlist-playing-pos');
  return int.tryParse(_readString(native, 'playlist/$at/id') ?? '');
}

Duration? _readSeconds(Player player, String property) {
  final native = player.platform;
  if (native is! NativePlayer) return null;
  final seconds = double.tryParse(_readString(native, property) ?? '');
  return seconds == null
      ? null
      : Duration(
          microseconds: (seconds * Duration.microsecondsPerSecond).round());
}

String? _readString(NativePlayer native, String property) {
  // A player is registered before mpv has created its handle (#1557).
  if (native.ctx == nullptr) return null;
  final name = property.toNativeUtf8();
  final value = native.mpv.mpv_get_property_string(native.ctx, name.cast());
  calloc.free(name);
  if (value == nullptr) return null;
  final result = value.cast<Utf8>().toDartString();
  native.mpv.mpv_free(value.cast());
  return result;
}

/// mpv's playlist row of the file it plays, or null between files.
int? nativePlayingRow(Player player) {
  final native = player.platform;
  if (native is! NativePlayer) return null;
  final row = int.tryParse(_readString(native, 'playlist-playing-pos') ?? '');
  return row == null || row < 0 ? null : row;
}

/// What [configureOpenFallback] returns: whether it is in place for the entry
/// mpv is on, and what ends it. mpv is not destroyed before the latter is
/// called.
typedef OpenFallback = ({bool Function() isOn, void Function() end});

/// Asks [standIn] for another URL when mpv cannot open the local file it is on,
/// and lets mpv open that one instead, in the same playlist entry. mpv itself
/// names the file (`path` in its `on_load_fail` hook) and waits for the answer,
/// so nothing has to be worked out from a playlist position. It stops waiting,
/// and `isWanted` turns false, as soon as mpv was told to leave that entry.
/// [onStandIn] hears whether mpv then opened the other URL; if not, mpv has
/// gone on to the next entry. Null when mpv was told to leave before that.
///
/// Null where the system refuses native callbacks (media_kit polls there).
OpenFallback? configureOpenFallback(
    Player player,
    Future<String?> Function(String path, bool Function() isWanted) standIn,
    void Function({required bool? opened}) onStandIn) {
  final native = player.platform;
  if (native is! NativePlayer || isExecmemRestricted) return null;
  _FileClient? client;
  var ended = false;
  void end() {
    client?.close();
    client = null;
  }

  // Only while mpv is on a file. In the hook mpv waits before it goes on to the
  // next entry, and then the adapter blames a stream it would have left.
  native.onLoadHooks.add(() async {
    final path = _readString(native, 'path');
    if (ended || path == null || path.contains(RegExp(r'^\w+://'))) {
      return end();
    }
    client ??= _FileClient.open(native, standIn, onStandIn);
  });
  return (
    isOn: () => client != null,
    end: () {
      ended = true;
      end();
    }
  );
}

/// An mpv client of its own for the `on_load_fail` hook: media_kit never
/// continues a hook it does not know.
class _FileClient {
  _FileClient._(this._native, this._ctx, this._standIn, this._onStandIn) {
    _wakeup = NativeCallable<Void Function(Pointer<Void>)>.listener(
        (Pointer<Void> _) => _handleEvents());
    _mpv.mpv_set_wakeup_callback(_ctx, _wakeup.nativeFunction.cast(), nullptr);
  }

  static _FileClient? open(
      NativePlayer native,
      Future<String?> Function(String path, bool Function() isWanted) standIn,
      void Function({required bool? opened}) onStandIn) {
    final mpv = native.mpv;
    final ctx = _named('navis', (n) => mpv.mpv_create_client(native.ctx, n));
    if (ctx == nullptr) return null;
    if (_named('on_load_fail', (n) => mpv.mpv_hook_add(ctx, 0, n, 0)) < 0) {
      mpv.mpv_destroy(ctx);
      return null;
    }
    // Only to be woken when mpv is told to go elsewhere.
    _named(
        'playlist-current-pos',
        (n) =>
            mpv.mpv_observe_property(ctx, 0, n, mpv_format.MPV_FORMAT_INT64));
    return _FileClient._(native, ctx, standIn, onStandIn);
  }

  final NativePlayer _native;
  final Pointer<mpv_handle> _ctx;
  final Future<String?> Function(String path, bool Function() isWanted)
      _standIn;
  final void Function({required bool? opened}) _onStandIn;
  late final NativeCallable<Void Function(Pointer<Void>)> _wakeup;
  bool _closed = false;

  /// The hook mpv waits in, and the number of that wait: mpv reuses the id.
  int? _waiting;
  int _waits = 0;

  /// mpv was given a stand-in and has not opened it yet.
  bool _opening = false;

  MPV get _mpv => _native.mpv;

  void _handleEvents() {
    while (!_closed) {
      final event = _mpv.mpv_wait_event(_ctx, 0).ref;
      switch (event.event_id) {
        case mpv_event_id.MPV_EVENT_NONE:
          return;
        case mpv_event_id.MPV_EVENT_HOOK:
          _waiting = event.data.cast<mpv_event_hook>().ref.id;
          unawaited(_answer());
        case mpv_event_id.MPV_EVENT_FILE_LOADED when _opening:
          _opening = false;
          _onStandIn(opened: true);
        case mpv_event_id.MPV_EVENT_END_FILE when _opening:
          _opening = false;
          final reason = event.data.cast<mpv_event_end_file>().ref.reason;
          _onStandIn(
              opened: reason == mpv_end_file_reason.MPV_END_FILE_REASON_ERROR
                  ? false
                  : null);
        default:
          if (_waiting != null && _left()) _proceed();
      }
    }
  }

  Future<void> _answer() async {
    final wait = ++_waits;
    bool isWaiting() => _waiting != null && _waits == wait;
    bool isWanted() => isWaiting() && !_left();
    try {
      final path = _readString(_native, 'path');
      if (path == null || _left()) return;
      final url = await _standIn(path, isWanted);
      if (url == null || !isWanted()) return;
      _opening = _named(
              'stream-open-filename',
              (key) => _named(url,
                  (value) => _mpv.mpv_set_property_string(_ctx, key, value))) >=
          0;
    } finally {
      if (isWaiting()) _proceed();
    }
  }

  void _proceed() {
    final hook = _waiting;
    _waiting = null;
    if (hook != null) _mpv.mpv_hook_continue(_ctx, hook);
  }

  /// Whether mpv was told to leave the entry it is loading. `playing` is that
  /// entry, `current` the one to play; a removed entry has no position.
  bool _left() {
    final playing = _readString(_native, 'playlist-playing-pos');
    return playing == null ||
        playing == '-1' ||
        playing != _readString(_native, 'playlist-current-pos');
  }

  void close() {
    // The last entry's end may not have been read yet.
    _handleEvents();
    _closed = true;
    // Without the stop, mpv would start the next entry on its way out.
    if (_waiting != null) {
      _named('stop', (line) => _mpv.mpv_command_string(_ctx, line));
      _proceed();
    }
    _mpv.mpv_set_wakeup_callback(_ctx, nullptr, nullptr);
    _mpv.mpv_destroy(_ctx);
    _wakeup.close();
  }
}

T _named<T>(String name, T Function(Pointer<Int8> name) use) {
  final text = name.toNativeUtf8();
  final result = use(text.cast());
  calloc.free(text);
  return result;
}
