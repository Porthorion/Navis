// ignore_for_file: experimental_member_use, StreamAudioSource is the contract this server serves.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder, Uint8List;

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/api/http_client_factory.dart';
import 'package:navis/src/features/casting/data/icy_stream.dart';
import 'package:navis/src/features/casting/data/station_stream_resolver.dart';
import 'package:navis/src/features/downloads/data/android_saf_storage.dart';
import 'package:navis/src/features/player/data/lock_cache_follower_source.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/file_utils.dart';
import 'package:navis/src/utils/lan_http.dart';

/// Why [CastMediaServer.openSession] refused.
enum CastServerFailure {
  /// Only IPv4 renderers are supported in 1.6.
  ipv6Unsupported,

  /// The renderer did not accept a TCP connection.
  rendererUnreachable,

  /// The route to the renderer leaves through a non-private address (for
  /// example cellular), which must never carry a listener.
  publicBindAddress,

  /// The renderer itself is not on a private network.
  publicRenderer,
}

/// Whether a queue entry is a live radio station (never relayed as a file,
/// never rendered).
bool isRadioItem(MediaItem? item) =>
    item?.extras?['isRadio'] == true ||
    (item?.id.startsWith('radio:') ?? false);

class CastServerException implements Exception {
  const new(this.failure);
  final CastServerFailure failure;

  @override
  String toString() => 'CastServerException(${failure.name})';
}

/// Why a [CastMediaSession] ended.
enum CastMediaSessionEnd {
  /// [CastMediaSession.close] was called.
  closed,

  /// The listener died underneath the session.
  sessionLost,
}

typedef _Fetch = Future<StreamAudioResponse> Function(
  int? start,
  int? endExclusive,
  Future<void> cancelled,
);

/// The late-bound tail of a composite entry: bytes `[start, length)` are
/// decided the first time a read needs one (the lock). [lock] returns the
/// replacement bytes (exactly `length - start` of them) or null for the plain
/// tail; the session calls it at most once per entry and keeps the answer, so
/// a locked slot serves the same bytes to every later Range. An error or a
/// wrong size counts as plain (the lock never throws into a response).
class CastTail {
  const new({
    required this.start,
    required this.lock,
    this.lockTimeout = const Duration(seconds: 15),
  });

  final int start;
  final Future<Uint8List?> Function() lock;

  /// A lock that takes longer counts as plain (a hung lock never pins a
  /// connection slot). Distinct from the pacing `maxWait`: a real lock can
  /// wait for a head render and a mix.
  final Duration lockTimeout;
}

/// Hands a composite entry's bytes out no faster than the renderer plays
/// them: a request that began at byte `requestStart` is sent only up to
/// `allowedEnd(requestStart)` (exclusive). A wait for more allowance polls
/// every [poll] and gives up after [maxWait], then serves the next chunk, so
/// a renderer-initiated seek or a stuck playhead never deadlocks a socket.
/// [farFromTail] says the playhead is more than lead + 2 s before the tail
/// (a token that is not the current one has no playhead: it answers true, it
/// is always far): only then, while the slot is unlocked, is a request that starts in the
/// last 64 KiB a probe, served plain at once without locking or waiting.
class CastPacing {
  const new({
    required this.allowedEnd,
    this.farFromTail,
    this.poll = const Duration(milliseconds: 250),
    this.maxWait = const Duration(seconds: 5),
  });

  final int Function(int requestStart) allowedEnd;
  final bool Function()? farFromTail;
  final Duration poll;
  final Duration maxWait;
}

/// A read-only snapshot of a session's counters, for diagnostics.
class CastServerStats {
  const new({
    required this.requests,
    required this.notFound,
    required this.bytes,
    required this.upstreamRequests,
    required this.wrongPeerDrops,
    this.upstreamFailures = 0,
    this.ranged = 0,
    this.head = 0,
    this.revocations = 0,
    this.kindCounts = const {},
  });

  /// Requests from the renderer that reached the HTTP layer.
  final int requests;

  /// Of those, the ones answered with the bare 404.
  final int notFound;

  /// Body bytes written to the renderer.
  final int bytes;

  /// Fetches started against a registered upstream origin.
  final int upstreamRequests;

  /// Connections dropped at accept because the peer was not the renderer.
  final int wrongPeerDrops;

  /// Live relays refused or failed (HLS or playlist type, non-2xx).
  final int upstreamFailures;

  /// Of the served requests, the ones carrying a `Range` header.
  final int ranged;

  /// Of the served requests, the `HEAD` ones.
  final int head;

  /// Entries removed by [CastMediaSession.unregister].
  final int revocations;

  /// Registrations per kind: `file`, `content`, `source`, `upstream`, `live`, `art`.
  final Map<String, int> kindCounts;
}

/// The outcome of [CastMediaSession.registerQueueSource].
sealed class CastSourceRegistration {
  const new();
}

final class CastSourceRegistered extends CastSourceRegistration {
  const new(this.url);
  final Uri url;
}

/// A queue entry the proxy cannot serve (HLS, radio, an unknown source kind).
final class CastSourceUnsupported extends CastSourceRegistration {
  const new(this.reason);
  final String reason;
}

class _Entry {
  new(this.mime, this.fetch, {this.live = false});
  final String mime;
  final _Fetch fetch;

  /// A live station: the renderer's Range is ignored (always 200 whole) and
  /// the content type is the upstream's.
  final bool live;

  /// Cutters of this live entry's in-flight responses: `unregister` runs
  /// them, since a live response never finishes by itself.
  final cutters = <void Function()>{};

  /// Set by `unregister`: a response that detaches after it (no cutter was
  /// registered yet) cuts itself.
  bool revoked = false;

  /// Body bytes written to renderers for this entry (a fresh registration
  /// starts at 0).
  int served = 0;

  /// The DIDL's 4th `protocolInfo` field, echoed as `contentFeatures.dlna.org`
  /// (with `transferMode.dlna.org: Streaming`) on every 200/206; null sends
  /// neither. See `CastMediaSession.setDlnaFeatures`.
  String? dlnaFeatures;
}

/// One raw GENA `NOTIFY`: the `SID` and `SEQ` headers (`''` and `-1` when
/// missing or unparseable) and the undecoded-as-XML body.
typedef CastGenaNotification = ({String sid, int seq, String body});

/// The largest `NOTIFY` body read; a bigger one is answered 413.
const _genaMaxBody = 64 * 1024;

/// The memoized lock of a [CastTail] on one entry.
class _TailSlot {
  new(this._tail, this._length, this._timeout);

  final CastTail _tail;
  final int _length;

  /// A lock that takes longer counts as plain (a hung lock never pins a
  /// connection slot).
  final Duration _timeout;
  Future<Uint8List?>? _decided;

  int get start => _tail.start;
  bool get locked => _decided != null;

  Future<Uint8List?> decide() => _decided ??= () async {
    try {
      final bytes = await _tail.lock().timeout(_timeout);
      if (bytes == null || bytes.length == _length - start) return bytes;
      AppLogger.debug('Cast tail slot: ${bytes.length} bytes, plain tail');
    } on Object catch (e) {
      AppLogger.debug('Cast tail slot lock failed (${e.runtimeType}), plain');
    }
    return null;
  }();
}

class _RangeNotSatisfiable implements Exception {
  const new(this.length);
  final int? length;
}

/// Serves a cast session's registered media to one renderer on the LAN.
abstract final class CastMediaServer {
  /// Binds the address the OS routes to [renderer] (never a wildcard), on an
  /// ephemeral port. [advertiseHost] only changes the host in minted URLs
  /// (an emulator reaching the host through a port redirect).
  ///
  /// Throws [CastServerException] for an IPv6 or unreachable renderer, or a
  /// route through a public address.
  static Future<CastMediaSession> openSession({
    required InternetAddress renderer,
    required int rendererPort,
    InternetAddress? advertiseHost,
    int maxConnections = 8,
    Duration headerTimeout = const Duration(seconds: 10),
    @visibleForTesting
    Future<InternetAddress> Function(InternetAddress renderer, int port)?
    localAddressOf,
  }) async {
    if (renderer.type != InternetAddressType.IPv4) {
      throw const CastServerException(CastServerFailure.ipv6Unsupported);
    }
    if (!isPrivateLanAddress(renderer)) {
      throw const CastServerException(CastServerFailure.publicRenderer);
    }
    if (rendererPort < 1 || rendererPort > 65535) {
      throw const CastServerException(CastServerFailure.rendererUnreachable);
    }
    final InternetAddress local;
    try {
      local = await (localAddressOf ?? castRoutedAddress)(
        renderer,
        rendererPort,
      );
    } on CastServerException {
      rethrow;
    } on Exception {
      throw const CastServerException(CastServerFailure.rendererUnreachable);
    }
    if (local.type != InternetAddressType.IPv4 || !isPrivateLanAddress(local)) {
      throw const CastServerException(CastServerFailure.publicBindAddress);
    }
    final session = CastMediaSession._(
      renderer: renderer,
      advertiseHost: advertiseHost ?? local,
      bindPrefix: local is InterfaceAddress
          ? local.prefixLength
          : local.isLoopback
          ? 8
          : 32,
      maxConnections: maxConnections,
      headerTimeout: headerTimeout,
    );
    await session._listen(local);
    return session;
  }
}

/// The local address the OS routes to the renderer (multi-NIC, VPN, cellular).
///
/// Dart exposes no local address for a connected client socket (its `address`
/// is the remote one), so this lists the private IPv4 interface addresses
/// (loopback only for a loopback renderer, link-local only for a link-local
/// one), ranks them (physical first, then closeness to [renderer]) and probes
/// each with a connect from that source address. Throws [CastServerException]
/// (`publicBindAddress`) when no candidate exists. A probe error that says the
/// source cannot route tries the next candidate; a timeout or refusal means
/// the route is right and the renderer is not answering, so it is rethrown.
Future<InternetAddress> castRoutedAddress(
  InternetAddress renderer,
  int port, {
  @visibleForTesting Future<List<NetworkInterface>> Function()? listInterfaces,
  @visibleForTesting
  Future<Socket> Function(
    InternetAddress host,
    int port,
    InternetAddress source,
    Duration timeout,
  )?
  connect,
}) async {
  final interfaces = await (listInterfaces ?? _listIPv4Interfaces)();
  final candidates = rankCastBindCandidates(renderer, [
    for (final i in interfaces)
      for (final a in i.addresses)
        if (a.type == InternetAddressType.IPv4 &&
            isPrivateLanAddress(a) &&
            (!a.isLoopback || renderer.isLoopback) &&
            (!a.isLinkLocal || renderer.isLinkLocal))
          (name: i.name, address: a, prefix: a.prefixLength),
  ]);
  if (candidates.isEmpty) {
    throw const CastServerException(CastServerFailure.publicBindAddress);
  }
  SocketException? lastError;
  // ponytail: only the first 3 candidates, so the worst case is 3 x 5 s.
  for (final candidate in candidates.take(3)) {
    try {
      final probe = await (connect ?? _connectFrom)(
        renderer,
        port,
        candidate,
        const Duration(seconds: 5),
      );
      probe.destroy();
      return candidate;
    } on SocketException catch (error) {
      // Strong-host Windows and Android per-UID VPN routing can refuse a
      // wrong source: try the next one. A timeout or refusal ends the search.
      if (_isTimeoutOrRefused(error)) rethrow;
      lastError = error;
    }
  }
  throw lastError!;
}

Future<List<NetworkInterface>> _listIPv4Interfaces() => NetworkInterface.list(
  type: InternetAddressType.IPv4,
  includeLoopback: true,
  includeLinkLocal: true,
);

Future<Socket> _connectFrom(
  InternetAddress host,
  int port,
  InternetAddress source,
  Duration timeout,
) => Socket.connect(host, port, sourceAddress: source, timeout: timeout);

/// The route is right but the renderer does not answer. Refused: errno 111
/// Linux/Android, 61 macOS/iOS, 10061 Windows. Timed out: Dart's own connect
/// timeout (no OS error) or errno 110, 60, 10060. Host unreachable or down
/// after the ARP wait: 113/112 Linux, 65/64 macOS, 10065/10064 Windows (a
/// wrong source fails with 101 or 99 instead).
bool _isTimeoutOrRefused(SocketException e) {
  final code = e.osError?.errorCode;
  return switch (code) {
    111 || 61 || 10061 || 110 || 60 || 10060 => true,
    113 || 112 || 65 || 64 || 10065 || 10064 => true,
    null => e.message.toLowerCase().contains('timed out'),
    _ => false,
  };
}

int _sharedPrefixBits(InternetAddress a, InternetAddress b) {
  final x = a.rawAddress;
  final y = b.rawAddress;
  var bits = 0;
  for (var i = 0; i < x.length && i < y.length; i++) {
    final diff = x[i] ^ y[i];
    if (diff == 0) {
      bits += 8;
      continue;
    }
    return bits + 8 - diff.bitLength;
  }
  return bits;
}

/// Whether [peer] may join a session's peer set: a private IPv4 address
/// (loopback only for a loopback renderer, link-local only for a link-local
/// one, as in [castRoutedAddress]) on the subnet of the session's [bind]
/// address ([bindPrefix] bits), other than the bind address itself or, for a
/// prefix of 30 or less, the subnet's network and broadcast addresses.
/// Nothing is derived from the [renderer]'s address. An unknown prefix (0)
/// admits nothing.
///
/// ponytail: a prefix comparison, not a route query; a household on a routed
/// subnet other than the bind's is refused. Upgrade: a real route probe,
/// during S2 verification.
@visibleForTesting
bool castPeerAdmissible(
  InternetAddress peer, {
  required InternetAddress renderer,
  required InternetAddress bind,
  required int bindPrefix,
}) {
  if (peer.type != InternetAddressType.IPv4 ||
      !isPrivateLanAddress(peer) ||
      (peer.isLoopback && !renderer.isLoopback) ||
      (peer.isLinkLocal && !renderer.isLinkLocal) ||
      bindPrefix <= 0 ||
      _sharedPrefixBits(peer, bind) < bindPrefix ||
      peer.address == bind.address) {
    return false;
  }
  if (bindPrefix > 30) return true;
  final hostBits =
      peer.rawAddress.fold<int>(0, (n, b) => n << 8 | b) &
      ((1 << (32 - bindPrefix)) - 1);
  return hostBits != 0 && hostBits != (1 << (32 - bindPrefix)) - 1;
}

/// [candidates] ordered: those whose subnet contains [renderer] first, then
/// physical interfaces before virtual ones, then by the longest leading-bit
/// prefix shared with [renderer]; ties keep the given order.
///
/// ponytail: a routed renderer (no on-link candidate) relies on the name
/// heuristic, so casting to a routed subnet behind a VPN tunnel picks the
/// physical NIC; upgrade path is a platform route query.
@visibleForTesting
List<InternetAddress> rankCastBindCandidates(
  InternetAddress renderer,
  List<({String name, InternetAddress address, int prefix})> candidates,
) {
  int shared(InternetAddress a) => _sharedPrefixBits(a, renderer);

  final ranked = [
    for (var i = 0; i < candidates.length; i++)
      (
        index: i,
        onLink:
            candidates[i].prefix > 0 &&
            shared(candidates[i].address) >= candidates[i].prefix,
        virtual: _virtualInterface.hasMatch(candidates[i].name),
        bits: shared(candidates[i].address),
        address: candidates[i].address,
      ),
  ];
  ranked.sort(
    (a, b) => a.onLink != b.onLink
        ? (a.onLink ? -1 : 1)
        : a.virtual != b.virtual
        ? (a.virtual ? 1 : -1)
        : b.bits != a.bits
        ? b.bits - a.bits
        : a.index - b.index,
  );
  return [for (final r in ranked) r.address];
}

final _virtualInterface = RegExp(
  r'^(docker|br-|virbr|veth|vmnet|vboxnet|utun|tun|wg|zt|tailscale|'
  r'vethernet|vmware|virtualbox|lxcbr|podman|cni)',
  caseSensitive: false,
);

/// The accept loop of one session: admits or drops each raw connection
/// before any HTTP parsing.
class _AdmittingServerSocket extends StreamView<Socket>
    implements ServerSocket {
  new(this._socket, bool Function(Socket) admit) : super(_socket.where(admit));
  final ServerSocket _socket;

  @override
  int get port => _socket.port;

  @override
  InternetAddress get address => _socket.address;

  @override
  Future<ServerSocket> close() => _socket.close();
}

/// One open cast session: its token, its registered entries, its listener.
///
/// The peer-IP check against the renderer is the security barrier: the path
/// token is readable by anyone on the LAN who asks the renderer for its URL.
/// Every denial (wrong peer, token, entry or method) is the same empty 404.
class CastMediaSession {
  new _({
    required this._renderer,
    required this._advertiseHost,
    required this._bindPrefix,
    required this._maxConnections,
    required this._headerTimeout,
  });

  final InternetAddress _renderer;
  final InternetAddress _advertiseHost;
  final int _bindPrefix;
  final int _maxConnections;
  final Duration _headerTimeout;
  final _random = Random.secure();
  final _entries = <String, _Entry>{};
  final _gena = <String, StreamController<CastGenaNotification>>{};
  var _genaInFlight = 0;
  final _detached = <Socket>{};
  final _headerTimers = <String, Timer>{};
  final _ended = Completer<CastMediaSessionEnd>();
  late final String _token = _randomId(32);
  late final HttpServer _server;
  late final ServerSocket _socket;
  late final int _port;
  // autoUncompress would add Accept-Encoding and break byte ranges.
  final HttpClient _client = createNavisHttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 15);
  bool _closed = false;
  Future<void>? _closing;
  int _requests = 0;
  int _notFound = 0;
  int _bytes = 0;
  int _upstreamRequests = 0;
  int _wrongPeerDrops = 0;
  // Immutable, swapped whole by setPeers; the renderer is never in it.
  Set<String> _peers = const {};
  int _upstreamFailures = 0;
  int _maxHeaderWaitMs = 0;
  int _ranged = 0;
  int _head = 0;
  int _revocations = 0;
  final _kindCounts = <String, int>{};

  /// Runs after a connection is detached, before it is tracked.
  @visibleForTesting
  Future<void> Function()? debugAfterDetach;

  /// The private address the listener is bound to.
  InternetAddress get address => _socket.address;

  /// The ephemeral port the listener is bound to.
  int get port => _port;

  CastServerStats get stats => CastServerStats(
    requests: _requests,
    notFound: _notFound,
    bytes: _bytes,
    upstreamRequests: _upstreamRequests,
    wrongPeerDrops: _wrongPeerDrops,
    upstreamFailures: _upstreamFailures,
    ranged: _ranged,
    head: _head,
    revocations: _revocations,
    kindCounts: Map.unmodifiable(_kindCounts),
  );

  /// Closes the listener without [close], as an OS reclaim would.
  @visibleForTesting
  Future<void> debugLoseListener() => _socket.close();

  /// Completes once, when the session ends.
  Future<CastMediaSessionEnd> get ended => _ended.future;

  String _randomId(int bytes) => base64Url
      .encode(List<int>.generate(bytes, (_) => _random.nextInt(256)))
      .replaceAll('=', '');

  Future<void> _listen(InternetAddress local) async {
    final socket = _socket = await ServerSocket.bind(local, 0);
    _port = socket.port;
    _server = HttpServer.listenOn(_AdmittingServerSocket(socket, _admit))
      ..serverHeader = null;
    _server.defaultResponseHeaders.clear();
    _server.listen(
      _onRequest,
      onDone: _lost,
      // An accept or connection error (a reset client) is not a lost listener.
      onError: (Object _) {},
    );
  }

  void _lost() {
    if (!_closed) unawaited(close(CastMediaSessionEnd.sessionLost));
  }

  bool _isAdmitted(String address) =>
      address == _renderer.address || _peers.contains(address);

  String _timerKey(InternetAddress address, int port) =>
      '${address.address}:$port';

  /// Admits [peers] besides the renderer (a Sonos group's other members, which
  /// may fetch right after a handover), replacing the previous set at once.
  /// Only [castPeerAdmissible] addresses are taken; the rest are dropped
  /// silently. A live response to a host no longer admitted is cut. A session
  /// that never calls this admits the renderer alone.
  void setPeers(Set<InternetAddress> peers) {
    if (_closed) return;
    _peers = Set.unmodifiable({
      for (final peer in peers)
        if (castPeerAdmissible(
          peer,
          renderer: _renderer,
          bind: address,
          bindPrefix: _bindPrefix,
        ))
          peer.address,
    });
    for (final socket in _detached.toList()) {
      try {
        if (_isAdmitted(socket.remoteAddress.address)) continue;
      } on SocketException {
        // Already gone.
      }
      socket.destroy();
    }
  }

  bool _admit(Socket socket) {
    // The security barrier: any other host is dropped before it can use a
    // connection slot, a timer or the HTTP parser. (Not Socket.done for the
    // count: it never completes for sockets HttpServer owns.)
    final String key;
    try {
      final admitted = _isAdmitted(socket.remoteAddress.address);
      if (!_closed && !admitted && _wrongPeerDrops++ == 0) {
        AppLogger.warning(
          'Cast media server: first connection dropped from '
          '${socket.remoteAddress.address} (not the renderer)',
        );
      }
      if (_closed ||
          !admitted ||
          _server.connectionsInfo().total + _detached.length >=
              _maxConnections) {
        socket.destroy();
        return false;
      }
      key = _timerKey(socket.remoteAddress, socket.remotePort);
    } on SocketException {
      socket.destroy();
      return false;
    }
    // One live connection per remote address and port: an earlier timer under
    // it belongs to a dead connection, and must neither fire nor be mistaken
    // for ours.
    _headerTimers.remove(key)?.cancel();
    late final Timer timer;
    timer = Timer(_headerTimeout, () {
      if (identical(_headerTimers[key], timer)) _headerTimers.remove(key);
      socket.destroy();
    });
    _headerTimers[key] = timer;
    return true;
  }

  Uri _mint(String key) => Uri(
    scheme: 'http',
    host: _advertiseHost.address,
    port: _port,
    path: '/c/$_token/$key',
  );

  Uri _register(
    String kind,
    String name,
    String format,
    String mime,
    _Fetch fetch, {
    bool live = false,
  }) {
    if (_closed) throw StateError('Cast media session is closed');
    _kindCounts.update(kind, (n) => n + 1, ifAbsent: () => 1);
    final key = '${_randomId(16)}.${safeFileExtension(format)}';
    final entryKey = name.isEmpty ? key : '$name/$key';
    _entries[entryKey] = _Entry(mime, fetch, live: live);
    return _mint(entryKey);
  }

  /// A callback URL the renderer's `NOTIFY` events go to, and their raw
  /// stream (events arriving while nobody listens are dropped, answered 200
  /// all the same: the subscriber sees the SEQ gap and resyncs; closed by
  /// [unregister] or [close]).
  /// Only `NOTIFY` from the renderer on this exact path is read: at most 64
  /// KiB, answered 200 empty, never parsed here and never gated on `SID`
  /// (the subscriber filters). At most half the connection slots can be
  /// busy with `NOTIFY` at once, so media requests are never starved.
  ({Uri url, Stream<CastGenaNotification> events}) registerGena() {
    if (_closed) throw StateError('Cast media session is closed');
    _kindCounts.update('gena', (n) => n + 1, ifAbsent: () => 1);
    final id = _randomId(16);
    final controller = StreamController<CastGenaNotification>();
    _gena[id] = controller;
    return (url: _mint('gena/$id'), events: controller.stream);
  }

  /// Serves [file] (opened per request, closed as soon as the response ends).
  Uri registerFile(File file, {required String format}) => _registerRanged(
    'file',
    format,
    file.length,
    (from, to, _) => file.openRead(from, to),
  );

  /// Serves an Android SAF `content:` document through the playback plugin
  /// (ranged reads, nothing copied to disk).
  Uri registerContent(Uri uri, {required String format}) {
    const saf = AndroidSafStorage();
    final document = uri.toString();
    return _registerRanged(
      'content',
      format,
      () => saf.length(document),
      (from, to, _) => saf.openRead(document, from, to),
    );
  }

  /// Serves `length` bytes made of [open] (bytes `[from, to)` of the plain
  /// entry, e.g. `wavSliceOpener`), with an optional late-bound [tail] slot
  /// and [pacing] (crossfade entries; see [CastTail], [CastPacing]). Same
  /// 200/206/416 framing as [registerFile].
  Uri registerSlices(
    String format, {
    required int length,
    required Stream<List<int>> Function(int from, int to) open,
    CastTail? tail,
    CastPacing? pacing,
  }) {
    final slot = tail == null
        ? null
        : _TailSlot(tail, length, tail.lockTimeout);
    return _registerRanged(
      'slices',
      format,
      () async => length,
      (from, to, cancelled) =>
          _serveSlices(length, open, slot, pacing, from, to, cancelled),
    );
  }

  static const _sliceChunk = 32 * 1024;
  static const _probeWindow = 64 * 1024;

  Stream<List<int>> _serveSlices(
    int length,
    Stream<List<int>> Function(int from, int to) open,
    _TailSlot? slot,
    CastPacing? pacing,
    int requestStart,
    int to,
    Future<void> cancelled,
  ) async* {
    // The client hung up: stop waiting, never fire the lock for it and close
    // the file at once (an async* only notices a cancel at its next yield).
    var gone = false;
    unawaited(cancelled.then((_) => gone = true));
    if (slot != null &&
        pacing?.farFromTail != null &&
        requestStart >= length - _probeWindow &&
        !slot.locked &&
        pacing!.farFromTail!()) {
      yield* open(requestStart, to); // a probe: plain, no lock, no wait
      return;
    }
    // Bytes the pacer lets out at `pos` now (>= 1): waits for the playhead,
    // and after maxWait serves one chunk anyway.
    Future<int> room(int pos) async {
      if (pacing == null) return to - pos;
      final waited = Stopwatch()..start();
      while (true) {
        final allowed = pacing.allowedEnd(requestStart) - pos;
        if (allowed > 0) return allowed;
        if (gone || waited.elapsed >= pacing.maxWait) return _sliceChunk;
        await Future.any([Future<void>.delayed(pacing.poll), cancelled]);
      }
    }

    var pos = requestStart;
    while (pos < to) {
      final inTail = slot != null && pos >= slot.start;
      final segEnd = inTail || slot == null ? to : min(to, slot.start);
      var credit = await room(pos); // the lock waits for the playhead too
      if (gone) return;
      final Stream<List<int>> source;
      if (inTail) {
        final bytes = await Future.any<Uint8List?>([
          slot.decide(),
          cancelled.then((_) => null),
        ]);
        if (gone) return;
        source = bytes == null
            ? open(pos, segEnd)
            : Stream.value(
                Uint8List.sublistView(
                  bytes,
                  pos - slot.start,
                  segEnd - slot.start,
                ),
              );
      } else {
        source = open(pos, segEnd);
      }
      final it = StreamIterator(source);
      try {
        while (pos < segEnd && await it.moveNext()) {
          final chunk = it.current;
          var off = 0;
          while (off < chunk.length && pos < segEnd) {
            if (credit <= 0) credit = await room(pos);
            if (gone) return;
            final n = min(min(credit, chunk.length - off), segEnd - pos);
            yield off == 0 && n == chunk.length
                ? chunk
                : chunk.sublist(off, off + n);
            off += n;
            pos += n;
            credit -= n;
          }
        }
      } finally {
        await it.cancel();
      }
      if (pos < segEnd) throw StateError('Slice source ended early');
    }
  }

  Uri _registerRanged(
    String kind,
    String format,
    Future<int> Function() lengthOf,
    Stream<List<int>> Function(int from, int to, Future<void> cancelled) open,
  ) {
    final mime = audioMimeTypeFor(format);
    return _register(kind, '', format, mime, (start, endEx, cancelled) async {
      final length = await lengthOf();
      final from = start ?? 0;
      final to = min(endEx ?? length, length);
      if (start != null && (from >= length || to <= from)) {
        throw _RangeNotSatisfiable(length);
      }
      return StreamAudioResponse(
        sourceLength: length,
        contentLength: to - from,
        offset: start == null ? null : from,
        stream: open(from, to, cancelled),
        contentType: mime,
      );
    });
  }

  /// Serves a `request()` source. The entry stays bound to this very object
  /// until [unregister], so a URL handed out earlier keeps working.
  Uri registerSource(StreamAudioSource source, {required String format}) =>
      _register(
        'source',
        '',
        format,
        audioMimeTypeFor(format),
        (start, endEx, cancelled) => navisRunWithRequestCancellation(
          cancelled,
          () => source.request(start, endEx),
        ),
      );

  /// Relays one fixed origin [uri] (credentials stay on the device). Only the
  /// status, length and `Content-Range` of the origin answer are used.
  Uri registerUpstream(Uri uri, {required String format}) {
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw ArgumentError.value(uri.scheme, 'uri', 'must be http or https');
    }
    final mime = audioMimeTypeFor(format);
    return _register(
      'upstream',
      '',
      format,
      mime,
      (start, endEx, cancelled) => _fetchUpstream(uri, start, endEx, cancelled),
    );
  }

  /// Relays a live station [uri] (credentials stay on the device): one
  /// upstream GET per renderer GET with `Icy-MetaData: 1` and never a Range;
  /// the renderer always gets a 200 with the whole stream (chunked, no
  /// length) minus the ICY metadata blocks, whose changed titles go to
  /// [onIcyTitle]. HLS, playlist content types and non-2xx answer 502.
  Uri registerLiveUpstream(Uri uri, {void Function(String title)? onIcyTitle}) {
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw ArgumentError.value(uri.scheme, 'uri', 'must be http or https');
    }
    return _register(
      'live',
      '',
      'bin',
      'audio/mpeg',
      (_, _, cancelled) => _fetchUpstream(
        uri,
        null,
        null,
        cancelled,
        live: true,
        onIcyTitle: onIcyTitle,
      ),
      live: true,
    );
  }

  /// The `Content-Type` a live station [uri] answers (one upstream GET, the
  /// body cut at once); `''` for a playlist type, an error or no answer in
  /// 5 s, so the caller falls back to its default.
  Future<String> probeLiveType(Uri uri) async {
    final cancelled = Completer<void>();
    try {
      final r = await _fetchUpstream(
        uri,
        null,
        null,
        cancelled.future,
        live: true,
      ).timeout(const Duration(seconds: 5));
      await r.stream.listen(null).cancel();
      return r.contentType;
    } on Exception catch (e) {
      AppLogger.debug(
        'Cast live probe failed (${e.runtimeType}), default type',
      );
      return '';
    } finally {
      cancelled.complete();
    }
  }

  /// [uri] as a direct stream URL (a `.pls`/`.m3u` read through this
  /// session's client, so [close] aborts a hung playlist fetch); throws
  /// [StationNotCastable] for HLS or an unusable playlist.
  Future<Uri> resolveStation(Uri uri) =>
      resolveStationStreamUrl(uri, client: _client);

  /// Serves a cached cover image.
  Uri registerArt(File file, {String mime = 'image/jpeg'}) =>
      _register('art', 'art', 'jpg', mime, (start, endEx, _) async {
        final bytes = await file.readAsBytes();
        return StreamAudioResponse(
          sourceLength: bytes.length,
          contentLength: bytes.length,
          offset: null,
          stream: Stream.value(bytes),
          contentType: mime,
        );
      });

  /// Registers the right adapter for a player queue entry, never throwing for
  /// a kind the proxy cannot serve (it answers [CastSourceUnsupported]). The
  /// resolver's own source object is served as-is, so the permanent download →
  /// rolling cache → stream order is whatever the resolver produced.
  Future<CastSourceRegistration> registerQueueSource(
    IndexedAudioSource source, {
    MediaItem? tag,
  }) async {
    final item =
        tag ?? (source.tag is MediaItem ? source.tag as MediaItem : null);
    if (isRadioItem(item)) {
      return const CastSourceUnsupported('radio');
    }
    // An offset transcode starts mid-song upstream; relaying it as a whole
    // file would play from the wrong position on the renderer.
    if (source.positionOffset > Duration.zero) {
      return const CastSourceUnsupported('offset stream');
    }
    switch (source) {
      case HlsAudioSource():
      case DashAudioSource():
        return const CastSourceUnsupported('adaptive stream');
      case UriAudioSource(:final uri):
        if (uri.scheme == 'file') {
          final file = File.fromUri(uri);
          return CastSourceRegistered(
            registerFile(file, format: _extensionOf(file.path)),
          );
        }
        if (uri.scheme == 'content') {
          return CastSourceRegistered(
            registerContent(
              uri,
              format:
                  item?.extras?['resolvedFormat'] as String? ??
                  _extensionOf(uri.pathSegments.lastOrNull ?? ''),
            ),
          );
        }
        if (uri.scheme != 'http' && uri.scheme != 'https') {
          return const CastSourceUnsupported('unsupported uri scheme');
        }
        if (uri.path.toLowerCase().endsWith('.m3u8')) {
          return const CastSourceUnsupported('adaptive stream');
        }
        final format =
            item?.extras?['resolvedFormat'] as String? ??
            uri.queryParameters['format'] ??
            _extensionOf(uri.path);
        return CastSourceRegistered(registerUpstream(uri, format: format));
      case LockCachingAudioSource(:final cacheFile):
        return CastSourceRegistered(
          registerSource(source, format: _extensionOf((await cacheFile).path)),
        );
      case LockCacheFollowerSource(:final leader):
        return CastSourceRegistered(
          registerSource(
            source,
            format: _extensionOf((await leader.cacheFile).path),
          ),
        );
      default:
        return const CastSourceUnsupported('unsupported source');
    }
  }

  /// The entry key of a media [url] this session minted, else null.
  String? _entryKeyOf(Uri url) {
    final segments = url.pathSegments;
    return segments.length > 2 && segments[1] == _token
        ? segments.skip(2).join('/')
        : null;
  }

  /// Makes every GET/HEAD answer for the entry at [url] carry
  /// `transferMode.dlna.org: Streaming` and `contentFeatures.dlna.org:
  /// [features]`, the DIDL's 4th `protocolInfo` field of that same entry
  /// (build both from `dlnaFeatures` in didl.dart). Samsung DLNA renderers
  /// ignore AVTransport Seek on a stream without them. Null (the default, and
  /// for a plain `*` protocolInfo) sends neither. An unknown url is ignored.
  void setDlnaFeatures(Uri url, String? features) {
    if (_entryKeyOf(url) case final key?) {
      _entries[key]?.dlnaFeatures = features;
    }
  }

  /// Body bytes served so far for the media entry at [url]; null for an
  /// unknown or unregistered entry, a foreign token, a GENA path or a closed
  /// session.
  int? servedBytes(Uri url) => switch (_entryKeyOf(url)) {
    final key? => _entries[key]?.served,
    _ => null,
  };

  /// Stops serving [url]; in-flight responses finish, except live ones (they
  /// never would), which are cut.
  void unregister(Uri url) {
    final segments = url.pathSegments;
    if (segments.length == 4 &&
        segments[1] == _token &&
        segments[2] == 'gena') {
      final channel = _gena.remove(segments[3]);
      if (channel != null) {
        _revocations++;
        unawaited(channel.close());
      }
    } else if (_entryKeyOf(url) case final key?) {
      final entry = _entries.remove(key);
      if (entry != null) {
        _revocations++;
        entry.revoked = true;
        for (final cut in entry.cutters.toList()) {
          cut();
        }
      }
    }
  }

  /// Ends the session: nothing is served after this, in-flight responses are
  /// cut and the listener is closed.
  Future<void> close([
    CastMediaSessionEnd reason = CastMediaSessionEnd.closed,
  ]) => _closing ??= () async {
    _closed = true;
    _entries.clear();
    for (final channel in _gena.values) {
      unawaited(channel.close());
    }
    _gena.clear();
    for (final timer in _headerTimers.values) {
      timer.cancel();
    }
    _headerTimers.clear();
    for (final socket in _detached.toList()) {
      socket.destroy();
    }
    if (_notFound + _wrongPeerDrops + _upstreamFailures > 0) {
      AppLogger.warning(
        'Cast media server closed: $_requests requests, $_notFound not '
        'found, $_wrongPeerDrops wrong-peer drops, $_upstreamRequests '
        'upstream requests, $_upstreamFailures upstream failures, longest '
        'header wait $_maxHeaderWaitMs ms',
      );
    }
    _client.close(force: true);
    try {
      // listenOn leaves the server socket open.
      await _socket.close();
      await _server.close(force: true);
    } on Exception {
      // The listener is already gone.
    }
    if (!_ended.isCompleted) _ended.complete(reason);
  }();

  Future<StreamAudioResponse> _fetchUpstream(
    Uri uri,
    int? start,
    int? endExclusive,
    Future<void> cancelled, {
    bool live = false,
    void Function(String title)? onIcyTitle,
  }) async {
    _upstreamRequests++;
    var target = uri;
    for (var hops = 0; ; hops++) {
      final request = await _client.getUrl(target);
      // An aborted request cannot be pooled: only cut one that is unfinished.
      var consumed = false;
      unawaited(cancelled.then((_) => consumed ? null : request.abort()));
      request.followRedirects = false;
      if (live) request.headers.set('icy-metadata', '1');
      if (start != null) {
        request.headers.set(
          HttpHeaders.rangeHeader,
          'bytes=$start-${endExclusive == null ? '' : endExclusive - 1}',
        );
      }
      final headersAt = Stopwatch()..start();
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (headersAt.elapsed > const Duration(seconds: 3)) {
        AppLogger.warning(
          'Cast media server: upstream headers after '
          '${headersAt.elapsedMilliseconds} ms',
        );
        _maxHeaderWaitMs = max(_maxHeaderWaitMs, headersAt.elapsedMilliseconds);
      }
      final status = response.statusCode;
      if (response.isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>();
        consumed = true;
        final next = location == null ? null : target.resolve(location);
        if (hops >= 10 || next == null || !castRedirectAllowed(target, next)) {
          throw const HttpException('Origin redirect refused');
        }
        target = next;
        continue;
      }
      final contentRange = RegExp(r'^bytes (\d+)-(\d+)/(\d+|\*)$').firstMatch(
        response.headers.value(HttpHeaders.contentRangeHeader) ?? '',
      );
      final length = response.contentLength < 0 ? null : response.contentLength;
      final body = response.transform(
        StreamTransformer<List<int>, List<int>>.fromHandlers(
          handleDone: (sink) {
            consumed = true;
            sink.close();
          },
        ),
      );
      if (live) {
        final type = (response.headers.contentType?.mimeType ?? '')
            .toLowerCase();
        if (status < 200 || status > 299 || _playlistTypes.contains(type)) {
          _upstreamFailures++;
          await response.listen(null).cancel();
          throw const HttpException('Live origin refused');
        }
        final metaint = int.tryParse(
          response.headers.value('icy-metaint') ?? '',
        );
        return StreamAudioResponse(
          sourceLength: null,
          contentLength: null,
          offset: null,
          stream: metaint != null && metaint > 0
              ? stripIcyMetadata(body, metaint, onIcyTitle ?? (_) {})
              : body,
          contentType: type.isEmpty ? 'audio/mpeg' : type,
          rangeRequestsSupported: false,
        );
      }
      if (status == HttpStatus.partialContent && contentRange != null) {
        final first = int.parse(contentRange[1]!);
        return StreamAudioResponse(
          sourceLength: int.tryParse(contentRange[3]!),
          contentLength: int.parse(contentRange[2]!) - first + 1,
          offset: first,
          stream: body,
          contentType: '',
        );
      }
      if (status == HttpStatus.ok) {
        return StreamAudioResponse(
          rangeRequestsSupported:
              response.headers.value(HttpHeaders.acceptRangesHeader) == 'bytes',
          sourceLength: length,
          contentLength: length,
          offset: null,
          stream: body,
          contentType: '',
        );
      }
      await response.listen(null).cancel();
      throw status == HttpStatus.requestedRangeNotSatisfiable
          ? const _RangeNotSatisfiable(null)
          : HttpException('Origin answered $status');
    }
  }

  void _cancelHeaderTimer(HttpConnectionInfo? info) {
    if (info != null) {
      _headerTimers
          .remove(_timerKey(info.remoteAddress, info.remotePort))
          ?.cancel();
    }
  }

  Future<void> _onRequest(HttpRequest request) async {
    final info = request.connectionInfo;
    final segments = request.uri.pathSegments;
    final admitted =
        !_closed && info != null && _isAdmitted(info.remoteAddress.address);
    if (!_closed && info != null && !admitted) {
      // A host removed from the peer set since it connected: no response.
      _wrongPeerDrops++;
      _cancelHeaderTimer(info);
      try {
        (await request.response.detachSocket(writeHeaders: false)).destroy();
      } on Exception {
        // Already gone.
      }
      return;
    }
    final fromRenderer = info != null && admitted;
    // Peers only fetch media; they never subscribe, so only the renderer's
    // NOTIFY is read.
    final channel =
        fromRenderer &&
            info.remoteAddress.address == _renderer.address &&
            request.method == 'NOTIFY' &&
            segments.length == 4 &&
            segments[0] == 'c' &&
            segments[1] == _token &&
            segments[2] == 'gena'
        ? _gena[segments[3]]
        : null;
    if (channel != null) {
      _requests++;
      _cancelHeaderTimer(info);
      return await _onNotify(request, channel);
    }
    // A reset client errors the request stream; nobody else listens to it.
    request.listen(null, onError: (Object _) {});
    _requests++;
    final response = request.response;
    _cancelHeaderTimer(info);
    final entry =
        fromRenderer &&
            (request.method == 'GET' || request.method == 'HEAD') &&
            segments.length > 2 &&
            segments[0] == 'c' &&
            segments[1] == _token
        ? _entries[segments.skip(2).join('/')]
        : null;
    if (entry == null) {
      if (_notFound++ == 0) {
        AppLogger.warning(
          'Cast media server: first 404: ${request.method}, '
          'token ${segments.length > 1 && segments[1] == _token ? 'ok' : 'no'}',
        );
      }
      response
        ..statusCode = HttpStatus.notFound
        ..contentLength = 0
        ..persistentConnection = false;
      try {
        await response.close();
      } on Exception {
        // The client left.
      }
      return;
    }
    ({int start, int? endExclusive})? range;
    int? suffix;
    var unsatisfiable = false;
    if (request.method == 'HEAD') _head++;
    try {
      final header = request.headers[HttpHeaders.rangeHeader];
      if (header != null && header.isNotEmpty) _ranged++;
      // A live stream has no ranges: whatever the renderer asks, 200 whole.
      if (entry.live) {
        await _serve(request, entry, null, null, unsatisfiable: false);
        return;
      }
      final first = header == null || header.isEmpty ? '' : header.first;
      final tail = RegExp(r'^bytes=-(\d+)$').firstMatch(first);
      if (tail != null) {
        // A suffix is resolved against the length in _serve; one too large for
        // an int simply asks for the whole file.
        suffix = int.tryParse(tail[1]!) ?? 1 << 62;
      } else {
        // Only a whole, anchored range parses; trailing junk is ignored like
        // any other unparseable Range header. An end past the file clamps;
        // 19+ digits is beyond any real file.
        range = RegExp(r'^bytes=\d+(-\d*)?$').hasMatch(first)
            ? navisParseRangeHeader([
                first.replaceFirstMapped(
                  RegExp(r'^(bytes=\d+-)\d{19,}$'),
                  (m) => m[1]!,
                ),
              ])
            : null;
      }
      // Reversed: no adapter should be asked for it.
      unsatisfiable =
          range != null &&
          range.endExclusive != null &&
          range.endExclusive! <= range.start;
    } on FormatException {
      unsatisfiable = true; // a number too large for an int
    }
    await _serve(request, entry, range, suffix, unsatisfiable: unsatisfiable);
  }

  /// Reads one `NOTIFY` body (the whole read bounded by the header timeout,
  /// at most [_genaMaxBody] bytes kept) and answers 200, 400 (a duplicated
  /// `SID` or `SEQ` header), 413 or 503.
  Future<void> _onNotify(
    HttpRequest request,
    StreamController<CastGenaNotification> channel,
  ) async {
    final response = request.response..persistentConnection = false;
    if (_genaInFlight >= max(1, _maxConnections ~/ 2)) {
      // The sender may still owe a body: answer on the raw socket and drop
      // it, so it holds no slot.
      try {
        final socket = await response.detachSocket(writeHeaders: false);
        socket.write(
          'HTTP/1.1 503 Service Unavailable\r\ncontent-length: 0\r\n'
          'connection: close\r\n\r\n',
        );
        await socket.flush();
        socket.destroy();
      } on Object {
        // The client left.
      }
      return;
    }
    _genaInFlight++;
    try {
      final bytes = BytesBuilder(copy: false);
      var size = 0;
      try {
        await request
            .forEach((chunk) {
              size += chunk.length;
              if (size <= _genaMaxBody) bytes.add(chunk);
            })
            .timeout(_headerTimeout);
      } on TimeoutException {
        // A stalled sender: drop the connection, no answer.
        try {
          (await response.detachSocket(writeHeaders: false)).destroy();
        } on Object {
          // Already gone.
        }
        return;
      } on Object {
        return; // a reset sender: the connection is gone
      }
      if (size > _genaMaxBody) {
        response.statusCode = HttpStatus.requestEntityTooLarge;
      } else if ((request.headers['sid']?.length ?? 0) > 1 ||
          (request.headers['seq']?.length ?? 0) > 1) {
        response.statusCode = HttpStatus.badRequest;
      } else if (!_closed && !channel.isClosed && channel.hasListener) {
        channel.add((
          sid: request.headers.value('sid') ?? '',
          seq: int.tryParse(request.headers.value('seq') ?? '') ?? -1,
          body: utf8.decode(bytes.takeBytes(), allowMalformed: true),
        ));
      }
      response.contentLength = 0;
      try {
        await response.close();
      } on Exception {
        // The client left.
      }
    } finally {
      _genaInFlight--;
    }
  }

  /// The one writer: status line and whitelisted headers, then the body with
  /// the framing of the response ([StreamAudioResponse]'s contract).
  Future<void> _serve(
    HttpRequest request,
    _Entry entry,
    ({int start, int? endExclusive})? requested,
    int? suffix, {
    required bool unsatisfiable,
  }) async {
    var range = requested;
    final head = request.method == 'HEAD';
    final Socket socket;
    try {
      // Own the read side from the start: HttpResponse.done cannot see a
      // peer that hangs up while the origin is still preparing its headers.
      socket = await request.response.detachSocket(writeHeaders: false);
    } on Exception {
      return;
    }
    await debugAfterDetach?.call();
    // close() or setPeers ran while the socket was being detached and never
    // saw it.
    final bool admitted;
    try {
      admitted = !_closed && _isAdmitted(socket.remoteAddress.address);
    } on SocketException {
      socket.destroy();
      return;
    }
    if (!admitted) {
      socket.destroy();
      return;
    }
    _detached.add(socket);
    socket.done.ignore();
    final cancelled = Completer<void>();
    StreamSubscription<List<int>>? body;
    void cancel() {
      if (cancelled.isCompleted) return;
      cancelled.complete();
      unawaited(body?.cancel());
      socket.destroy();
    }

    final peer = socket.listen(
      (_) {},
      onDone: cancel,
      onError: (Object _) => cancel(),
    );
    if (entry.live) {
      entry.cutters.add(cancel);
      if (entry.revoked) cancel();
    }
    void send(String status, [Map<String, Object> headers = const {}]) {
      final text = StringBuffer('HTTP/1.1 $status\r\nconnection: close\r\n');
      headers.forEach((name, value) => text.write('$name: $value\r\n'));
      socket.add(latin1.encode('$text\r\n'));
    }

    // A flush on a socket the peer already destroyed never completes, so
    // racing `cancelled` keeps a `_detached` slot from being pinned forever.
    Future<void> flushAndClose() => Future.any([
      socket.flush().then((_) => socket.close()),
      cancelled.future,
    ]);

    Future<void> reply(String status, Map<String, Object> headers) async {
      if (cancelled.isCompleted) return;
      try {
        send(status, headers);
        await flushAndClose();
      } on Object {
        // The peer left.
      }
    }

    Stream<List<int>>? stream;
    final served = Stopwatch()..start();
    try {
      if (unsatisfiable) throw const _RangeNotSatisfiable(null);
      if (suffix != null) {
        // The tail needs the length: probe one byte and drop the body. A
        // ranged answer carries the total in Content-Range; an origin that
        // ignores Range answers 200 and keeps its Content-Length.
        final probe = await entry.fetch(0, 1, cancelled.future);
        await probe.stream.listen(null).cancel();
        final total = probe.sourceLength;
        if (total != null) {
          if (suffix == 0 || total == 0) throw _RangeNotSatisfiable(total);
          range = (start: max(0, total - suffix), endExclusive: null);
        }
      }
      final r = await entry.fetch(
        range?.start,
        range?.endExclusive,
        cancelled.future,
      );
      stream = r.stream;
      if (cancelled.isCompleted) return;
      final length = r.contentLength;
      if (length != null && length < 0) {
        throw StateError('Negative content length');
      }
      final ranged = range != null && r.offset != null;
      if (ranged && length == null) {
        throw StateError('A byte range needs a known length');
      }
      // HTTP/1.0 has no chunking: an unknown length ends with the close.
      final chunked =
          length == null && !head && request.protocolVersion != '1.0';
      send(ranged ? '206 Partial Content' : '200 OK', {
        'content-type': entry.live && r.contentType.isNotEmpty
            ? r.contentType
            : entry.mime,
        if (r.rangeRequestsSupported) 'accept-ranges': 'bytes',
        if (entry.dlnaFeatures case final features?) ...{
          'transferMode.dlna.org': 'Streaming',
          // OP=01 only when this response really honours ranges.
          'contentFeatures.dlna.org': r.rangeRequestsSupported
              ? features
              : features.replaceFirst('DLNA.ORG_OP=01', 'DLNA.ORG_OP=00'),
        },
        if (ranged)
          'content-range':
              'bytes ${r.offset}-${r.offset! + length! - 1}/${r.sourceLength ?? '*'}',
        'content-length': ?length,
        if (chunked) 'transfer-encoding': 'chunked',
      });
      // A HEAD sends no body: `finally` cancels the unread stream, after the
      // flush (cancelling a file stream here lets the peer hang up mid-await).
      if (!head) {
        final finished = Completer<void>();
        var sent = 0;
        body = stream.listen(
          (bytes) {
            if (bytes.isEmpty || cancelled.isCompleted) return;
            sent += bytes.length;
            if (length != null && sent > length) {
              cancel();
              return;
            }
            _bytes += bytes.length;
            entry.served += bytes.length;
            try {
              if (chunked) {
                socket.add(
                  ascii.encode('${bytes.length.toRadixString(16)}\r\n'),
                );
              }
              socket.add(bytes);
              if (chunked) socket.add(const [13, 10]);
            } on Object {
              cancel();
              return;
            }
            // Backpressure: one chunk in flight.
            body!.pause();
            unawaited(
              socket.flush().then<void>(
                (_) => body?.resume(),
                onError: (Object _) => cancel(),
              ),
            );
          },
          onError: (Object _) => cancel(),
          onDone: () {
            // A body that ends short is a cut, never an end of file.
            if (length != null && sent != length) {
              cancel();
            } else if (!finished.isCompleted) {
              finished.complete();
            }
          },
          cancelOnError: true,
        );
        await Future.any([finished.future, cancelled.future]);
        if (cancelled.isCompleted) return;
        if (chunked) socket.add(ascii.encode('0\r\n\r\n'));
      }
      await flushAndClose();
    } on _RangeNotSatisfiable catch (e) {
      await reply('416 Range Not Satisfiable', {
        'content-length': 0,
        if (e.length != null) 'content-range': 'bytes */${e.length}',
      });
    } on Object catch (e) {
      // Never the cause: it may carry the credentialed origin URL, so only
      // its type is logged.
      AppLogger.warning(
        'Cast media server: upstream failed ${e.runtimeType} after '
        '${served.elapsedMilliseconds} ms',
      );
      await reply('502 Bad Gateway', {'content-length': 0});
    } finally {
      entry.cutters.remove(cancel);
      cancel();
      try {
        if (stream != null && body == null) {
          await stream.listen(null).cancel();
        }
        await body?.cancel();
        await peer.cancel();
      } on Object catch (e) {
        // A source whose cancel throws must never keep the connection slot.
        AppLogger.warning(
          'Cast media server: stream cancel failed ${e.runtimeType}',
        );
      } finally {
        _detached.remove(socket);
      }
    }
  }
}

const _playlistTypes = {
  'application/vnd.apple.mpegurl',
  'application/x-mpegurl',
  'audio/mpegurl',
  'audio/x-mpegurl',
  'audio/x-scpls',
};

/// Whether the origin of a relayed stream may redirect from [from] to [to]:
/// http or https only, and never https down to http.
@visibleForTesting
bool castRedirectAllowed(Uri from, Uri to) =>
    (to.scheme == 'https' || to.scheme == 'http') &&
    !(from.scheme == 'https' && to.scheme == 'http');

/// The lower-case extension of [path] without the dot, or `bin`.
String _extensionOf(String path) {
  final dot = path.lastIndexOf('.');
  final slash = path.lastIndexOf(RegExp(r'[/\\]'));
  return dot > slash && dot < path.length - 1 ? path.substring(dot + 1) : 'bin';
}
