import 'package:navis/src/features/casting/data/googlecast/cast_media_channel.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

/// One queue occurrence the transport sent to the receiver: the player's
/// [token] (unique per occurrence) and the `contentId` of its media (the
/// fallback identity when a receiver strips `customData`). [itemId] is known
/// only when the transport already learned it from a reply; usually the
/// reducer learns it from the `items` of a later status.
class CastQueueEntry {
  const new({required this.token, required this.contentId, this.itemId});

  final int token;
  final String contentId;
  final int? itemId;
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

/// The queue-advance state machine for one Google Cast session: decides from
/// MEDIA_STATUS messages and errors when the receiver moved on to the queued
/// next entry, finished, failed or was taken over. Pure and synchronous (no
/// I/O, no timers). Never throws on hostile or unexpected statuses.
///
/// The transport tells it what it asked of the receiver ([loaded],
/// [nextInserted], [nextRemoved], [stopped]) before it sends the command, so a
/// status can never outrun the intent it answers. It feeds every parsed
/// status to [onStatus], every [CastError] to [onError] and the answer of a
/// [CastRequestItems] to [onItems].
///
/// Ownership of a status is three-valued, judged from the current item (its
/// `customData` `{navis: token, s: nonce}`, or its `contentId` against the ones
/// we sent): **ours**, **foreign**, or **unknown** when nothing can be judged.
/// Only foreign ends the session as a takeover; unknown asks the receiver.
/// `mediaSessionId` is assumed to grow: a smaller one is a stale status.
///
/// After [RemoteEnded], [RemoteFailed], [RemoteExternalTakeover] or
/// [stopped] the reducer stays silent until the next [loaded].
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
  int? _sessionId;
  int? _currentItemId;
  int? _statusRequestedFor;
  RemotePlayState? _lastState;
  MediaStatusInfo? _held;
  bool _superseding = false;
  bool _idleHandled = false;
  bool _done = false;

  // ---- intents ----

  /// We sent `QUEUE_LOAD`/`LOAD` for [current] (and [next]): the new queue
  /// replaces everything, and the old item's INTERRUPTED or LOAD_CANCELLED is
  /// expected until the first status of ours arrives.
  void loaded(CastQueueEntry current, CastQueueEntry? next) {
    _current = current;
    _next = next;
    _replaced.clear();
    _itemToken.clear();
    _foreignItems.clear();
    _requested.clear();
    _statusRequestedFor = null;
    _currentItemId = null;
    _lastState = null;
    _held = null;
    _idleHandled = false;
    _superseding = true;
    _done = false;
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

  /// We sent STOP or are handing back: its IDLE CANCELLED is ours, say
  /// nothing more.
  void stopped() => _done = true;

  // ---- inputs ----

  /// The answer to a [CastRequestItems]: the items the receiver listed.
  /// Re-judges the status that was waiting for them.
  List<CastQueueOutput> onItems(List<CastQueueItemInfo> items) {
    if (_done) return const [];
    _learn(items);
    final held = _held;
    _held = null;
    return held == null ? const [] : onStatus(held);
  }

  List<CastQueueOutput> onError(CastError error) {
    if (_done || _current == null) return const [];
    switch (error.type) {
      case 'LOAD_FAILED':
        final id = error.itemId;
        // Only the item that plays (or the load in flight) fails the session.
        // Another known item (the queued next) is the transport's fallback to
        // handle; an item we cannot place is asked about, never guessed.
        if (id == null || _currentItemId == null || id == _currentItemId) {
          return _finish(const RemoteFailed());
        }
        return _itemToken.containsKey(id) || !_requested.add(id)
            ? const []
            : [
                CastRequestItems([id]),
              ];
      case 'LOAD_CANCELLED':
        return _superseding ? const [] : _requestStatus(_sessionId);
      default: // INVALID_REQUEST, LAUNCH_ERROR: the wire/session layers own them
        return const [];
    }
  }

  List<CastQueueOutput> onStatus(MediaStatusInfo status) {
    final current = _current;
    if (_done || current == null) return const [];
    final adopted = _sessionId;
    // An older session (the superseded load's INTERRUPTED, a late poll).
    if (adopted != null && status.mediaSessionId < adopted) return const [];

    _learn(status.items);
    final owner = _owner(status);
    if (owner == _Owner.foreign) return _finish(const RemoteExternalTakeover());

    final idle = status.playerState == 'IDLE';
    if (owner == _Owner.unknown &&
        !(idle && status.mediaSessionId == adopted)) {
      // A session that has been ours and ends with nothing to judge is ours
      // (a foreign load would have shown a foreign item); anything else asks.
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
      _superseding = false;
      _idleHandled = false;
    }
    final out = <CastQueueOutput>[];
    final id = status.currentItemId;
    final token = _tokenOf(status);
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
        out.add(CastQueueEvent(RemoteAdvanced(entry.token)));
      }
    }
    if (idle) return [...out, ..._idle(status)];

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
    // Only a track we can map to our entry has a position of ours.
    if ((state == RemotePlayState.playing || state == RemotePlayState.paused) &&
        token != null) {
      out.add(
        CastQueueEvent(
          RemotePositionChanged(
            Duration(milliseconds: (status.currentTime * 1000).round()),
          ),
        ),
      );
    }
    return out;
  }

  // ---- internals ----

  List<CastQueueOutput> _idle(MediaStatusInfo status) {
    if (_idleHandled) return const [];
    switch (status.idleReason) {
      case 'FINISHED':
        _idleHandled = true;
        return _next == null
            ? _finish(const RemoteEnded())
            : const [CastNextIgnored()];
      case 'CANCELLED':
        return _finish(const RemoteExternalTakeover());
      case 'ERROR':
        return _finish(const RemoteFailed());
      case 'INTERRUPTED':
        if (_superseding) return const [];
        _idleHandled = true;
        return _requestStatus(status.mediaSessionId);
      default:
        return const [];
    }
  }

  List<CastQueueOutput> _finish(RemoteTransportEvent event) {
    _done = true;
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
    final c = item.contentId;
    if (c == null) return _Owner.unknown;
    return _sent.contains(c) ? _Owner.ours : _Owner.foreign;
  }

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
  /// then a replaced next, then the current entry.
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
      return _sent.contains(contentId) ? _Owner.ours : _Owner.foreign;
    }
    if (id != null) {
      if (_itemToken.containsKey(id)) return _Owner.ours;
      if (_foreignItems.contains(id)) return _Owner.foreign;
    }
    return _Owner.unknown;
  }

  /// The token of the status's current item, or null when it cannot be mapped.
  int? _tokenOf(MediaStatusInfo status) {
    final id = status.currentItemId;
    if (id == null) return null;
    final item = status.items?.where((i) => i.itemId == id).firstOrNull;
    final token =
        (item == null ? null : _itemTokenOf(item)) ??
        _itemToken[id] ??
        _tokenByContent(status.contentId);
    if (token != null) _itemToken.putIfAbsent(id, () => token);
    return token;
  }
}
