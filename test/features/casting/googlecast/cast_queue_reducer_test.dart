import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_media_channel.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_queue_reducer.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

const _nonce = 'nonce-1';

CastQueueEntry _entry(int token, {int? itemId}) => CastQueueEntry(
  token: token,
  contentId: 'http://lan/t$token',
  itemId: itemId,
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
  },
  CastRequestItems(:final itemIds) => 'items:$itemIds',
  CastRequestStatus() => 'status',
  CastNextIgnored() => 'ignored',
};

List<String> _shown(List<CastQueueOutput> outputs) =>
    outputs.map(_show).toList();

/// A reducer after `load(t1, t2)` whose ack named item 10 = t1 and 11 = t2.
CastQueueReducer _loaded({bool ack = true, bool next = true}) {
  final reducer = CastQueueReducer(nonce: _nonce)
    ..loaded(_entry(1), next ? _entry(2) : null);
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
      final r = CastQueueReducer(nonce: _nonce)..loaded(_entry(1), _entry(2));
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
      expect(_shown(r.onStatus(done)), ['ignored']);
      expect(r.onStatus(done), isEmpty);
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
        ..loaded(_entry(7), null)
        ..onStatus(_status('BUFFERING', current: 30, items: [_item(30, 7)]));
      expect(
        _shown(r.onStatus(_status('PLAYING', current: 30))),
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
      r.loaded(_entry(5), null);
      expect(
        r.onStatus(_status('IDLE', current: 10, idle: 'INTERRUPTED')),
        isEmpty,
      );
    });

    test('LOAD_CANCELLED of the replaced load emits nothing', () {
      final r = _loaded()..loaded(_entry(5), null);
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
      r.loaded(_entry(5), null);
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

    test('LOAD_FAILED without an item id (the load itself)', () {
      final r = _loaded(ack: false);
      expect(_shown(r.onError(const CastError(type: 'LOAD_FAILED'))), [
        'failed',
      ]);
    });

    test('LOAD_FAILED on the queued next is not a failure', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        r.onError(const CastError(type: 'LOAD_FAILED', itemId: 11)),
        isEmpty,
      );
    });

    test('LOAD_FAILED on an item we cannot place asks, never fails', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      expect(
        _shown(r.onError(const CastError(type: 'LOAD_FAILED', itemId: 77))),
        ['items:[77]'],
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

    test('an answer that still cannot judge neither loops nor takes over', () {
      final r = _loaded();
      r.onStatus(_status('PLAYING', current: 10));
      r.onStatus(_status('PLAYING', session: 2, current: 20));
      expect(r.onItems(const []), isEmpty);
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
}
