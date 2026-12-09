import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_media_channel.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_queue_reducer.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

// Equivalent by design (no test): `_sessionId` reset in loaded() (re-adopted
// before use), `_held` (its session is <= the pre-load id), and
// `_statusRequestedFor` (a load always mints a new session id).
const _nonce = 'nonce-1';

CastQueueEntry _entry(int token, {int? itemId, bool rendered = false}) =>
    CastQueueEntry(
      token: token,
      contentId: 'http://lan/t$token',
      itemId: itemId,
      rendered: rendered,
    );

/// An item of ours as the receiver echoes it; [strip] drops `customData`.
CastQueueItemInfo _item(int itemId, int token, {bool strip = false}) =>
    CastQueueItemInfo(
      itemId: itemId,
      customData: strip ? null : {'navis': token, 's': _nonce},
      contentId: 'http://lan/t$token',
    );

CastQueueItemInfo _foreign(int itemId) => CastQueueItemInfo(
  itemId: itemId,
  customData: const {'navis': 99, 's': 'someone-else'},
  contentId: 'http://other/x',
);

MediaStatusInfo _status(
  String state, {
  int session = 1,
  int? current,
  String? idle,
  double time = 0,
  List<CastQueueItemInfo>? items,
  String? contentId,
}) => MediaStatusInfo(
  mediaSessionId: session,
  playerState: state,
  currentItemId: current,
  idleReason: idle,
  currentTime: time,
  items: items,
  contentId: contentId,
);

String _show(CastQueueOutput output) => switch (output) {
  CastQueueEvent(:final event) => switch (event) {
    RemoteAdvanced(:final token) => 'advanced:$token',
    RemoteStateChanged(:final state) => 'state:${state.name}',
    RemotePositionChanged(:final position) => 'pos:${position.inMilliseconds}',
    RemoteEnded() => 'ended',
    RemoteFailed() => 'failed',
    RemoteExternalTakeover() => 'takeover',
    RemoteRateChanged() => 'rate',
    RemoteLoadRefused(:final token, :final kind) =>
      'refused:$token:${kind.name}',
    RemoteStarted(:final token) => 'started:$token',
  },
  CastRequestItems(:final itemIds) => 'items:$itemIds',
  CastRequestStatus() => 'status',
  CastNextIgnored() => 'ignored',
};

/// Without `started:*` (B2 tests read [_shownAll]).
List<String> _shown(List<CastQueueOutput> outputs) =>
    _shownAll(outputs).where((e) => !e.startsWith('started')).toList();

List<String> _shownAll(List<CastQueueOutput> outputs) =>
    outputs.map(_show).toList();

/// The first status of a load as the emulator sends it: BUFFERING with
/// `currentItemId` + `contentId` and no items (they come on a later reply).
/// [strip] adds the item as a receiver echoes it without `customData`.
MediaStatusInfo _ack(int session, int item, int token, {bool strip = false}) =>
    MediaStatusInfo(
      mediaSessionId: session,
      playerState: 'BUFFERING',
      currentItemId: item,
      contentId: 'http://lan/t$token',
      items: strip ? [_item(item, token, strip: true)] : null,
    );

List<CastQueueOutput> _reply(
  CastQueueReducer r,
  List<MediaStatusInfo> statuses,
) => r.onStatusReply(statuses);

/// A reducer after `load(t1, t2)` whose ack named item 10 = t1 and 11 = t2.
CastQueueReducer _loaded({bool ack = true, bool next = true}) {
  final reducer = CastQueueReducer(nonce: _nonce)
    ..loaded(_entry(1), next ? _entry(2) : null, requestId: 1);
  if (ack) {
    reducer.onStatus(
      _status(
        'BUFFERING',
        current: 10,
        items: [_item(10, 1), if (next) _item(11, 2)],
      ),
    );
  }
  return reducer;
}

void main() {
  group('rule 1: advance', () {
    test('a flip to the mapped next emits one RemoteAdvanced', () {
      final r = _loaded();
      expect(r.onStatus(_status('PLAYING', current: 10, time: 3)), [
        isA<CastQueueEvent>(),
        isA<CastQueueEvent>(), // RemoteStarted
        isA<CastQueueEvent>(),
      ]);
      expect(_shown(r.onStatus(_status('PLAYING', current: 11, time: 0.5))), [
        'advanced:2',
        'pos:500',
      ]);
    });

    test('repeated statuses for the same item emit nothing more', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      r.onStatus(_status('PLAYING', current: 11));
      final again = _shown(
        r.onStatus(_status('PLAYING', current: 11, time: 2)),
      );
      expect(again, ['pos:2000']);
      expect(again, isNot(contains('advanced:2')));
    });

    test('a flip to a replaced next counts once, with the replaced token', () {
      final r = _loaded()..nextInserted(_entry(3));
      // INSERT acknowledged: queue [10, 12(t3), 11(t2)].
      r.onStatus(
        _status(
          'PLAYING',
          current: 10,
          items: [_item(10, 1), _item(12, 3), _item(11, 2)],
        ),
      );
      expect(_shown(r.onStatus(_status('PLAYING', current: 11))), [
        'advanced:2',
        'pos:0',
      ]);
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 11)))
            .where((e) => e.startsWith('advanced')),
        isEmpty,
      );
    });

    test('the replaced next is forgotten past replacedNextCap', () {
      final r = _loaded()
        ..nextInserted(_entry(3))
        ..nextInserted(_entry(4))
        ..nextInserted(_entry(5));
      r.onStatus(
        _status(
          'PLAYING',
          current: 10,
          items: [_item(10, 1), _item(11, 2), _item(12, 3), _item(13, 4)],
        ),
      );
      // t2 was pushed out (cap 2: t3, t4 remain), so its flip is no advance.
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 11))),
        isNot(contains('advanced:2')),
      );
    });

    test('interleaving: INSERT acked, flip before REMOVE, REMOVE status', () {
      final r = _loaded()..nextInserted(_entry(3));
      r.onStatus(
        _status(
          'PLAYING',
          current: 10,
          items: [_item(10, 1), _item(11, 2), _item(12, 3)],
        ),
      );
      final flip = _shown(r.onStatus(_status('PLAYING', current: 11)));
      expect(flip.where((e) => e.startsWith('advanced')), ['advanced:2']);
      // The player answers the advance with another setNext (t3 follows).
      r.nextInserted(_entry(3, itemId: 12));
      // The REMOVE status lists the queue without the removed old next.
      expect(
        _shown(
          r.onStatus(
            _status(
              'PLAYING',
              current: 11,
              items: [_item(11, 2), _item(12, 3)],
            ),
          ),
        ),
        isNot(contains(startsWith('advanced'))),
      );
      // No track was lost: the later flip to t3 advances once.
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 12)))
            .where((e) => e.startsWith('advanced')),
        ['advanced:3'],
      );
    });

    test('loop-one: the same token advances twice when re-mapped', () {
      final r = CastQueueReducer(nonce: _nonce)
        ..loaded(_entry(1), _entry(2), requestId: 0);
      r.onStatus(
        _status('PLAYING', current: 10, items: [_item(10, 1), _item(11, 2)]),
      );
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 11))),
        contains('advanced:2'),
      );
      // Loop-one: token 2 is queued again as its own next, as a new item.
      r.nextInserted(_entry(2));
      r.onStatus(
        _status('PLAYING', current: 11, items: [_item(11, 2), _item(12, 2)]),
      );
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 12))),
        contains('advanced:2'),
      );
    });
  });

  group('rule 2: end', () {
    test('IDLE FINISHED with no next emits RemoteEnded once', () {
      final r = _loaded(next: false);
      r.onStatus(_status('PLAYING', current: 10));
      expect(_shown(r.onStatus(_status('IDLE', idle: 'FINISHED'))), ['ended']);
      expect(r.onStatus(_status('IDLE', idle: 'FINISHED')), isEmpty);
    });

    test('IDLE FINISHED with a next the receiver ignored asks to load it', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      final done = _status('IDLE', current: 10, idle: 'FINISHED');
      expect(_shown(r.onStatus(done)), ['status']);
      expect(r.onStatus(done), isEmpty);
      expect(_shown(_reply(r, [done])), ['ignored']);
    });
  });

  group('rule 3: takeover', () {
    test('IDLE CANCELLED on our item', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        _shown(r.onStatus(_status('IDLE', current: 10, idle: 'CANCELLED'))),
        ['takeover'],
      );
    });

    test('IDLE CANCELLED with no item (another sender stopped)', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(_shown(r.onStatus(_status('IDLE', idle: 'CANCELLED'))), [
        'takeover',
      ]);
    });

    test('a foreign LOAD on the same session', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        _shown(
          r.onStatus(_status('BUFFERING', current: 20, items: [_foreign(20)])),
        ),
        ['takeover'],
      );
    });

    test('silent after a takeover until the next load', () {
      final r = _loaded();
      r.onStatus(_status('IDLE', idle: 'CANCELLED'));
      expect(r.onStatus(_status('PLAYING', current: 10)), isEmpty);
      r
        ..loaded(_entry(7), null, requestId: 0)
        ..onStatus(
          _status('BUFFERING', session: 2, current: 30, items: [_item(30, 7)]),
        );
      expect(
        _shown(r.onStatus(_status('PLAYING', session: 2, current: 30))),
        contains('state:playing'),
      );
    });

    test('stopped() silences our own STOP and its CANCELLED', () {
      final r = _loaded()..stopped();
      expect(r.onStatus(_status('IDLE', idle: 'CANCELLED')), isEmpty);
    });
  });

  group('rule 4: superseding load', () {
    test('INTERRUPTED of the replaced item emits nothing', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      r.loaded(_entry(5), null, requestId: 0);
      expect(
        r.onStatus(_status('IDLE', current: 10, idle: 'INTERRUPTED')),
        isEmpty,
      );
    });

    test('LOAD_CANCELLED of the replaced load emits nothing', () {
      final r = _loaded()..loaded(_entry(5), null, requestId: 0);
      expect(r.onError(const CastError(type: 'LOAD_CANCELLED')), isEmpty);
    });

    test(
      'INTERRUPTED we did not cause asks for a status, never a takeover',
      () {
        final r = _loaded();
        r.onStatus(_status('PLAYING', current: 10));
        expect(
          _shown(r.onStatus(_status('IDLE', current: 10, idle: 'INTERRUPTED'))),
          ['status'],
        );
      },
    );

    test('the old item (customData stripped) is not foreign after a load', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      r.loaded(_entry(5), null, requestId: 0);
      expect(
        r.onStatus(
          _status(
            'IDLE',
            current: 10,
            idle: 'INTERRUPTED',
            items: [_item(10, 1, strip: true)],
          ),
        ),
        isEmpty,
      );
    });
  });

  group('rule 5: failure', () {
    test('IDLE ERROR', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(_shown(r.onStatus(_status('IDLE', current: 10, idle: 'ERROR'))), [
        'failed',
      ]);
    });

    test('LOAD_FAILED on the current item', () {
      final r = _loaded();
      expect(
        _shown(r.onError(const CastError(type: 'LOAD_FAILED', itemId: 10))),
        ['failed'],
      );
    });

    test('LOAD_FAILED of the load itself (its request id)', () {
      final r = _loaded(ack: false);
      expect(
        _shown(r.onError(const CastError(type: 'LOAD_FAILED', requestId: 1))),
        ['failed'],
      );
    });

    test('LOAD_FAILED on the queued next is not a failure', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        r.onError(const CastError(type: 'LOAD_FAILED', itemId: 11)),
        isEmpty,
      );
    });

    test('LOAD_FAILED on an item we cannot place waits for its status', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        r.onError(const CastError(type: 'LOAD_FAILED', itemId: 77)),
        isEmpty,
      );
    });

    test('INVALID_REQUEST is left to the wire layer', () {
      expect(
        _loaded().onError(const CastError(type: 'INVALID_REQUEST')),
        isEmpty,
      );
    });
  });

  group('rule 6: transitioning', () {
    test('BUFFERING and LOADING are transitioning, not an advance', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(_shown(r.onStatus(_status('BUFFERING', current: 10))), [
        'state:transitioning',
      ]);
      expect(r.onStatus(_status('LOADING', current: 10)), isEmpty);
    });
  });

  group('rule 7: session ids', () {
    test('a status from an older session is dropped', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', session: 5, current: 10));
      expect(
        r.onStatus(_status('IDLE', session: 4, idle: 'CANCELLED')),
        isEmpty,
      );
      expect(
        _shown(r.onStatus(_status('IDLE', session: 5, idle: 'CANCELLED'))),
        ['takeover'],
      );
    });

    test('a new id carrying our items is adopted (churn) and advances', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', session: 1, current: 10));
      expect(
        _shown(
          r.onStatus(
            _status(
              'PLAYING',
              session: 2,
              current: 11,
              items: [_item(10, 1), _item(11, 2)],
            ),
          ),
        ),
        contains('advanced:2'),
      );
      // The old id is now stale.
      expect(
        r.onStatus(_status('IDLE', session: 1, idle: 'CANCELLED')),
        isEmpty,
      );
    });

    test('a new id with a foreign item is a takeover', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        _shown(
          r.onStatus(
            _status('PLAYING', session: 2, current: 20, items: [_foreign(20)]),
          ),
        ),
        ['takeover'],
      );
    });

    test('a new id with nothing to judge requests items, never a takeover', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(_shown(r.onStatus(_status('PLAYING', session: 2, current: 20))), [
        'items:[20]',
      ]);
      // Asked once; the same unknown status asks nothing more.
      expect(r.onStatus(_status('PLAYING', session: 2, current: 20)), isEmpty);
    });

    test('the items answer settles a held status: ours is adopted', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        _shown(
          r.onStatus(_status('PLAYING', session: 2, current: 12, time: 1)),
        ),
        ['items:[12]'],
      );
      expect(_shown(r.onItems([_item(12, 2)])), ['advanced:2', 'pos:1000']);
    });

    test('the items answer settles a held status: foreign is a takeover', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      r.onStatus(_status('PLAYING', session: 2, current: 20));
      expect(_shown(r.onItems([_foreign(20)])), ['takeover']);
    });

    test('an answer that still cannot judge settles as ours', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      r.onStatus(_status('PLAYING', session: 2, current: 20));
      expect(r.onItems(const []), isEmpty);
      expect(r.mediaSessionId, 2);
      expect(r.onStatus(_status('PLAYING', session: 2, current: 20)), isEmpty);
    });
  });

  group('rule 8: unknown item without items', () {
    test('currentItemId only: request that item, no guess', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      final out = r.onStatus(_status('PLAYING', current: 42));
      expect(_shown(out), ['items:[42]']);
    });

    test('no item id and no content: a status request, once per session', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(_shown(r.onStatus(_status('PLAYING', session: 2))), ['status']);
      expect(r.onStatus(_status('PLAYING', session: 2)), isEmpty);
    });
  });

  group('rule 9: stripped customData', () {
    test('our contentId is ours: the flip still advances', () {
      final r = _loaded(ack: false);
      r.onStatus(
        _status(
          'PLAYING',
          current: 10,
          items: [_item(10, 1, strip: true), _item(11, 2, strip: true)],
        ),
      );
      expect(
        _shown(
          r.onStatus(
            _status('PLAYING', current: 11, contentId: 'http://lan/t2'),
          ),
        ),
        contains('advanced:2'),
      );
    });

    test('top-level contentId alone resolves a new item', () {
      final r = _loaded(ack: false);
      r.onStatus(_status('PLAYING', current: 10, contentId: 'http://lan/t1'));
      expect(
        _shown(
          r.onStatus(
            _status('PLAYING', current: 11, contentId: 'http://lan/t2'),
          ),
        ),
        contains('advanced:2'),
      );
    });

    test('a stripped item with another contentId is foreign', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        _shown(
          r.onStatus(
            _status('PLAYING', current: 30, contentId: 'http://other/y'),
          ),
        ),
        ['takeover'],
      );
    });
  });

  group('rule 10: state and position', () {
    test('PLAYING and PAUSED emit state once and the position each time', () {
      final r = _loaded();
      expect(_shown(r.onStatus(_status('PLAYING', current: 10, time: 1.25))), [
        'state:playing',
        'pos:1250',
      ]);
      expect(_shown(r.onStatus(_status('PLAYING', current: 10, time: 2))), [
        'pos:2000',
      ]);
      expect(_shown(r.onStatus(_status('PAUSED', current: 10, time: 2))), [
        'state:paused',
        'pos:2000',
      ]);
    });

    test('no position from our item that maps to no entry', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      // Ours by nonce, but no token and a content id we never sent.
      const odd = CastQueueItemInfo(
        itemId: 50,
        customData: {'s': _nonce},
        contentId: 'http://lan/unmapped',
      );
      final out = _shown(
        r.onStatus(_status('PLAYING', current: 50, time: 9, items: [odd])),
      );
      expect(out.where((e) => e.startsWith('pos')), isEmpty);
    });

    test('no position or state from a foreign item', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        _shown(
          r.onStatus(
            _status('PLAYING', current: 20, time: 9, items: [_foreign(20)]),
          ),
        ),
        ['takeover'],
      );
    });
  });

  group('superseding load (A-1)', () {
    test('pre-load session: every status is dropped, idle or not', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      r.loaded(_entry(5), null, requestId: 9);
      expect(r.onStatus(_status('PLAYING', current: 10, time: 99)), isEmpty);
      expect(r.onStatus(_status('IDLE', idle: 'FINISHED')), isEmpty);
      expect(r.onStatus(_status('IDLE', current: 10, idle: 'ERROR')), isEmpty);
      expect(
        r.onStatus(_status('IDLE', current: 10, idle: 'CANCELLED')),
        isEmpty,
      );
      expect(_shown(r.onStatus(_ack(2, 30, 5))), ['state:transitioning']);
      expect(_shown(r.onStatus(_status('PLAYING', session: 2, current: 30))), [
        'state:playing',
        'pos:0',
      ]);
    });

    for (final fed in [true, false]) {
      test('first load over foreign media never takes over (fed: $fed)', () {
        final r = CastQueueReducer(nonce: _nonce);
        MediaStatusInfo foreign(String state, {String? idle}) => _status(
          state,
          session: 5,
          current: 3,
          idle: idle,
          contentId: 'http://other/x',
        );
        if (fed) r.onStatus(foreign('PLAYING'));
        r.loaded(_entry(1), null, requestId: 1);
        expect(r.onStatus(foreign('IDLE', idle: 'INTERRUPTED')), isEmpty);
        expect(_reply(r, [foreign('PLAYING')]), isEmpty);
        expect(_shown(r.onStatus(_ack(6, 10, 1, strip: true))), [
          'state:transitioning',
        ]);
        expect(
          _shown(
            r.onStatus(
              _status(
                'PLAYING',
                session: 6,
                current: 20,
                items: [_foreign(20)],
              ),
            ),
          ),
          ['takeover'],
        );
      });
    }

    test("superseding ends only on this load's status", () {
      final r = _loaded();
      r.loaded(_entry(5), null, requestId: 9);
      // The old queue churned: session 2 plays old t2, not this load's t5.
      expect(
        r.onStatus(
          _status(
            'PLAYING',
            session: 2,
            current: 11,
            contentId: 'http://lan/t2',
          ),
        ),
        isEmpty,
      );
      expect(r.loadAcknowledged, isFalse);
      // Same with the old item's customData: ours, but not this load's token.
      expect(
        r.onStatus(
          _status('PLAYING', session: 3, current: 11, items: [_item(11, 2)]),
        ),
        isEmpty,
      );
      expect(r.loadAcknowledged, isFalse);
      expect(
        _shown(
          r.onError(
            const CastError(type: 'LOAD_FAILED', requestId: 9, itemId: 30),
          ),
        ),
        ['failed'],
      );
    });

    test('an item-less status asks nothing; an unknown item asks items', () {
      final r = _loaded();
      r.loaded(_entry(5), null, requestId: 9);
      expect(
        r.onStatus(_status('IDLE', session: 3, idle: 'INTERRUPTED')),
        isEmpty,
      );
      expect(
        _shown(r.onStatus(_status('BUFFERING', session: 4, current: 30))),
        ['items:[30]'],
      );
      expect(_shown(r.onItems([_item(30, 5)])), ['state:transitioning']);
    });
  });

  group('loaded() resets', () {
    CastQueueReducer b(CastQueueReducer r, {CastQueueEntry? next}) =>
        r..loaded(_entry(5), next, requestId: 9);

    test('_replaced', () {
      final r = _loaded()..nextInserted(_entry(3));
      b(r).onStatus(_ack(2, 30, 5));
      expect(
        _shown(
          r.onStatus(
            _status(
              'PLAYING',
              session: 2,
              current: 11,
              contentId: 'http://lan/t2',
            ),
          ),
        ),
        isNot(contains('advanced:2')),
      );
    });

    test('_itemToken', () {
      final r = _loaded();
      b(r).onStatus(_ack(2, 30, 5));
      expect(_shown(r.onStatus(_status('PLAYING', session: 2, current: 10))), [
        'items:[10]',
      ]);
    });

    test('_foreignItems', () {
      final r = _loaded();
      r.onStatus(
        _status('PLAYING', current: 10, items: [_item(10, 1), _foreign(20)]),
      );
      b(r).onStatus(_ack(2, 30, 5));
      expect(_shown(r.onStatus(_status('PLAYING', session: 2, current: 20))), [
        'items:[20]',
      ]);
    });

    test('_requested', () {
      final r = _loaded();
      expect(_shown(r.onStatus(_status('PLAYING', current: 40))), [
        'items:[40]',
      ]);
      b(r).onStatus(_ack(2, 30, 5));
      expect(_shown(r.onStatus(_status('PLAYING', session: 2, current: 40))), [
        'items:[40]',
      ]);
    });

    test('_lastState', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      b(r);
      expect(
        _shown(
          r.onStatus(
            _status(
              'PLAYING',
              session: 2,
              current: 30,
              contentId: 'http://lan/t5',
            ),
          ),
        ),
        ['state:playing', 'pos:0'],
      );
    });

    test('_currentItemId: loop-one after an advance is not an advance', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(_shown(r.onStatus(_status('PLAYING', current: 11))), [
        'advanced:2',
        'pos:0',
      ]);
      r.loaded(_entry(2), _entry(2), requestId: 9);
      expect(_shown(r.onStatus(_ack(2, 30, 2))), ['state:transitioning']);
    });

    test('_idleSeen', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        _shown(r.onStatus(_status('IDLE', current: 10, idle: 'FINISHED'))),
        ['status'],
      );
      r.loaded(_entry(7), null, requestId: 9);
      expect(
        _shown(
          r.onStatus(
            _status(
              'IDLE',
              session: 2,
              current: 30,
              idle: 'FINISHED',
              items: [_item(30, 7)],
            ),
          ),
        ),
        ['ended'],
      );
    });

    test('_takenOver', () {
      final r = _loaded();
      r.onStatus(_status('IDLE', idle: 'CANCELLED'));
      expect(r.stillOurs, isFalse);
      r.loaded(_entry(7), null, requestId: 9);
      expect(r.stillOurs, isTrue);
    });
  });

  group('ownership (A-2)', () {
    for (final acked in [true, false]) {
      test(
        'current, next and replaced stay ours past the FIFO (ack $acked)',
        () {
          final r = _loaded(ack: false);
          if (acked) r.onStatus(_ack(1, 10, 1, strip: true));
          for (var i = 0; i < 40; i++) {
            r.nextInserted(_entry(3 + i));
          }
          expect(
            _shown(
              r.onStatus(
                _status(
                  'PLAYING',
                  current: 10,
                  items: [_item(10, 1, strip: true)],
                ),
              ),
            ),
            acked ? ['state:playing', 'pos:0'] : ['state:playing', 'pos:0'],
          );
        },
      );
    }

    test('a mapped item stays ours when its contentId aged out', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      for (var i = 0; i < 40; i++) {
        r.nextInserted(_entry(3 + i));
      }
      expect(
        r.onStatus(
          _status('PLAYING', current: 11, items: [_item(11, 2, strip: true)]),
        ),
        isEmpty,
      );
    });

    test('a stripped contentId older than the window is foreign', () {
      final r = _loaded();
      for (var i = 0; i < 34; i++) {
        r.nextInserted(_entry(3 + i));
      }
      const old = CastQueueItemInfo(itemId: 50, contentId: 'http://lan/t3');
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 50, items: [old]))),
        ['takeover'],
      );
    });

    test('the nonce outranks contentId', () {
      final r = _loaded();
      const other = CastQueueItemInfo(
        itemId: 10,
        customData: {'navis': 1, 's': 'other'},
        contentId: 'http://lan/t1',
      );
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 10, items: [other]))),
        ['takeover'],
      );
    });

    test('customData token outranks contentId', () {
      final r = _loaded(ack: false);
      r.onStatus(_status('PLAYING', current: 10, items: [_item(10, 1)]));
      const two = CastQueueItemInfo(
        itemId: 11,
        customData: {'navis': 2, 's': _nonce},
        contentId: 'http://lan/t1',
      );
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 11, items: [two]))),
        contains('advanced:2'),
      );
    });

    CastQueueReducer withIds() =>
        CastQueueReducer(nonce: _nonce)
          ..loaded(_entry(1, itemId: 10), _entry(2, itemId: 11), requestId: 0);

    test('intent itemIds map without items', () {
      final r = withIds();
      expect(_shown(r.onStatus(_status('PLAYING', current: 10))), [
        'state:playing',
        'pos:0',
      ]);
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 11))),
        contains('advanced:2'),
      );
    });

    test('an item listed with a foreign nonce stays foreign', () {
      final r = withIds();
      r.onStatus(
        _status('PLAYING', current: 10, items: [_item(10, 1), _foreign(11)]),
      );
      expect(_shown(r.onStatus(_status('PLAYING', current: 11))), ['takeover']);
    });

    test('items without currentItemId judge the session', () {
      final r = _loaded();
      expect(
        _shown(
          r.onStatus(_status('PAUSED', session: 2, items: [_item(10, 1)])),
        ),
        ['state:paused'],
      );
      expect(r.mediaSessionId, 2);
      final f = _loaded();
      expect(
        _shown(
          f.onStatus(_status('PAUSED', session: 2, items: [_foreign(20)])),
        ),
        ['takeover'],
      );
    });
  });

  group('LOAD_FAILED (A-3)', () {
    test('stale LOAD_FAILED by requestId', () {
      final r = CastQueueReducer(nonce: _nonce)
        ..loaded(_entry(1), _entry(2), requestId: 7);
      expect(
        r.onError(
          const CastError(type: 'LOAD_FAILED', requestId: 3, itemId: 5),
        ),
        isEmpty,
      );
      expect(
        _shown(
          r.onError(
            const CastError(type: 'LOAD_FAILED', requestId: 7, itemId: 10),
          ),
        ),
        ['failed'],
      );
    });

    test('LOAD_FAILED of the old queue after a new load', () {
      final r = _loaded();
      r.loaded(_entry(5), null, requestId: 9);
      expect(
        r.onError(
          const CastError(type: 'LOAD_FAILED', requestId: 0, itemId: 10),
        ),
        isEmpty,
      );
    });

    test('LOAD_FAILED on the queued next waits for the status', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        r.onError(
          const CastError(type: 'LOAD_FAILED', requestId: 0, itemId: 11),
        ),
        isEmpty,
      );
      expect(_shown(r.onStatus(_status('IDLE', current: 11, idle: 'ERROR'))), [
        'advanced:2',
        'failed',
      ]);
    });

    test('unexplained LOAD_CANCELLED after adoption asks a status', () {
      final r = _loaded();
      expect(_shown(r.onError(const CastError(type: 'LOAD_CANCELLED'))), [
        'status',
      ]);
    });
  });

  group('positions (A-4)', () {
    test('no position from a non-current token', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      r.onStatus(_status('PLAYING', current: 11));
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 10, time: 99))),
        isNot(contains('pos:99000')),
      );
    });

    test('the advanced entry is current', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      r.onStatus(_status('PLAYING', current: 11));
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 11, time: 5))),
        contains('pos:5000'),
      );
    });

    test('non-finite or absurd currentTime gives no position', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      for (final bad in [double.nan, double.infinity, 1e300, -1.0]) {
        expect(
          _shown(r.onStatus(_status('PLAYING', current: 10, time: bad)))
              .where((e) => e.startsWith('pos')),
          isEmpty,
          reason: '$bad',
        );
      }
    });

    test('LOADING is transitioning', () {
      final r = _loaded(ack: false);
      expect(
        _shown(
          r.onStatus(_status('LOADING', current: 10, items: [_item(10, 1)])),
        ),
        ['state:transitioning'],
      );
    });
  });

  group('FINISHED asks before it decides (B-1)', () {
    CastQueueReducer playing({bool next = true}) =>
        _loaded(next: next)..onStatus(_status('PLAYING', current: 10));
    MediaStatusInfo finished(int item, {int session = 1}) =>
        _status('IDLE', session: session, current: item, idle: 'FINISHED');

    test('churn FINISHED before the flip asks; the flip cancels', () {
      final r = playing();
      expect(_shown(r.onStatus(_status('IDLE', idle: 'FINISHED'))), ['status']);
      final flip = _status(
        'PLAYING',
        session: 2,
        current: 11,
        contentId: 'http://lan/t2',
        items: [_item(11, 2, strip: true)],
      );
      expect(_shown(r.onStatus(flip)), ['advanced:2', 'pos:0']);
      expect(_shown(_reply(r, [flip])), isNot(contains('ignored')));
    });

    test('reply still IDLE: the next was ignored', () {
      final r = playing();
      expect(_shown(r.onStatus(finished(10))), ['status']);
      expect(r.onStatus(finished(10)), isEmpty);
      expect(_shown(_reply(r, [finished(10)])), ['ignored']);
      expect(r.onStatus(_status('PLAYING', current: 10)), isEmpty);
    });

    test('two-entry reply: the advance inside it cancels', () {
      final r = playing();
      expect(_shown(r.onStatus(finished(10))), ['status']);
      final out = _shown(
        _reply(r, [
          finished(10),
          _status(
            'PLAYING',
            session: 2,
            current: 11,
            contentId: 'http://lan/t2',
            items: [_item(11, 2, strip: true)],
          ),
        ]),
      );
      expect(out, contains('advanced:2'));
      expect(out, isNot(contains('ignored')));
    });

    test('empty reply decides', () {
      final a = playing();
      expect(_shown(a.onStatus(finished(10))), ['status']);
      expect(_shown(_reply(a, const [])), ['ignored']);
      final b = playing()..nextRemoved();
      expect(_shown(b.onStatus(finished(10))), ['status']);
      expect(_shown(_reply(b, const [])), ['ended']);
    });

    test('a flip inside a repeated FINISHED status still asks', () {
      final r = playing();
      expect(_shown(r.onStatus(finished(10))), ['status']);
      expect(_shown(r.onStatus(finished(11))), ['advanced:2', 'status']);
    });

    test('a non-idle status cancels the pending finish', () {
      final r = playing();
      expect(_shown(r.onStatus(finished(10))), ['status']);
      final out = _reply(r, [_status('PLAYING', current: 10)]);
      expect(_shown(out), ['pos:0']);
      expect(_shown(r.onStatus(finished(10))), ['status']);
    });

    test('a poll reply with FINISHED decides at once, asking nothing', () {
      final r = playing();
      expect(_shown(_reply(r, [finished(10)])), ['ignored']);
      final e = playing(next: false);
      expect(_shown(_reply(e, [finished(10)])), ['ended']);
    });

    test(
      'a reply whose newest entry is not idle leaves the finish pending',
      () {
        final r = playing();
        r.onStatus(
          _status(
            'PLAYING',
            session: 2,
            current: 10,
            items: [_item(10, 1), _item(11, 2)],
          ),
        );
        expect(_shown(r.onStatus(finished(10, session: 2))), ['status']);
        // Only an older session answers: it says nothing about the finish.
        expect(_reply(r, [_status('PLAYING', current: 10)]), isEmpty);
        expect(_shown(_reply(r, [finished(10, session: 2)])), ['ignored']);
      },
    );

    test('second FINISHED after the advance ends the queue', () {
      final r = playing();
      expect(_shown(r.onStatus(finished(10))), ['status']);
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 11))),
        contains('advanced:2'),
      );
      expect(_shown(r.onStatus(finished(11))), ['ended']);
    });

    test('flip and FINISHED in one status asks first', () {
      final r = playing();
      expect(_shown(r.onStatus(finished(11))), ['advanced:2', 'status']);
      expect(_shown(_reply(r, [finished(11)])), ['ended']);
    });

    test('nextRemoved: a flip before the REMOVE lands still counts', () {
      final r = playing()..nextRemoved();
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 11))),
        contains('advanced:2'),
      );
    });

    test('nextRemoved: FINISHED asks, the reply ends', () {
      final r = playing()..nextRemoved();
      expect(_shown(r.onStatus(finished(10))), ['status']);
      final out = _shown(_reply(r, [finished(10)]));
      expect(out, ['ended']);
    });
  });

  group('held and unknown escape (B-2)', () {
    test('an ITEMS answer without the item settles as ours', () {
      final r = _loaded()..onStatus(_status('PLAYING', current: 10));
      final paused = _status('PAUSED', session: 2, current: 40);
      expect(_shown(r.onStatus(paused)), ['items:[40]']);
      expect(_shown(r.onItems(const [])), ['state:paused']);
      expect(r.mediaSessionId, 2);
      expect(r.onStatus(paused), isEmpty);
    });

    test('an item-less status on a new session settles on the reply', () {
      final r = _loaded(next: false)..onStatus(_status('PLAYING', current: 10));
      final done = _status('IDLE', session: 2, idle: 'FINISHED');
      expect(_shown(r.onStatus(done)), ['status']);
      expect(_shown(_reply(r, [done])), ['ended']);
    });
  });

  group('assumed-ours items (B-2)', () {
    test('only outside a superseding load', () {
      final r = CastQueueReducer(nonce: _nonce)
        ..loaded(_entry(1), null, requestId: 1);
      expect(
        _shown(r.onStatus(_status('BUFFERING', session: 3, current: 30))),
        ['items:[30]'],
      );
      expect(r.onItems(const []), isEmpty);
      expect(_shown(r.onStatus(_ack(4, 10, 1))), ['state:transitioning']);
      expect(r.onStatus(_status('PLAYING', session: 4, current: 30)), isEmpty);
    });

    test('a later foreign listing outranks the assumption', () {
      final r = _loaded()..onStatus(_status('PLAYING', current: 10));
      r.onStatus(_status('PAUSED', session: 2, current: 40));
      r.onItems(const []);
      r.onStatus(
        _status(
          'PLAYING',
          session: 2,
          current: 10,
          items: [_item(10, 1), _foreign(40)],
        ),
      );
      expect(_shown(r.onStatus(_status('PAUSED', session: 2, current: 40))), [
        'takeover',
      ]);
    });

    test('loaded() forgets them', () {
      final r = _loaded()..onStatus(_status('PLAYING', current: 10));
      r.onStatus(_status('PAUSED', session: 2, current: 40));
      r.onItems(const []);
      r.loaded(_entry(7), null, requestId: 9);
      r.onStatus(_ack(3, 30, 7));
      expect(_shown(r.onStatus(_status('PAUSED', session: 3, current: 40))), [
        'items:[40]',
      ]);
    });
  });

  test('distinct idle reasons are each handled (B-3)', () {
    final r = _loaded()..onStatus(_status('PLAYING', current: 10));
    expect(
      _shown(r.onStatus(_status('IDLE', current: 10, idle: 'INTERRUPTED'))),
      ['status'],
    );
    expect(
      _shown(r.onStatus(_status('IDLE', current: 10, idle: 'CANCELLED'))),
      ['takeover'],
    );
  });

  group('LOAD_FAILED naming the next (B-extra)', () {
    test('of our load naming the next item does not fail the session', () {
      final r = _loaded();
      expect(
        r.onError(
          const CastError(type: 'LOAD_FAILED', requestId: 1, itemId: 11),
        ),
        isEmpty,
      );
    });

    test('of our load naming the current item still fails', () {
      final r = _loaded();
      expect(
        _shown(
          r.onError(
            const CastError(type: 'LOAD_FAILED', requestId: 1, itemId: 10),
          ),
        ),
        ['failed'],
      );
    });
  });

  group('C4b carry-overs', () {
    test('SF1: our load failing on a non-current item after adoption is the '
        "next's", () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        r.onError(
          const CastError(type: 'LOAD_FAILED', requestId: 1, itemId: 12),
        ),
        isEmpty,
      );
      expect(
        _shown(
          r.onError(
            const CastError(type: 'LOAD_FAILED', requestId: 1, itemId: 10),
          ),
        ),
        ['failed'],
      );
    });

    test(
      'SF1: before adoption an unmapped itemId or none is the start item',
      () {
        final r = CastQueueReducer(nonce: _nonce)
          ..loaded(_entry(1), _entry(2), requestId: 4);
        expect(
          _shown(
            r.onError(
              const CastError(type: 'LOAD_FAILED', requestId: 4, itemId: 77),
            ),
          ),
          ['failed'],
        );
        final s = CastQueueReducer(nonce: _nonce)
          ..loaded(_entry(1), _entry(2), requestId: 4);
        expect(
          _shown(s.onError(const CastError(type: 'LOAD_FAILED', requestId: 4))),
          ['failed'],
        );
      },
    );

    test(
      'N2: a stale LOAD_FAILED without an itemId asks, an IDLE ERROR fails',
      () {
        final r = _loaded();
        r.onStatus(_status('PLAYING', current: 10));
        expect(_shown(r.onError(const CastError(type: 'LOAD_FAILED'))), [
          'status',
        ]);
        expect(
          _shown(_reply(r, [_status('IDLE', current: 10, idle: 'ERROR')])),
          ['failed'],
        );
      },
    );

    test(
      'N2: a LOAD_FAILED without an itemId while superseding says nothing',
      () {
        final r = CastQueueReducer(nonce: _nonce)
          ..loaded(_entry(1), _entry(2), requestId: 7);
        expect(
          r.onError(const CastError(type: 'LOAD_FAILED', requestId: 3)),
          isEmpty,
        );
      },
    );

    test('a different idle reason does not erase a pending FINISHED', () {
      final r = _loaded()..onStatus(_status('PLAYING', current: 10));
      expect(
        _shown(r.onStatus(_status('IDLE', current: 10, idle: 'FINISHED'))),
        ['status'],
      );
      expect(
        _shown(r.onStatus(_status('IDLE', current: 10, idle: 'INTERRUPTED'))),
        ['status'],
      );
      expect(_shown(_reply(r, [_status('IDLE', current: 10)])), ['ignored']);
      expect(_reply(r, [_status('IDLE', current: 10)]), isEmpty);
    });

    test('N3: an empty or IDLE reply with nothing pending decides nothing', () {
      final r = _loaded()..onStatus(_status('PLAYING', current: 10));
      expect(r.onStatusReply(const []), isEmpty);
      expect(_reply(r, [_status('IDLE', current: 10)]), isEmpty);
      expect(
        _shown(r.onStatus(_status('IDLE', current: 10, idle: 'FINISHED'))),
        ['status'],
      );
    });

    test('N3: a flip to a replaced next forgets it (the queue then ends)', () {
      final r = _loaded()..nextInserted(_entry(3));
      r.onStatus(
        _status(
          'PLAYING',
          current: 10,
          items: [_item(10, 1), _item(12, 3), _item(11, 2)],
        ),
      );
      r.onStatus(_status('PLAYING', current: 11)); // the replaced t2
      r.onStatus(_status('PLAYING', current: 12)); // then t3, the next
      expect(
        _shown(r.onStatus(_status('IDLE', current: 12, idle: 'FINISHED'))),
        ['ended'],
      );
    });

    test('N3: itemIdOf returns the newest id of a token', () {
      final r = _loaded();
      r.onStatus(
        _status(
          'PLAYING',
          current: 10,
          items: [_item(10, 1), _item(15, 1), _item(11, 2)],
        ),
      );
      expect(r.itemIdOf(1), 15);
    });
  });

  test('getters for C4b', () {
    final r = CastQueueReducer(nonce: _nonce)
      ..loaded(_entry(1), _entry(2), requestId: 0);
    expect(r.loadAcknowledged, isFalse);
    expect(r.mediaSessionId, isNull);
    expect(
      _shown(
        r.onStatus(
          _status(
            'PLAYING',
            session: 2,
            current: 11,
            items: [_item(10, 1), _item(11, 2)],
          ),
        ),
      ),
      contains('advanced:2'),
    );
    expect(r.mediaSessionId, 2);
    expect(r.itemIdOf(2), 11);
    expect(r.itemIdOf(1), 10);
    expect(r.loadAcknowledged, isTrue);
    expect(r.stillOurs, isTrue);
    r.onStatus(_status('IDLE', session: 2, current: 11, idle: 'CANCELLED'));
    expect(r.stillOurs, isFalse);
    final e = _loaded(next: false)..onStatus(_status('PLAYING', current: 10));
    e.onStatus(_status('IDLE', current: 10, idle: 'FINISHED'));
    expect(e.stillOurs, isTrue);
  });

  group('item-less single LOAD (fix round 1)', () {
    MediaStatusInfo bare(String state, {int session = 1, String? id}) =>
        MediaStatusInfo(
          mediaSessionId: session,
          playerState: state,
          contentId: id ?? 'http://lan/t1',
          currentTime: 4,
        );

    CastQueueReducer fresh() =>
        CastQueueReducer(nonce: _nonce)
          ..loaded(_entry(1), _entry(2), requestId: 1);

    test('adopts the exact current contentId, then reports positions', () {
      final r = fresh();
      r.onStatus(bare('BUFFERING'));
      expect(r.loadAcknowledged, isTrue);
      expect(_shown(r.onStatus(bare('PLAYING'))), [
        'state:playing',
        'pos:4000',
      ]);
    });

    test('never adopts the next, an IDLE status or an old session', () {
      final r = fresh();
      r.onStatus(bare('BUFFERING', id: 'http://lan/t2'));
      r.onStatus(bare('IDLE'));
      expect(r.loadAcknowledged, isFalse);
      final old = CastQueueReducer(nonce: _nonce)
        ..onStatus(bare('PLAYING', session: 3))
        ..loaded(_entry(1), null, requestId: 1)
        ..onStatus(bare('BUFFERING', session: 3));
      expect(old.loadAcknowledged, isFalse);
    });

    test('FINISHED with a queued next asks, then reports it ignored', () {
      final r = fresh()..onStatus(bare('PLAYING'));
      final done = MediaStatusInfo(
        mediaSessionId: 1,
        playerState: 'IDLE',
        idleReason: 'FINISHED',
        contentId: 'http://lan/t1',
      );
      expect(_shown(r.onStatus(done)), ['status']);
      expect(_shown(_reply(r, [done])), ['ignored']);
    });
  });

  group('pending finish cleared by a non-idle status (M24)', () {
    test('PLAYING between FINISHED and the IDLE reply cancels the finish', () {
      final r = _loaded();
      final done = _status('IDLE', current: 10, idle: 'FINISHED');
      expect(_shown(r.onStatus(done)), ['status']);
      r.onStatus(_status('PLAYING', current: 10, time: 1));
      expect(_reply(r, const []), isEmpty);
    });
  });
  group('refusal and started (B2)', () {
    CastQueueReducer loadedRendered() =>
        CastQueueReducer(nonce: _nonce)
          ..loaded(_entry(1, rendered: true), _entry(2), requestId: 1);

    test('LOAD_FAILED of a rendered load: one refusal, never terminal', () {
      final r = loadedRendered();
      const failed = CastError(type: 'LOAD_FAILED', requestId: 1);
      expect(_shownAll(r.onError(failed)), ['refused:1:refused']);
      expect(r.onError(failed), isEmpty, reason: 'once per token');
      // Not latched: the receiver still talks to a reducer that has not been
      // told of a retry yet, and the next loaded() refuses again.
      expect(
        _shownAll(r.onStatus(_ack(5, 10, 1, strip: true))),
        isNot(contains('failed')),
      );
      r.loaded(_entry(3, rendered: true), null, requestId: 2);
      expect(
        _shownAll(
          r.onError(const CastError(type: 'LOAD_FAILED', requestId: 2)),
        ),
        ['refused:3:refused'],
      );
    });

    test(
      'IDLE ERROR of a rendered current item: refusal once, then talks on',
      () {
        final r = loadedRendered()
          ..onStatus(_status('BUFFERING', current: 10, items: [_item(10, 1)]));
        expect(
          _shownAll(r.onStatus(_status('IDLE', current: 10, idle: 'ERROR'))),
          ['refused:1:refused'],
        );
        expect(
          r.onStatus(_status('IDLE', current: 10, idle: 'ERROR')),
          isEmpty,
          reason: 'a repeat of the same ERROR',
        );
        expect(
          _shownAll(r.onStatus(_status('PLAYING', current: 10, time: 1))),
          ['state:playing', 'started:1', 'pos:1000'],
          reason: 'no _done: the reducer still judges statuses',
        );
      },
    );

    test('a failing passthrough entry is still terminal', () {
      final r = _loaded();
      expect(
        _shownAll(r.onStatus(_status('IDLE', current: 10, idle: 'ERROR'))),
        ['failed'],
      );
    });

    test('RemoteStarted: once per token, reset by loaded()', () {
      final r = _loaded();
      expect(_shownAll(r.onStatus(_status('PLAYING', current: 10, time: 1))), [
        'state:playing',
        'started:1',
        'pos:1000',
      ]);
      r.onStatus(_status('PAUSED', current: 10, time: 1));
      expect(_shownAll(r.onStatus(_status('PLAYING', current: 10, time: 2))), [
        'state:playing',
        'pos:2000',
      ]);
      r.loaded(_entry(1), null, requestId: 3);
      r.onStatus(_ack(9, 20, 1));
      expect(
        _shownAll(r.onStatus(_status('PLAYING', session: 9, current: 20))),
        contains('started:1'),
      );
    });
  });
}
