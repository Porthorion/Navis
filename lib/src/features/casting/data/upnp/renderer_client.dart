import 'dart:async';

import 'package:navis/src/features/casting/data/upnp/last_change.dart';
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

/// Why a renderer call failed. UPnP error codes: 401 (invalid action) and 602
/// (optional action not implemented) are [notImplemented]; 501 (action failed)
/// and 701 (transition not available) are [transient]; any other code is
/// [rejected] with `code` set.
enum RendererErrorKind { notImplemented, transient, rejected, timeout, io }

class RendererException implements Exception {
  const new(this.kind, this.action, {this.code, this.message});

  final RendererErrorKind kind;
  final String action;

  /// The UPnP error code, for the kinds that came from a SOAP fault.
  final int? code;
  final String? message;

  @override
  String toString() =>
      'RendererException(${kind.name}, $action, code: $code, $message)';
}

typedef RendererPosition = ({
  Duration? position,
  Duration? duration,
  String? trackUri,
});
typedef RendererMedia = ({String? currentUri, String? nextUri});

/// Renderer replies can echo a whole HTML page; keep the head of it.
String _capped(String s) => s.length <= 500 ? s : s.substring(0, 500);

/// Runs [call] for [action] under [timeout] and fails only as a
/// [RendererException]: SOAP faults by UPnP error code, a stall as
/// [RendererErrorKind.timeout], anything else as io. Shared by every renderer
/// client.
Future<T> cappedRendererCall<T>(
  String action,
  Duration timeout,
  Future<T> Function() call,
) async {
  try {
    return await call().timeout(timeout);
  } on RendererException {
    rethrow;
  } on UPnPException catch (e) {
    throw RendererException(
      switch (e.errorCode) {
        401 || 602 => RendererErrorKind.notImplemented,
        501 || 701 => RendererErrorKind.transient,
        _ => RendererErrorKind.rejected,
      },
      action,
      code: e.errorCode,
    );
  } on TimeoutException {
    throw RendererException(
      RendererErrorKind.timeout,
      action,
      message: 'no answer in ${timeout.inMilliseconds} ms',
    );
  } on Exception catch (e) {
    throw RendererException(
      RendererErrorKind.io,
      action,
      message: _capped(redactCredentialQueryParameters(e.toString())),
    );
  }
}

/// The cap on SetAVTransportURI. A TV (Samsung) fetches the proxied URL inside
/// that call, and the phone server waits up to 15 s for the upstream's headers
/// (`cast_media_server.dart`), so a dead upstream surfaces as the server's 502
/// first; the package's own per-action limit is 30 s, above this.
// ponytail: connect 15 s + headers 15 s (+ a redirect hop) can exceed 20 s;
// an upstream that slow stays a failure.
const rendererLoadTimeout = Duration(seconds: 20);

const _groupRenderingControl =
    'urn:schemas-upnp-org:service:GroupRenderingControl:1';

typedef _VolumeRange = ({int min, int max, int step});
const _defaultRange = (min: 0, max: 100, step: 1);

/// The app's narrow view of a UPnP `MediaRenderer`: AVTransport,
/// RenderingControl volume and the ConnectionManager sink list, each call
/// capped at [timeout] and failing only as a [RendererException]. The package
/// opens a fresh `HttpClient` per action; a capped call abandons it to its own
/// 30 s limit.
// ponytail: no keep-alive; an in-house SOAP client replaces the package here.
class RendererClient {
  new(
    this._renderer, {
    this.timeout = const Duration(seconds: 3),
    this._contentDirectory,
    this._loadTimeout = rendererLoadTimeout,
  });

  final MediaRenderer _renderer;
  final Duration timeout;
  final Duration _loadTimeout;

  /// The `ContentDirectory` of a Sonos speaker's embedded MediaServer (a
  /// sibling of the renderer, so it is passed in); only [RendererRawActions]
  /// uses it.
  final Service? _contentDirectory;
  _VolumeRange? _volumeRange;

  /// The last fraction the renderer took. A coarse range snaps it (0.45 of
  /// 0..10 is 5), so [volume] answers it while the renderer is still where it
  /// put it: small steps down from a read level would otherwise never leave
  /// that unit.
  double? _lastSet;

  /// The last raw level read, and the one read before the last set until
  /// another is seen: a renderer coarser than it declares rounds a small step
  /// back to it, and [volume] then answers [_lastSet] too.
  int? _lastRaw;
  int? _rawBeforeSet;

  /// The AVTransport `eventSubURL` resolved against `URLBase`; null unless it
  /// is an http URL on the scheme, host and port the description was fetched
  /// from (the app subscribes to it, so neither `URLBase` nor the URL may
  /// point elsewhere).
  Uri? get eventSubUrl {
    final path = _renderer.avTransport?.eventSubUrl?.trim();
    if (path == null || path.isEmpty) return null;
    final url = _onOrigin(_renderer.urlBase ?? _renderer.url, path);
    return url?.scheme == 'http' ? url : null;
  }

  /// [path] resolved against [base] (the way the package resolves service
  /// URLs), or null when it leaves the description's scheme, host and port:
  /// the renderer is the one party that must not pick where the app's
  /// requests go.
  Uri? _onOrigin(String? base, String path) {
    final location = _renderer.url;
    if (location == null || base == null) return null;
    try {
      final at = Uri.parse(location);
      final url = Uri.parse(base).resolve(path);
      return url.scheme == at.scheme &&
              url.host == at.host &&
              url.port == at.port
          ? url
          : null;
    } on FormatException {
      return null;
    }
  }

  /// [service] for [action], or a [RendererException]: notImplemented when
  /// absent, io when its controlURL leaves the description's origin.
  T _service<T extends Service>(T? service, String action) {
    if (service == null) {
      throw RendererException(RendererErrorKind.notImplemented, action);
    }
    if (_onOrigin(service.device.urlBase, service.controlUrl ?? '') != null) {
      return service;
    }
    throw RendererException(
      RendererErrorKind.io,
      action,
      message: 'controlURL names another host',
    );
  }

  AvTransportService _av(String action) =>
      _service(_renderer.avTransport, action);

  Future<T> _call<T>(String action, Future<T> Function() call) =>
      cappedRendererCall(action, timeout, call);

  /// Under [_loadTimeout], not [timeout]: the renderer may fetch [uri] before
  /// it answers. SetNext (an empty clear, or a push the poll retries) and every
  /// other action keep [timeout].
  Future<void> setUri(String uri, String didl) => cappedRendererCall(
    'SetAVTransportURI',
    _loadTimeout,
    () => _av('SetAVTransportURI').setAVTransportURI(uri, metadata: didl),
  );

  Future<void> setNext(String uri, String didl) => _call(
    'SetNextAVTransportURI',
    () =>
        _av('SetNextAVTransportURI').setNextAVTransportURI(uri, metadata: didl),
  );

  Future<void> play() => _call('Play', () => _av('Play').play());

  Future<void> pause() => _call('Pause', () => _av('Pause').pause());

  Future<void> stop() => _call('Stop', () => _av('Stop').stop());

  Future<void> seek(Duration position) {
    final s = position.isNegative ? 0 : position.inSeconds;
    final target =
        '${s ~/ 3600}:${(s ~/ 60 % 60).toString().padLeft(2, '0')}:'
        '${(s % 60).toString().padLeft(2, '0')}';
    return _call('Seek', () => _av('Seek').seek(SeekMode.relTime, target));
  }

  Future<RendererPosition> positionInfo() => _call('GetPositionInfo', () async {
    final p = await _av('GetPositionInfo').getPositionInfo();
    return (
      position: parseUpnpTime(p.relTime),
      duration: parseUpnpTime(p.trackDuration),
      trackUri: p.trackURI,
    );
  });

  Future<TransportInfo> transportInfo() => _call(
    'GetTransportInfo',
    () => _av('GetTransportInfo').getTransportInfo(),
  );

  Future<RendererMedia> mediaInfo() => _call('GetMediaInfo', () async {
    final m = await _av('GetMediaInfo').getMediaInfo();
    return (currentUri: m.currentURI, nextUri: m.nextURI);
  });

  /// `CurrentTransportActions` as spelled; match case-insensitively.
  Future<List<String>> actions() => _call(
    'GetCurrentTransportActions',
    () => _av('GetCurrentTransportActions').getCurrentTransportActions(),
  );

  /// The ConnectionManager sink list (empty when none parse).
  Future<List<ProtocolInfo>> sinkProtocols() =>
      _call('GetProtocolInfo', () async {
        final cm = _service(_renderer.connectionManager, 'GetProtocolInfo');
        return (await cm.getProtocolInfo()).sink;
      });

  /// The `Volume` range from the RenderingControl SCPD, fetched once. A
  /// failed or range-less SCPD gives 0..100 for this call only.
  Future<_VolumeRange> _range() async {
    if (_volumeRange case final cached?) return cached;
    final ServiceDescription desc;
    try {
      final rc = _rc('GetServiceDescription');
      // The SCPD GET goes where SCPDURL points: same origin rule as control.
      if (_onOrigin(rc.device.urlBase, rc.url ?? '') == null) {
        return _defaultRange;
      }
      desc = await _call('GetServiceDescription', rc.getDescription);
    } on RendererException {
      return _defaultRange;
    }
    final range = desc.stateVariables
        .where((v) => v.name == 'Volume')
        .firstOrNull
        ?.xml
        .getElement('allowedValueRange');
    if (range == null) return _volumeRange = _defaultRange;
    int number(String tag, int fallback) =>
        int.tryParse(range.getElement(tag)?.innerText.trim() ?? '') ?? fallback;
    final min = number('minimum', 0);
    final max = number('maximum', 100);
    final step = number('step', 1);
    return _volumeRange = max > min && step > 0
        ? (min: min, max: max, step: step)
        : _defaultRange;
  }

  RenderingControlService _rc(String action) =>
      _service(_renderer.renderingControl, action);

  /// Receiver volume as 0..1 of the renderer's own range.
  Future<double> volume() async {
    final range = await _range();
    final raw = await _call('GetVolume', () => _rc('GetVolume').getVolume());
    if (raw < 0) {
      throw const RendererException(
        RendererErrorKind.io,
        'GetVolume',
        message: 'unparsable volume',
      );
    }
    _lastRaw = raw;
    if (raw != _rawBeforeSet) _rawBeforeSet = null;
    final level = ((raw - range.min) / (range.max - range.min)).clamp(0.0, 1.0);
    final last = _lastSet;
    if (last == null) return level;
    // 0.1: no real unit is coarser, and a big set that did not land (or was
    // undone on the renderer) must not count as the level.
    final rounded = _rawBeforeSet != null && (last - level).abs() < 0.1;
    return rounded || _toRaw(last, range) == raw ? last : level;
  }

  /// [fraction] mapped onto [range] and snapped to its step.
  static int _toRaw(double fraction, _VolumeRange range) {
    // 1.0 is the range max even when the step does not divide the range.
    if (fraction >= 1.0) return range.max;
    final scaled =
        (fraction * (range.max - range.min) / range.step).round() * range.step;
    return (range.min + scaled).clamp(range.min, range.max);
  }

  /// Sets [fraction] (0..1, clamped) mapped onto the renderer's range and
  /// snapped to its step.
  Future<void> setVolume(double fraction) async {
    final range = await _range();
    final f = fraction.clamp(0.0, 1.0);
    final before = _lastRaw;
    final desired = _toRaw(f, range);
    await _call('SetVolume', () => _rc('SetVolume').setVolume(volume: desired));
    // Only a set the renderer took: a failed one is never the level.
    _lastSet = f;
    _rawBeforeSet = before;
  }
}

/// Raw actions for the Sonos client (queue edits, `GetPositionInfo` with
/// `Track`, `Browse Q:0`), kept off [RendererClient]'s interface so the
/// scripted fakes stay valid. They run through the same origin check and
/// capped, typed-error path as the typed calls.
extension RendererRawActions on RendererClient {
  /// AVTransport [action] with `InstanceID` 0 first, then [args] in the order
  /// given (Sonos rejects a missing or reordered argument). Returns the out
  /// arguments.
  Future<Map<String, String>> avAction(
    String action,
    Map<String, String> args,
  ) => _call(
    action,
    () => _av(action).invokeAction(action, {'InstanceID': '0', ...args}),
  );

  /// RenderingControl [action] with `InstanceID` 0 first, then [args].
  Future<Map<String, String>> rcAction(
    String action,
    Map<String, String> args,
  ) => _call(
    action,
    () => _rc(action).invokeAction(action, {'InstanceID': '0', ...args}),
  );

  /// `GroupRenderingControl` (an untyped service of the Sonos renderer)
  /// [action] with `InstanceID` 0 first, then [args].
  Future<Map<String, String>> groupRcAction(
    String action,
    Map<String, String> args,
  ) => _call(
    action,
    () => _service(
      _renderer.services
          .where((s) => s.type == _groupRenderingControl)
          .firstOrNull,
      action,
    ).invokeAction(action, {'InstanceID': '0', ...args}),
  );

  /// `ContentDirectory.Browse` with [args] as given.
  Future<Map<String, String>> browse(Map<String, String> args) => _call(
    'Browse',
    () => _service(_contentDirectory, 'Browse').invokeAction('Browse', args),
  );
}
