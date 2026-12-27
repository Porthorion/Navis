import 'dart:async';
import 'dart:io';
import 'dart:math' show Random, min;

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/features/casting/data/cast_volume_base.dart';
import 'package:navis/src/features/casting/data/crossfade_auto_off.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_discovery.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_receiver_channel.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_receiver_session.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_transport.dart';
import 'package:navis/src/features/casting/data/navis_cast_api_key_controller.dart'
    show CastSessionKey;
import 'package:navis/src/features/casting/data/station_stream_resolver.dart';
import 'package:navis/src/features/casting/data/navidrome_native_client.dart'
    show ApiKeyCheck;
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/sonos/sonos_renderer_client.dart';
import 'package:navis/src/features/casting/data/sonos/zone_group_state.dart';
import 'package:navis/src/features/casting/data/upnp/didl.dart';
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:navis/src/features/casting/data/upnp/gena_subscriber.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_discovery.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart';
import 'package:navis/src/features/casting/domain/cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart'
    show isLosslessPlaybackFormat;
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:rxdart/rxdart.dart' show Rx;
import 'package:upnp_client/upnp_client.dart' show ProtocolInfo;

/// `NavisAudioHandler.switchOutput`.
typedef SwitchOutput = Future<void> Function(
  NavisPlayer Function()? remote, {
  Duration? position,
  bool? play,
});

/// Builds the transport of one session (the real one is [UpnpTransport]).
typedef UpnpTransportFactory = RemoteTransport Function({
  required RendererClient client,
  required UpnpPresenter present,
  required void Function(Uri) unregister,
  required GenaSubscriber? gena,
  required bool gapless,
  required bool? supportsSetNext,
  required Set<String> flags,
  required FutureOr<void> Function({required bool supported})
  persistSupportsSetNext,
  required int? Function(Uri url)? servedBytes,
});

const _mp3 = 'audio/mpeg';

/// What direct mode (iOS: no server on the phone, the renderer fetches from
/// the Navidrome server itself) needs from the signed-in account.
class CastDirectAccess {
  const new({
    required this.serverId,
    required this.apiKey,
    required this.verifyKey,
    required this.markRejected,
    required this.streamUrl,
    required this.claimTokenNote,
    required this.coverArtUrl,
    this.mintCastKey,
    this.revokeCastKey,
    this.sweepCastKeys,
    this.claimCastKeyNote,
  });

  /// `integrationAccountScopeProvider`'s id, null while signed out.
  final String? Function() serverId;

  /// The stored cast API key of the account, null when there is none.
  final Future<String?> Function() apiKey;
  final Future<ApiKeyCheck> Function(String key) verifyKey;
  final void Function(String serverId) markRejected;

  /// The server stream URL ([mp3]: its MP3 transcode); null without an API
  /// client. A null [apiKey] signs with the account token.
  final Uri? Function(MediaItem item, {required bool mp3, String? apiKey})
  streamUrl;

  /// True exactly once ever: the "direct stream carries a token" note.
  final Future<bool> Function() claimTokenNote;

  /// The signed cover URL of [MediaItem]'s album art for the renderer to
  /// fetch (same credentials as the stream); null when it has no cover.
  final Uri? Function(MediaItem item, {String? apiKey}) coverArtUrl;

  /// Google Cast direct mode: a dedicated key for one session, null when none
  /// could be minted (null here: Cast uses the stored key only).
  final Future<CastSessionKey?> Function()? mintCastKey;

  /// Deletes a minted session key (best effort; the name stays recorded for
  /// the next sweep when it fails).
  final Future<void> Function(CastSessionKey key)? revokeCastKey;

  /// Deletes the session keys a past run left; true when it ran for the
  /// active account.
  final Future<bool> Function()? sweepCastKeys;

  /// True exactly once ever: the first API-key direct Cast note.
  final Future<bool> Function()? claimCastKeyNote;

  /// The URL builders of a direct cast signed with [apiKey].
  Uri? Function(MediaItem item, {required bool mp3}) urlFor(String? apiKey) =>
      (item, {required mp3}) => streamUrl(item, mp3: mp3, apiKey: apiKey);

  Uri? Function(MediaItem item) artFor(String? apiKey) =>
      (item) => coverArtUrl(item, apiKey: apiKey);
}

/// Proxy-mode mapper and presenter in one: a source the renderer's sink list
/// lacks (or every source with `always_transcode_mp3`) is offered as the
/// server's MP3 transcode, which is not ranged (so the player refuses seeks
/// in it). Everything else goes through [proxyRemoteSourceMapper] and
/// [proxyPresenter] unchanged.
class UpnpSourceBridge {
  new({
    required CastMediaSession? session,
    required this.sink,
    required this.alwaysTranscodeMp3,
    required this.plainProtocolInfo,
    required this.mp3Url,
    this.directUrl,
    this.directArt,
    this.cast = false,
    this.onIcyTitle,
    this.sonos,
    this.artFile,
    this.trackMeta,
    this.renderCache,
  }) : _lan = session;

  final List<ProtocolInfo> sink;
  final bool alwaysTranscodeMp3;
  final bool plainProtocolInfo;

  /// The server's MP3 transcode of [MediaItem]'s song, or null without one.
  final Uri? Function(MediaItem item) mp3Url;

  /// Direct mode: the URL the renderer fetches (no [CastMediaSession]).
  final Uri? Function(MediaItem item, {required bool mp3})? directUrl;

  /// Direct mode: the signed cover URL for the DIDL, null without art.
  final Uri? Function(MediaItem item)? directArt;

  /// A Google Cast receiver: songs it cannot decode are converted to MP3.
  final bool cast;

  /// Station titles from the relay (latest live registration only).
  final void Function(String title)? onIcyTitle;

  /// A Sonos room: [s1] is the coordinator's generation (SWGen 1).
  final ({bool s1})? sonos;

  /// The local cover file of an item (proxy mode), null without one.
  final Future<File?> Function(MediaItem item)? artFile;

  /// The library's [TrackMeta] of an item, null when unknown.
  final Future<TrackMeta?> Function(MediaItem item)? trackMeta;
  final CastMediaSession? _lan;

  /// Proxy mode with rendering: holds a rendered entry's file while it is
  /// served (released by [unregister]). Null: nothing is ever rendered.
  final RenderCache? renderCache;
  final _files = <Uri, File>{};
  late final UpnpPresenter? _present = _lan == null
      ? null
      : proxyPresenter(
          _lan,
          sink: sink,
          plainProtocolInfo: plainProtocolInfo,
          artFile: artFile,
          trackMeta: trackMeta,
          onIcyTitle: (entry, title) {
            // Only the latest live registration speaks: a replaced station's
            // late title must not reach the next one.
            if (entry.token == _latestLive) onIcyTitle?.call(title);
          },
        );
  int? _latestLive;
  final _transcoded = Set<AudioSource>.identity();

  /// The [RemoteSourceMapper]. Throws for what the proxy cannot serve.
  RemoteMedia map(AudioSource source) {
    final base = proxyRemoteSourceMapper(source);
    // A station is never MP3-swapped.
    if (base.live) return base;
    final tag = source is IndexedAudioSource ? source.tag : null;
    final extras = tag is MediaItem ? tag.extras : null;
    final transcode =
        (alwaysTranscodeMp3 && base.mime != _mp3) ||
        matchFormat(sink, base.mime).transcode ||
        (sonos != null &&
            sonosNeedsMp3(
              mime: base.mime,
              format: extras?['resolvedFormat'] as String?,
              sampleRate: (extras?['resolvedSampleRate'] as num?)?.toInt(),
              s1: sonos!.s1,
            )) ||
        (cast &&
            castNeedsMp3(
              mime: base.mime,
              format: extras?['resolvedFormat'] as String?,
              sampleRate: (extras?['resolvedSampleRate'] as num?)?.toInt(),
              bitRate: (extras?['resolvedBitRate'] as num?)?.toInt(),
            ));
    if (!transcode) return base;
    _transcoded.add(source);
    return RemoteMedia(
      url: base.url,
      mime: _mp3,
      duration: base.duration,
      ranged: false,
      live: base.live,
    );
  }

  /// What both transports call instead of `session.unregister`: also lets go
  /// of the rendered file served under [url] (one hold per presentation, so a
  /// loop-one file's two URLs release it after both). Never awaits.
  void unregister(Uri url) {
    _lan?.unregister(url);
    final file = _files.remove(url);
    if (file != null) _release(file);
  }

  void _release(File file) => unawaited(
    renderCache!
        .release(file)
        .catchError(
          (Object e) => AppLogger.warning('Render release failed: $e'),
        ),
  );

  /// A rendered entry whose file is still live and on disk; any other
  /// outcome (file gone, not held, the presenter throws) is the passthrough
  /// entry, as without rendering, except a head-trimmed one (T): the full file
  /// would play the head the previous tail already served twice, so that
  /// failure reaches the deck, which keeps the full next. Never waits for a
  /// render.
  Future<UpnpPresentation> _presentRendered(
    RemoteEntry entry,
    File file,
  ) async {
    final cache = renderCache;
    if (cache != null &&
        _present != null &&
        directUrl == null &&
        // ignore: avoid_slow_async_io, once per presentation, off the UI path.
        await file.exists() &&
        cache.hold(file)) {
      try {
        final presented = await _present(entry);
        _files[presented.url] = file;
        return presented;
      } on Object catch (e) {
        AppLogger.warning('Rendered presentation failed: $e');
        _release(file);
        if (entry.media.headTrim != null) rethrow;
      }
    } else {
      AppLogger.warning('Rendered file unavailable, passthrough');
      if (entry.media.headTrim != null) {
        throw StateError('Trimmed rendered entry cannot be presented');
      }
    }
    final media = map(entry.source);
    final p = await present(
      RemoteEntry(token: entry.token, source: entry.source, media: media),
    );
    return (
      url: p.url,
      didl: p.didl,
      art: p.art,
      meta: p.meta,
      served: p.served ?? media,
    );
  }

  /// The [UpnpPresenter].
  Future<UpnpPresentation> present(RemoteEntry entry) {
    final source = entry.source;
    final direct = directUrl;
    final rendered = entry.media.renderedFile;
    if (rendered != null) {
      return _presentRendered(entry, rendered);
    }
    if (entry.media.live) {
      if (direct != null) {
        return Future.error(const StationNotCastable('direct mode'));
      }
      if (sonos != null) return _presentStation(entry);
      _latestLive = entry.token;
      return _present!(entry);
    }
    if (direct != null) {
      return _presentDirect(entry, direct);
    }
    final present = _present!;
    if (!_transcoded.contains(source)) return present(entry);
    final tag = source is IndexedAudioSource ? source.tag : null;
    final item = tag is MediaItem ? tag : null;
    final url = item == null ? null : _forSonos(mp3Url(item));
    if (item == null || url == null) {
      throw UnsupportedError('No MP3 transcode for this source');
    }
    final mp3Item = item.copyWith(
      extras: {...?item.extras, 'resolvedFormat': 'mp3'},
    );
    return present(
      RemoteEntry(
        token: entry.token,
        source: AudioSource.uri(url, tag: mp3Item),
        media: RemoteMedia(
          url: entry.media.url,
          mime: _mp3,
          duration: entry.media.duration,
          ranged: false,
          live: entry.media.live,
        ),
      ),
    );
  }
}

/// Whether a Sonos room needs a song as MP3: Opus never plays; any song above
/// 48 kHz is converted; a lossless file only when its rate is known and 48 kHz
/// or lower (bit depth never reaches the mapper, so S2 trusts the rate, and a
/// rate of 0 or none is unknown). S1 takes lossless files only at 16 bit,
/// which cannot be known here: all of them are converted.
bool sonosNeedsMp3({
  required String mime,
  String? format,
  int? sampleRate,
  required bool s1,
}) {
  final f = (format ?? mime.split('/').last).trim().toLowerCase().replaceFirst(
    'x-',
    '',
  );
  if (f == 'opus' || mime.toLowerCase().contains('opus')) return true;
  final rate = sampleRate != null && sampleRate > 0 ? sampleRate : null;
  if (rate != null && rate > 48000) return true;
  if (!isLosslessPlaybackFormat(f)) return false;
  return s1 || rate == null;
}

/// What a Cast receiver decodes, as the sink list `matchFormat` reads (a
/// receiver has no ConnectionManager): anything else is served as MP3.
// ponytail: `final`, not `const`: ProtocolInfo has no const constructor.
final castSinkProtocols = [
  for (final m in ['flac', 'ogg', 'mpeg', 'mp4', 'aac', 'wav'])
    ProtocolInfo.fromString('http-get:*:audio/$m:*'),
];

/// Whether a Google Cast receiver needs a song as MP3: Opus, Vorbis, ALAC and
/// anything above 96 kHz. Other unknown formats are caught by `matchFormat`
/// against the Cast sink list.
// ponytail: bit depth never reaches the mapper, so > 24-bit cannot be seen
// (as in sonosNeedsMp3); Subsonic reports ALAC as m4a, so an m4a above
// 400 kbps (AAC tops out near 320) counts as ALAC, G6 confirms.
bool castNeedsMp3({
  required String mime,
  String? format,
  int? sampleRate,
  int? bitRate,
}) {
  final f = (format ?? mime.split('/').last).trim().toLowerCase().replaceFirst(
    'x-',
    '',
  );
  final m = mime.toLowerCase();
  if (f == 'opus' || f == 'ogg' || f == 'vorbis' || m.contains('opus')) {
    return true;
  }
  if (m.contains('ogg') || m.contains('vorbis')) return true;
  if (f == 'alac') return true;
  if ((f == 'm4a' || f == 'mp4') && (bitRate ?? 0) > 400) return true;
  return (sampleRate ?? 0) > 96000;
}

/// The direct presentation: the server URL of the song with an occurrence
/// parameter, so a song queued twice is two URLs (the renderer only reports
/// URIs).
extension on UpnpSourceBridge {
  /// A Sonos transcode URL asks Navidrome for an estimated `Content-Length`
  /// (Sonos refuses a chunked body) at the 320 kbit/s cap. Only transcodes are
  /// passed in; other renderers keep the chunked answer.
  Uri? _forSonos(Uri? u) => sonos == null || u == null
      ? u
      : u.replace(
          queryParameters: {
            ...u.queryParameters,
            'estimateContentLength': 'true',
            'maxBitRate': '320',
          },
        );

  /// A Sonos station: the relay URL from the proxy first (it probes the real
  /// type), then the broadcast DIDL, which throws for anything but MP3 and
  /// AAC; a refused station's relay is unregistered.
  Future<UpnpPresentation> _presentStation(RemoteEntry entry) async {
    final source = entry.source;
    final tag = source is IndexedAudioSource ? source.tag : null;
    _latestLive = entry.token;
    final presented = await _present!(entry);
    // The broadcast DIDL has no protocolInfo, so no DLNA headers either.
    _lan?.setDlnaFeatures(presented.url, null);
    try {
      return (
        url: presented.url,
        didl: buildBroadcastDidl(
          title: tag is MediaItem ? tag.title : '',
          mime: presented.served?.mime ?? entry.media.mime,
        ),
        art: null,
        meta: null,
        served: null,
      );
    } on StationNotCastable {
      _lan?.unregister(presented.url);
      rethrow;
    }
  }

  Future<UpnpPresentation> _presentDirect(
    RemoteEntry entry,
    Uri? Function(MediaItem item, {required bool mp3}) direct,
  ) async {
    final source = entry.source;
    final tag = source is IndexedAudioSource ? source.tag : null;
    final item = tag is MediaItem ? tag : null;
    final transcoded = _transcoded.contains(source);
    final plain = item == null ? null : direct(item, mp3: transcoded);
    final base = transcoded ? _forSonos(plain) : plain;
    final art = item == null ? null : directArt?.call(item);
    if (item == null || base == null) {
      throw UnsupportedError('No direct URL for this source');
    }
    final meta = await resolveTrackMeta(trackMeta, item);
    final url = base.replace(
      queryParameters: {
        ...base.queryParameters,
        'navisOccurrence': '${entry.token}',
      },
    );
    return (
      url: url,
      art: art,
      meta: meta,
      served: null,
      didl: buildTrackDidl(
        id: item.id,
        uri: url.toString(),
        title: item.title,
        artist: item.artist,
        album: item.album ?? '',
        duration: entry.media.duration ?? item.duration ?? Duration.zero,
        artUri: art?.toString(),
        format: matchFormat(sink, entry.media.mime),
        ranged: entry.media.ranged,
        plainProtocolInfo: plainProtocolInfo,
        meta: meta,
      ),
    );
  }
}

/// The real UPnP/DLNA [CastController] (proxy mode; phase 2 adds direct mode,
/// sign-out and resume). One session at a time: discovery, a LAN media
/// session, one [RemoteTransport] and a remote deck on the handler. Nothing
/// touches the network before [startDiscovery] or [connect].
///
/// Hand-back (`_handBack`) is the only way a session ends: the deck goes back
/// to this device, then the controller alone stops the renderer (1 s cap,
/// never after another sender's takeover) and disposes the transport without
/// waiting (its GENA stop can take seconds).
class UpnpCastController implements CastController {
  new({
    required this._discovery,
    this._castDiscovery,
    required this._store,
    required this._host,
    required this._openRenderer,
    required this._switchOutput,
    required this._mp3Url,
    required this._reacquireLocks,
    required this._releaseLocks,
    this._radioMode,
    this._radioNow,
    this._radioNowPlaying,
    this._radioArt,
    this._direct,
    this._artFile,
    this._trackMeta,
    this._onActive,
    this._sonosIo,
    this._sonosPoll = const Duration(seconds: 5),
    this._makeRender,
    this._renderOs = _osRenders,
    this._renderDeadline = const Duration(seconds: 8),
    this._isIOS = false,
    this._transportFactory = UpnpTransport.new,
    this._now = DateTime.now,
    this._castReceiverAppId = AppConstants.castReceiverAppId,
    this._stopCap = const Duration(seconds: 1),
    this._settleCap = const Duration(seconds: 2),
    this._groupSettle = const Duration(milliseconds: 400),
    this._handOverCap = const Duration(seconds: 4),
    this._relockEvery = const Duration(minutes: 5),
  }) {
    _notices.stream.listen((n) {
      debugNotices.add(switch (n) {
        HandedBackAfterFailure() => 'HandedBackAfterFailure',
        ApiKeyNeeded() => 'ApiKeyNeeded',
        FirstDirectTokenCast() => 'FirstDirectTokenCast',
        SonosUpnpDisabled() => 'SonosUpnpDisabled',
        SonosDirectTokenRefused() => 'SonosDirectTokenRefused',
        DirectTokenRefused() => 'DirectTokenRefused',
        CastKeepAppOpen() => 'CastKeepAppOpen',
        FirstCastKeyDirect() => 'FirstCastKeyDirect',
      });
      if (debugNotices.length > 50) debugNotices.removeAt(0);
    });
  }

  final UpnpDiscovery _discovery;

  /// Google Cast discovery, merged into the device list beside UPnP; null
  /// (tests, no Cast) lists UPnP devices only.
  final CastDiscovery? _castDiscovery;
  final _random = Random.secure();

  /// The live Cast receiver session (a Cast connect); released by `_release`,
  /// stopped and disposed by the hand-back.
  CastReceiverSession? _castSession;

  /// The dedicated key minted for the live Cast session (null: proxy, or the
  /// stored key); revoked by the hand-back.
  CastSessionKey? _castKey;
  final CastDeviceSettingsStore _store;

  /// Builds the session's [RenderCache] (a proxy session only); null: this
  /// build never renders. [_renderOs] says whether this OS may (macOS stays
  /// off until its probe passes).
  final Future<RenderCache> Function()? _makeRender;
  final bool Function() _renderOs;

  /// How long a deck waits for a render before it plays the track untouched.
  final Duration _renderDeadline;
  final CastMediaServerHost _host;
  final Future<RendererClient> Function(Uri location) _openRenderer;
  final SwitchOutput _switchOutput;
  final Uri? Function(MediaItem item) _mp3Url;
  final void Function() _reacquireLocks;
  final void Function() _releaseLocks;
  final Stream<bool> Function()? _radioMode;

  /// Whether a station is the current source right now (the stream above
  /// does not replay).
  final bool Function()? _radioNow;

  /// The handler's merged now-playing item (the current one first, then each
  /// change) and its policy-checked art file, for the Navis Cast receiver.
  final Stream<MediaItem?> Function()? _radioNowPlaying;
  final Future<File?> Function(MediaItem item)? _radioArt;
  final CastDirectAccess? _direct;
  final Future<File?> Function(MediaItem item)? _artFile;
  final Future<TrackMeta?> Function(MediaItem item)? _trackMeta;
  final void Function()? _onActive;
  final bool _isIOS;
  final UpnpTransportFactory _transportFactory;
  final DateTime Function() _now;

  /// The Navis Cast receiver's app id (empty: the Default Media Receiver).
  final String _castReceiverAppId;
  final Duration _stopCap;
  final Duration _settleCap;

  /// Between the topology reads that wait for a group operation to show.
  final Duration _groupSettle;

  /// Bounds a coordinator leave's hand-over (see [SonosRendererClient]).
  final Duration _handOverCap;
  final Duration _relockEvery;

  /// Description and topology reads of a Sonos connect (null: Sonos rooms
  /// cannot be connected to, as before Sonos support).
  final SsdpIo? _sonosIo;

  /// How often a session re-reads what others can change: a Sonos group its
  /// household topology and volumes, any other renderer its volume.
  final Duration _sonosPoll;

  final _sessions = StreamController<CastSessionState>.broadcast(sync: true);
  final _notices = StreamController<CastNotice>.broadcast(sync: true);
  var _session = const CastSessionState.idle();
  // Bumped by every connect and hand-back: an attempt that finds it moved was
  // overtaken and leaves the state alone.
  var _gen = 0;
  // Rows (by `rowKey`) whose Cast leg failed, until when UPnP goes first.
  // ponytail: in memory only; persist if logs show repeat waits.
  final _preferAlt = <String, DateTime>{};
  static const _preferAltFor = Duration(minutes: 10);
  static const _radioArtCap = Duration(seconds: 3);
  // Devices (by id) whose Navis receiver failed to launch, until when the
  // Default Media Receiver is launched directly (BE-28): forever for a refused
  // launch, [_receiverRetryAfter] for a page that never got ready.
  // ponytail: in memory only (one app run).
  final _skipNavisReceiver = <String, DateTime>{};
  static const _receiverRetryAfter = Duration(minutes: 30);
  static final _forever = DateTime.utc(9999);
  var _disposed = false;
  var _wantsDiscovery = false;
  var _pausedByDetach = false;

  RemoteTransport? _transport;
  // The Sonos client of this session, null for any other renderer.
  SonosRendererClient? _sonos;
  // The speaker-state work still in flight (a prepare's tail, a restore):
  // never capped, so the next Sonos connect's prepare cannot read a speaker
  // that is half restored.
  Future<void>? _sonosSettling;
  // The Sonos session's topology poll: its link, timer, tick in flight and a
  // tick owed after a volume write landed while one was running.
  _SonosLink? _link;
  Timer? _sonosTimer;
  Timer? _writePoll;
  Future<void>? _pollFlight;
  var _pollAgain = false;
  // Bumped before and after every volume write: a poll that read across one
  // keeps the session's volumes.
  var _volumeWrites = 0;
  // Asks the renderer for its level, null when it did not answer. Null without
  // a volume control.
  Future<double?> Function()? _volumeReader;
  Timer? _volumePoll;
  // What `castVolumeBase` goes by: the last level the renderer took, and its
  // newest report.
  ({double level, DateTime at})? _written;
  double? _heard;
  // Bumped before and after every group operation's SOAP: a poll that read
  // across one is dropped (its topology predates the change).
  var _groupWrites = 0;
  // Join and leave run one at a time.
  Future<void> _groupOps = Future<void>.value();
  final _tokenNoticed = <String>{};
  StreamSubscription<RemoteTransportEvent>? _eventSub;
  // The Cast receiver session's events (volume only; lifecycle comes from the
  // transport).
  StreamSubscription<CastSessionEvent>? _castEventSub;
  // Receiver STOP chains still running, by device id (see `_connectCast`).
  final _stopping = <String, Future<void>>{};
  StreamSubscription<bool>? _radioSub;
  StreamSubscription<MediaItem?>? _nowPlayingSub;

  /// Bumped by each station item and by the release: an art fetch of an older
  /// one (or of a ended session) sends nothing.
  var _nowPlayingGen = 0;
  StreamSubscription<PlaybackEvent>? _trackSub;
  RemoteNavisPlayer? _deck;

  /// The live session's render cache and device (D10); closed by the
  /// hand-back before the media server session goes.
  RenderCache? _render;
  String? _renderDevice;

  /// Passthrough retry tokens awaiting their renderer's first PLAYING, and
  /// how many were confirmed this session (3 = the device rejects WAVs).
  final _retryTokens = <int>{};
  var _confirmedRefusals = 0;

  /// The device rejects rendered files: a deck the handler rebuilds gets no
  /// cache, so it never renders either.
  var _renderStopped = false;
  // Station titles of this session's relay; closed with it so a late title
  // never reaches the next one.
  StreamController<String>? _icy;
  var _deviceSeek = true;
  var _station = false;
  // Runs while the locks are held; [_unlockTimer] ends it for a paused cast.
  Timer? _relockTimer;
  Timer? _unlockTimer;
  static const _unlockAfter = Duration(minutes: 12);
  var _rendererPlays = false;
  // The renderer moved on by itself: its state goes with it.
  var _ownAdvance = false;
  CastMediaSession? _hostSession;
  var _switchAttempted = false;
  // The first terminal event while connecting (the connect then fails).
  RemoteTransportEvent? _lostEvent;
  // Position of the current track as the renderer last reported it, zero
  // right after an advance, null before anything is known.
  Duration? _reported;
  // The hand-back in flight: a connect or a second hand-back waits for it.
  Future<void>? _handingBack;
  // Its receiver STOP, sent once however often this is called. Null without a
  // receiver to stop (none, or a takeover).
  Future<void> Function()? _stopReceiverNow;

  /// Clone diagnostics only (`POST /v1/cast/connect`): the address the media
  /// server advertises to the renderer, as in `/v1/cast/proxy/session`.
  InternetAddress? debugAdvertiseHost;

  /// Transport counters and the media server's peer drops; null when not
  /// casting (read by `GET /v1/cast/state`).
  Map<String, Object?>? get diagnostics {
    final t = _transport;
    if (t is CastTransport) {
      return {
        'advances': t.advances,
        'loads': t.loads,
        'queueFallback': t.queueFallback,
        'wrongPeerDrops': _hostSession?.stats.wrongPeerDrops ?? 0,
      };
    }
    if (t is! UpnpTransport) return null;
    return {
      'advances': t.advances,
      'watchdogRecoveries': t.watchdogRecoveries,
      'polls': t.polls,
      'notifies': t.notifies,
      'wrongPeerDrops': _hostSession?.stats.wrongPeerDrops ?? 0,
      'setNextSupported': t.setNextSupported,
      'coordinatorChanges': _sonos?.coordinatorChanges ?? 0,
      'topologyPolls': _link?.topologyPolls ?? 0,
    };
  }

  /// Clone diagnostics only (`GET /v1/cast/state`): the names of the notices
  /// emitted, oldest first, the last 50.
  final debugNotices = <String>[];

  /// Clone diagnostics only. False when not casting over UPnP.
  bool debugDropNotify({required bool enabled}) {
    final t = _transport;
    if (t is! UpnpTransport) return false;
    return t.dropNotifies(enabled: enabled);
  }

  /// Clone diagnostics only: see [UpnpTransport.revokeCurrent].
  bool debugRevokeCurrent() {
    final t = _transport;
    return t is UpnpTransport && t.revokeCurrent();
  }

  @override
  CastSessionState get session => _session;
  @override
  Stream<CastSessionState> get sessionChanges => _sessions.stream;
  @override
  CastDiscoveryState get discovery {
    final upnp = _discovery.state;
    final cast = _castDiscovery?.state;
    if (cast == null) return upnp;
    return CastDiscoveryState(
      devices: mergeDualDevices(
        upnp.devices,
        cast.devices,
        _locationOf,
        _castDiscovery!.isGroup,
      ),
      scanning: upnp.scanning || cast.scanning,
      block: upnp.block, // a Cast failure is never a block
    );
  }

  /// A device's location from either discovery.
  Uri? _locationOf(String id) =>
      _discovery.locationOf(id) ?? _castDiscovery?.locationOf(id);

  /// Every discovered entry per protocol, before the dual rows are merged.
  List<CastDevice> get _rawDevices => [
    ..._discovery.state.devices,
    ...?_castDiscovery?.state.devices,
  ];

  /// Test seam: whether discovery accepts loopback Sonos topology members.
  @visibleForTesting
  bool get debugAllowsLoopbackSonos => _discovery.allowLoopbackSonos;

  /// Test seam: the provider's direct-access closures, to reach the real key
  /// controller and settings DAO behind them.
  @visibleForTesting
  CastDirectAccess? get debugDirect => _direct;

  /// Test seam: the live session's transport.
  @visibleForTesting
  RemoteTransport? get debugTransport => _transport;

  /// Test seam: publishes [state] as the session without a renderer.
  @visibleForTesting
  void debugEmit(CastSessionState state) => _emit(state);
  @override
  Stream<CastDiscoveryState> get discoveryChanges {
    final cast = _castDiscovery;
    if (cast == null) return _discovery.changes;
    return Rx.merge([_discovery.changes, cast.changes]).map((_) => discovery);
  }

  @override
  Stream<CastNotice> get notices => _notices.stream;

  /// When the session entered connecting and casting (the failure logs say how
  /// long each phase lasted).
  DateTime? _connectingAt;
  DateTime? _castingAt;

  void _emit(CastSessionState state) {
    if (state.status != _session.status) {
      if (state.status == CastStatus.connecting) _connectingAt = _now();
      if (state.status == CastStatus.casting) _castingAt = _now();
    }
    _session = state;
    if (!_sessions.isClosed) _sessions.add(state);
  }

  // ---- discovery ----------------------------------------------------------

  var _activated = false;

  /// The first use (discovery or connect) asks the owner to start listening
  /// to the app lifecycle: building the controller needs no binding.
  void _activate() {
    if (_activated) return;
    _activated = true;
    _onActive?.call();
    // Never while a connect or a session holds a minted key: the sweep would
    // delete that live key. A connect sweeps itself, before its own mint.
    if (_castKey == null && _session.status == CastStatus.idle) {
      unawaited(_sweepOnce());
    }
  }

  /// The account the last successful sweep ran for.
  String? _sweptFor;

  /// In-flight sweeps by account: one account's run is never reused for
  /// another, whose own sweep must finish before its first mint.
  final _sweeping = <String?, Future<void>>{};

  /// Deletes the session keys an earlier run left, once per account and run:
  /// the key side has no live-key exclusion, so it must finish before the
  /// first mint. A sweep that could not run (signed out) is retried by the
  /// next caller. Never throws.
  Future<void> _sweepOnce() {
    final sweep = _direct?.sweepCastKeys;
    final scope = _direct?.serverId();
    if (sweep == null || (scope != null && scope == _sweptFor)) {
      return Future.value();
    }
    return _sweeping[scope] ??= () async {
      try {
        // Marked only when it ran for a signed-in account.
        if (await Future.sync(sweep) && scope != null) _sweptFor = scope;
      } on Object catch (e) {
        AppLogger.warning('Cast key sweep failed: ${e.runtimeType}');
      } finally {
        unawaited(_sweeping.remove(scope));
      }
    }();
  }

  /// Revokes [key] without waiting, errors logged (never the key).
  void _revokeCastKey(CastSessionKey? key) {
    final revoke = _direct?.revokeCastKey;
    if (key == null || revoke == null) return;
    unawaited(
      Future.sync(() => revoke(key)).catchError((Object e) {
        AppLogger.warning('Cast key revoke failed: ${e.runtimeType}');
      }),
    );
  }

  @override
  Future<void> startDiscovery() {
    _activate();
    _wantsDiscovery = true;
    _pausedByDetach = false;
    _castCall((c) => c.start());
    return _discovery.start();
  }

  @override
  Future<void> stopDiscovery() {
    _wantsDiscovery = false;
    _pausedByDetach = false;
    _castCall((c) => c.stop());
    return _discovery.stop();
  }

  /// Runs [call] on Cast discovery unawaited with errors logged: a Cast
  /// failure never blocks or delays UPnP.
  void _castCall(Future<void> Function(CastDiscovery) call) {
    final cast = _castDiscovery;
    if (cast == null) return;
    unawaited(
      Future<void>.sync(
        () => call(cast),
      ).catchError((Object e) => AppLogger.debug('Cast discovery failed: $e')),
    );
  }

  /// `MainActivity.cleanUpFlutterEngine` releases the multicast lock when the
  /// activity detaches: scanning stops with it and resumes with the picker.
  void onLifecycle(AppLifecycleState state) {
    if (_disposed) return;
    // Backgrounded (iOS suspends the app): nothing is done, the renderer
    // plays on; coming back reconciles from one poll.
    if (state == AppLifecycleState.resumed &&
        _session.status == CastStatus.casting) {
      unawaited(
        _transport?.resume().catchError(
          (Object e) => AppLogger.debug('Cast resume failed: $e'),
        ),
      );
      if (_castSession == null) unawaited(_refreshVolume());
    }
    if (state == AppLifecycleState.detached) {
      if (_wantsDiscovery && !_pausedByDetach) {
        _pausedByDetach = true;
        unawaited(_discovery.stop());
        _castCall((c) => c.stop());
      }
    } else if (state == AppLifecycleState.resumed && _pausedByDetach) {
      _pausedByDetach = false;
      if (_wantsDiscovery) {
        unawaited(_discovery.start());
        _castCall((c) => c.start());
      }
    }
  }

  @override
  Future<ManualDeviceResult> addManualDevice(String address) async {
    final before = {for (final d in _rawDevices) d.id};
    // Both probes run at once and both are awaited (each is capped at 3 s).
    // UPnP wins unless it only failed to find a renderer, then a Cast
    // receiver answering is `ok`; a Cast port that answered on TCP but is
    // not a receiver reads `notARenderer`.
    final cast = _castDiscovery?.probe(address);
    final upnp = await _discovery.addManual(address);
    final castResult = cast == null ? null : await cast;
    final decisive = const {
      ManualDeviceResult.ok,
      ManualDeviceResult.invalidAddress,
      ManualDeviceResult.notLocal,
      ManualDeviceResult.upnpDisabled,
    }.contains(upnp);
    final ManualDeviceResult result;
    if (decisive) {
      result = upnp;
    } else if (castResult == ManualDeviceResult.ok) {
      result = ManualDeviceResult.ok;
    } else if (upnp == ManualDeviceResult.unreachable &&
        castResult == ManualDeviceResult.notARenderer) {
      // The host answered on TCP but is not Cast: more specific than UPnP's
      // silent unicast search.
      result = ManualDeviceResult.notARenderer;
    } else {
      result = upnp;
    }
    if (result == ManualDeviceResult.ok) {
      // A receiver answering both on one host shows as one merged row; both
      // entries are kept and remembered.
      final added = _rawDevices.where((d) => !before.contains(d.id));
      for (final d in added.toList()) {
        await _store.remember(d, location: _locationOf(d.id)?.toString());
      }
    }
    return result;
  }

  // ---- connect ------------------------------------------------------------

  @override
  Future<void> connect(String requestedId) async {
    // One connect only: a later UI connect advertises the routed address.
    final advertiseHost = debugAdvertiseHost;
    debugAdvertiseHost = null;
    _activate();
    final found = _rawDevices.where((d) => d.id == requestedId).firstOrNull;
    final foundAt = _locationOf(requestedId);
    if (found == null || foundAt == null) {
      throw StateError('Unknown cast device $requestedId');
    }
    // The same TV through the other protocol (BE-26), captured now so a row
    // splitting mid-attempt cannot strand it.
    final row = discovery.devices
        .where((d) => d.matches(requestedId))
        .firstOrNull;
    final otherId = row == null
        ? null
        : (row.id == requestedId ? row.alt?.id : row.id);
    var other = _rawDevices.where((d) => d.id == otherId).firstOrNull;
    var otherAt = otherId == null ? null : _locationOf(otherId);
    if (otherAt == null) other = null;
    final rowKey = row?.rowKey;
    // Only the Cast entry falls back, and only to UPnP: an explicit UPnP id
    // is a request for UPnP. A Cast attempt failed recently: UPnP goes first
    // and nothing falls back (the Cast side is tried again after the note).
    var canFallBack =
        other != null &&
        found.kind == CastDeviceKind.cast &&
        other.kind == CastDeviceKind.upnp;
    var usedNote = false;
    var first = found;
    var firstAt = foundAt;
    if (canFallBack &&
        rowKey != null &&
        (_preferAlt[rowKey]?.isAfter(_now()) ?? false)) {
      first = other;
      firstAt = otherAt!;
      other = found;
      otherAt = foundAt;
      canFallBack = false;
      usedNote = true;
    }
    // The row's name stays on the session and any notice whichever entry
    // is live; id and kind stay the live entry's.
    final rowName = row?.name;
    var device = first.withAlt(other, name: rowName);
    var location = firstAt;
    var deviceId = first.id;
    final isSonos = device.kind == CastDeviceKind.sonos;
    int? castLegMs;
    // Set when the Cast leg fails; kept only once the UPnP leg is casting.
    String? noteKey;
    if (_session.status != CastStatus.idle) {
      await _handBack(notify: false, play: false);
    }
    final gen = ++_gen;
    _lostEvent = null;
    _emit(
      CastSessionState(
        status: CastStatus.connecting,
        device: device,
        capabilities: const CastCapabilities.none(),
        volume: 1,
        volumeStep: 5,
        streamMode: CastStreamMode.proxy,
        queueOnReceiver: false,
      ),
    );
    bool overtaken() => gen != _gen || _disposed;
    try {
      var settings = await _store.read(deviceId);
      if (overtaken()) return;
      if (device.kind == CastDeviceKind.cast) {
        try {
          await _connectCast(
            device,
            location,
            settings,
            advertiseHost,
            overtaken,
          );
          return;
        } on _CastUnreachable catch (e) {
          if (!canFallBack || overtaken()) rethrow;
          // Silent fallback inside this one attempt: same `gen`, the status
          // never leaves connecting and no notice is raised.
          castLegMs = _connectingMs();
          AppLogger.warning(
            'Cast connect to cast "${device.name}" failed after $castLegMs '
            'ms, trying UPnP: ${e.cause}',
          );
          final castEntry = device.withAlt(null);
          final upnpEntry = other!;
          noteKey = rowKey;
          await _releaseAttempt(overtaken);
          if (overtaken()) return;
          // Each protocol's old receiver STOP chain is recorded under its own
          // id: wait for both.
          for (final id in [castEntry.id, upnpEntry.id]) {
            await _stopping[id]?.timeout(_stoppingWaitCap, onTimeout: () {});
            if (overtaken()) return;
          }
          device = upnpEntry.withAlt(castEntry, name: rowName);
          location = otherAt!;
          deviceId = upnpEntry.id;
          canFallBack = false;
          _emit(
            CastSessionState(
              status: CastStatus.connecting,
              device: device,
              capabilities: const CastCapabilities.none(),
              volume: 1,
              volumeStep: 5,
              streamMode: CastStreamMode.proxy,
              queueOnReceiver: false,
            ),
          );
          settings = await _store.read(deviceId);
          if (overtaken()) return;
        }
      }
      var streamMode = settings.streamMode;
      if (isSonos && streamMode == CastStreamMode.directToken) {
        // Sonos logs the URLs it plays: never with the account token.
        if (_isIOS) {
          _notices.add(SonosDirectTokenRefused(device.name));
          throw const _DirectAborted(noticed: true);
        }
        if (_tokenNoticed.add(deviceId)) {
          _notices.add(SonosDirectTokenRefused(device.name));
        }
        streamMode = CastStreamMode.proxy;
      }
      // The old Stop and its settle (see `_doHandBack`): this renderer only.
      await _stopping[deviceId]?.timeout(_stoppingWaitCap, onTimeout: () {});
      if (overtaken()) return;
      final _SonosLink? link;
      final RendererClient client;
      if (isSonos) {
        link = await _openSonos(device, location, overtaken);
        if (link == null) return;
        client = link.client;
      } else {
        link = null;
        client = await _openRenderer(location);
        if (overtaken()) return;
      }
      final hostAt = link?.coordinatorAt ?? location;
      var sink = const <ProtocolInfo>[];
      try {
        sink = await client.sinkProtocols();
      } on RendererException catch (e) {
        AppLogger.debug('sink list unavailable: $e');
      }
      if (overtaken()) return;
      final direct = _direct;
      final resolved = await _resolveMode(streamMode, direct, overtaken);
      // An await always yields: re-check what the inline code never had to.
      if (resolved == null || overtaken()) return;
      final mode = resolved.mode;
      final apiKey = resolved.apiKey;
      final isDirect = mode != CastStreamMode.proxy;
      // Direct mode has no relay: a playing station stays local and the
      // cast is not started (nothing was switched yet).
      if (isDirect && (_radioNow?.call() ?? false)) {
        throw const StationNotCastable('direct mode');
      }
      final icy = _icy = StreamController<String>.broadcast();
      final opened = await _openHost(
        isDirect: isDirect,
        hostAt: hostAt,
        advertiseHost: advertiseHost,
        peers: link?.peers,
        overtaken: overtaken,
      );
      if (opened.overtaken || overtaken()) return;
      final hostSession = opened.session;
      final render = await _openRender(
        settings,
        hostSession,
        deviceId,
        overtaken,
        // An empty sink is a failed probe, which `matchFormat` reads as "no
        // WAV"; only a sink that was read and lacks WAV blocks the render.
        takesWav: sink.isEmpty || !matchFormat(sink, 'wav').transcode,
      );
      if (overtaken()) return;
      // Sonos is polled and takes plain protocolInfo whatever the user set.
      final flags = isSonos
          ? {...settings.enabledFlagIds, 'poll_only', 'plain_protocol_info'}
          : settings.enabledFlagIds;
      final eventUrl = client.eventSubUrl;
      GenaSubscriber? gena;
      if (hostSession != null &&
          eventUrl != null &&
          !flags.contains('poll_only')) {
        final registration = hostSession.registerGena();
        gena = GenaSubscriber(
          eventUrl: eventUrl,
          callbackUrl: registration.url,
          notifications: registration.events,
        );
      }
      final bridge = UpnpSourceBridge(
        session: hostSession,
        sink: sink,
        alwaysTranscodeMp3: flags.contains('always_transcode_mp3'),
        plainProtocolInfo: flags.contains('plain_protocol_info'),
        mp3Url: _mp3Url,
        directUrl: isDirect ? direct!.urlFor(apiKey) : null,
        directArt: isDirect ? direct!.artFor(apiKey) : null,
        onIcyTitle: (title) {
          if (!icy.isClosed) icy.add(title);
        },
        sonos: link == null ? null : (s1: link.coordinatorIsS1),
        artFile: _artFile,
        trackMeta: _trackMeta,
        renderCache: render,
      );
      final transport = _transportFactory(
        client: client,
        present: bridge.present,
        unregister: bridge.unregister,
        gena: gena,
        gapless: settings.gapless,
        supportsSetNext: settings.supportsSetNext,
        flags: flags,
        persistSupportsSetNext: ({required supported}) =>
            _persistSetNext(deviceId, supported),
        servedBytes: hostSession?.servedBytes,
      );
      _wire(transport, hostSession);
      final upnp = transport is UpnpTransport ? transport : null;
      upnp
        ?..onStall = _onXfadeStall
        ..onPacedStart = _onPacedStart
        ..onSetNextOff = _syncCapabilities
        ..onBakedManualAdvance = () => _xfadeManual = true;
      final sonos = _sonos = link?.client;
      if (sonos != null) {
        await _sonosSettling;
        if (overtaken()) return;
        await _settling(_prepareSonos(sonos, overtaken));
        if (overtaken()) return;
      }
      // No RenderingControl (or the no_volume flag): no volume capability.
      // An unread level (a TV waking up): none until a poll reads it.
      var read = flags.contains('no_volume')
          ? (control: false, level: null)
          : await _readVolume(client);
      if (overtaken()) return;
      if (read.control && read.level == null) {
        read = await _readVolume(client);
        if (overtaken()) return;
      }
      final volume = read.level;
      final members = link == null
          ? const <CastGroupMember>[]
          : await _sonosMembers(link, link.group);
      if (overtaken()) return;
      link?.noVolume = flags.contains('no_volume');
      final capabilities = CastCapabilities(
        seek: true,
        gapless: settings.gapless && settings.supportsSetNext != false,
        volume: volume != null,
      );
      final live = await _goLive(
        transport: transport,
        map: bridge.map,
        capabilities: capabilities,
        icyTitles: icy.stream,
        device: device,
        location: location,
        liveDevice: link?.deviceOf(device) ?? device,
        readSeek: () => _canSeek(client),
        volume: volume,
        volumeStep: settings.volumeStep,
        mode: mode,
        members: members,
        groups: link?.group != null,
        hasHost: hostSession != null,
        overtaken: overtaken,
        gaplessNow: upnp == null ? null : () => upnp.setNextSupported,
        readbackConfirmed: upnp == null
            ? null
            : () =>
                  !upnp.readbackWorks ||
                  upnp.confirmedRemaining > Duration.zero,
      );
      // A hand-back in the gap after the casting emit must not re-arm the poll.
      if (!live || overtaken()) return;
      if (noteKey != null) _preferAlt[noteKey] = _now().add(_preferAltFor);
      if (link != null && link.group != null) {
        _link = link;
        _sonosTimer = Timer.periodic(_sonosPoll, (_) => _pollSonos());
        _volumeReader = () => _sonosGroupVolume(link!);
      } else if (read.control) {
        _volumeReader = () async => (await _readVolume(client)).level;
        _volumePoll = Timer.periodic(_sonosPoll, (_) => _refreshVolume());
      }
      // Once ever, and only for a cast that is really up.
      try {
        if (mode == CastStreamMode.directToken &&
            await direct!.claimTokenNote() &&
            !_notices.isClosed) {
          _notices.add(const FirstDirectTokenCast());
        }
      } on Object catch (e) {
        AppLogger.warning('Cast token note claim failed: $e');
      }
    } on _DirectAborted catch (e) {
      if (overtaken()) return;
      // ApiKeyNeeded already told the user why; without an account it did not.
      await _handBack(notify: !e.noticed, play: false);
    } on CastSessionCancelled {
      // Another open or an outside close (account switch) ended the bind.
      if (overtaken()) return;
      await _handBack(notify: false, play: false);
    } on CastSignedOut {
      if (overtaken()) return;
      await _handBack(notify: false, play: false);
    } on Object catch (e) {
      if (overtaken()) return;
      final after = _connectingMs();
      if (usedNote && rowKey != null) _preferAlt.remove(rowKey);
      AppLogger.warning(
        'Cast connect to ${device.kind.name} "${device.name}" failed after '
        '$after ms${castLegMs == null ? '' : ' (cast leg $castLegMs ms, upnp leg ${after - castLegMs} ms)'}: $e',
      );
      // Another sender's takeover mid-connect is a silent hand-back like a
      // live one; any other loss (or failure) is a notice.
      final lost = e is _LostWhileConnecting ? e.event : null;
      await _handBack(
        notify: lost is! RemoteExternalTakeover,
        play: false,
        takeover: _isForeign(lost),
      );
    }
  }

  /// Opens the receiver session: the Navis receiver first when the build has
  /// its app id, else (or after it failed, silently) the Default Media
  /// Receiver. A refused launch, or an app that runs but never got ready,
  /// retries the Default Media Receiver and latches the device
  /// ([_skipNavisReceiver]); every other failure (an unreachable receiver, an
  /// overtaken open) is thrown as is and sets no latch. Each attempt's session
  /// goes into [_castSession] before its first await, so a hand-back during
  /// either disposes it.
  Future<CastReceiverSession> _openCastSession(
    CastDevice device,
    Uri location,
    CastDiscovery discovery,
    bool Function() overtaken,
  ) async {
    CastReceiverSession start({String? appId, String? namespace}) {
      final session = CastReceiverSession(
        dial: () => discovery.dial(location),
        appId: appId ?? CastReceiverChannel.defaultMediaReceiverAppId,
        requiredNamespace: namespace,
      );
      return _castSession = session;
    }

    final skipUntil = _skipNavisReceiver[device.id];
    // Trimmed: a stray \r or space from release.env must not count as set.
    // (Not in AppConstants: its const define is a constructor default.)
    final navisAppId = _castReceiverAppId.trim();
    if (navisAppId.isNotEmpty && !(skipUntil?.isAfter(_now()) ?? false)) {
      final cast = start(
        appId: navisAppId,
        namespace: CastReceiverChannel.navisNamespace,
      );
      final began = _now();
      try {
        await cast.open();
        AppLogger.info(
          'Cast "${device.name}": Navis receiver ready after '
          '${_now().difference(began).inMilliseconds} ms',
        );
        return cast;
      } on CastLaunchFailed catch (e) {
        if (overtaken()) rethrow;
        _skipNavisReceiver[device.id] = _forever;
        AppLogger.info(
          'Cast "${device.name}": Navis receiver refused (${e.reason}), '
          'using the Default Media Receiver',
        );
      } on CastLaunchTimeout catch (e) {
        // Never listed: the receiver is deaf, another app would not help.
        if (e.listedSessionId == null || overtaken()) rethrow;
        _skipNavisReceiver[device.id] = _now().add(_receiverRetryAfter);
        AppLogger.info(
          'Cast "${device.name}": Navis receiver not ready after '
          '${_now().difference(began).inMilliseconds} ms, using the Default '
          'Media Receiver',
        );
      }
    }
    final cast = start();
    await cast.open();
    return cast;
  }

  int _connectingMs() => _connectingAt == null
      ? 0
      : _now().difference(_connectingAt!).inMilliseconds;

  /// Tears down what a failed Cast leg built (relay host, session key, render
  /// cache, titles) without `_handBack`: no `_gen` bump, no idle, no notice,
  /// so the same attempt can go on over UPnP. Re-checks [overtaken] after
  /// every await: a newer connect owns the relay host by then.
  Future<void> _releaseAttempt(bool Function() overtaken) async {
    unawaited(_castEventSub?.cancel());
    _castEventSub = null;
    unawaited(_nowPlayingSub?.cancel());
    _nowPlayingSub = null;
    _nowPlayingGen++;
    unawaited(_castSession?.dispose());
    _castSession = null;
    _revokeCastKey(_castKey);
    _castKey = null;
    unawaited(_icy?.close());
    _icy = null;
    final render = _render;
    _render = _renderDevice = null;
    _lostEvent = null;
    await _closeRender(render);
    if (overtaken()) return;
    await _closeHost();
  }

  /// Google Cast, proxy mode: the relay host, a receiver session (launch or
  /// join the Default Media Receiver), a [CastTransport] on it, then the shared
  /// go-live. Every resource goes into a field right after an overtaken check
  /// with no await between, so the overtaking hand-back releases it.
  Future<void> _connectCast(
    CastDevice device,
    Uri location,
    CastDeviceSettings settings,
    InternetAddress? advertiseHost,
    bool Function() overtaken,
  ) async {
    final discovery =
        _castDiscovery ?? (throw StateError('Google Cast is not available'));
    // The old receiver's STOP (capped at 5 s by its chain) must not land on
    // the app this connect launches: the Default Media Receiver session id is
    // shared. Other devices never wait.
    await _stopping[device.id]?.timeout(_stoppingWaitCap, onTimeout: () {});
    if (overtaken()) return;
    final direct = _direct;
    final resolved = await _resolveMode(
      settings.streamMode,
      direct,
      overtaken,
      cast: true,
    );
    if (resolved == null) return;
    if (overtaken()) {
      _revokeCastKey(resolved.sessionKey);
      return;
    }
    // Owned from here: the hand-back (also an overtaking one) revokes it.
    _castKey = resolved.sessionKey;
    final mode = resolved.mode;
    final isDirect = mode != CastStreamMode.proxy;
    // Direct mode has no relay: a playing station stays local.
    if (isDirect && (_radioNow?.call() ?? false)) {
      throw const StationNotCastable('direct mode');
    }
    final icy = _icy = StreamController<String>.broadcast();
    // ponytail: a group's peers are a snapshot at connect, not refreshed.
    final peers = discovery.isGroup(device.id)
        ? {
            for (final d in discovery.state.devices)
              if (discovery.locationOf(d.id) case final l?)
                ?InternetAddress.tryParse(l.host),
          }
        : null;
    final opened = await _openHost(
      isDirect: isDirect,
      hostAt: location,
      advertiseHost: advertiseHost,
      peers: peers,
      overtaken: overtaken,
    );
    if (opened.overtaken || overtaken()) return;
    final hostSession = opened.session;
    final render = await _openRender(
      settings,
      hostSession,
      device.id,
      overtaken,
    );
    if (overtaken()) return;
    final apiKey = resolved.apiKey;
    final bridge = UpnpSourceBridge(
      session: hostSession,
      sink: castSinkProtocols,
      alwaysTranscodeMp3: false,
      plainProtocolInfo: false,
      mp3Url: _mp3Url,
      directUrl: isDirect ? direct!.urlFor(apiKey) : null,
      directArt: isDirect ? direct!.artFor(apiKey) : null,
      onIcyTitle: (title) {
        if (!icy.isClosed) icy.add(title);
      },
      artFile: _artFile,
      trackMeta: _trackMeta,
      cast: true,
      renderCache: render,
    );
    final CastReceiverSession cast;
    try {
      cast = await _openCastSession(device, location, discovery, overtaken);
    } on Object catch (e) {
      // Only an unreachable receiver may fall back to UPnP; the rest (a
      // refused launch, a cancelled open) end the attempt as before.
      if (e is SocketException ||
          e is HandshakeException ||
          e is TimeoutException ||
          e is CastLaunchTimeout ||
          e is CastRequestTimeout) {
        throw _CastUnreachable(e);
      }
      rethrow;
    }
    if (overtaken()) return;
    double? level() => switch (cast.volume) {
      final v? when v.controlType != 'fixed' => v.level,
      _ => null,
    };
    final volume = level();
    _castEventSub = cast.events.listen(_onCastEvent);
    final transport = CastTransport(
      session: cast,
      nonce: _castNonce(),
      present: bridge.present,
      unregister: bridge.unregister,
      supportsSetNext: settings.supportsSetNext,
      persistSupportsSetNext: ({required supported}) =>
          _persistSetNext(device.id, supported),
      onBakedGap: onCastGap,
      onBakedManualAdvance: () => _xfadeManual = true,
      onPerTrack: _syncCapabilities,
    );
    _xfadeGap = true;
    _wire(transport, hostSession);
    if (cast.runsNavisReceiver) _watchNowPlaying(transport, hostSession);
    // ponytail: `stepInterval` is ignored: the store returns 5 when no row
    // exists, so "no step stored" can't be seen. Speed is on: the transport
    // drops it silently when the receiver lacks PLAYBACK_RATE.
    final live = await _goLive(
      transport: transport,
      map: bridge.map,
      capabilities: CastCapabilities(
        seek: true,
        gapless: false,
        volume: volume != null,
        speed: true,
      ),
      icyTitles: icy.stream,
      device: device,
      location: location,
      liveDevice: device,
      readSeek: () async => true,
      volume: volume,
      volumeStep: settings.volumeStep,
      mode: mode,
      members: const [],
      groups: false,
      hasHost: hostSession != null,
      overtaken: overtaken,
      gaplessNow: () => transport.queuesGapless,
      readbackConfirmed: () => transport.nextConfirmed,
    );
    if (!live || overtaken()) return;
    // It pushes its level: asked for only after a write that failed.
    _volumeReader = () async {
      try {
        await cast.request(CastReceiverChannel.receiverNamespace, const {
          'type': 'GET_STATUS',
        });
        return level();
      } on Object {
        return null;
      }
    };
    // Only for a cast that is really up; exclusive by mode.
    if (mode == CastStreamMode.directApiKey) {
      try {
        if (await direct!.claimCastKeyNote?.call() == true &&
            !overtaken() &&
            !_notices.isClosed) {
          _notices.add(FirstCastKeyDirect(device.name));
        }
      } on Object catch (e) {
        AppLogger.warning('Cast key note claim failed: ${e.runtimeType}');
      }
    } else if (_isIOS) {
      _notices.add(CastKeepAppOpen(device.name));
    } else if (settings.streamMode != CastStreamMode.proxy &&
        _tokenNoticed.add(device.id)) {
      _notices.add(DirectTokenRefused(device.name, CastDeviceKind.cast));
    }
  }

  /// Feeds the Navis receiver the station's title, artist and art as the phone
  /// shows them. Art goes through the proxy (the TV loads it from the same LAN
  /// origin as the cover of a track), the previous one is unregistered, and a
  /// failed or slow art fetch sends the text without art.
  void _watchNowPlaying(CastTransport transport, CastMediaSession? host) {
    final source = _radioNowPlaying;
    if (source == null) return;
    String? artPath;
    Uri? artUrl;
    // [gen] is re-checked right after the fetch: a newer title, a released
    // attempt or the hand-back (closed host) must not register or unregister.
    Future<Uri?> serveArt(MediaItem item, int gen) async {
      final art = item.artUri;
      final fetch = _radioArt;
      if (host == null || fetch == null || art == null) return null;
      if (art.scheme != 'http' && art.scheme != 'https') return null;
      try {
        final file = await fetch(item).timeout(_radioArtCap);
        if (file == null || gen != _nowPlayingGen) return null;
        if (file.path != artPath) {
          if (artUrl case final old?) host.unregister(old);
          artUrl = host.registerArt(file);
          artPath = file.path;
        }
        return artUrl;
      } on Object catch (e) {
        AppLogger.debug('Cast radio art skipped: ${e.runtimeType}');
        return null;
      }
    }

    _nowPlayingSub = source().listen((item) async {
      final gen = ++_nowPlayingGen;
      if (item == null || !isRadioItem(item)) {
        transport.updateNowPlaying(null);
        return;
      }
      final art = await serveArt(item, gen);
      if (gen != _nowPlayingGen) return;
      transport.updateNowPlaying((
        id: item.id,
        title: item.title,
        artist: item.artist,
        art: art,
      ));
    });
  }

  /// 64 random bits per connect: tells our `customData` from another
  /// sender's media (`customData.s`).
  String _castNonce() => [
    for (var i = 0; i < 8; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  /// Makes [transport] and [hostSession] the live session's: its events drive
  /// the hand-back, the host ending hands back too.
  void _wire(RemoteTransport transport, CastMediaSession? hostSession) {
    _transport = transport;
    _hostSession = hostSession;
    _eventSub = transport.events.listen(_onTransportEvent);
    if (hostSession != null) {
      unawaited(
        hostSession.ended.then((end) => _onHostEnded(hostSession, end)),
      );
    }
  }

  /// The stream mode and API key for a cast, null when overtaken; also for
  /// `_connectCast`. A [cast] never sends the account token to the device:
  /// `directToken` is `directApiKey`, which mints a dedicated session key
  /// first (a rejected stored key then only falls back to the proxy, no
  /// notice). UPnP never has a session key.
  Future<({CastStreamMode mode, String? apiKey, CastSessionKey? sessionKey})?>
  _resolveMode(
    CastStreamMode streamMode,
    CastDirectAccess? direct,
    bool Function() overtaken, {
    bool cast = false,
  }) async {
    var mode = _isIOS && streamMode == CastStreamMode.proxy
        ? CastStreamMode.directApiKey
        : streamMode;
    if (cast && mode == CastStreamMode.directToken) {
      mode = CastStreamMode.directApiKey;
    }
    String? apiKey;
    if (direct == null) {
      mode = CastStreamMode.proxy;
    } else if (mode == CastStreamMode.directApiKey) {
      final mint = cast ? direct.mintCastKey : null;
      if (mint != null) {
        // The key side queues the sweep and the mint per server, so a mint
        // after the cap still runs behind the sweep and is never deleted by it.
        // The cap only bounds how long this connect waits for the sweep.
        await _sweepOnce().timeout(_settleCap, onTimeout: () {});
        if (overtaken()) return null;
        CastSessionKey? minted;
        try {
          minted = await mint();
        } on Object catch (e) {
          AppLogger.warning('Cast session key mint failed: ${e.runtimeType}');
        }
        if (overtaken()) {
          _revokeCastKey(minted);
          return null;
        }
        if (minted != null) {
          return (
            mode: CastStreamMode.directApiKey,
            apiKey: minted.key,
            sessionKey: minted,
          );
        }
      }
      final serverId = direct.serverId();
      final key = await direct.apiKey();
      if (overtaken()) return null;
      final check = key == null
          ? ApiKeyCheck.rejected
          : await direct.verifyKey(key);
      if (overtaken()) return null;
      if (check == ApiKeyCheck.rejected) {
        if (serverId != null) {
          if (key != null) direct.markRejected(serverId);
          if (!cast) _notices.add(ApiKeyNeeded(serverId));
        }
        // iOS has no proxy: the cast is abandoned, the notice says why.
        if (_isIOS && !cast) throw _DirectAborted(noticed: serverId != null);
        mode = CastStreamMode.proxy;
      } else {
        apiKey = key;
      }
    }
    return (mode: mode, apiKey: apiKey, sessionKey: null);
  }

  /// Opens the relay host of a proxied cast (no session when direct); also for
  /// `_connectCast`.
  Future<({CastMediaSession? session, bool overtaken})> _openHost({
    required bool isDirect,
    required Uri hostAt,
    required InternetAddress? advertiseHost,
    required Set<InternetAddress>? peers,
    required bool Function() overtaken,
  }) async {
    CastMediaSession? hostSession;
    if (!isDirect) {
      final address = InternetAddress.tryParse(hostAt.host);
      if (address == null) {
        throw StateError('Renderer host is not an address');
      }
      hostSession = await _host.open(
        renderer: address,
        rendererPort: hostAt.hasPort ? hostAt.port : 80,
        advertiseHost: advertiseHost,
      );
      if (overtaken()) {
        unawaited(hostSession.close());
        return (session: null, overtaken: true);
      }
      // Any verified room of the household may fetch (a handover moves the
      // coordinator without a request from us).
      if (peers != null) hostSession.setPeers(peers);
    }
    return (session: hostSession, overtaken: false);
  }

  /// Switches the output to the remote deck and publishes the casting state;
  /// false when overtaken. Also for `_connectCast`.
  Future<bool> _goLive({
    required RemoteTransport transport,
    required RemoteSourceMapper map,
    required CastCapabilities capabilities,
    required Stream<String> icyTitles,
    required CastDevice device,
    required Uri location,
    required CastDevice liveDevice,
    required Future<bool> Function() readSeek,
    required double? volume,
    required int volumeStep,
    required CastStreamMode mode,
    required List<CastGroupMember> members,
    required bool groups,
    required bool hasHost,
    required bool Function() overtaken,
    bool Function()? gaplessNow,
    bool Function()? readbackConfirmed,
  }) async {
    final hasVolume = volume != null;
    _switchAttempted = true;
    RemoteNavisPlayer? deck;
    await _switchOutput(() {
      // The handler calls this again on every player rebuild: the controller
      // follows the live deck, and a rebuilt one renders only while allowed.
      final built = deck = RemoteNavisPlayer(
        transport,
        map,
        capabilities: capabilities,
        icyTitles: icyTitles,
        render: _renderStopped ? null : _render,
        renderDeadline: _renderDeadline,
        onPassthroughRetry: _onPassthroughRetry,
        onUnplayable: () => _onTransportEvent(const RemoteFailed()),
        onBakedBoundary: _onBakedBoundary,
        gaplessNow: gaplessNow,
        readbackConfirmed: readbackConfirmed,
      );
      // A stored or tripped auto-off holds for every deck of the session.
      if (_xfadeBlocked) built.stopCrossfade();
      if (!overtaken()) _adoptDeck(built);
      return built;
    });
    if (overtaken()) return false;
    if (_lostEvent case final lost?) throw _LostWhileConnecting(lost);
    // A failed write must not end a cast that is already playing.
    try {
      await _store.remember(
        CastDevice(
          id: device.id,
          name: device.name,
          kind: device.kind,
          manual: device.manual,
          lastSeen: _now(),
        ),
        location: location.toString(),
      );
    } on Object catch (e) {
      AppLogger.warning('Cast remember failed: $e');
    }
    if (overtaken()) return false;
    // The transport lists what it can do only once something is loaded.
    final seek = await readSeek();
    if (overtaken()) return false;
    // The renderer may have failed or the host closed during the reads.
    if (_lostEvent case final lost?) throw _LostWhileConnecting(lost);
    _deviceSeek = seek;
    // The subscription's first value is async: the first casting emit
    // must already know a station is playing (no one-tick seek:true).
    _station = _radioNow?.call() ?? false;
    _radioSub = _radioMode?.call().listen((isRadio) {
      _station = isRadio;
      _syncCapabilities();
    });
    // A transcode is not ranged: the deck refuses seeks in it, so the UI
    // must not offer them (its seek is `_deviceSeek && ranged`).
    final caps = deck?.capabilities;
    // Direct mode has no host session and never touches the Wi-Fi lock.
    if (hasHost) {
      _relockTimer = Timer.periodic(_relockEvery, (_) => _reacquireLocks());
    }
    _emit(
      CastSessionState(
        status: CastStatus.casting,
        device: liveDevice,
        capabilities: CastCapabilities(
          seek: seek && !_station && _deckRanged,
          gapless: capabilities.gapless,
          volume: hasVolume,
          speed: caps?.speed ?? capabilities.speed,
          replayGain: caps?.replayGain ?? false,
          eq: caps?.eq ?? false,
          rendered: caps?.rendered ?? false,
          applyNow: caps?.applyNow ?? false,
          renderable: caps?.renderable ?? false,
          crossfade: caps?.crossfade ?? false,
          groups: groups,
          memberVolume: groups,
        ),
        volume: volume ?? 1,
        volumeStep: volumeStep,
        streamMode: mode,
        queueOnReceiver: false,
        members: members,
      ),
    );
    _syncLocks(); // a cast can start paused
    return true;
  }

  /// The locks serve a cast that plays or buffers. One that sits paused or
  /// ended lets them go after [_unlockAfter]; any play, from here or from the
  /// renderer's own remote, takes them again.
  void _syncLocks() {
    if (_session.status != CastStatus.casting || _hostSession == null) return;
    final active = switch (_deck?.processingState) {
      ProcessingState.completed || ProcessingState.idle => false,
      null => true,
      _ => _deck!.playing || _rendererPlays,
    };
    if (!active) {
      if (_relockTimer != null) _unlockTimer ??= Timer(_unlockAfter, _unlock);
      return;
    }
    _unlockTimer?.cancel();
    _unlockTimer = null;
    if (_relockTimer != null) return;
    _reacquireLocks();
    _relockTimer = Timer.periodic(_relockEvery, (_) => _reacquireLocks());
  }

  void _unlock() {
    _relockTimer?.cancel();
    _relockTimer = _unlockTimer = null;
    _releaseLocks();
  }

  Future<void> _persistSetNext(String id, bool supported) async {
    final s = await _store.read(id);
    await _store.write(
      CastDeviceSettings(
        deviceId: id,
        gapless: s.gapless,
        enabledFlagIds: s.enabledFlagIds,
        volumeStep: s.volumeStep,
        streamMode: s.streamMode,
        supportsSetNext: supported,
        audioProcessing: s.audioProcessing,
      ),
    );
  }

  /// Whether the renderer has a volume control, and its level: null when the
  /// read failed (never an assumed one).
  Future<({bool control, double? level})> _readVolume(
    RendererClient client,
  ) async {
    try {
      return (control: true, level: await client.volume());
    } on Object catch (e) {
      AppLogger.debug('Cast volume read failed: $e');
      final none =
          e is RendererException && e.kind == RendererErrorKind.notImplemented;
      return (control: !none, level: null);
    }
  }

  /// False only when the renderer lists actions and `Seek` is not among them.
  Future<bool> _canSeek(RendererClient client) async {
    try {
      final actions = await client.actions();
      return actions.isEmpty || actions.contains('Seek');
    } on RendererException {
      return true;
    }
  }

  // ---- Sonos --------------------------------------------------------------

  /// The session of one Sonos room: description pre-flight (403 is UPnP off),
  /// the household topology, the verified speakers and the client that sends
  /// everything to the group's coordinator. Null when overtaken.
  Future<_SonosLink?> _openSonos(
    CastDevice device,
    Uri location,
    bool Function() overtaken,
  ) async {
    final io = _sonosIo;
    if (io == null) throw StateError('No Sonos access');
    final mine = _bareId(device.id);
    final FoundRenderer? self;
    try {
      self = await _fetchSonos(io, device.id, location);
    } on DescriptionForbiddenException {
      if (overtaken()) return null;
      _notices.add(SonosUpnpDisabled(device.name));
      throw const _DirectAborted(noticed: true);
    }
    if (overtaken()) return null;
    if (self == null) throw StateError('Not the Sonos room ${device.name}');
    final link = _SonosLink(io)
      ..found[mine] = self
      ..at[mine] = location;
    SonosGroup? group;
    try {
      final topology = await link.topology(mine);
      group = topology.groups
          .where((g) => g.members.any((m) => m.uuid == mine))
          .firstOrNull;
      link.rooms = topology.rooms.toList();
    } on Object catch (e) {
      // 501 on a large household, or a payload that is not usable: this room
      // alone, no group operations.
      AppLogger.debug('Sonos topology unavailable: $e');
    }
    if (overtaken()) return null;
    if (group != null) {
      // Every other room is believed only after its own description answers
      // the UDN discovery listed it under; a failed one is absent.
      await Future.wait([
        for (final m in link.rooms.where((m) => m.uuid != mine))
          _verifySonosRoom(io, m.uuid).then((r) {
            if (r == null) return;
            link.found[m.uuid] = r.room;
            link.at[m.uuid] = r.at;
          }),
      ]);
      if (overtaken()) return null;
    }
    final coordinator = group?.coordinatorUuid ?? mine;
    for (final MapEntry(:key, :value) in link.found.entries.toList()) {
      try {
        link.clients[key] = sonosSpeakerClient(value.sonos!.root);
      } on Object catch (e) {
        AppLogger.debug('Sonos room $key has no renderer: $e');
        link.found.remove(key);
        link.at.remove(key);
      }
    }
    final at = link.at[coordinator];
    if (!link.clients.containsKey(coordinator) || at == null) {
      throw StateError('The coordinator $coordinator is not a verified room');
    }
    link
      ..group = group
      ..coordinatorAt = at
      ..peers = link.verifiedAddresses
      ..client = SonosRendererClient(
        coordinator: coordinator,
        speaker: (rincon) =>
            link.clients[rincon] ?? (throw StateError('unverified $rincon')),
        topology: group == null
            ? null
            : () => link.topology(link.client.coordinator),
        handOverCap: _handOverCap,
      );
    return link;
  }

  Future<FoundRenderer?> _fetchSonos(SsdpIo io, String id, Uri location) async {
    final found = await io
        .fetchRenderer(
          location,
          pinTo: InternetAddress.tryParse(location.host),
          timeout: _sonosFetchCap,
        )
        .timeout(_sonosFetchCap);
    return found != null && found.udn == id && found.sonos != null
        ? found
        : null;
  }

  /// A room discovery lists, at its listed location (returned with it); null
  /// when it is not listed, does not answer or answers as another speaker.
  Future<({FoundRenderer room, Uri at})?> _verifySonosRoom(
    SsdpIo io,
    String rincon,
  ) async {
    final id = 'uuid:$rincon';
    final listed = _discovery.state.devices.any(
      (d) => d.id == id && d.kind == CastDeviceKind.sonos,
    );
    final at = _discovery.locationOf(id);
    if (!listed || at == null) return null;
    try {
      final room = await _fetchSonos(io, id, at);
      return room == null ? null : (room: room, at: at);
    } on Object catch (e) {
      AppLogger.debug('Sonos room $rincon not verified: $e');
      return null;
    }
  }

  /// The visible rooms of [group] and their own volume. A room whose read
  /// fails keeps its [prior] volume (a first read: not adjustable until a
  /// poll reads it, its level is unknown), so one bad room
  /// never drops the list or jumps the slider.
  Future<List<CastGroupMember>> _sonosMembers(
    _SonosLink link,
    SonosGroup? group, [
    Map<String, CastGroupMember> prior = const {},
  ]) async => [
    ...await Future.wait([
      for (final m in group?.rooms ?? const <SonosMember>[])
        if (link.found.containsKey(m.uuid))
          () async {
            final before = prior['uuid:${m.uuid}'];
            var volume = before?.volume ?? 1.0;
            var fixed = before?.fixedVolume ?? true;
            try {
              volume = await link.client.roomVolume(m.uuid);
              fixed = false;
            } on RendererException catch (e) {
              if (e.kind == RendererErrorKind.notImplemented) fixed = true;
            } on Object catch (e) {
              AppLogger.debug('Sonos room ${m.uuid} volume: $e');
            }
            return CastGroupMember(
              deviceId: 'uuid:${m.uuid}',
              name: m.name,
              volume: volume,
              fixedVolume: fixed,
            );
          }(),
    ]),
  ];

  /// The group's volume read straight from the coordinator the client
  /// follows (never through the client: that is the transport's lane); null
  /// when it cannot be read.
  Future<double?> _sonosGroupVolume(_SonosLink link) async {
    try {
      final out = await link.clients[link.client.coordinator]!.groupRcAction(
        'GetGroupVolume',
        const {},
      );
      final raw = int.tryParse(out['CurrentVolume'] ?? '');
      return raw == null ? null : (raw / 100).clamp(0.0, 1.0);
    } on Object catch (e) {
      AppLogger.debug('Sonos group volume: $e');
      return null;
    }
  }

  /// One tick ~500 ms after the last volume write settled (a drag is many
  /// writes: reading in between would only be discarded).
  void _pollAfterWrite() {
    if (_link == null) return;
    _writePoll?.cancel();
    _writePoll = Timer(
      const Duration(milliseconds: 500),
      () => _pollSonos(again: true),
    );
  }

  /// One topology tick; a tick already running is not doubled ([again] asks
  /// for one more when it ends: a volume write moved the other volumes).
  void _pollSonos({bool again = false}) {
    final link = _link;
    if (link == null) return;
    if (_pollFlight != null) {
      if (again) _pollAgain = true;
      return;
    }
    late final Future<void> flight;
    flight = _pollOnce(link).whenComplete(() {
      if (!identical(_pollFlight, flight)) return;
      _pollFlight = null;
      if (_pollAgain) {
        _pollAgain = false;
        _pollSonos();
      }
    });
    _pollFlight = flight;
  }

  /// Re-reads the household: rooms that became verifiable, the group the
  /// client follows, each member's volume and the group volume. Every await
  /// is followed by a check that this session still exists; failures are
  /// only logged (the transport's own rule ends a dead speaker's session).
  Future<void> _pollOnce(_SonosLink link) async {
    final gen = _gen;
    final writes = _volumeWrites;
    final groupWrites = _groupWrites;
    bool stale() =>
        gen != _gen || _disposed || _session.status != CastStatus.casting;
    try {
      final io = _sonosIo!;
      final live = link.client.coordinator;
      final topology = await link.topology(live);
      link.topologyPolls++;
      if (stale()) return;
      final group = topology.groups
          .where((g) => g.members.any((m) => m.uuid == live))
          .firstOrNull;
      if (group == null) return;
      final verified = await Future.wait([
        for (final m in topology.rooms)
          if (!link.found.containsKey(m.uuid))
            _verifySonosRoom(io, m.uuid).then((r) => (m.uuid, r)),
      ]);
      if (stale()) return;
      for (final (uuid, room) in verified) {
        if (room == null) continue;
        try {
          link.clients[uuid] = sonosSpeakerClient(room.room.sonos!.root);
          link.found[uuid] = room.room;
          link.at[uuid] = room.at;
        } on Object catch (e) {
          AppLogger.debug('Sonos room $uuid has no renderer: $e');
        }
      }
      // ponytail: a verified room stays a peer for the session, also after it
      // left the household; prune against the topology if that matters.
      final peers = link.verifiedAddresses;
      if (peers.length != link.peers.length || !peers.containsAll(link.peers)) {
        link.peers = peers;
        _hostSession?.setPeers(peers);
      }
      final before = _session;
      final (members, groupVolume) = await (
        _sonosMembers(link, group, {
          for (final m in before.members) m.deviceId: m,
        }),
        // Also without the capability: the group may gain a volume, or the
        // reads before this one failed.
        link.noVolume ? Future<double?>.value() : _sonosGroupVolume(link),
      ).wait;
      if (stale()) return;
      if (groupWrites != _groupWrites) {
        // A join or leave happened meanwhile: this topology predates it.
        _pollAgain = true;
        return;
      }
      final s = _session;
      // A press or write that started meanwhile is newer than these reads.
      final kept = _writingVolume || writes != _volumeWrites;
      final volumes = {
        for (final m in s.members)
          if (!m.fixedVolume) m.deviceId: m.volume,
      };
      final nextMembers = [
        for (final m in members)
          if (kept && volumes.containsKey(m.deviceId))
            CastGroupMember(
              deviceId: m.deviceId,
              name: m.name,
              volume: volumes[m.deviceId]!,
              fixedVolume: m.fixedVolume,
            )
          else
            m,
      ];
      var hasVolume = s.capabilities.volume;
      if (!hasVolume || group.coordinatorUuid != link.group?.coordinatorUuid) {
        // A fixed-output coordinator has no group volume, and an unread level
        // is not adjustable.
        final coordinator = members
            .where((m) => m.deviceId == 'uuid:${group.coordinatorUuid}')
            .firstOrNull;
        if (coordinator != null) {
          hasVolume =
              !link.noVolume &&
              !coordinator.fixedVolume &&
              (kept ? hasVolume : groupVolume != null);
        }
      }
      link.group = group;
      final device = link.deviceOf(_sessionRoom(s.device!, group));
      final volume = kept || groupVolume == null
          ? s.volume
          : _volumeFrom(groupVolume);
      if (listEquals(nextMembers, s.members) &&
          device.id == s.device?.id &&
          device.group == s.device?.group &&
          volume == s.volume &&
          hasVolume == s.capabilities.volume) {
        return;
      }
      _emit(
        _copy(
          s,
          device: device,
          members: nextMembers,
          volume: volume,
          capabilities: _with(s.capabilities, volume: hasVolume),
        ),
      );
    } on Object catch (e) {
      AppLogger.debug('Sonos poll failed: $e');
    }
  }

  /// Normalises the speaker; a connect overtaken meanwhile gives the
  /// settings back itself (nobody else knows what prepare changed). The
  /// hand-back of that overtaking restores once more: the second restore finds
  /// nothing saved and sends nothing.
  Future<void> _prepareSonos(
    SonosRendererClient sonos,
    bool Function() overtaken,
  ) async {
    try {
      await sonos.prepare();
    } on Object catch (e) {
      AppLogger.warning('Sonos prepare failed: $e');
    } finally {
      if (overtaken()) await _restore(sonos);
    }
  }

  /// Restores after whatever [_prepareSonos] still has in flight.
  Future<void> _restoreSonos(SonosRendererClient sonos) {
    final prior = _sonosSettling;
    return _settling(() async {
      try {
        await prior;
      } on Object catch (_) {}
      await _restore(sonos);
    }());
  }

  Future<void> _restore(SonosRendererClient sonos) async {
    try {
      await sonos.restore();
    } on Object catch (e) {
      AppLogger.warning('Sonos restore failed: $e');
    }
  }

  /// Marks [work] (which never throws) as the settling one until it ends.
  Future<void> _settling(Future<void> work) {
    _sonosSettling = work;
    unawaited(
      work.whenComplete(() {
        if (identical(_sonosSettling, work)) _sonosSettling = null;
      }),
    );
    return work;
  }

  // ---- state copies -------------------------------------------------------

  CastSessionState _copy(
    CastSessionState s, {
    CastStatus? status,
    CastCapabilities? capabilities,
    double? volume,
    CastDevice? device,
    List<CastGroupMember>? members,
  }) => CastSessionState(
    status: status ?? s.status,
    device: device ?? s.device,
    capabilities: capabilities ?? s.capabilities,
    volume: volume ?? s.volume,
    volumeStep: s.volumeStep,
    streamMode: s.streamMode,
    queueOnReceiver: s.queueOnReceiver,
    members: members ?? s.members,
  );

  CastCapabilities _with(
    CastCapabilities c, {
    bool? seek,
    bool? volume,
    bool? speed,
    bool? replayGain,
    bool? eq,
    bool? rendered,
    bool? applyNow,
    bool? renderable,
    bool? crossfade,
  }) => CastCapabilities(
    seek: seek ?? c.seek,
    gapless: c.gapless,
    volume: volume ?? c.volume,
    crossfade: crossfade ?? c.crossfade,
    replayGain: replayGain ?? c.replayGain,
    eq: eq ?? c.eq,
    speed: speed ?? c.speed,
    groups: c.groups,
    memberVolume: c.memberVolume,
    rendered: rendered ?? c.rendered,
    applyNow: applyNow ?? c.applyNow,
    renderable: renderable ?? c.renderable,
  );

  // ---- events -------------------------------------------------------------

  void _onTransportEvent(RemoteTransportEvent event) {
    switch (event) {
      case RemoteStarted(:final token):
        _onStarted(token);
      case RemoteAdvanced():
        _reported = Duration.zero;
        _ownAdvance = true;
      case RemotePositionChanged(:final position):
        _reported = position;
      case RemoteStateChanged(:final state):
        _rendererPlays =
            state == RemotePlayState.playing ||
            state == RemotePlayState.transitioning;
      case RemoteEnded() || RemoteLoadRefused():
        _rendererPlays = false;
      default:
    }
    _syncLocks();
    final (bool handBack, bool notify) = switch (event) {
      RemoteFailed() => (true, true),
      RemoteExternalTakeover() => (true, false),
      _ => (false, false),
    };
    if (!handBack) return;
    if (_session.status == CastStatus.connecting) {
      _lostEvent ??= event;
    } else if (_session.status == CastStatus.casting) {
      _logEnded(event);
      // Resume found the current and the next track both ended: the deck sits
      // at the start of the next one with nothing reported since, and its
      // clock must not run on through the stop.
      final atStart =
          event is RemoteExternalTakeover && _reported == Duration.zero;
      unawaited(
        _handBack(
          notify: notify,
          play: false,
          position: atStart ? Duration.zero : null,
          takeover: _isForeign(event),
        ),
      );
    }
  }

  /// Why a cast that was up ended (which kind of device tells a Shield cast as
  /// UPnP from a Cast one), and how long it had been casting.
  void _logEnded(RemoteTransportEvent event) {
    final device = _session.device;
    final since = _castingAt;
    if (device == null) return;
    final seconds = since == null ? 0 : _now().difference(since).inSeconds;
    AppLogger.warning(
      'Cast to ${device.kind.name} "${device.name}" ended: '
      '${event.runtimeType} after $seconds s casting',
    );
  }

  /// An external volume change on the receiver (the TV remote, another
  /// sender); our own write's echo arrives while `_volumeWrites` is odd.
  void _onCastEvent(CastSessionEvent event) {
    if (event is! CastVolumeChanged ||
        _session.status != CastStatus.casting ||
        _volumeWrites.isOdd) {
      return;
    }
    final s = _session;
    _emit(
      _copy(
        s,
        volume: event.volume.level,
        capabilities: _with(
          s.capabilities,
          volume: event.volume.controlType != 'fixed',
        ),
      ),
    );
  }

  void _onHostEnded(CastMediaSession ended, CastMediaSessionEnd end) {
    if (!identical(_hostSession, ended)) return;
    AppLogger.warning(
      'Cast host session ended: ${end.name} (status ${_session.status.name})',
    );
    if (_session.status == CastStatus.connecting) {
      _lostEvent ??= const RemoteFailed();
    } else if (_session.status == CastStatus.casting) {
      // `closed` without our asking is a server switch or sign-out.
      unawaited(
        _handBack(notify: end == CastMediaSessionEnd.sessionLost, play: false),
      );
    }
  }

  // ---- hand-back ----------------------------------------------------------

  @override
  Future<void> disconnect({bool signOut = false}) =>
      _handBack(notify: false, play: false, signOut: signOut);

  /// Ends the session: the deck goes back to this device ([play] null keeps
  /// what was requested, false pauses at the deck's position), then the
  /// renderer is stopped and everything released.
  Future<void> _handBack({
    required bool notify,
    bool? play,
    Duration? position,
    bool signOut = false,
    bool takeover = false,
  }) {
    if (_handingBack case final running?) {
      // A sign-out (or the app's exit) joining a hand-back that reloads first
      // cannot wait for that reload to stop the renderer.
      if (signOut) _stopReceiverNow?.call().ignore();
      return running;
    }
    return _handingBack =
        _doHandBack(
          notify: notify,
          play: play,
          position: position,
          signOut: signOut,
          takeover: takeover,
        ).whenComplete(() {
          _handingBack = null;
          _stopReceiverNow = null;
        });
  }

  Future<void> _doHandBack({
    required bool notify,
    bool? play,
    Duration? position,
    bool signOut = false,
    bool takeover = false,
  }) async {
    final status = _session.status;
    if (status == CastStatus.idle || status == CastStatus.handingBack) return;
    _gen++;
    final device = _session.device;
    _emit(_copy(_session, status: CastStatus.handingBack));
    final transport = _transport;
    final sonos = _sonos;
    final castSession = _castSession;
    final castKey = _castKey;
    final attempted = _switchAttempted;
    final render = _render;
    _release();
    // After a takeover the renderer plays someone else's content: a UPnP
    // renderer, a Sonos group or a Cast app (whose sessionId every sender
    // shares) would have their playback killed by our STOP.
    final skipStop = takeover;
    // Sign-out: the renderer stops pulling media and the server session goes
    // first (the local reload may take seconds); then the paused hand-back.
    // The media STOP first, then the receiver app (a Cast session): a
    // late-starting load or a live pause must not be left on the receiver.
    Future<void> stopReceiver() async {
      if (transport != null) {
        final stop = _stopRenderer(transport);
        // A re-cast to this renderer waits for the Stop and its settle
        // (gmrender fast-fails a SetURI sent right after one).
        if (device != null && castSession == null) {
          _recordStopping(
            device.id,
            stop.then((_) => Future<void>.delayed(stopSettle)),
          );
        }
        await stop;
      }
      // The chain outlives this wait and disposes the session itself.
      if (castSession != null) {
        await _stopAppThenDispose(
          castSession,
          device?.id,
          key: castKey,
        ).timeout(
          _stopCap,
          onTimeout: () => AppLogger.debug('Cast app stop still running'),
        );
      }
    }

    final hasReceiver = transport != null || castSession != null;
    Future<void>? receiverStop;
    Future<void> stopOnce() => receiverStop ??= stopReceiver();
    if (!skipStop && hasReceiver) _stopReceiverNow = stopOnce;
    var stopped = false;
    if (signOut && hasReceiver) {
      stopped = true;
      await Future.wait([
        if (!skipStop) stopOnce(),
        _closeRender(render).then((_) => _closeHost()),
      ]);
    }
    if (attempted) {
      try {
        await _switchOutput(null, position: position, play: play);
      } on Object catch (e) {
        AppLogger.warning('Cast hand-back could not switch the output: $e');
      }
    }
    if (!stopped && !skipStop && hasReceiver) await stopOnce();
    if (transport != null) {
      // Its GENA stop can take seconds: never waited for.
      unawaited(
        transport.dispose().catchError(
          (Object e) => AppLogger.warning('Cast transport dispose: $e'),
        ),
      );
    }
    // A stopped session is disposed by its stop chain.
    if (castSession != null && skipStop) unawaited(castSession.dispose());
    // No receiver STOP to wait for (a takeover, or the connect never got a
    // session): our queue no longer plays, the key goes now. Never awaited:
    // sign-out revokes every recorded key itself.
    if (castSession == null || skipStop) _revokeCastKey(castKey);
    if (sonos != null) {
      // ponytail: after a takeover this overwrites the other controller's
      // play mode with ours from before; a "changed since" check needs a
      // third read per speaker.
      try {
        await _restoreSonos(sonos).timeout(_settleCap);
      } on TimeoutException {
        AppLogger.debug('Sonos restore still running; continuing');
      }
    }
    // The rendered files go before the session that serves them closes (a
    // sign-out did both above).
    if (!stopped) await _closeRender(render);
    unawaited(_closeHost());
    if (_disposed) return;
    _emit(const CastSessionState.idle());
    if (notify && device != null) {
      _notices.add(HandedBackAfterFailure(device.name));
    }
  }

  Future<void> _stopRenderer(RemoteTransport transport) async {
    try {
      await transport.stop().timeout(_stopCap);
    } on Object catch (e) {
      AppLogger.debug('Cast renderer stop failed: $e');
    }
  }

  /// The receiver app's STOP, then the session's dispose: one owned future
  /// that runs to the end under [_stopChainCap] however long a caller waits
  /// for it (a disposed session would fail the STOP's pending status check).
  /// Recorded under [deviceId] until it ends, so a reconnect to that device
  /// can wait for it.
  Future<void> _stopAppThenDispose(
    CastReceiverSession session,
    String? deviceId, {
    CastSessionKey? key,
  }) async {
    final run = _stopThenDispose(session);
    // The session key outlives the STOP (settled or the chain's cap), never
    // awaited by a hand-back.
    if (key != null) {
      unawaited(
        run
            .then<void>((_) {}, onError: (Object _) {})
            .then((_) => _revokeCastKey(key)),
      );
    }
    if (deviceId != null) {
      _recordStopping(deviceId, run.then<void>((_) {}, onError: (Object _) {}));
    }
    await run;
  }

  /// Records [done] under [deviceId] until it ends (unless a newer chain
  /// replaced it), so a reconnect to that device can wait for it.
  void _recordStopping(String deviceId, Future<void> done) {
    _stopping[deviceId] = done;
    unawaited(
      done.whenComplete(() {
        if (identical(_stopping[deviceId], done)) {
          unawaited(_stopping.remove(deviceId));
        }
      }),
    );
  }

  Future<void> _stopThenDispose(CastReceiverSession session) async {
    try {
      await session.stopApp().timeout(_stopChainCap);
    } on Object catch (e) {
      AppLogger.debug('Cast app stop failed: $e');
    }
    await session.dispose().timeout(
      _disposeCap,
      onTimeout: () => AppLogger.debug('Cast session close still running'),
    );
  }

  /// Cancels the render jobs, waits for them and empties the cache dir, for
  /// at most [_settleCap]: a wedged engine must not hold a hand-back. The
  /// close then runs on by itself.
  Future<void> _closeRender(RenderCache? render) async {
    if (render == null) return;
    await render
        .close()
        .catchError(
          (Object e) => AppLogger.warning('Render cache close failed: $e'),
        )
        .timeout(
          _settleCap,
          onTimeout: () => AppLogger.debug('Render cache close still running'),
        );
  }

  /// The session's cache (D10): proxy mode with a host session, processing
  /// `auto`, the device not `no_rendered`, an OS that may render, a sink that
  /// takes WAV ([takesWav]: a render is always WAV, BE-35). Adopted into
  /// [_render] unless overtaken meanwhile (then closed here).
  Future<RenderCache?> _openRender(
    CastDeviceSettings settings,
    CastMediaSession? host,
    String deviceId,
    bool Function() overtaken, {
    bool takesWav = true,
  }) async {
    _xfadeBlocked = settings.noCrossfade;
    _xfadeStallPrior = settings.crossfadeStall;
    _xfadeManual = false;
    _xfadeGap = false;
    _gapPending = false;
    _keptGap = null;
    _xfadeAuto = CrossfadeAutoOff();
    final make = _makeRender;
    if (make == null ||
        host == null ||
        !_renderOs() ||
        settings.audioProcessing != CastAudioProcessing.auto ||
        settings.noRendered ||
        !takesWav) {
      return null;
    }
    RenderCache? cache;
    try {
      cache = await make();
      await cache.sweepStale(); // dirs of crashed sessions
    } on Object catch (e) {
      AppLogger.warning('Render cache unavailable, casting untouched: $e');
      unawaited(_closeRender(cache));
      return null;
    }
    if (overtaken()) {
      unawaited(_closeRender(cache));
      return null;
    }
    _renderDevice = deviceId;
    return _render = cache;
  }

  /// A rendered current was refused and replayed as [retry]; only an explicit
  /// refusal can count, and only once the renderer plays that retry.
  void _onPassthroughRetry(int refused, RefusalKind kind, int retry) {
    if (kind == RefusalKind.refused) _retryTokens.add(retry);
  }

  // ---- crossfade auto-off (BE-31 A2) ---------------------------------------

  var _xfadeAuto = CrossfadeAutoOff();
  var _xfadeBlocked = false;
  var _xfadeStallPrior = false;
  var _xfadeManual = false;

  /// Cast: the receiver's own gap decides a landing (BE-31 A1), and the
  /// auto-off is for the session only (no Shield numbers to persist yet).
  var _xfadeGap = false;
  var _gapPending = false;

  /// A gap that came before its landing resolved: the transport reports a
  /// one-status landing's gap before the deck sees the advance. One slot,
  /// the newest wins; the next boundary takes it or clears it.
  Duration? _keptGap;

  /// Cast: a baked landing is judged by the silence it left.
  static const _castGapMax = Duration(milliseconds: 1500);

  /// The Cast transport measured the silence of a baked landing.
  @visibleForTesting
  void onCastGap(Duration gap) {
    if (_xfadeBlocked) return;
    if (!_gapPending) {
      _keptGap = gap; // its landing is not resolved yet
      return;
    }
    _gapPending = false;
    _judgeGap(gap);
  }

  void _judgeGap(Duration gap) {
    if (_xfadeAuto.boundary(landedOnT: gap <= _castGapMax)) {
      _xfadeOff(stall: false);
    }
  }

  /// A baked boundary resolved. A manual advance onto T reads as a landing to
  /// the deck but is a miss here.
  void _onBakedBoundary(bool landedOnT) {
    final manual = _xfadeManual;
    _xfadeManual = false;
    final kept = _keptGap;
    _gapPending = false;
    _keptGap = null;
    if (_xfadeBlocked) return;
    if (_xfadeGap && landedOnT && !manual) {
      if (kept == null) {
        _gapPending = true; // judged when T's first status brings the gap
      } else {
        _judgeGap(kept);
      }
      return;
    }
    if (_xfadeAuto.boundary(landedOnT: landedOnT && !manual)) {
      _xfadeOff(stall: false);
    }
  }

  void _onPacedStart() => _xfadeAuto.start(paced: true);

  void _onXfadeStall({required bool paced}) {
    if (_xfadeBlocked) return; // trips at most once per session
    if (_xfadeAuto.stall(paced: paced)) _xfadeOff(stall: true);
  }

  /// Crossfade off for the session (trips once). A stall trip stores `xf_stall`,
  /// or `no_crossfade` when a stored `xf_stall` (read at connect, so an
  /// earlier session's) is still live; a miss trip stores `no_crossfade`.
  void _xfadeOff({required bool stall}) {
    _xfadeBlocked = true;
    _deck?.stopCrossfade();
    final id = _xfadeGap ? null : _renderDevice;
    if (id != null) {
      final mark = stall && !_xfadeStallPrior
          ? _store.markCrossfadeStall(id)
          : _store.markNoCrossfade(id);
      unawaited(
        mark.catchError(
          (Object e) =>
              AppLogger.warning('crossfade auto-off write failed: $e'),
        ),
      );
    }
    _syncCapabilities();
  }

  void _onStarted(int token) {
    // The boundary before this track is over: a manual flag whose deck advance
    // never landed must not taint the next baked boundary.
    _xfadeManual = false;
    if (!_retryTokens.remove(token) || ++_confirmedRefusals != 3) return;
    final id = _renderDevice;
    if (id != null) {
      unawaited(
        _store
            .markNoRendered(id)
            .catchError(
              (Object e) => AppLogger.warning('no_rendered write failed: $e'),
            ),
      );
    }
    _renderStopped = true;
    _deck?.stopRendering();
    _syncCapabilities();
  }

  /// [d] is the session's deck from now on; tokens of the old one are void
  /// (a new deck numbers its tokens from 0 again on the same transport).
  void _adoptDeck(RemoteNavisPlayer d) {
    unawaited(_trackSub?.cancel());
    var index = d.currentIndex;
    _trackSub = d.playbackEventStream.listen((event) {
      _syncCapabilities();
      if (event.currentIndex != index) {
        // A paused load may report nothing: the old song's state is void.
        index = event.currentIndex;
        if (!_ownAdvance) _rendererPlays = false;
      }
      _ownAdvance = false;
      _syncLocks();
    });
    _deck = d;
    _retryTokens.clear();
    _syncCapabilities();
  }

  Future<void> _closeHost() => _host.close().catchError(
    (Object e) => AppLogger.warning('Cast host close: $e'),
  );

  bool get _deckRanged {
    final d = _deck;
    return d == null || d.currentIndex == null || d.capabilities.seek;
  }

  /// Session seek: the device can, no station plays, the current track is
  /// ranged.
  void _syncCapabilities() {
    final s = _session;
    if (s.status != CastStatus.casting) return;
    final seek = _deviceSeek && !_station && _deckRanged;
    final c = s.capabilities;
    final d = _deck?.capabilities;
    final speed = d?.speed ?? c.speed;
    final replayGain = d?.replayGain ?? c.replayGain;
    final eq = d?.eq ?? c.eq;
    final rendered = d?.rendered ?? c.rendered;
    final applyNow = d?.applyNow ?? c.applyNow;
    final renderable = d?.renderable ?? c.renderable;
    final crossfade = d?.crossfade ?? c.crossfade;
    if (seek == c.seek &&
        speed == c.speed &&
        replayGain == c.replayGain &&
        eq == c.eq &&
        rendered == c.rendered &&
        applyNow == c.applyNow &&
        renderable == c.renderable &&
        crossfade == c.crossfade) {
      return;
    }
    _emit(
      _copy(
        s,
        capabilities: _with(
          c,
          seek: seek,
          speed: speed,
          replayGain: replayGain,
          eq: eq,
          rendered: rendered,
          applyNow: applyNow,
          renderable: renderable,
          crossfade: crossfade,
        ),
      ),
    );
  }

  void _release() {
    unawaited(_trackSub?.cancel());
    unawaited(_eventSub?.cancel());
    unawaited(_castEventSub?.cancel());
    unawaited(_radioSub?.cancel());
    unawaited(_nowPlayingSub?.cancel());
    _nowPlayingGen++;
    _relockTimer?.cancel();
    _unlockTimer?.cancel();
    _sonosTimer?.cancel();
    _writePoll?.cancel();
    _volumePoll?.cancel();
    _volumePoll = _volumeReader = _written = _heard = _asked = null;
    _presses.clear();
    _volumeUnsure = _writingVolume = false;
    _sonosTimer = _writePoll = _link = _pollFlight = null;
    _pollAgain = false;
    unawaited(_icy?.close());
    _icy = null;
    _station = false;
    _deviceSeek = true;
    _eventSub = _castEventSub = _radioSub = _nowPlayingSub = _trackSub = null;
    _deck = null;
    _relockTimer = _unlockTimer = null;
    _rendererPlays = _ownAdvance = false;
    _transport = null;
    _sonos = null;
    _castSession = null;
    _castKey = null;
    _hostSession = null;
    _render = _renderDevice = null;
    _retryTokens.clear();
    _confirmedRefusals = 0;
    _renderStopped = false;
    _switchAttempted = false;
    _lostEvent = null;
    _reported = null;
  }

  // ---- volume -------------------------------------------------------------

  // What was asked for and is not on its way yet: a level, and key presses to
  // count from it or, without one, from where the renderer is.
  double? _asked;
  final _presses = <int>[];
  // One pump at a time (`_writingVolume`), tied to its session by `_gen`.
  var _writingVolume = false;
  var _volumeFlight = Future<void>.value();
  // A write failed: the level is unknown until it is read again.
  var _volumeUnsure = false;

  @override
  Future<void> setVolume(double volume) {
    _asked = volume.clamp(0.0, 1.0);
    _presses.clear();
    return _changeVolume();
  }

  @override
  Future<void> stepVolume(int direction) {
    _presses.add(direction.sign);
    return _changeVolume();
  }

  Future<void> _changeVolume() {
    if (_session.status != CastStatus.casting ||
        _transport == null ||
        !_session.capabilities.volume) {
      _asked = null;
      _presses.clear();
      return Future<void>.value();
    }
    return _writingVolume ? _volumeFlight : _volumeFlight = _pumpVolume(_gen);
  }

  /// One write at a time, then one for all that was asked for meanwhile. Each
  /// counts from the renderer's own level, read first: its remote or another
  /// app may have moved it. Google Cast pushes its level and is not asked.
  Future<void> _pumpVolume(int gen) async {
    bool live() =>
        gen == _gen && !_disposed && _session.status == CastStatus.casting;
    _writingVolume = true;
    try {
      while (live() &&
          (_asked != null || _presses.isNotEmpty || _volumeUnsure)) {
        final pushed = _castSession != null && !_volumeUnsure;
        // A level asked for (a mute) does not count from it and waits only
        // briefly: it shows what an unmute may go back to.
        final heard = pushed
            ? _session.volume
            : await _refreshVolume(
                within: Duration(milliseconds: _asked == null ? 10000 : 300),
              );
        if (!live()) return;
        final asked = _asked;
        final presses = [..._presses];
        _asked = null;
        _presses.clear();
        // Nothing to count from: never from an assumed level.
        _volumeUnsure = heard == null;
        if (asked == null && (heard == null || presses.isEmpty)) break;
        double from(double level) => presses.fold(
          level,
          (v, d) => (v + d * _session.volumeStep / 100).clamp(0.0, 1.0),
        );
        var target = from(asked ?? _session.volume);
        // Down never goes above where a ramping renderer has got to.
        if (asked == null && target < _session.volume) {
          target = min(target, from(heard!));
        }
        // Already there (a key pressed at 0 or 1): nothing to write. A level
        // asked for is only skipped when it is sure: a report may lag.
        if (target == _session.volume &&
            target == heard &&
            (pushed || asked == null)) {
          continue;
        }
        _volumeWrites++;
        try {
          await _transport!.setVolume(target);
        } on Object catch (e) {
          AppLogger.debug('Cast set volume failed: $e');
          // It may have landed all the same (a lost answer).
          if (!live()) return;
          _volumeUnsure = true;
          _written = null;
          continue;
        } finally {
          _volumeWrites++;
        }
        if (!live()) return;
        _volumeUnsure = false;
        _written = (level: target, at: _now());
        _emit(_copy(_session, volume: target));
        // A group set moved the members: read them back.
        _pollAfterWrite();
      }
    } finally {
      if (gen == _gen) _writingVolume = false;
    }
  }

  @override
  Future<void> joinGroup(String deviceId) => _groupOp(deviceId, join: true);

  @override
  Future<void> leaveGroup(String deviceId) => _groupOp(deviceId, join: false);

  Future<void> _groupOp(String deviceId, {required bool join}) {
    // Tied to the session it was asked in: queued behind another op, it does
    // nothing under a later one.
    final gen = _gen;
    final run = _groupOps.then(
      (_) => _runGroupOp(_bareId(deviceId), join, gen),
    );
    _groupOps = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// The session's room: the connected one while it is in [group], else the
  /// group's coordinator (the music went there).
  CastDevice _sessionRoom(CastDevice current, SonosGroup group) {
    if (group.members.any((m) => 'uuid:${m.uuid}' == current.id)) {
      return current;
    }
    final id = 'uuid:${group.coordinatorUuid}';
    final listed = _discovery.state.devices.where((d) => d.id == id);
    return listed.firstOrNull ??
        CastDevice(
          id: id,
          name: group.members
              .firstWhere((m) => m.uuid == group.coordinatorUuid)
              .name,
          kind: current.kind,
          manual: current.manual,
          lastSeen: current.lastSeen,
        );
  }

  RendererException _refused(String action, String message) =>
      RendererException(RendererErrorKind.rejected, action, message: message);

  /// A join (`SetAVTransportURI x-rincon:` on the joiner) or leave (a member
  /// goes standalone; the coordinator hands the group to another room) of one
  /// room of the session's group. Neither touches the transport lane except a
  /// coordinator leave, which the client serialises against queue loads.
  /// Faults refresh the topology and are rethrown (the picker restores its
  /// button).
  Future<void> _runGroupOp(String bare, bool join, int gen) async {
    final link = _link;
    if (gen != _gen ||
        link == null ||
        _session.status != CastStatus.casting ||
        !_session.capabilities.groups) {
      return;
    }
    final action = join ? 'Join' : 'Leave';
    bool stale() =>
        gen != _gen || _disposed || _session.status != CastStatus.casting;
    late SonosTopology topology;
    SonosGroup? group;
    Future<void> read() async {
      try {
        topology = await link.topology(link.client.coordinator);
      } on Object catch (e) {
        if (stale()) return; // an error nobody is waiting for any more
        throw RendererException(
          RendererErrorKind.io,
          'Topology',
          message: '$e',
        );
      }
      group = topology.groups
          .where((g) => g.members.any((m) => m.uuid == link.client.coordinator))
          .firstOrNull;
    }

    await read();
    if (stale() || group == null) return;
    // A join targets the topology's coordinator and a leave that involves the
    // coordinator delegates from `link.client`: the topology must agree with
    // the client (the client or the read may be a step behind: look once more,
    // then refuse).
    bool unsure() => join
        ? group!.coordinatorUuid != link.client.coordinator
        : (bare == group!.coordinatorUuid || bare == link.client.coordinator) &&
              !(group!.coordinatorUuid == bare &&
                  link.client.coordinator == bare);
    if (unsure()) {
      await _pollNow();
      if (stale()) return;
      await read();
      if (stale() || group == null) return;
      if (unsure()) throw _refused(action, 'the group is changing');
    }
    final g = group!;
    final inGroup = g.rooms.any((m) => m.uuid == bare);
    final target = topology.rooms.where((m) => m.uuid == bare).firstOrNull;
    Future<void> Function() send;
    if (join) {
      final joiner = link.clients[bare];
      if (target == null || joiner == null) {
        throw _refused(action, 'not a room that can join');
      }
      if (inGroup) return;
      if (link.client.unverified) throw _refused(action, 'not our queue');
      requireSameSonosGeneration(target, g);
      send = () => joiner.setUri('x-rincon:${g.coordinatorUuid}', '');
    } else {
      if (!inGroup || g.rooms.length < 2) return;
      if (link.client.unverified) throw _refused(action, 'not our queue');
      if (bare == g.coordinatorUuid) {
        final next = g.rooms
            .where((m) => m.uuid != bare && link.clients.containsKey(m.uuid))
            .firstOrNull;
        if (next == null) throw _refused(action, 'no room to take the group');
        send = () => link.client.handOver(next.uuid);
      } else {
        final member = link.clients[bare];
        if (member == null) throw _refused(action, 'room not verified');
        send = () =>
            member.avAction('BecomeCoordinatorOfStandaloneGroup', const {});
      }
    }
    final before = {for (final m in g.rooms) m.uuid};
    final coordinatorLeave = !join && bare == g.coordinatorUuid;
    // What the topology shows once the operation took effect: the joiner in
    // the group, the leaver out of it (a coordinator that leaves and keeps the
    // queue only shrinks the group). Any other change is somebody else's.
    bool expected(Set<String> now) => join
        ? now.contains(bare)
        : !now.contains(bare) ||
              (coordinatorLeave && now.length < before.length);
    if (stale()) return;
    Object? fault;
    StackTrace? trace;
    // Another group: what was written to this one does not count for it.
    _written = null;
    _groupWrites++;
    try {
      await send();
    } on Object catch (e, st) {
      fault = e;
      trace = st;
      AppLogger.warning('Sonos $action $bare failed: $e');
    } finally {
      _groupWrites++;
    }
    if (stale()) return;
    // The topology may lag the reply: read up to three times until the
    // expected membership shows (a fault is read once; a timeout is an unknown
    // outcome, so it is read like a success).
    final timedOut =
        fault is RendererException && fault.kind == RendererErrorKind.timeout;
    var settled = false;
    for (var i = 0; i < (fault == null || timedOut ? 3 : 1) && !settled; i++) {
      if (i > 0) {
        await Future<void>.delayed(_groupSettle);
        if (stale()) return;
      }
      await _pollNow();
      if (stale()) return;
      final now = link.group?.rooms.map((m) => m.uuid).toSet();
      settled = now != null && expected(now);
    }
    if (fault != null && !(timedOut && settled)) {
      Error.throwWithStackTrace(fault, trace!);
    }
  }

  /// A topology tick that started after what was just written.
  Future<void> _pollNow() async {
    await _pollFlight;
    if (_pollFlight == null) _pollSonos();
    await _pollFlight;
  }

  /// One room's own volume. Not on the transport lane: it is the member's
  /// RenderingControl and touches no queue.
  // ponytail: not serialised with group volume writes; the next poll reads
  // back whatever the speakers ended at.
  @override
  Future<void> setMemberVolume(String deviceId, double volume) async {
    final sonos = _sonos;
    final s = _session;
    if (s.status != CastStatus.casting || sonos == null) return;
    final member = s.members.where((m) => m.deviceId == deviceId).firstOrNull;
    if (member == null || member.fixedVolume) return;
    final v = volume.clamp(0.0, 1.0);
    final gen = _gen;
    // Moves the group's level: the last one written to it no longer counts.
    _written = null;
    _volumeWrites++;
    try {
      await sonos.setRoomVolume(deviceId, v);
    } on Object catch (e) {
      AppLogger.debug('Sonos member volume failed: $e');
      return;
    } finally {
      _volumeWrites++;
    }
    if (gen != _gen || _disposed || _session.status != CastStatus.casting) {
      return;
    }
    _emit(
      _copy(
        _session,
        members: [
          for (final m in _session.members)
            if (m.deviceId == deviceId)
              CastGroupMember(
                deviceId: m.deviceId,
                name: m.name,
                volume: v,
                fixedVolume: m.fixedVolume,
              )
            else
              m,
        ],
      ),
    );
    // Moving a room moves the group's volume.
    _pollAfterWrite();
  }

  /// Takes over the level the renderer reports, and returns it: null when it
  /// did not answer ([within] the time a press or level gives it), or (a poll:
  /// without it) a press or write overtook it.
  Future<double?> _refreshVolume({Duration? within}) async {
    final gen = _gen;
    final writes = _volumeWrites;
    final read = _volumeReader?.call();
    final heard = await (within == null
        ? read
        : read?.timeout(within, onTimeout: () => null));
    final s = _session;
    if (gen != _gen ||
        _disposed ||
        s.status != CastStatus.casting ||
        heard == null ||
        within == null &&
            (_writingVolume || writes.isOdd || writes != _volumeWrites)) {
      return null;
    }
    // A Sonos group gains its volume in `_pollOnce` (its coordinator's output
    // may be fixed).
    if (!s.capabilities.volume && _link != null) return null;
    final volume = _volumeFrom(heard);
    if (volume != s.volume || !s.capabilities.volume) {
      _emit(
        _copy(
          s,
          volume: volume,
          capabilities: _with(s.capabilities, volume: true),
        ),
      );
    }
    return heard;
  }

  /// The session's volume for a level the renderer reports.
  double _volumeFrom(double heard) {
    final now = _now();
    final base = castVolumeBase(
      heard: heard,
      before: _heard,
      written: _written?.level,
      since: now.difference(_written?.at ?? now),
    );
    _heard = heard;
    // It went elsewhere: what was written no longer counts.
    if (base != _written?.level) _written = null;
    return base;
  }

  @override
  Future<void> applyProcessingNow() async {
    try {
      await _deck?.applyProcessingNow();
    } on Object catch (e) {
      AppLogger.warning('Apply now failed: $e'); // silent for the user
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _gen++;
    final transport = _transport;
    final sonos = _sonos;
    final castSession = _castSession;
    final castKey = _castKey;
    final render = _render;
    // The output is not left on a deck nobody controls any more.
    if (_switchAttempted) {
      unawaited(
        Future.sync(() => _switchOutput(null, play: false)).catchError(
          (Object e) => AppLogger.warning('Cast dispose hand-back: $e'),
        ),
      );
    }
    _release();
    unawaited(_closeRender(render));
    if (transport != null) {
      unawaited(transport.dispose().catchError((Object _) {}));
    }
    if (sonos != null) unawaited(_restoreSonos(sonos));
    if (castSession != null) {
      unawaited(
        _stopAppThenDispose(castSession, _session.device?.id, key: castKey),
      );
    } else {
      _revokeCastKey(castKey);
    }
    _discovery.dispose();
    _castDiscovery?.dispose();
    unawaited(_sessions.close());
    unawaited(_notices.close());
  }
}

/// The Cast receiver could not be reached (dial refused, launch or request
/// timed out): the one failure a connect may answer by trying UPnP (BE-26).
/// Anything else a Cast leg throws never falls back.
class _CastUnreachable implements Exception {
  const new(this.cause);
  final Object cause;

  @override
  String toString() => '$cause';
}

/// Direct mode was refused (the API key is rejected and iOS has no proxy).
class _DirectAborted implements Exception {
  const new({required this.noticed});

  /// An [ApiKeyNeeded] notice was already sent.
  final bool noticed;
}

const _sonosFetchCap = Duration(seconds: 2);

bool _osRenders() =>
    Platform.isLinux || Platform.isWindows || Platform.isAndroid;

/// How long a hand-back's receiver STOP may take in all before the session is
/// disposed (the hand-back itself waits only the stop cap).
const _stopChainCap = Duration(seconds: 5);

/// The session close inside the STOP chain, and how long a reconnect waits
/// for that whole chain.
const _disposeCap = Duration(seconds: 2);
const _stoppingWaitCap = Duration(seconds: 8);

/// A connect that lost its renderer: the event that did it.
class _LostWhileConnecting implements Exception {
  const new(this.event);

  final RemoteTransportEvent event;

  @override
  String toString() => 'The renderer was lost while connecting ($event)';
}

/// Another sender took the renderer over: whatever plays there is theirs, so
/// nothing of ours is stopped (our own evicted URIs are still ours).
bool _isForeign(RemoteTransportEvent? event) =>
    event is RemoteExternalTakeover && !event.ownContent;

String _bareId(String id) => id.startsWith('uuid:') ? id.substring(5) : id;

/// What one Sonos connect verified: the speakers whose own description
/// answered, by bare id (an unverified room is absent everywhere), their
/// inner clients, and the client that follows the coordinator.
class _SonosLink {
  new(this._io);

  final SsdpIo _io;
  final found = <String, FoundRenderer>{};

  /// Where each room's description was fetched and answered as that room.
  final at = <String, Uri>{};
  final clients = <String, RendererClient>{};
  List<SonosMember> rooms = const [];
  late SonosRendererClient client;
  late Uri coordinatorAt;
  late Set<InternetAddress> peers;

  /// The connect had the `no_volume` flag: the group never gains a volume.
  bool noVolume = false;

  /// Topology reads of the session's poll (clone diagnostics).
  int topologyPolls = 0;

  /// The addresses the rooms were verified at, never discovery's later ones.
  Set<InternetAddress> get verifiedAddresses => {
    for (final r in found.keys) ?InternetAddress.tryParse(at[r]?.host ?? ''),
  };

  /// The coordinator's generation (S1 plays far fewer formats).
  bool get coordinatorIsS1 =>
      group?.members
          .where((m) => m.uuid == client.coordinator)
          .firstOrNull
          ?.s1 ??
      false;

  /// Null: the topology was unavailable, our room is alone.
  SonosGroup? group;

  /// The one topology read (the client's hook and the connect): [first] is
  /// asked first (the live coordinator), then at most one other verified
  /// speaker.
  Future<SonosTopology> topology(String first) async {
    final asked = [
      ?found[first],
      for (final e in found.entries)
        if (e.key != first) e.value,
    ].take(2);
    Object last = StateError('No verified speaker to ask');
    for (final speaker in asked) {
      try {
        return parseZoneGroupState(await _io.zoneGroupState(speaker));
      } on Object catch (e) {
        last = e;
      }
    }
    throw StateError('Topology unavailable: $last');
  }

  /// [room] as the session sees it: with its group as the topology has it.
  CastDevice deviceOf(CastDevice room) {
    final g = group;
    if (g == null) return room;
    return CastDevice(
      id: room.id,
      name: room.name,
      kind: room.kind,
      manual: room.manual,
      lastSeen: room.lastSeen,
      issue: room.issue,
      group: CastGroupInfo(
        id: g.id,
        coordinatorId: 'uuid:${g.coordinatorUuid}',
        memberIds: [
          for (final m in g.rooms)
            if (found.containsKey(m.uuid)) 'uuid:${m.uuid}',
        ],
      ),
    );
  }
}

/// The IPv4 literal host of [location], null for names, IPv6 and no location.
String? _ipv4Host(Uri? location) {
  final host = location?.host;
  final address = host == null ? null : InternetAddress.tryParse(host);
  return address?.type == InternetAddressType.IPv4 ? host : null;
}

/// One entry per TV that answers both protocols (BE-26): the Cast receiver and
/// the plain UPnP renderer that are the only ones of their kind on one IPv4
/// host become the Cast entry with the UPnP one as its `alt`. Never Sonos,
/// Cast groups, rooms needing the user, or hosts with two of a kind. Entries
/// alone on their host carry the host as `mergeKey`, so a row's key survives
/// one side expiring. ponytail: host-only keying also merges a PC running
/// both a Cast receiver and a DLNA app; a multi-NIC TV announcing different
/// IPs per protocol stays two rows. Upgrade: compare friendly names.
@visibleForTesting
List<CastDevice> mergeDualDevices(
  List<CastDevice> upnp,
  List<CastDevice> cast,
  Uri? Function(String id) locationOf,
  bool Function(String id) isGroup,
) {
  String? hostOf(CastDevice d, {required bool isCast}) {
    final plain = isCast
        ? d.kind == CastDeviceKind.cast && !isGroup(d.id)
        : d.kind == CastDeviceKind.upnp && d.issue == null;
    return plain ? _ipv4Host(locationOf(d.id)) : null;
  }

  final upnpHosts = <String, List<CastDevice>>{};
  final castHosts = <String, List<CastDevice>>{};
  for (final d in upnp) {
    if (hostOf(d, isCast: false) case final h?) {
      (upnpHosts[h] ??= []).add(d);
    }
  }
  for (final d in cast) {
    if (hostOf(d, isCast: true) case final h?) (castHosts[h] ??= []).add(d);
  }
  String? keyOf(Map<String, List<CastDevice>> side, String? host) =>
      host != null && side[host]?.length == 1 ? host : null;
  CastDevice keyed(CastDevice d, String? key) => key == null
      ? d
      : CastDevice(
          id: d.id,
          name: d.name,
          kind: d.kind,
          lastSeen: d.lastSeen,
          manual: d.manual,
          group: d.group,
          issue: d.issue,
          mergeKey: key,
        );
  final rows = <CastDevice>[];
  for (final d in upnp) {
    final host = hostOf(d, isCast: false);
    final key = keyOf(upnpHosts, host);
    // Merged: the Cast entry below carries it as its alt.
    if (key == null || keyOf(castHosts, host) == null) rows.add(keyed(d, key));
  }
  for (final d in cast) {
    final host = hostOf(d, isCast: true);
    final key = keyOf(castHosts, host);
    final other = key == null ? null : upnpHosts[key]?.firstOrNull;
    if (key == null || other == null || keyOf(upnpHosts, key) == null) {
      rows.add(keyed(d, key));
      continue;
    }
    rows.add(
      CastDevice(
        id: d.id,
        name: d.name,
        kind: d.kind,
        lastSeen: d.lastSeen,
        manual: d.manual || other.manual,
        mergeKey: key,
        alt: other,
      ),
    );
  }
  return rows;
}
