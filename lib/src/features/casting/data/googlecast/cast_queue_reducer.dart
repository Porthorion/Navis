import 'package:navis/src/features/casting/data/googlecast/cast_media_channel.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

/// One queue occurrence the transport sent to the receiver: the player's
/// [token] (unique per occurrence) and the `contentId` of its media (the
/// fallback identity when a receiver strips `customData`). [itemId] is known
/// only when the transport already learned it from a reply; usually the
/// reducer learns it from the `items` of a later status.
class CastQueueEntry {
  const new({
    required this.token,
    required this.contentId,
    this.itemId,
    this.rendered = false,
  });

  final int token;
  final String contentId;
  final int? itemId;

  /// A Navis-rendered WAV: its failure is a [RemoteLoadRefused], not terminal.
  final bool rendered;
}

/// What the reducer asks for besides the events the player consumes.
sealed class CastQueueOutput {
  const new();
}

/// A [RemoteTransportEvent] for the player.
class CastQueueEvent extends CastQueueOutput {
  const new(this.event);

  final RemoteTransportEvent event;
}

/// A status named an item the reducer cannot judge: send `QUEUE_GET_ITEMS`
/// for [itemIds] and feed the answer to [CastQueueReducer.onItems]. Once per
/// item and load.
class CastRequestItems extends CastQueueOutput {
  const new(this.itemIds);

  final List<int> itemIds;
}

/// Something unexplained happened (an INTERRUPTED or LOAD_CANCELLED we did not
/// cause, or a status with nothing to judge): send media `GET_STATUS`. Once
/// per session id.
class CastRequestStatus extends CastQueueOutput {
  const new();
}

/// The current item finished and the receiver did not move on to the queued
/// next (it refused or lost it): load the next explicitly. Once per finish.
class CastNextIgnored extends CastQueueOutput {
  const new();
}

enum _Owner { ours, foreign, unknown }

/// How many content ids we remember having sent (a stripped `customData` is
/// matched by them); a session plays far fewer tracks than this at a time.
const _sentCap = 32;

/// A currentTime above this (about 115 days) is garbage, not a position.
const _maxPositionSeconds = 1e7;

/// The queue-advance state machine for one Google Cast receiver session (the
/// transport keeps one reducer, with one nonce, across silent rejoins):
/// decides from MEDIA_STATUS messages and errors when the receiver moved on to
/// the queued next entry, finished, failed or was taken over. Pure and
/// synchronous (no I/O, no timers). Never throws on hostile or unexpected
/// statuses.
///
/// Inputs: [onStatus] for every MEDIA_STATUS broadcast, [onStatusReply] for the
/// reply to every media GET_STATUS the transport sent (the reducer's own asks
/// and the poll alike), [onItems] for the answer to a [CastRequestItems] (an
/// empty list when QUEUE_GET_ITEMS was refused or timed out) and [onError] for
/// every [CastError]. The transport tells it what it asked of the receiver
/// ([loaded], [nextInserted], [nextRemoved], [stopped]) before it sends the
/// command, so a status can never outrun the intent it answers.
///
/// Ownership of a status is three-valued, judged from the current item (its
/// `customData` `{navis: token, s: nonce}`, or its `contentId` against the ones
/// we sent): **ours**, **foreign**, or **unknown** when nothing can be judged.
/// Only foreign ends the session as a takeover; unknown asks the receiver, and
/// an item the receiver cannot name is finally assumed ours. `mediaSessionId`
/// is assumed to grow: a smaller one is a stale status.
///
/// A [loaded] supersedes the old media: every status of a session id at or
/// below the highest one seen before the load is dropped, and nothing counts
/// until a status of this load's items is adopted ([loadAcknowledged]).
///
/// FINISHED asks before it decides: a churning receiver reports FINISHED before
/// it flips to the next, so with anything queued the reducer emits
/// [CastRequestStatus] and the reply ([onStatusReply]) decides once: a flip in
/// it cancels the finish, an IDLE one (or an empty reply) means the queued next
/// was ignored ([CastNextIgnored]), and with nothing queued the queue ended.
///
/// After [RemoteEnded], [RemoteFailed], [RemoteExternalTakeover],
/// [CastNextIgnored] or [stopped] the reducer stays silent until the next
/// [loaded].
class CastQueueReducer {
  new({required this.nonce});

  /// This controller session's random nonce (`customData.s`).
  final String nonce;

  CastQueueEntry? _current;
  CastQueueEntry? _next;

  /// Entries a newer [nextInserted] replaced, which the receiver may still
  /// flip to before the REMOVE lands (decision 3).
  final _replaced = <CastQueueEntry>[];

  /// Content ids ever sent; survives [loaded] so the old item's late
  /// INTERRUPTED is still ours. ponytail: FIFO of [_sentCap], a bigger
  /// window if a session ever replays that many distinct tracks at once.
  final _sent = <String>[];

  /// itemId -> token of our items, learned from `items` and the intents.
  final _itemToken = <int, int>{};
  final _foreignItems = <int>{};
  final _requested = <int>{};

  /// Items an ITEMS answer could not name: their status is judged ours (a
  /// receiver that lists nothing for them would otherwise stall the session).
  final _assumedOurs = <int>{};
  int? _sessionId;

  /// The highest `mediaSessionId` ever fed to [onStatus] or [onStatusReply],
  /// even before the first [loaded]; the ids at or below the value seen when a
  /// load was sent belong to media from before that load.
  int? _seenMax;
  int? _preload;
  int? _loadRequestId;
  int? _currentItemId;
  int? _statusRequestedFor;
  RemotePlayState? _lastState;
  MediaStatusInfo? _held;
  bool _superseding = false;

  /// The idle reason handled since the last non-idle status or advance; a
  /// repeat of it is a duplicate.
  String? _idleSeen;

  /// A FINISHED not yet decided: only a non-idle status, an advance or the
  /// decision in [onStatusReply] clears it (another idle reason does not).
  bool _finishPending = false;
  bool _done = false;
  bool _takenOver = false;

  /// The token a [RemoteLoadRefused] / [RemoteStarted] was last emitted for
  /// (each once per [loaded]); a refusal never sets [_done].
  int? _refusedToken;
  int? _startedToken;

  /// Our STOP is on the wire: its IDLE CANCELLED (once) is not a takeover.
  bool _expectCancel = false;

  // ---- intents ----

  /// We sent `QUEUE_LOAD`/`LOAD` for [current] (and [next]): the new queue
  /// replaces everything, and the old item's INTERRUPTED or LOAD_CANCELLED is
  /// expected until the first status of ours arrives.
  ///
  /// [requestId] is the id of that command (the one `session.request` minted,
  /// read from `ids.last` right after it returned): only its LOAD_FAILED fails
  /// the load. Every status of a session
  /// at or below the highest one seen so far is the old media's and is
  /// dropped; nothing counts until a status of this load's items adopts it.
  void loaded(
    CastQueueEntry current,
    CastQueueEntry? next, {
    required int requestId,
  }) {
    _preload = _seenMax;
    _loadRequestId = requestId;
    _sessionId = null;
    _takenOver = false;
    _current = current;
    _next = next;
    _replaced.clear();
    _itemToken.clear();
    _foreignItems.clear();
    _requested.clear();
    _assumedOurs.clear();
    _statusRequestedFor = null;
    _currentItemId = null;
    _lastState = null;
    _held = null;
    _idleSeen = null;
    _finishPending = false;
    _expectCancel = false;
    _superseding = true;
    _done = false;
    _refusedToken = null;
    _startedToken = null;
    _remember(current);
    if (next != null) _remember(next);
  }

  /// We sent `QUEUE_INSERT` of [next]. The old next stays acceptable until
  /// [replacedNextCap] newer ones push it out (the REMOVE lands later).
  void nextInserted(CastQueueEntry next) {
    final before = _next;
    if (before != null) {
      _replaced.add(before);
      if (_replaced.length > replacedNextCap) _replaced.removeAt(0);
    }
    _next = next;
    _remember(next);
  }

  /// We sent `QUEUE_REMOVE` for the next with nothing to replace it.
  void nextRemoved() {
    final before = _next;
    if (before == null) return;
    _replaced.add(before);
    if (_replaced.length > replacedNextCap) _replaced.removeAt(0);
    _next = null;
  }

  /// A QUEUE_REMOVE took [token]'s entry off the receiver: it can no longer
  /// flip there.
  void replacedGone(int token) =>
      _replaced.removeWhere((e) => e.token == token);

  /// We sent a media STOP and keep watching (a live pause): only its own IDLE
  /// CANCELLED is ours, any other status still judges takeover.
  void stopSent() => _expectCancel = true;

  /// We sent STOP or are handing back: its IDLE CANCELLED is ours, say
  /// nothing more.
  void stopped() => _done = true;

  // ---- state for the transport ----

  /// The adopted media session id, or null before this load's first status.
  int? get mediaSessionId => _sessionId;

  /// The newest receiver itemId mapped to [token] (for QUEUE_REMOVE and
  /// `insertBefore`), or null.
  int? itemIdOf(int token) {
    int? best;
    for (final MapEntry(:key, :value) in _itemToken.entries) {
      if (value == token && (best == null || key > best)) best = key;
    }
    return best;
  }

  /// A status of this load's items arrived (the load is on the receiver).
  bool get loadAcknowledged => _current != null && !_superseding;

  /// False after a [RemoteExternalTakeover] until the next [loaded].
  bool get stillOurs => !_takenOver;

  // ---- inputs ----

  /// The answer to a [CastRequestItems] (an empty list when the request was
  /// refused or timed out): the items the receiver listed. Re-judges the
  /// status that was waiting for them; an item still unnamed is assumed ours
  /// (outside a superseding load) so the session cannot stall.
  List<CastQueueOutput> onItems(List<CastQueueItemInfo> items) {
    if (_done) return const [];
    _learn(items);
    final held = _held;
    _held = null;
    if (held == null) return const [];
    final id = held.currentItemId;
    if (!_superseding &&
        id != null &&
        !_itemToken.containsKey(id) &&
        !_foreignItems.contains(id)) {
      _assumedOurs.add(id);
    }
    return onStatus(held);
  }

  /// The statuses of the reply to a media GET_STATUS we sent (the reducer's own
  /// ask and the poll alike). Every entry is judged first, then a pending
  /// FINISHED is decided once: still IDLE (or an empty reply) means the
  /// receiver did not move on, so the queued next was ignored, else the queue
  /// ended. A flip inside the reply cancels the pending finish.
  List<CastQueueOutput> onStatusReply(List<MediaStatusInfo> statuses) {
    for (final status in statuses) {
      _see(status.mediaSessionId);
    }
    final out = [for (final status in statuses) ..._judge(status, reply: true)];
    if (_done || !_finishPending) return out;
    final newest = statuses.isEmpty
        ? null
        : statuses.reduce(
            (a, b) => b.mediaSessionId > a.mediaSessionId ? b : a,
          );
    if (newest != null && newest.playerState != 'IDLE') return out;
    _finishPending = false;
    // ponytail: a receiver that reports IDLE between FINISHED and its own flip
    // gets one explicit reload of the next (right track, short gap); add a
    // grace timer in the transport only if device runs show it.
    if (_next == null) return [...out, ..._finish(const RemoteEnded())];
    _done = true;
    return [...out, const CastNextIgnored()];
  }

  List<CastQueueOutput> onError(CastError error) {
    if (_done || _current == null) return const [];
    switch (error.type) {
      case 'LOAD_FAILED':
        // The load in flight fails by its request id, unless it names the queued
        // next. Afterwards only the item that plays fails the session; the
        // queued next (or any other item) reports IDLE ERROR once it is
        // current and the status path fails it.
        final id = error.itemId;
        if (error.requestId == _loadRequestId) {
          final next = _next;
          if (id != null && next != null && id == itemIdOf(next.token)) {
            return const [];
          }
          // The command's own LOAD_FAILED is the start item's: no itemId or
          // an unmapped one before adoption fails; afterwards another item is
          // the queued next's.
          return !_superseding && id != null && id != _currentItemId
              ? const []
              : _failCurrent();
        }
        if (_superseding) return const [];
        // A stale load's late reply names no item we can judge: ask.
        if (id == null) return _requestStatus(_sessionId);
        return id == _currentItemId ? _failCurrent() : const [];
      case 'LOAD_CANCELLED':
        return _superseding ? const [] : _requestStatus(_sessionId);
      default: // INVALID_REQUEST, LAUNCH_ERROR: the wire/session layers own them
        return const [];
    }
  }

  List<CastQueueOutput> onStatus(MediaStatusInfo status) {
    _see(status.mediaSessionId);
    return _judge(status);
  }

  void _see(int id) {
    final seen = _seenMax;
    if (seen == null || id > seen) _seenMax = id;
  }

  List<CastQueueOutput> _judge(MediaStatusInfo status, {bool reply = false}) {
    final current = _current;
    if (_done || current == null) return const [];
    if (_superseding) {
      final out = _supersede(status, current);
      if (out != null) return out;
    } else {
      final adopted = _sessionId;
      // An older session (a late poll of a session we left).
      if (adopted != null && status.mediaSessionId < adopted) return const [];
    }

    _learn(status.items);
    final owner = _owner(status);
    if (owner == _Owner.foreign) return _finish(const RemoteExternalTakeover());

    final idle = status.playerState == 'IDLE';
    if (owner == _Owner.unknown &&
        !reply &&
        !(idle && status.mediaSessionId == _sessionId)) {
      // A session that has been ours and ends with nothing to judge is ours
      // (a foreign load would have shown a foreign item); a GET_STATUS reply
      // is the answer to our ask, so it settles as ours; anything else asks.
      _held = status;
      final id = status.currentItemId;
      if (id == null) return _requestStatus(status.mediaSessionId);
      return _requested.add(id)
          ? [
              CastRequestItems([id]),
            ]
          : const [];
    }

    _sessionId = status.mediaSessionId;
    if (!idle) {
      _idleSeen = null;
      _finishPending = false;
    }
    final out = <CastQueueOutput>[];
    final id = status.currentItemId;
    final token = _tokenOf(status);
    var advanced = false;
    if (id != null && id != _currentItemId) {
      final first = _currentItemId == null;
      _currentItemId = id;
      final entry = token == null || (first && token == current.token)
          ? null
          : _queued(token);
      if (entry != null) {
        _current = entry;
        _next = null;
        _replaced.remove(entry);
        _idleSeen = null;
        _finishPending = false;
        advanced = true;
        out.add(CastQueueEvent(RemoteAdvanced(entry.token)));
      }
    }
    if (idle) return [...out, ..._idle(status, advanced, reply)];

    final state = switch (status.playerState) {
      'PLAYING' => RemotePlayState.playing,
      'PAUSED' => RemotePlayState.paused,
      'BUFFERING' || 'LOADING' => RemotePlayState.transitioning,
      _ => null,
    };
    if (state != null && state != _lastState) {
      _lastState = state;
      out.add(CastQueueEvent(RemoteStateChanged(state)));
    }
    if (state == RemotePlayState.playing &&
        token == _current!.token &&
        token != _startedToken) {
      _startedToken = token;
      out.add(CastQueueEvent(RemoteStarted(token!)));
    }
    // Only the current entry's track has a position of ours, and only a sane
    // one (a receiver can send NaN, infinity or garbage).
    final time = status.currentTime;
    if ((state == RemotePlayState.playing || state == RemotePlayState.paused) &&
        token == _current!.token &&
        time.isFinite &&
        time >= 0 &&
        time <= _maxPositionSeconds) {
      out.add(
        CastQueueEvent(
          RemotePositionChanged(Duration(milliseconds: (time * 1000).round())),
        ),
      );
    }
    return out;
  }

  /// While a load supersedes the old media, returns the outputs for a status
  /// that is not this load's (no takeover, end, failure, state or position
  /// comes from it), or null once the status is adopted.
  List<CastQueueOutput>? _supersede(
    MediaStatusInfo status,
    CastQueueEntry current,
  ) {
    final pre = _preload;
    if (pre != null && status.mediaSessionId <= pre) return const [];
    _learn(status.items);
    final owner = _owner(status);
    // Map the item only once it is judged ours.
    final token = owner == _Owner.ours ? _tokenOf(status) : null;
    final id = status.currentItemId;
    // A receiver that names no item ids (a plain LOAD): only the exact current
    // contentId, not idle, of a session above the pre-load one can be ours.
    final adopted = id == null
        ? owner == _Owner.ours &&
              status.contentId == current.contentId &&
              status.playerState != 'IDLE'
        : token != null && (token == current.token || _queued(token) != null);
    if (adopted) {
      _superseding = false;
      return null;
    }
    if (id == null || owner != _Owner.unknown) return const [];
    _held = status;
    return _requested.add(id)
        ? [
            CastRequestItems([id]),
          ]
        : const [];
  }

  // ---- internals ----

  /// An idle status of ours. FINISHED with anything queued (or a flip in the
  /// same status) asks the receiver first: a churning receiver reports
  /// FINISHED before its flip. The reply decides ([onStatusReply]); inside a
  /// reply nothing is asked again.
  List<CastQueueOutput> _idle(
    MediaStatusInfo status,
    bool advanced,
    bool reply,
  ) {
    final reason = status.idleReason;
    if (reason != null && _idleSeen == reason) return const [];
    switch (reason) {
      case 'FINISHED':
        _idleSeen = reason;
        _finishPending = true;
        if (advanced || _next != null || _replaced.isNotEmpty) {
          return reply ? const [] : const [CastRequestStatus()];
        }
        return _finish(const RemoteEnded());
      case 'CANCELLED':
        if (_expectCancel) {
          _expectCancel = false;
          _idleSeen = reason;
          return const [];
        }
        return _finish(const RemoteExternalTakeover());
      case 'ERROR':
        return _failCurrent();
      case 'INTERRUPTED':
        _idleSeen = reason;
        return _requestStatus(status.mediaSessionId);
      default:
        return const [];
    }
  }

  /// The current item failed: terminal, except for a rendered WAV that never
  /// started, which the deck retries as passthrough (once per token, no
  /// [_done]). An error after it started is a real failure.
  List<CastQueueOutput> _failCurrent() {
    final current = _current!;
    if (!current.rendered || _startedToken == current.token) {
      return _finish(const RemoteFailed());
    }
    if (_refusedToken == current.token) return const [];
    _refusedToken = current.token;
    return [
      CastQueueEvent(RemoteLoadRefused(current.token, RefusalKind.refused)),
    ];
  }

  List<CastQueueOutput> _finish(RemoteTransportEvent event) {
    _done = true;
    if (event is RemoteExternalTakeover) _takenOver = true;
    return [CastQueueEvent(event)];
  }

  List<CastQueueOutput> _requestStatus(int? session) {
    if (_statusRequestedFor == session && session != null) return const [];
    _statusRequestedFor = session;
    return const [CastRequestStatus()];
  }

  void _remember(CastQueueEntry entry) {
    _sent
      ..remove(entry.contentId)
      ..add(entry.contentId);
    if (_sent.length > _sentCap) _sent.removeAt(0);
    final id = entry.itemId;
    if (id != null) _itemToken[id] = entry.token;
  }

  /// The next or a replaced next with [token], the entry a flip may consume.
  CastQueueEntry? _queued(int token) {
    if (_next?.token == token) return _next;
    for (final entry in _replaced) {
      if (entry.token == token) return entry;
    }
    return null;
  }

  /// Item ids of our queue entries named by a reply (QUEUE_INSERT).
  void learnItems(List<CastQueueItemInfo>? items) => _learn(items);

  void _learn(List<CastQueueItemInfo>? items) {
    if (items == null) return;
    for (final item in items) {
      switch (_itemOwner(item)) {
        case _Owner.ours:
          final token = _itemTokenOf(item);
          if (token != null) _itemToken[item.itemId] = token;
          _foreignItems.remove(item.itemId);
        case _Owner.foreign:
          _foreignItems.add(item.itemId);
          _itemToken.remove(item.itemId);
        case _Owner.unknown:
          break;
      }
    }
  }

  _Owner _itemOwner(CastQueueItemInfo item) {
    final s = item.customData?['s'];
    if (s != null) return s == nonce ? _Owner.ours : _Owner.foreign;
    if (_itemToken.containsKey(item.itemId)) return _Owner.ours;
    final c = item.contentId;
    if (c == null) return _Owner.unknown;
    return _sentContent(c) ? _Owner.ours : _Owner.foreign;
  }

  /// Whether [contentId] is one we sent: always the current, next and replaced
  /// entries (whatever the FIFO forgot), else the [_sent] window.
  bool _sentContent(String contentId) =>
      _current?.contentId == contentId ||
      _next?.contentId == contentId ||
      _replaced.any((e) => e.contentId == contentId) ||
      _sent.contains(contentId);

  /// The token of one of our items: `customData.navis`, else its contentId.
  int? _itemTokenOf(CastQueueItemInfo item) {
    final data = item.customData;
    if (data != null && data['s'] != null) {
      final navis = data['navis'];
      return data['s'] == nonce && navis is num ? navis.toInt() : null;
    }
    return _tokenByContent(item.contentId);
  }

  /// A contentId names the queued next first (a flip is what we look for),
  /// then a replaced next, then the current entry. contentIds are unique per
  /// occurrence (`remote_transport.dart:33-36`), so the order only matters for
  /// a broken mapper.
  int? _tokenByContent(String? contentId) {
    if (contentId == null) return null;
    for (final entry in [?_next, ..._replaced.reversed, ?_current]) {
      if (entry.contentId == contentId) return entry.token;
    }
    return null;
  }

  _Owner _owner(MediaStatusInfo status) {
    final id = status.currentItemId;
    final items = status.items;
    if (items != null && items.isNotEmpty) {
      final current = id == null
          ? null
          : items.where((i) => i.itemId == id).firstOrNull;
      if (current != null) {
        final owner = _itemOwner(current);
        if (owner != _Owner.unknown) return owner;
      } else if (id == null) {
        final owners = items.map(_itemOwner).toSet();
        if (owners.contains(_Owner.ours)) return _Owner.ours;
        if (owners.contains(_Owner.foreign)) return _Owner.foreign;
      }
    }
    final contentId = status.contentId;
    if (contentId != null) {
      return _sentContent(contentId) ? _Owner.ours : _Owner.foreign;
    }
    if (id != null) {
      if (_itemToken.containsKey(id)) return _Owner.ours;
      if (_foreignItems.contains(id)) return _Owner.foreign;
      if (_assumedOurs.contains(id)) return _Owner.ours;
    }
    return _Owner.unknown;
  }

  /// The token of the status's current item, or null when it cannot be mapped.
  int? _tokenOf(MediaStatusInfo status) {
    final id = status.currentItemId;
    if (id == null) return _tokenByContent(status.contentId);
    final item = status.items?.where((i) => i.itemId == id).firstOrNull;
    final token =
        (item == null ? null : _itemTokenOf(item)) ??
        _itemToken[id] ??
        _tokenByContent(status.contentId);
    if (token != null) _itemToken.putIfAbsent(id, () => token);
    return token;
  }
}
