// ignore_for_file: type_annotate_public_apis, discarded_futures, the scripted fakes and fakeAsync bodies are test-local.
import 'dart:async';
import 'dart:io' show File;

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show AudioSource;
import 'package:navis/src/features/casting/data/googlecast/cast_message.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_receiver_session.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_transport.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart'
    show TrackMeta;
import 'package:navis/src/features/player/data/remote_transport.dart';

import 'cast_test_support.dart';

const _s = Duration(seconds: 1);

RemoteEntry entry(
  int token, {
  bool live = false,
  bool ranged = true,
  int seconds = 180,
}) => RemoteEntry(
  token: token,
  source: AudioSource.uri(
    Uri.parse('http://origin/$token'),
    tag: MediaItem(
      id: '$token',
      title: 't$token',
      artist: 'a$token',
      album: 'al$token',
    ),
  ),
  media: RemoteMedia(
    url: Uri.parse('placeholder:$token'),
    mime: 'audio/x-test',
    duration: live ? null : Duration(seconds: seconds),
    ranged: ranged && !live,
    live: live,
  ),
);

/// A receiver with a queue: just enough of CAF for the transport, with knobs.
class FakeReceiver {
  new(this.rig);
  final Rig rig;
  var session = 0;
  var _item = 0;
  final queue = <Map<String, dynamic>>[];
  int? current;
  var state = 'IDLE';
  String? idle;
  double time = 0;
  final got = <Map<String, dynamic>>[];
  Duration replyDelay = Duration.zero;

  /// Statuses carry no `currentItemId` (a receiver without queue support).
  var noItemId = false;

  /// LOAD / QUEUE_LOAD get no answer and no broadcast.
  var silent = false;

  /// GET_STATUS gets no answer.
  var hold = false;

  /// A load is broadcast (its final state) but its reply never comes.
  var lostReply = false;

  /// A load is acknowledged (BUFFERING) but never answered nor settled.
  var stuck = false;

  /// A PLAY applied while the load is open survives the load's autoplay.
  var keepEarlyPlay = false;

  /// What the receiver plays at, and the CAF `supportedMediaCommands` mask it
  /// reports (0: none reported).
  double rate = 1;
  int mask = 0;

  /// A load or an advance puts the rate back to 1 (CAF may do that).
  var resetRate = false;

  /// SET_PLAYBACK_RATE is answered but not applied.
  var ignoreRate = false;

  /// QUEUE_INSERT is applied but its reply never comes / comes this late.
  var dropInsertReply = false;
  Duration insertReplyDelay = Duration.zero;
  void Function()? beforeInsert;
  void Function(String type)? beforeRefusal;

  /// type -> how many of its next frames are answered INVALID_REQUEST.
  final refuse = <String, int>{};

  ScriptedCastChannel get ch => rig.channels.last;
  List<Map<String, dynamic>> of(String type) =>
      got.where((j) => j['type'] == type).toList();
  int count(String type) => of(type).length;
  List<String> get types => [for (final j in got) j['type'] as String];

  Map<String, dynamic> _entry({bool items = false}) {
    final cur = queue.where((q) => q['itemId'] == current).firstOrNull;
    return {
      'mediaSessionId': session,
      'playerState': state,
      'currentTime': time,
      if (rate != 1) 'playbackRate': rate,
      if (mask != 0) 'supportedMediaCommands': mask,
      if (!noItemId) 'currentItemId': ?current,
      'idleReason': ?idle,
      if (cur != null)
        'media': {
          'contentId': (cur['media'] as Map)['contentId'],
          'duration': 180.0,
        },
      if (items)
        'items': [
          for (final q in queue)
            {
              'itemId': q['itemId'],
              'media': {'contentId': (q['media'] as Map)['contentId']},
              'customData': q['customData'],
            },
        ],
    };
  }

  Map<String, dynamic> status(int rid, {bool items = false}) => {
    'type': 'MEDIA_STATUS',
    'requestId': rid,
    'status': [_entry(items: items)],
  };

  void push(Map<String, dynamic> json) =>
      ch.push(castMediaNs, json, from: 's1');
  void broadcast() => push(status(0));

  void finishCurrent({bool broadcastIt = true}) {
    final i = queue.indexWhere((q) => q['itemId'] == current);
    if (i >= 0 && i + 1 < queue.length) {
      current = queue[i + 1]['itemId'] as int;
      state = 'PLAYING';
      idle = null;
      time = 0;
      if (resetRate) rate = 1;
    } else {
      state = 'IDLE';
      idle = 'FINISHED';
    }
    if (broadcastIt) broadcast();
  }

  /// The receiver ends the track and ignores the queued next.
  void ignoreNext({bool quiet = false}) {
    state = 'IDLE';
    idle = 'FINISHED';
    if (!quiet) broadcast();
  }

  void externalPause() {
    state = 'PAUSED';
    broadcast();
  }

  bool on(ScriptedCastChannel c, CastMessage m) {
    final j = m.json!;
    got.add(j);
    final type = j['type'] as String;
    final rid = j['requestId'] as int;
    void reply(Map<String, dynamic> body) =>
        c.push(castMediaNs, body, from: 's1');
    if (type != 'GET_STATUS' && (refuse[type] ?? 0) > 0) {
      refuse[type] = refuse[type]! - 1;
      beforeRefusal?.call(type);
      reply({'type': 'INVALID_REQUEST', 'requestId': rid});
      return true;
    }
    const needSession = {
      'PLAY',
      'PAUSE',
      'SEEK',
      'SET_PLAYBACK_RATE',
      'STOP',
      'QUEUE_INSERT',
      'QUEUE_REMOVE',
      'QUEUE_GET_ITEMS',
    };
    if (needSession.contains(type) && j['mediaSessionId'] != session) {
      reply({'type': 'INVALID_REQUEST', 'requestId': rid});
      return true;
    }
    switch (type) {
      case 'GET_STATUS':
        if (!hold) reply(status(rid));
      case 'QUEUE_LOAD':
        _load(c, rid, (j['items'] as List).cast<Map<String, dynamic>>(), true);
      case 'LOAD':
        _load(c, rid, [
          {
            'media': j['media'],
            'autoplay': j['autoplay'],
            'customData': j['customData'],
          },
        ], false);
      case 'QUEUE_INSERT':
        beforeInsert?.call();
        final before = j['insertBefore'];
        var at = before == null
            ? queue.length
            : queue.indexWhere((q) => q['itemId'] == before);
        if (at < 0) at = queue.length;
        for (final it in (j['items'] as List).cast<Map<String, dynamic>>()) {
          queue.insert(at++, {...it, 'itemId': ++_item});
        }
        final answer = status(rid, items: true);
        if (dropInsertReply) {
          // applied, never answered
        } else if (insertReplyDelay == Duration.zero) {
          reply(answer);
        } else {
          Timer(insertReplyDelay, () => reply(answer));
        }
      case 'QUEUE_REMOVE':
        final ids = (j['itemIds'] as List).cast<int>();
        queue.removeWhere((q) => ids.contains(q['itemId']));
        if (ids.contains(current)) {
          current = queue.firstOrNull?['itemId'] as int?;
        }
        reply(status(rid, items: true));
      case 'QUEUE_GET_ITEMS':
        final ids = (j['itemIds'] as List).cast<int>();
        reply({
          'type': 'ITEMS',
          'requestId': rid,
          'items': [
            for (final q in queue)
              if (ids.contains(q['itemId'])) q,
          ],
        });
      case 'PLAY':
        state = 'PLAYING';
        reply(status(rid));
      case 'PAUSE':
        state = 'PAUSED';
        reply(status(rid));
      case 'SET_PLAYBACK_RATE':
        if (!ignoreRate) rate = (j['playbackRate'] as num).toDouble();
        reply(status(rid));
      case 'SEEK':
        time = (j['currentTime'] as num).toDouble();
        if (j['resumeState'] == 'PLAYBACK_START') state = 'PLAYING';
        if (j['resumeState'] == 'PLAYBACK_PAUSE') state = 'PAUSED';
        reply(status(rid));
      case 'STOP':
        state = 'IDLE';
        idle = 'CANCELLED';
        reply(status(rid));
      default:
        return false;
    }
    return true;
  }

  void _load(
    ScriptedCastChannel c,
    int rid,
    List<Map<String, dynamic>> items,
    bool queueOp,
  ) {
    if (silent) return;
    if (current != null) {
      // The old media's IDLE INTERRUPTED, as the emulator sends it.
      state = 'IDLE';
      idle = 'INTERRUPTED';
      broadcast();
    }
    session++;
    if (resetRate) rate = 1;
    queue.clear();
    for (final it in items) {
      queue.add({
        'itemId': ++_item,
        'media': it['media'],
        'customData': it['customData'],
      });
    }
    current = queue.first['itemId'] as int;
    state = 'BUFFERING';
    idle = null;
    time = 0;
    broadcast();
    final autoplay = items.first['autoplay'] != false;
    void answer() {
      if (!(keepEarlyPlay && state == 'PLAYING')) {
        state = autoplay ? 'PLAYING' : 'PAUSED';
      }
      if (lostReply) {
        broadcast();
      } else {
        c.push(castMediaNs, status(rid, items: queueOp), from: 's1');
      }
    }

    if (stuck) return;
    if (replyDelay == Duration.zero) {
      answer();
    } else {
      Timer(replyDelay, answer);
    }
  }
}

class Op {
  var done = false;
  Object? error;
}

class T {
  new(
    this.async, {
    bool? stored,
    bool navis = false,
    void Function(Duration)? onBakedGap,
    void Function()? onBakedManualAdvance,
    void Function()? onPerTrack,
    DateTime Function()? now,
  }) : rig = Rig(async) {
    fake = FakeReceiver(rig);
    rig.media = fake.on;
    if (navis) rig.appNamespaces['NAVIS'] = [castNavisNs, castMediaNs];
    session = navis
        ? CastReceiverSession(
            dial: rig.dial,
            appId: 'NAVIS',
            requiredNamespace: castNavisNs,
          )
        : CastReceiverSession(dial: rig.dial);
    session.events.listen(sessionEvents.add);
    session.open();
    async.flushMicrotasks();
    base = async.pendingTimers.length;
    transport = CastTransport(
      session: session,
      nonce: 'n1',
      present: (e) async {
        await presentGate?.future;
        return (
          url: Uri.parse(
            'http://lan/t${e.token}.${e.media.live
                ? 'mp3'
                : e.media.renderedFile != null
                ? 'wav'
                : 'flac'}',
          ),
          didl: '',
          art: art,
          meta: e.media.live ? null : meta,
          served: served?.call(e),
        );
      },
      unregister: unregistered.add,
      supportsSetNext: stored,
      persistSupportsSetNext: ({required supported}) =>
          persisted.add(supported),
      onBakedGap: onBakedGap,
      onBakedManualAdvance: onBakedManualAdvance,
      onPerTrack: onPerTrack,
      now: now ?? DateTime.now,
    );
    transport.events.listen(events.add);
  }
  final FakeAsync async;
  final Rig rig;
  late final FakeReceiver fake;
  late final CastReceiverSession session;
  late final CastTransport transport;
  late final int base;
  final events = <RemoteTransportEvent>[];
  final sessionEvents = <CastSessionEvent>[];
  final unregistered = <Uri>[];
  final persisted = <bool>[];

  /// What the presenter says it actually served for an entry (null: its own).
  RemoteMedia? Function(RemoteEntry)? served;

  /// While set, the presenter waits for it.
  Completer<void>? presentGate;

  /// The cover URL the presenter returns for every entry.
  Uri? art;

  /// The track metadata the presenter returns for every non-live entry.
  TrackMeta? meta;

  int get extraTimers => async.pendingTimers.length - base;

  List<String> get shown => [
    for (final e in events)
      switch (e) {
        RemoteAdvanced(:final token) => 'adv:$token',
        RemoteStateChanged(:final state) => 'state:${state.name}',
        RemotePositionChanged() => 'pos',
        RemoteEnded() => 'ended',
        RemoteFailed() => 'failed',
        RemoteExternalTakeover() => 'takeover',
        RemoteRateChanged(:final rate) => 'rate:$rate',
        RemoteLoadRefused(:final token, :final kind) =>
          'refused:$token:${kind.name}',
        RemoteStarted(:final token) => 'started:$token',
      },
  ];
  List<String> get marks => shown
      .where(
        (e) =>
            !e.startsWith('pos') &&
            !e.startsWith('state') &&
            !e.startsWith('started'),
      )
      .toList();

  void elapse(Duration d) {
    async.elapse(d);
    async.flushMicrotasks();
  }

  Op run(Future<void> f) {
    final op = Op();
    f.then<void>(
      (_) {
        op.done = true;
      },
      onError: (Object e) {
        op.error = e;
        op.done = true;
      },
    );
    async.flushMicrotasks();
    return op;
  }

  /// The NOW_PLAYING frames sent to the receiver, decoded, across all dials.
  List<Map<String, dynamic>> get pushes => [
    for (final c in rig.channels)
      for (final m in c.sent)
        if (m.namespace == castNavisNs) m.json!,
  ];

  Op load(
    RemoteEntry cur,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) => run(transport.load(cur, next, position: position, play: play));

  /// Drops the link; the redial waits for the gate (`rejoin` releases it).
  void dropLink() {
    rig.dialGate = Completer<void>();
    rig.channels.last.fail();
    async.flushMicrotasks();
  }

  void rejoin() {
    rig.dialGate!.complete();
    elapse(const Duration(seconds: 3));
  }
}

void _t(
  String name,
  void Function(T t) body, {
  bool? stored,
  bool navis = false,
}) => test(
  name,
  () => fakeAsync((async) => body(T(async, stored: stored, navis: navis))),
);

Map<String, dynamic> _item(Map<String, dynamic> frame, int i) =>
    (frame['items'] as List)[i] as Map<String, dynamic>;

void main() {
  test('castContentType pins the mime by the served extension', () {
    String c(String path, [String mime = 'x/y']) =>
        castContentType(Uri.parse('http://h/$path'), mime);
    expect(c('a.flac'), 'audio/flac');
    expect(c('a.MP3'), 'audio/mpeg');
    expect(c('a.m4a'), 'audio/mp4');
    expect(c('a.mp4'), 'audio/mp4');
    expect(c('a.aac'), 'audio/aac');
    expect(c('a.wav'), 'audio/wav');
    expect(c('a.ogg', 'audio/ogg'), 'audio/ogg');
    expect(c('noext', 'audio/x'), 'audio/x');
    expect(castContentType(Uri.parse('http://h'), 'audio/x'), 'audio/x');
  });

  group('rendered entries', () {
    RemoteEntry renderedEntry(int token, {int seconds = 200}) {
      final e = entry(token);
      return RemoteEntry(
        token: token,
        source: e.source,
        media: RemoteMedia(
          url: e.media.url,
          mime: 'audio/wav',
          duration: Duration(seconds: seconds),
          renderedFile: File('/render/$token.wav'),
        ),
      );
    }

    _t('R1 the LOAD is audio/wav with the rendered duration', (t) {
      t.load(renderedEntry(1, seconds: 200), renderedEntry(2));
      final media =
          _item(t.fake.of('QUEUE_LOAD').single, 0)['media']
              as Map<String, dynamic>;
      expect(media['contentId'], 'http://lan/t1.wav');
      expect(media['contentType'], 'audio/wav');
      expect(media['duration'], 200);
    });

    _t('R2 a load disposed mid-present unregisters a rendered entry', (t) {
      t.presentGate = Completer<void>();
      t.run(t.transport.load(renderedEntry(1), null));
      t.async.flushMicrotasks();
      t.run(t.transport.dispose());
      t.presentGate!.complete();
      t.async.flushMicrotasks();
      expect(t.unregistered.map((u) => u.toString()), ['http://lan/t1.wav']);
    });
  });

  group('refusal and started events (B2)', () {
    RemoteEntry wav(int token) {
      final e = entry(token);
      return RemoteEntry(
        token: token,
        source: e.source,
        media: RemoteMedia(
          url: e.media.url,
          mime: 'audio/wav',
          duration: e.media.duration,
          renderedFile: File('/render/$token.wav'),
        ),
      );
    }

    List<String> refusals(T t) =>
        t.shown.where((e) => e.startsWith('refused')).toList();

    _t('B1 LOAD_FAILED on a rendered load: a refusal, the load returns, the '
        'retry load reaches the wire and starts', (t) {
      t.fake.silent = true;
      final op = t.load(wav(1), entry(2));
      final first = t.fake.of('QUEUE_LOAD').single['requestId'] as int;
      t.fake.push({'type': 'LOAD_FAILED', 'requestId': first});
      t.async.flushMicrotasks();
      expect(refusals(t), ['refused:1:refused']);
      expect(t.marks, ['refused:1:refused'], reason: 'no failed');
      expect(op.done, isTrue);
      expect(op.error, isNull);
      t.fake.silent = false;
      final retry = t.load(entry(3), null);
      t.elapse(_s);
      expect(retry.error, isNull);
      expect(t.fake.count('QUEUE_LOAD'), 2, reason: 'not silenced');
      expect(t.shown.where((e) => e.startsWith('started')), ['started:3']);
      // The old load's late failure is stale: nothing for token 1 again.
      t.fake.push({'type': 'LOAD_FAILED', 'requestId': first});
      t.elapse(_s);
      expect(refusals(t), ['refused:1:refused']);
      expect(t.marks, ['refused:1:refused']);
    });

    _t('B2 IDLE ERROR on a rendered item before it played: a refusal, once; '
        'the retry load starts', (t) {
      t.fake.stuck = true; // BUFFERING, never PLAYING
      t.load(wav(1), entry(2));
      t.fake
        ..state = 'IDLE'
        ..idle = 'ERROR'
        ..broadcast();
      t.async.flushMicrotasks();
      expect(refusals(t), ['refused:1:refused']);
      t.fake.broadcast(); // the same ERROR again
      t.async.flushMicrotasks();
      expect(refusals(t), ['refused:1:refused']);
      expect(t.marks, ['refused:1:refused']);
      t.fake.stuck = false;
      final retry = t.load(entry(3), null);
      t.elapse(_s);
      expect(retry.error, isNull);
      expect(t.fake.count('QUEUE_LOAD'), 2);
      expect(t.shown.where((e) => e.startsWith('started')), ['started:3']);
      expect(t.marks, ['refused:1:refused']);
    });

    _t('B2c after a refusal no next is inserted into the errored session, the '
        'next load inserts again (casting-3)', (t) {
      t.fake.stuck = true;
      t.load(entry(1), null);
      t.fake
        ..state = 'IDLE'
        ..idle = 'ERROR'
        ..broadcast();
      t.async.flushMicrotasks();
      expect(refusals(t), ['refused:1:refused']);
      t.run(t.transport.setNext(entry(2)));
      t.elapse(_s);
      expect(t.fake.count('QUEUE_INSERT'), 0);
      t.fake.stuck = false;
      t.load(entry(3), null);
      t.elapse(_s);
      t.run(t.transport.setNext(entry(4)));
      t.elapse(_s);
      expect(t.fake.count('QUEUE_INSERT'), 1);
      expect(t.marks, ['refused:1:refused']);
    });

    _t('B2b IDLE ERROR on a rendered item after it started is a failure', (t) {
      t.load(wav(1), entry(2));
      expect(t.shown.where((e) => e.startsWith('started')), ['started:1']);
      t.fake
        ..state = 'IDLE'
        ..idle = 'ERROR'
        ..broadcast();
      t.async.flushMicrotasks();
      expect(t.marks, ['failed']);
      expect(refusals(t), isEmpty);
    });

    _t('B2c LOAD_FAILED for the current rendered item after it started is a '
        'failure, not a refusal', (t) {
      t.load(wav(1), entry(2));
      expect(t.shown.where((e) => e.startsWith('started')), ['started:1']);
      final first = t.fake.of('QUEUE_LOAD').single['requestId'] as int;
      t.fake.push({'type': 'LOAD_FAILED', 'requestId': first});
      t.async.flushMicrotasks();
      expect(t.marks, ['failed']);
      expect(refusals(t), isEmpty);
    });

    _t('B3 the same failures on a passthrough entry stay terminal', (t) {
      t.load(entry(1), entry(2));
      t.fake
        ..state = 'IDLE'
        ..idle = 'ERROR'
        ..broadcast();
      t.async.flushMicrotasks();
      expect(t.marks, ['failed']);
      expect(refusals(t), isEmpty);
    });

    _t('B4 CastLost on a rendered entry is a failure, not a refusal', (t) {
      t.load(wav(1), entry(2));
      t.rig.dialFails = true;
      t.rig.channels.last.fail();
      t.elapse(const Duration(seconds: 15));
      expect(t.marks, ['failed']);
      expect(refusals(t), isEmpty);
    });

    _t('B5 a double INVALID_REQUEST of the load on a rendered entry fails', (
      t,
    ) {
      t.fake
        ..refuse['QUEUE_LOAD'] = 2
        ..refuse['LOAD'] = 1;
      final op = t.load(wav(1), entry(2));
      expect(t.marks, ['failed']);
      expect(refusals(t), isEmpty);
      expect(op.error, isNotNull);
    });

    _t('B6 RemoteStarted: once per token on PLAYING, not on polls', (t) {
      t.load(entry(1), entry(2));
      t.elapse(const Duration(seconds: 12)); // polls re-report PLAYING
      expect(t.shown.where((e) => e.startsWith('started')), ['started:1']);
      t.fake.finishCurrent(); // flips to the queued next
      t.elapse(_s);
      expect(t.shown.where((e) => e.startsWith('started')), [
        'started:1',
        'started:2',
      ]);
    });
  });

  group('served media', () {
    _t('R3 duration and start follow what was served, not the request', (t) {
      // A ranged:false request whose presenter served a ranged 100 s WAV.
      t.served = (e) => RemoteMedia(
        url: Uri.parse('http://lan/t${e.token}.wav'),
        mime: 'audio/wav',
        duration: const Duration(seconds: 100),
      );
      t.load(
        entry(1, ranged: false, seconds: 200),
        null,
        position: const Duration(seconds: 42),
      );
      final frame = t.fake.of('QUEUE_LOAD').single;
      expect(frame['currentTime'], 42);
      final media = _item(frame, 0)['media'] as Map<String, dynamic>;
      expect(media['duration'], 100);
    });
  });

  group('load', () {
    _t('1 completes on the first BUFFERING, QUEUE_LOAD shape', (t) {
      t.fake.replyDelay = const Duration(seconds: 2);
      final op = t.load(entry(1), entry(2));
      expect(op.done, isTrue, reason: 'BUFFERING acks before the 2 s reply');
      expect(t.async.elapsed, lessThan(const Duration(seconds: 3)));
      expect(t.fake.types.take(2), ['GET_STATUS', 'QUEUE_LOAD']);
      final frame = t.fake.of('QUEUE_LOAD').single;
      expect(frame.containsKey('autoplay'), isFalse);
      expect(frame['startIndex'], 0);
      expect(frame['repeatMode'], 'REPEAT_OFF');
      expect(frame.containsKey('currentTime'), isFalse);
      final first = _item(frame, 0);
      expect((frame['items'] as List).length, 2);
      expect(first['autoplay'], isTrue);
      expect(first.containsKey('startTime'), isFalse);
      expect(_item(frame, 1)['autoplay'], isTrue);
      expect(first['customData'], {'navis': 1, 's': 'n1'});
      final media = first['media'] as Map<String, dynamic>;
      expect(media['contentId'], 'http://lan/t1.flac');
      expect(media['contentType'], 'audio/flac');
      expect(media['streamType'], 'BUFFERED');
      expect(media['duration'], 180);
      expect(media['metadata'], {
        'metadataType': 3,
        'title': 't1',
        'artist': 'a1',
        'albumName': 'al1',
      });
      t.elapse(const Duration(seconds: 3));
      expect(t.events, isNotEmpty);
    });

    _t('1b a ranged position sets currentTime and the start item startTime', (
      t,
    ) {
      t.load(entry(1), entry(2), position: const Duration(seconds: 42));
      final frame = t.fake.of('QUEUE_LOAD').single;
      expect(frame['currentTime'], 42);
      expect(_item(frame, 0)['startTime'], 42);
      expect(_item(frame, 1).containsKey('startTime'), isFalse);
    });

    _t('1c a non-ranged entry never starts mid-track', (t) {
      t.load(
        entry(1, ranged: false),
        null,
        position: const Duration(seconds: 9),
      );
      final frame = t.fake.of('QUEUE_LOAD').single;
      expect(frame.containsKey('currentTime'), isFalse);
      expect((frame['items'] as List).length, 1);
    });

    _t('2 play:false loads paused, PLAY follows, a flip still advances', (t) {
      t.load(entry(1), entry(2), play: false);
      final frame = t.fake.of('QUEUE_LOAD').single;
      expect(_item(frame, 0)['autoplay'], isFalse);
      expect(_item(frame, 1)['autoplay'], isTrue);
      t.run(t.transport.play());
      expect(t.fake.count('PLAY'), 1);
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      expect(t.marks, ['adv:2']);
    });
  });

  group('setNext', () {
    _t('3 INSERT before REMOVE, REMOVE never names the current item', (t) {
      t.load(entry(1), entry(2));
      t.run(t.transport.setNext(entry(3)));
      final types = t.fake.types;
      expect(
        types.indexOf('QUEUE_INSERT'),
        lessThan(types.indexOf('QUEUE_REMOVE')),
      );
      final insert = t.fake.of('QUEUE_INSERT').single;
      expect(insert['insertBefore'], 2); // the old next's itemId
      expect(t.fake.of('QUEUE_REMOVE').single['itemIds'], [2]);
      expect(t.fake.queue.map((q) => q['itemId']), [1, 3]);
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      expect(t.marks, ['adv:3']);
    });

    _t('3b a flip racing the INSERT: one advance, the playing item stays', (t) {
      t.load(entry(1), entry(2));
      t.fake.beforeInsert = () {
        t.fake
          ..beforeInsert = null
          ..finishCurrent(); // the receiver is on item 2 when it lands
      };
      t.run(t.transport.setNext(entry(3)));
      expect(t.marks, ['adv:2']);
      final removed = t.fake.of('QUEUE_REMOVE').single['itemIds'] as List;
      expect(removed, [1]);
      expect(removed, isNot(contains(2)));
      expect(t.fake.current, 2);
      // The player follows an advance with setNext(following): it appends.
      t.run(t.transport.setNext(entry(4)));
      expect(
        t.fake.of('QUEUE_INSERT').last.containsKey('insertBefore'),
        isFalse,
      );
      expect(t.fake.queue.map((q) => q['itemId']), [2, 4]);
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      expect(t.marks, ['adv:2', 'adv:4']);
    });

    _t('3c setNext(null) removes the old next only', (t) {
      t.load(entry(1), entry(2));
      t.run(t.transport.setNext(null));
      expect(t.fake.count('QUEUE_INSERT'), 0);
      expect(t.fake.of('QUEUE_REMOVE').single['itemIds'], [2]);
      t.fake.ignoreNext();
      t.async.flushMicrotasks();
      expect(t.marks, ['ended']);
    });

    _t('3d an INSERT with no reply sends no REMOVE', (t) {
      t.load(entry(1), entry(2));
      t.fake.refuse['QUEUE_INSERT'] = 0;
      t.fake.beforeInsert = () => t.rig.blackhole = true;
      t.run(t.transport.setNext(entry(3)));
      t.elapse(const Duration(seconds: 6));
      expect(t.fake.count('QUEUE_INSERT'), 1);
      expect(t.fake.count('QUEUE_REMOVE'), 0);
    });

    _t('4 loop-one: two tokens of one source advance twice', (t) {
      t.load(entry(1), entry(2));
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      t.run(t.transport.setNext(entry(3)));
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      expect(t.marks, ['adv:2', 'adv:3']);
      expect(t.transport.advances, 2);
    });

    _t('held URLs: current, next and two older stay, the rest go', (t) {
      t.load(entry(1), entry(2));
      for (var n = 3; n <= 7; n++) {
        t.run(t.transport.setNext(entry(n)));
      }
      // 1 (current) + 7 (next) + the two newest replaced (5, 6).
      expect(t.unregistered, [
        Uri.parse('http://lan/t2.flac'),
        Uri.parse('http://lan/t3.flac'),
        Uri.parse('http://lan/t4.flac'),
      ]);
    });
  });

  group('remote control', () {
    _t('a dropped entry takes its track metadata with it', (t) {
      t.meta = (albumArtist: 'AA', track: 4, disc: 1, year: 1999, genre: null);
      t.load(entry(1), entry(2));
      for (var n = 3; n <= 7; n++) {
        t.run(t.transport.setNext(entry(n)));
      }
      // current, next and the two newest replaced stay held.
      expect(t.transport.metaEntryCount, 4);
    });

    _t('5 remote PAUSE and QUEUE_NEXT are followed', (t) {
      t.load(entry(1), entry(2));
      t.fake.externalPause();
      t.async.flushMicrotasks();
      expect(t.shown, contains('state:paused'));
      t.fake
        ..state = 'PLAYING'
        ..finishCurrent();
      t.async.flushMicrotasks();
      expect(t.marks, ['adv:2']);
    });

    _t('9 seek carries resumeState, never on a non-ranged entry', (t) {
      t.load(entry(1), null);
      t.run(t.transport.seek(const Duration(seconds: 30)));
      expect(t.fake.of('SEEK').single['resumeState'], 'PLAYBACK_START');
      t.run(t.transport.pause());
      t.run(t.transport.seek(const Duration(seconds: 31)));
      expect(t.fake.of('SEEK').last['resumeState'], 'PLAYBACK_PAUSE');
      expect(t.fake.of('SEEK').last['currentTime'], 31);
      t.load(entry(2, ranged: false), null);
      final before = t.fake.count('SEEK');
      t.run(t.transport.seek(const Duration(seconds: 5)));
      expect(t.fake.count('SEEK'), before);
    });

    _t('7 INVALID_REQUEST after a session id flip: GET_STATUS, one retry', (t) {
      t.load(entry(1), entry(2));
      final old = t.fake.session;
      t.fake.session = old + 1; // the receiver minted a new id
      t.run(t.transport.pause());
      final types = t.fake.types;
      final first = types.lastIndexOf('PAUSE');
      expect(t.fake.count('PAUSE'), 2);
      expect(t.fake.of('PAUSE').first['mediaSessionId'], old);
      expect(t.fake.of('PAUSE').last['mediaSessionId'], old + 1);
      expect(types[first - 1], 'GET_STATUS');
    });

    _t('7b a second refusal of PAUSE is swallowed', (t) {
      t.load(entry(1), entry(2));
      t.fake.refuse['PAUSE'] = 5;
      final op = t.run(t.transport.pause());
      expect(op.done, isTrue);
      expect(op.error, isNull);
      expect(t.fake.count('PAUSE'), 2);
    });

    _t('17b PAUSE and STOP with no media session sends nothing, never throws', (
      t,
    ) {
      final pause = t.run(t.transport.pause());
      final stop = t.run(t.transport.stop());
      expect(pause.error, isNull);
      expect(stop.error, isNull);
      expect(t.fake.got, isEmpty);
    });

    _t('setVolume goes to the receiver volume', (t) {
      t.run(t.transport.setVolume(0.3));
      expect(t.rig.volume['level'], 0.3);
    });
  });

  group('cover art', () {
    Object? images(Map<String, dynamic> media) =>
        (media['metadata'] as Map)['images'];

    _t('A1 QUEUE_LOAD items carry the presented cover as metadata images', (t) {
      t.art = Uri.parse('http://lan/art/1.jpg');
      t.load(entry(1), entry(2));
      final frame = t.fake.of('QUEUE_LOAD').single;
      for (final i in [0, 1]) {
        expect(images(_item(frame, i)['media'] as Map<String, dynamic>), [
          {'url': 'http://lan/art/1.jpg'},
        ]);
      }
    });

    _t('A2 no cover: no images key', (t) {
      t.load(entry(1), entry(2));
      final frame = t.fake.of('QUEUE_LOAD').single;
      final media = _item(frame, 0)['media'] as Map<String, dynamic>;
      expect((media['metadata'] as Map).containsKey('images'), isFalse);
    });

    _t('A3 the per-track LOAD carries the cover too', (t) {
      t.art = Uri.parse('http://lan/art/1.jpg');
      t.fake.refuse['QUEUE_LOAD'] = 2;
      t.load(entry(1), entry(2));
      expect(
        images(t.fake.of('LOAD').single['media'] as Map<String, dynamic>),
        [
          {'url': 'http://lan/art/1.jpg'},
        ],
      );
    });
  });

  group('track metadata', () {
    Map<dynamic, dynamic> metadata(Map<String, dynamic> media) =>
        media['metadata'] as Map;

    _t('M1 QUEUE_LOAD items carry the presented track fields', (t) {
      t.meta = (
        albumArtist: 'AA',
        track: 4,
        disc: 2,
        year: 1999,
        genre: 'Rock',
      );
      t.load(entry(1), entry(2));
      final frame = t.fake.of('QUEUE_LOAD').single;
      for (final i in [0, 1]) {
        final m = metadata(_item(frame, i)['media'] as Map<String, dynamic>);
        expect(m['albumArtist'], 'AA');
        expect(m['trackNumber'], 4);
        expect(m['discNumber'], 2);
        expect(m['releaseDate'], '1999');
        expect(m.containsKey('genre'), isFalse);
      }
    });

    _t('M2 the per-track LOAD carries them too', (t) {
      t.meta = (
        albumArtist: 'AA',
        track: 4,
        disc: null,
        year: null,
        genre: null,
      );
      t.fake.refuse['QUEUE_LOAD'] = 2;
      t.load(entry(1), entry(2));
      final m = metadata(
        t.fake.of('LOAD').single['media'] as Map<String, dynamic>,
      );
      expect(m['albumArtist'], 'AA');
      expect(m['trackNumber'], 4);
      expect(m.containsKey('discNumber'), isFalse);
      expect(m.containsKey('releaseDate'), isFalse);
    });

    _t('M3 no meta, or a LIVE entry, leaves the old map', (t) {
      t.meta = (albumArtist: 'AA', track: 4, disc: 1, year: 1999, genre: null);
      t.load(entry(1, live: true), null);
      final live = metadata(
        _item(t.fake.of('QUEUE_LOAD').single, 0)['media']
            as Map<String, dynamic>,
      );
      expect(live.keys.toSet(), {
        'metadataType',
        'title',
        'artist',
        'albumName',
      });
    });
  });

  group('fallback', () {
    _t('6 two QUEUE_LOAD refusals: LOAD, queueFallback, persisted once', (t) {
      t.fake.refuse['QUEUE_LOAD'] = 2;
      final op = t.load(entry(1), entry(2));
      expect(t.fake.types, [
        'GET_STATUS',
        'QUEUE_LOAD',
        'GET_STATUS',
        'QUEUE_LOAD',
        'LOAD',
      ]);
      expect(op.done, isTrue);
      expect(op.error, isNull);
      expect(t.transport.queueFallback, isTrue);
      expect(t.persisted, [false]);
      expect(t.fake.of('LOAD').single['autoplay'], isTrue);
      // per-track: the next is loaded by hand when the track ends
      t.fake.ignoreNext();
      t.elapse(_s);
      expect(t.marks, ['adv:2']);
      expect(t.fake.count('LOAD'), 2);
      expect(
        (t.fake.of('LOAD').last['media'] as Map)['contentId'],
        'http://lan/t2.flac',
      );
      expect(t.persisted, [false]);
    });

    _t('6b one refusal then success is not persisted', (t) {
      t.fake.refuse['QUEUE_LOAD'] = 1;
      t.load(entry(1), entry(2));
      expect(t.fake.count('QUEUE_LOAD'), 2);
      expect(t.fake.count('LOAD'), 0);
      expect(t.transport.queueFallback, isFalse);
      expect(t.persisted, isEmpty);
    });

    _t('6c a stored false loads per track from the start', (t) {
      t.load(entry(1), entry(2));
      expect(t.fake.types, ['GET_STATUS', 'LOAD']);
      expect(t.persisted, isEmpty);
      t.run(t.transport.setNext(entry(3)));
      expect(t.fake.count('QUEUE_INSERT'), 0, reason: 'intents only');
    }, stored: false);

    _t('6d INSERT refused twice: per-track for the session, not persisted', (
      t,
    ) {
      t.load(entry(1), entry(2));
      t.fake.refuse['QUEUE_INSERT'] = 2;
      t.run(t.transport.setNext(entry(3)));
      expect(t.fake.count('QUEUE_INSERT'), 2);
      expect(t.fake.count('QUEUE_REMOVE'), 1, reason: 'the old next, once');
      t.run(t.transport.setNext(entry(4)));
      expect(t.fake.count('QUEUE_INSERT'), 2);
      // a later load is per-track too
      t.load(entry(5), entry(6));
      expect(t.fake.count('QUEUE_LOAD'), 1);
      expect(t.fake.count('LOAD'), 1);
      expect(t.persisted, isEmpty);
      expect(t.transport.queueFallback, isFalse);
    });
  });

  group('reconnect', () {
    _t('8 mid-reconnect load: latest wins, one QUEUE_LOAD after the rejoin', (
      t,
    ) {
      t.load(entry(1), entry(2));
      t.dropLink();
      final a = t.load(entry(3), null);
      final b = t.load(entry(4), null);
      expect(t.fake.count('QUEUE_LOAD'), 1);
      t.rejoin();
      expect(t.fake.count('QUEUE_LOAD'), 2);
      final frame = t.fake.of('QUEUE_LOAD').last;
      expect(
        (_item(frame, 0)['media'] as Map)['contentId'],
        'http://lan/t4.flac',
      );
      expect(a.done, isTrue);
      expect(b.done, isTrue);
      expect(b.error, isNull);
    });

    _t('11 a rejoin after the receiver flipped: GET_STATUS, one advance', (t) {
      t.load(entry(1), entry(2));
      t.dropLink();
      t.fake.finishCurrent(); // lost with the old link
      t.rejoin();
      expect(t.marks, ['adv:2']);
    });

    _t('11b a rejoin reporting another transportId fails the session', (t) {
      t.load(entry(1), entry(2));
      t.dropLink();
      t.rig.apps = [
        {'appId': castDmr, 'sessionId': 's1', 'transportId': 'tp-2'},
      ];
      t.rejoin();
      expect(t.marks, ['failed']);
    });

    _t('11f after a terminal event the transport stays silent', (t) {
      t.load(entry(1), entry(2));
      t.dropLink();
      t.rig.apps = [
        {'appId': castDmr, 'sessionId': 's1', 'transportId': 'tp-2'},
      ];
      t.rejoin();
      expect(t.marks, ['failed']);
      // The session itself is later lost: the transport says nothing more.
      t.rig.dialFails = true;
      t.rig.channels.last.fail();
      t.elapse(const Duration(seconds: 15));
      expect(t.sessionEvents.last, isA<CastLost>());
      expect(t.marks, ['failed']);
    });

    _t('16 FINISHED pending, link drops before the reply: the rejoin decides', (
      t,
    ) {
      t.load(entry(1), entry(2));
      t.fake.hold = true;
      t.fake.ignoreNext(); // FINISHED broadcast -> GET_STATUS, unanswered
      t.dropLink();
      t.elapse(const Duration(seconds: 2));
      expect(t.marks, isEmpty, reason: 'a lost link is not an empty answer');
      expect(t.fake.count('QUEUE_LOAD'), 1);
      t.fake.hold = false;
      t.rejoin();
      expect(t.marks, ['adv:2']);
      expect(t.fake.count('QUEUE_LOAD'), 2);
    });

    _t('16b a late CastSessionClosed after dispose feeds nothing', (t) {
      t.load(entry(1), entry(2));
      t.fake.hold = true;
      t.fake.ignoreNext();
      t.run(t.transport.dispose());
      t.run(t.session.dispose());
      t.elapse(const Duration(seconds: 6));
      expect(t.marks, isEmpty);
    });

    _t('17c a retried QUEUE_LOAD (rejoin): only the retry id fails the load', (
      t,
    ) {
      t.fake.silent = true;
      final op = t.load(entry(1), entry(2));
      final first = t.fake.of('QUEUE_LOAD').single['requestId'] as int;
      t.dropLink();
      t.rejoin();
      final loads = t.fake.of('QUEUE_LOAD');
      expect(loads.length, 2);
      final retry = loads.last['requestId'] as int;
      expect(retry, isNot(first));
      t.fake.push({'type': 'LOAD_FAILED', 'requestId': first, 'itemId': 1});
      t.async.flushMicrotasks();
      expect(t.marks, isEmpty);
      expect(op.done, isFalse);
      t.fake.push({'type': 'LOAD_FAILED', 'requestId': retry, 'itemId': 1});
      t.async.flushMicrotasks();
      expect(t.marks, ['refused:1:refused']);
      expect(op.error, isNull);
    });
  });

  group('failures and ends', () {
    _t('11c CastTakenOver and CastAppClosed: one takeover, then silence', (t) {
      t.load(entry(1), entry(2));
      t.rig.apps = [castApp('other', 'YouTube')];
      t.rig.channels.last.push(castRecvNs, t.rig.status(0));
      t.async.flushMicrotasks();
      expect(t.marks, ['takeover']);
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      expect(t.marks, ['takeover']);
      final before = t.fake.got.length;
      t.run(t.transport.stop());
      expect(t.fake.got.length, before, reason: 'no STOP after a takeover');
    });

    _t('11d the app closed under us: one takeover', (t) {
      t.load(entry(1), entry(2));
      t.rig.apps = [];
      t.rig.channels.last.push(castRecvNs, t.rig.status(0));
      t.async.flushMicrotasks();
      expect(t.marks, ['takeover']);
    });

    _t('11e CastLost: one RemoteFailed', (t) {
      t.load(entry(1), entry(2));
      t.rig.dialFails = true;
      t.rig.channels.last.fail();
      t.elapse(const Duration(seconds: 15));
      expect(t.marks, ['failed']);
      expect(t.extraTimers, lessThanOrEqualTo(0));
    });

    _t('12 a load nobody acknowledges: GET_STATUS at 10 s, then RemoteFailed', (
      t,
    ) {
      t.fake.silent = true;
      final op = t.load(entry(1), entry(2), play: false);
      t.elapse(const Duration(seconds: 9));
      expect(t.marks, isEmpty, reason: 'the 5 s request timeout is no failure');
      final asks = t.fake.count('GET_STATUS');
      t.elapse(_s + const Duration(milliseconds: 100));
      expect(t.fake.count('GET_STATUS'), asks + 1);
      expect(t.marks, ['failed']);
      expect(op.error, isNotNull);
      t.elapse(const Duration(seconds: 30));
      expect(t.extraTimers, 0);
    });

    _t('12b a late acknowledgement at the GET_STATUS saves the load', (t) {
      t.fake.silent = true;
      final op = t.load(entry(1), entry(2));
      t.elapse(const Duration(seconds: 9));
      // The receiver did load it; only its answer was lost.
      t.fake
        ..silent = false
        ..session = 1
        ..current = 1
        ..state = 'PLAYING'
        ..queue.addAll([
          {
            'itemId': 1,
            'media': {'contentId': 'http://lan/t1.flac'},
            'customData': {'navis': 1, 's': 'n1'},
          },
        ]);
      t.elapse(const Duration(seconds: 2));
      expect(t.marks, isEmpty);
      expect(op.done, isTrue);
      expect(op.error, isNull);
    });

    _t('12c no timer is left after the ack, a stop or a dispose', (t) {
      t.load(entry(1), entry(2), play: false);
      t.elapse(const Duration(seconds: 30));
      expect(t.extraTimers, 0, reason: 'paused: no ack timer, no poll');
      t.run(t.transport.play());
      t.elapse(const Duration(seconds: 1));
      t.fake.state = 'PLAYING';
      t.fake.broadcast();
      t.async.flushMicrotasks();
      expect(t.extraTimers, 1, reason: 'the poll only');
      t.run(t.transport.stop());
      t.elapse(const Duration(seconds: 10));
      expect(t.extraTimers, 0);
      t.load(entry(3), null);
      t.run(t.transport.dispose());
      t.elapse(const Duration(seconds: 30));
      expect(t.extraTimers, 0);
    });

    _t('12d a stop ends a load still waiting: no failure, no timer', (t) {
      t.fake.silent = true;
      final op = t.load(entry(1), entry(2), play: false);
      t.elapse(const Duration(seconds: 3));
      expect(op.done, isFalse);
      t.run(t.transport.stop());
      expect(op.done, isTrue);
      expect(op.error, isNull);
      t.elapse(const Duration(seconds: 30));
      expect(t.marks, isEmpty);
      expect(t.extraTimers, 0);
    });

    _t('14 stop sends STOP once; dispose leaves the session alone', (t) {
      t.load(entry(1), entry(2));
      t.run(t.transport.stop());
      expect(t.fake.count('STOP'), 1);
      final urls = {
        Uri.parse('http://lan/t1.flac'),
        Uri.parse('http://lan/t2.flac'),
      };
      t.run(t.transport.dispose());
      expect(t.unregistered.toSet(), urls);
      var done = false;
      t.transport.events.listen((_) {}, onDone: () => done = true);
      t.async.flushMicrotasks();
      expect(done, isTrue);
      final seen = t.events.length;
      t.fake.broadcast();
      t.async.flushMicrotasks();
      expect(t.events.length, seen);
      expect(t.session.sessionId, 's1');
      expect(t.rig.channels.last.closeCalls, 0);
      expect(t.fake.count('STOP'), 1, reason: 'never stopApp');
      expect(t.rig.count('STOP'), 1, reason: 'only the media STOP');
    });

    _t('14b stop after a foreign IDLE CANCELLED sends no media STOP', (t) {
      t.load(entry(1), entry(2));
      t.fake
        ..state = 'IDLE'
        ..idle = 'CANCELLED'
        ..broadcast();
      t.async.flushMicrotasks();
      expect(t.marks, ['takeover']);
      t.run(t.transport.stop());
      expect(t.fake.count('STOP'), 0);
    });
  });

  group('now playing push (BE-28 P3)', () {
    const meta = (id: '1', title: 'Song', artist: 'Artist', art: null);
    Map<String, dynamic> frame(String id, String title) => {
      'v': 1,
      'type': 'NOW_PLAYING',
      'contentId': id,
      'title': title,
      'artist': 'Artist',
    };

    _t('N1 live entry: one push after the load ack with the served contentId', (
      t,
    ) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      expect(t.pushes, [frame('http://lan/t1.mp3', 'Song')]);
      final loaded =
          (_item(t.fake.of('QUEUE_LOAD').single, 0)['media']
              as Map<String, dynamic>)['contentId'];
      expect(t.pushes.single['contentId'], loaded);
    }, navis: true);

    _t('N2 the art URL is sent when set, omitted when null', (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying((
        id: '1',
        title: 'S',
        artist: 'A',
        art: Uri.parse('http://lan/art1.jpg'),
      ));
      expect(t.pushes.single['imageUrl'], 'http://lan/art1.jpg');
      t.transport.updateNowPlaying(meta);
      expect(t.pushes.last.containsKey('imageUrl'), isFalse);
    }, navis: true);

    _t('N3 a track entry gets no push', (t) {
      t.load(entry(1), null);
      t.transport.updateNowPlaying(meta);
      expect(t.pushes, isEmpty);
    }, navis: true);

    _t('N4 the Default Media Receiver never gets a push', (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      expect(t.pushes, isEmpty);
    });

    _t('N5 a title before the LOAD is acked is sent after it, not before', (t) {
      t.transport.updateNowPlaying(meta); // nothing held yet
      t.presentGate = Completer<void>();
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      expect(t.pushes, isEmpty);
      t.presentGate!.complete();
      t.async.flushMicrotasks();
      expect(t.pushes, [frame('http://lan/t1.mp3', 'Song')]);
    }, navis: true);

    _t('N6 station switch: the first title is for the new contentId', (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      // The receiver sits on the second load: no BUFFERING ack yet.
      final answer = t.rig.media!;
      ScriptedCastChannel? heldOn;
      CastMessage? held;
      t.rig.media = (c, m) {
        if (held == null && m.json!['type'] == 'QUEUE_LOAD') {
          heldOn = c;
          held = m;
          return true;
        }
        return answer(c, m);
      };
      t.load(entry(2, live: true), null);
      t.transport.updateNowPlaying((
        id: '2',
        title: 'First',
        artist: 'Artist',
        art: null,
      ));
      expect(t.pushes, hasLength(1), reason: 'nothing before the ack');
      t.rig.media = answer;
      answer(heldOn!, held!);
      t.async.flushMicrotasks();
      expect(t.pushes.last, frame('http://lan/t2.mp3', 'First'));
      expect(t.pushes, hasLength(2));
    }, navis: true);

    _t('N7 identical pushes are deduped, a change goes out', (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      t.transport.updateNowPlaying(meta);
      expect(t.pushes, hasLength(1));
      t.transport.updateNowPlaying((
        id: '1',
        title: 'Next',
        artist: 'Artist',
        art: null,
      ));
      expect(t.pushes, hasLength(2));
      expect(t.pushes.last['title'], 'Next');
    }, navis: true);

    _t('N8 a rejoin sends the title again', (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      t.dropLink();
      t.rejoin();
      expect(t.pushes, hasLength(2));
      expect(t.pushes.last, t.pushes.first);
    }, navis: true);

    _t('N9 nothing is sent after dispose or when cleared', (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(null);
      t.transport.updateNowPlaying(meta);
      expect(t.pushes, hasLength(1));
      t.run(t.transport.dispose());
      t.transport.updateNowPlaying((
        id: '1',
        title: 'Late',
        artist: 'Artist',
        art: null,
      ));
      expect(t.pushes, hasLength(1));
    }, navis: true);

    _t('N10 a changed title in a status echo is not a track change', (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      final echo = t.fake.status(0);
      final media = ((echo['status'] as List).first as Map)['media'] as Map;
      media['metadata'] = {'title': 'Song', 'artist': 'Artist'};
      t.fake.push(echo);
      expect(t.marks, isEmpty);
    }, navis: true);

    _t("N11 station A's title never goes out under station B's contentId", (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      t.load(entry(2, live: true), null); // B's own title has not arrived
      expect(t.pushes, [frame('http://lan/t1.mp3', 'Song')]);
      // B's title, once it arrives, goes out under B's id and only then.
      t.transport.updateNowPlaying((
        id: '2',
        title: 'BSong',
        artist: 'Artist',
        art: null,
      ));
      expect(t.pushes.last, frame('http://lan/t2.mp3', 'BSong'));
      expect(t.pushes, hasLength(2));
    }, navis: true);

    _t("N12 station B's title never goes out under station A's contentId", (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      t.presentGate = Completer<void>();
      t.load(entry(2, live: true), null); // still presenting: the held is A
      t.transport.updateNowPlaying((
        id: '2',
        title: 'BSong',
        artist: 'Artist',
        art: null,
      ));
      expect(t.pushes, [frame('http://lan/t1.mp3', 'Song')]);
      t.presentGate!.complete();
      t.async.flushMicrotasks();
      expect(t.pushes, [
        frame('http://lan/t1.mp3', 'Song'),
        frame('http://lan/t2.mp3', 'BSong'),
      ]);
    }, navis: true);

    _t('N13 returning to a station does not replay its old title', (t) {
      t.load(entry(1, live: true), null);
      t.transport.updateNowPlaying(meta);
      t.load(entry(2, live: true), null);
      t.load(entry(1, live: true), null);
      expect(t.pushes, [frame('http://lan/t1.mp3', 'Song')]);
    }, navis: true);
  });

  group('live, poll, resume', () {
    _t('10 live: LIVE, no duration, no stall, pause is STOP, play reloads', (
      t,
    ) {
      t.load(entry(1, live: true), null);
      final frame = t.fake.of('QUEUE_LOAD').single;
      final media = _item(frame, 0)['media'] as Map<String, dynamic>;
      expect(media['streamType'], 'LIVE');
      expect(media.containsKey('duration'), isFalse);
      expect(media['contentType'], 'audio/mpeg');
      expect(frame.containsKey('currentTime'), isFalse);
      expect(_item(frame, 0).containsKey('startTime'), isFalse);
      t.elapse(const Duration(seconds: 30));
      expect(t.marks, isEmpty);
      t.run(t.transport.pause());
      expect(t.fake.count('STOP'), 1);
      expect(t.fake.count('PAUSE'), 0);
      expect(t.shown, contains('state:paused'));
      t.run(t.transport.play());
      expect(t.fake.count('QUEUE_LOAD'), 2);
      expect(t.fake.count('PLAY'), 0);
      t.elapse(const Duration(seconds: 30));
      expect(t.marks, isEmpty);
    });

    _t('G11 a live LOAD refused twice fails the load, no hang', (t) {
      t.fake
        ..refuse['QUEUE_LOAD'] = 2
        ..refuse['LOAD'] = 1;
      final op = t.load(entry(1, live: true), null);
      expect(t.marks, ['failed']);
      expect(op.error, isNotNull);
    });

    _t('13 a GET_STATUS reply is fed once', (t) {
      t.load(entry(1), entry(2));
      final asks = t.fake.count('GET_STATUS');
      t.fake.ignoreNext(quiet: true); // only the poll reply shows it
      t.elapse(const Duration(seconds: 5));
      expect(t.fake.count('GET_STATUS'), asks + 1, reason: 'no extra ask');
      expect(t.marks, ['adv:2']);
      expect(t.fake.count('QUEUE_LOAD'), 2);
    });

    _t(
      '15 polls every 5 s while playing, none while paused; resume asks once',
      (t) {
        t.load(entry(1), entry(2));
        final asks = t.fake.count('GET_STATUS');
        t.elapse(const Duration(seconds: 20));
        expect(t.fake.count('GET_STATUS'), asks + 4);
        t.fake.externalPause();
        t.elapse(const Duration(seconds: 30));
        expect(t.fake.count('GET_STATUS'), asks + 4);
        final before = t.fake.count('GET_STATUS');
        t.run(t.transport.resume());
        expect(t.fake.count('GET_STATUS'), before + 1);
        expect(t.marks, isEmpty, reason: 'never a blind advance');
      },
    );

    _t('15b resume on a dead link waits for the rejoin and asks once more', (
      t,
    ) {
      t.load(entry(1), entry(2));
      t.dropLink();
      t.run(t.transport.resume());
      final during = t.fake.count('GET_STATUS');
      t.rejoin();
      expect(t.fake.count('GET_STATUS'), greaterThan(during));
      expect(t.marks, isEmpty);
    });

    _t('reducer ask: an unmapped item asks QUEUE_GET_ITEMS once', (t) {
      t.load(entry(1), entry(2));
      t.fake
        ..queue.add({
          'itemId': 99,
          'media': {'contentId': 'http://lan/t2.flac'},
          'customData': null,
        })
        ..current = 99
        ..state = 'PLAYING'
        ..session = 2
        ..broadcast();
      t.async.flushMicrotasks();
      expect(t.fake.count('QUEUE_GET_ITEMS'), lessThanOrEqualTo(1));
    });
  });

  group('fix round 1', () {
    List<Object?> ids(T t) => [for (final q in t.fake.queue) q['itemId']];

    _t('B1 an acknowledged load is not re-sent after a link drop', (t) {
      t.fake.replyDelay = const Duration(seconds: 2);
      t.fake.lostReply = true; // the reply dies with the link; a status follows
      final op = t.load(entry(1), entry(2));
      expect(op.done, isTrue, reason: 'acked by BUFFERING');
      t.fake.push(
        t.fake.status(0, items: true),
      ); // the item ids, before the reply
      t.async.flushMicrotasks();
      t.run(t.transport.setNext(entry(3)));
      t.elapse(const Duration(milliseconds: 500));
      t.dropLink();
      t.rejoin();
      expect(t.fake.count('QUEUE_LOAD'), 1);
      expect(ids(t), [1, 3]);
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      expect(t.marks, ['adv:3']);
    });

    _t('Q1 per-track against a receiver that names no item ids', (t) {
      t.fake.noItemId = true;
      final op = t.load(entry(1), entry(2));
      t.elapse(_s);
      expect(op.done, isTrue);
      expect(op.error, isNull);
      t.fake
        ..state = 'PLAYING'
        ..time = 7
        ..broadcast();
      t.async.flushMicrotasks();
      expect(t.marks, isEmpty);
      expect(t.shown, contains('pos'));
      t.fake.ignoreNext();
      t.elapse(_s);
      expect(t.marks, ['adv:2']);
    }, stored: false);

    _t('S1 a stale ack-timeout round does not fail the re-sent load', (t) {
      t.fake.silent = true;
      t.load(entry(1), entry(2));
      t.elapse(const Duration(seconds: 4));
      t.dropLink();
      t.elapse(const Duration(seconds: 6, milliseconds: 100)); // ack timer
      t.rejoin();
      expect(t.fake.count('QUEUE_LOAD'), 2);
      expect(t.marks, isEmpty, reason: 'the re-send has its own 10 s');
      t.elapse(const Duration(seconds: 11));
      expect(t.marks, ['failed']);
    });

    _t('S2 a flip during the presenter await: INSERT appends', (t) {
      t.load(entry(1), entry(2));
      t.presentGate = Completer<void>();
      final op = t.run(t.transport.setNext(entry(3)));
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      t.presentGate!.complete();
      t.async.flushMicrotasks();
      expect(op.done, isTrue);
      expect(
        t.fake.of('QUEUE_INSERT').single.containsKey('insertBefore'),
        isFalse,
      );
      expect(ids(t), [2, 3]);
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      expect(t.marks, ['adv:2', 'adv:3']);
    });

    _t('S3 an unknown old-next itemId: the INSERT reply names the surplus, '
        'the playing item is never removed (E review S1)', (t) {
      t.fake.replyDelay = const Duration(seconds: 20); // no items reply
      t.load(entry(1), entry(2));
      t.run(t.transport.setNext(entry(3)));
      t.elapse(const Duration(seconds: 6)); // the lost reply times out first
      expect(t.fake.count('QUEUE_INSERT'), 1);
      expect(t.fake.of('QUEUE_REMOVE').single['itemIds'], [2]);
      expect(t.fake.queue.map((q) => q['itemId']), [1, 3]);
    });

    _t('S4 live pause keeps takeover detection; play stands down', (t) {
      t.load(entry(1, live: true), null);
      t.run(t.transport.pause());
      expect(t.fake.count('STOP'), 1);
      t.fake.broadcast(); // our STOP's IDLE CANCELLED
      t.async.flushMicrotasks();
      expect(t.marks, isEmpty);
      t.fake
        ..queue.add({
          'itemId': 99,
          'media': {'contentId': 'http://other/x'},
          'customData': null,
        })
        ..current = 99
        ..state = 'PLAYING'
        ..idle = null
        ..session = 5
        ..broadcast();
      t.async.flushMicrotasks();
      expect(t.marks, ['takeover']);
      t.run(t.transport.play());
      expect(t.fake.count('QUEUE_LOAD'), 1);
    });

    _t('S5 a refused INSERT removes the old next', (t) {
      t.load(entry(1), entry(2));
      t.fake.refuse['QUEUE_INSERT'] = 2;
      t.run(t.transport.setNext(entry(3)));
      expect(t.fake.of('QUEUE_REMOVE').single['itemIds'], [2]);
      expect(ids(t), [1]);
      t.fake.finishCurrent();
      t.elapse(_s);
      expect(t.marks, ['adv:3'], reason: 'never the dropped track 2');
    });

    _t('S5c a refused INSERT never removes the old next once it is current', (
      t,
    ) {
      t.load(entry(1), entry(2));
      t.fake
        ..refuse['QUEUE_INSERT'] = 2
        ..beforeRefusal = (type) {
          // The track ends while the last refusal is on the wire.
          if (type == 'QUEUE_INSERT' && t.fake.refuse[type] == 0) {
            t.fake.finishCurrent();
          }
        };
      t.run(t.transport.setNext(entry(3)));
      t.elapse(_s);
      expect(t.fake.count('QUEUE_REMOVE'), 0);
      expect(t.marks, ['adv:2']);
    });

    _t('S5b INSERT and REMOVE both refused: the old next stays acceptable', (
      t,
    ) {
      t.load(entry(1), entry(2));
      t.fake.refuse['QUEUE_INSERT'] = 2;
      t.fake.refuse['QUEUE_REMOVE'] = 2;
      t.run(t.transport.setNext(entry(3)));
      expect(t.fake.count('QUEUE_REMOVE'), 2);
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      expect(t.marks, ['adv:2']);
    });

    _t('S6 a takeover from a status, then CastTakenOver: one event', (t) {
      t.load(entry(1), entry(2));
      t.fake
        ..queue.add({
          'itemId': 99,
          'media': {'contentId': 'http://other/x'},
          'customData': null,
        })
        ..current = 99
        ..session = 5
        ..state = 'PLAYING'
        ..broadcast();
      t.async.flushMicrotasks();
      expect(t.marks, ['takeover']);
      t.rig.apps = [castApp('other', 'YouTube')];
      t.rig.channels.last.push(castRecvNs, t.rig.status(0));
      t.async.flushMicrotasks();
      expect(t.marks, ['takeover']);
    });

    _t('S6b a failed status, then CastLost: one RemoteFailed', (t) {
      t.load(entry(1), entry(2));
      t.fake
        ..state = 'IDLE'
        ..idle = 'ERROR'
        ..broadcast();
      t.async.flushMicrotasks();
      expect(t.marks, ['failed']);
      t.rig.dialFails = true;
      t.rig.channels.last.fail();
      t.elapse(const Duration(seconds: 15));
      expect(t.marks, ['failed']);
    });

    _t('S7 an ack-timeout GET_STATUS can ask QUEUE_GET_ITEMS', (t) {
      t.fake.silent = true;
      final op = t.load(entry(1), entry(2));
      t.elapse(const Duration(seconds: 9));
      t.fake
        ..session = 5
        ..current = 99
        ..state = 'PLAYING'
        ..queue.add({
          'itemId': 99,
          'media': <String, dynamic>{},
          'customData': {'navis': 1, 's': 'n1'},
        });
      t.elapse(const Duration(seconds: 2));
      expect(t.fake.count('QUEUE_GET_ITEMS'), 1);
      expect(t.marks, isEmpty);
      expect(op.error, isNull);
    });

    _t('M5 the rejoin wait expires: no re-send', (t) {
      t.fake.silent = true;
      t.load(entry(1), entry(2));
      t.elapse(const Duration(seconds: 1));
      t.dropLink();
      t.elapse(const Duration(seconds: 30));
      expect(t.fake.count('QUEUE_LOAD'), 1);
    });

    _t('M6 a GET_STATUS timeout is an empty answer: FINISHED loads next', (t) {
      t.load(entry(1), entry(2));
      t.fake.hold = true;
      t.fake.ignoreNext(); // FINISHED -> GET_STATUS, never answered
      t.elapse(const Duration(seconds: 6));
      expect(t.marks, ['adv:2']);
      expect(t.fake.count('QUEUE_LOAD'), 2);
    });

    _t('resume after a plain timeout does not wait for a rejoin', (t) {
      t.load(entry(1), entry(2));
      t.fake.hold = true;
      final op = t.run(t.transport.resume());
      t.elapse(const Duration(seconds: 6));
      expect(op.done, isTrue);
    });
  });

  group('speed (C7)', () {
    List<double> sent(T t) => [
      for (final j in t.fake.of('SET_PLAYBACK_RATE'))
        (j['playbackRate'] as num).toDouble(),
    ];

    _t(
      '1.5x after a load sends one SET_PLAYBACK_RATE and the receiver plays it',
      (t) {
        t.load(entry(1), entry(2));
        t.run(t.transport.setSpeed(1.5));
        expect(sent(t), [1.5]);
        expect(t.fake.rate, 1.5);
        expect(t.shown, isNot(contains(startsWith('rate'))));
      },
    );

    _t('a rate during an unanswered load is held, then sent', (t) {
      t.fake.replyDelay = const Duration(seconds: 2);
      t.run(t.transport.load(entry(1), entry(2)));
      t.run(t.transport.setSpeed(1.5));
      t.elapse(_s);
      expect(sent(t), isEmpty, reason: 'the load is unanswered');
      t.elapse(const Duration(seconds: 3));
      expect(sent(t), [1.5]);
    });

    _t('a rate asked before any load goes out once the load answers', (t) {
      t.run(t.transport.setSpeed(1.5));
      expect(sent(t), isEmpty);
      t.load(entry(1), entry(2));
      expect(t.fake.rate, 1.5, reason: 'the status disagreed: re-applied');
      expect(sent(t), [1.5]);
    });

    _t('a load that resets the rate gets it re-applied', (t) {
      t.fake.resetRate = true;
      t.load(entry(1), entry(2));
      t.run(t.transport.setSpeed(1.5));
      t.load(entry(3), null);
      expect(t.fake.rate, 1.5);
      expect(sent(t), [1.5, 1.5]);
    });

    _t('an advance that resets the rate gets it re-applied', (t) {
      t.fake.resetRate = true;
      t.load(entry(1), entry(2));
      t.run(t.transport.setSpeed(1.5));
      t.fake.finishCurrent();
      t.async.flushMicrotasks();
      expect(t.fake.rate, 1.5);
      expect(sent(t), [1.5, 1.5]);
    });

    _t('a receiver that ignores the rate is asked a bounded number of times', (
      t,
    ) {
      t.fake.ignoreRate = true;
      t.load(entry(1), entry(2));
      t.run(t.transport.setSpeed(1.5));
      for (var i = 0; i < 5; i++) {
        t.fake.broadcast();
        t.async.flushMicrotasks();
      }
      expect(sent(t).length, lessThanOrEqualTo(3));
      expect(t.marks, isEmpty, reason: 'no notice, no failure');
    });

    _t('a refused rate reports 1x once, silently, and stops sending', (t) {
      t.load(entry(1), entry(2));
      t.fake.refuse['SET_PLAYBACK_RATE'] = 5;
      final op = t.run(t.transport.setSpeed(1.5));
      expect(op.error, isNull);
      expect(t.shown.where((e) => e.startsWith('rate')), ['rate:1.0']);
      expect(t.marks.where((e) => e != 'rate:1.0'), isEmpty);
      final before = sent(t).length;
      t.run(t.transport.setSpeed(2));
      expect(sent(t).length, before);
    });

    _t('a receiver without the PLAYBACK_RATE bit reports 1x, sends nothing', (
      t,
    ) {
      t.fake.mask = 1 | 2 | 4; // pause, seek, volume: no 8192
      t.run(t.transport.setSpeed(1.5));
      t.load(entry(1), entry(2));
      expect(sent(t), isEmpty);
      expect(t.shown.where((e) => e.startsWith('rate')), ['rate:1.0']);
    });

    _t('a receiver without the bit at 1x latches off and sends nothing', (t) {
      t.fake.mask = 1 | 2 | 4;
      t.load(entry(1), entry(2));
      expect(t.shown.where((e) => e.startsWith('rate')), ['rate:1.0']);
      t.fake.broadcast();
      t.async.flushMicrotasks();
      t.run(t.transport.setSpeed(1.5));
      expect(sent(t), isEmpty);
      expect(t.shown.where((e) => e.startsWith('rate')), ['rate:1.0']);
    });

    _t('a refusal at 1x then 1.5x sends nothing more', (t) {
      t.load(entry(1), entry(2));
      t.fake.refuse['SET_PLAYBACK_RATE'] = 5;
      t.run(t.transport.setSpeed(1.2));
      expect(t.shown.where((e) => e.startsWith('rate')), ['rate:1.0']);
      final before = sent(t).length;
      t.run(t.transport.setSpeed(1.5));
      expect(sent(t).length, before);
    });

    _t('3x is clamped to the Cast 2x: one send, no resend loop', (t) {
      t.load(entry(1), entry(2));
      t.run(t.transport.setSpeed(3));
      for (var i = 0; i < 4; i++) {
        t.fake.broadcast();
        t.async.flushMicrotasks();
      }
      expect(sent(t), [2.0]);
      expect(t.fake.rate, 2.0);
    });

    _t('0.2x is clamped to 0.5x', (t) {
      t.load(entry(1), entry(2));
      t.run(t.transport.setSpeed(0.2));
      expect(sent(t), [0.5]);
    });

    _t('a status of a stale media session is not acted on', (t) {
      t.load(entry(1), entry(2));
      t.run(t.transport.setSpeed(1.5));
      final before = sent(t).length;
      t.fake.push({
        ...t.fake.status(0),
        'status': [
          {
            ...(t.fake.status(0)['status'] as List).single as Map,
            'mediaSessionId': t.fake.session - 1,
            'playbackRate': 1,
          },
        ],
      });
      t.async.flushMicrotasks();
      expect(sent(t).length, before);
    });

    _t('a receiver with the bit keeps the rate', (t) {
      t.fake.mask = 1 | 2 | 4 | 8192;
      t.load(entry(1), entry(2));
      t.run(t.transport.setSpeed(1.5));
      expect(t.fake.rate, 1.5);
      expect(t.shown.where((e) => e.startsWith('rate')), isEmpty);
    });
  });

  group('load window (F11)', () {
    const slow = Duration(seconds: 2);

    /// Starts a slow load (reply after [slow]); the BUFFERING ack comes first.
    Op slowLoad(T t, {bool play = true}) {
      t.fake.replyDelay = slow;
      return t.run(t.transport.load(entry(1), entry(2), play: play));
    }

    _t('F11a play during an unanswered paused load lands after the reply', (t) {
      slowLoad(t, play: false);
      final op = t.run(t.transport.play());
      t.elapse(_s);
      expect(t.fake.count('PLAY'), 0, reason: 'the load is unanswered');
      t.elapse(const Duration(seconds: 2));
      expect(op.done, isTrue);
      expect(t.fake.count('PLAY'), 1);
      expect(t.fake.state, 'PLAYING');
      expect(t.shown.where((e) => e.startsWith('state')).last, 'state:playing');
    });

    _t('F11b pause during an unanswered playing load lands after the reply', (
      t,
    ) {
      slowLoad(t);
      t.run(t.transport.pause());
      t.elapse(_s);
      expect(t.fake.count('PAUSE'), 0);
      t.elapse(const Duration(seconds: 2));
      expect(t.fake.count('PAUSE'), 1);
      expect(t.fake.state, 'PAUSED');
      expect(t.shown.where((e) => e.startsWith('state')).last, 'state:paused');
    });

    _t('F11c a receiver that keeps an early PLAY still gets exactly one', (t) {
      t.fake.keepEarlyPlay = true;
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.elapse(const Duration(seconds: 3));
      expect(t.fake.count('PLAY'), 1);
      expect(t.fake.state, 'PLAYING');
    });

    _t('F11d seek during the load waits and the load reply is not lost', (t) {
      slowLoad(t);
      t.run(t.transport.seek(const Duration(seconds: 30)));
      t.elapse(_s);
      expect(t.fake.count('SEEK'), 0);
      t.elapse(const Duration(seconds: 6));
      expect(t.fake.count('SEEK'), 1);
      expect(t.fake.time, 30);
      expect(t.marks, isEmpty, reason: 'no failure, no reply timeout');
    });

    _t('F11e setNext during the load inserts before the known next', (t) {
      slowLoad(t);
      t.run(t.transport.setNext(entry(3)));
      t.elapse(_s);
      expect(t.fake.count('QUEUE_INSERT'), 0);
      t.elapse(const Duration(seconds: 2));
      expect(t.fake.of('QUEUE_INSERT').single['insertBefore'], 2);
      expect(t.fake.count('QUEUE_REMOVE'), 1);
      expect(t.fake.queue.length, 2);
    });

    _t('F11f a status settles the window before a lost reply', (t) {
      t.fake.lostReply = true;
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.elapse(_s);
      expect(t.fake.count('PLAY'), 0);
      t.elapse(const Duration(milliseconds: 1500));
      expect(t.fake.count('PLAY'), 1, reason: 'at the PAUSED broadcast, 2 s');
    });

    _t('F11g a newer load releases the window; its PLAY is never sent', (t) {
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.run(t.transport.load(entry(3), entry(4)));
      t.elapse(const Duration(milliseconds: 100));
      expect(t.fake.count('QUEUE_LOAD'), 2, reason: 'not held by the reply');
      t.elapse(const Duration(seconds: 3));
      expect(t.fake.count('PLAY'), 0);
    });

    _t('F11g2 a stop during the window sends STOP at once, no PLAY', (t) {
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.run(t.transport.stop());
      t.elapse(const Duration(milliseconds: 100));
      expect(t.fake.count('STOP'), 1);
      t.elapse(const Duration(seconds: 3));
      expect(t.fake.count('PLAY'), 0);
    });

    _t('F11h a takeover during the window sends no PLAY', (t) {
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.rig.apps = [castApp('other', 'YouTube')];
      t.rig.channels.last.push(castRecvNs, t.rig.status(0));
      t.async.flushMicrotasks();
      expect(t.marks, ['takeover']);
      t.elapse(const Duration(seconds: 6));
      expect(t.fake.count('PLAY'), 0);
    });

    _t('F11i per-track LOAD fallback: PLAY after the reply', (t) {
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.elapse(_s);
      expect(t.fake.count('PLAY'), 0);
      t.elapse(const Duration(seconds: 2));
      expect(t.fake.count('LOAD'), 1);
      expect(t.fake.count('PLAY'), 1);
      expect(t.fake.state, 'PLAYING');
    }, stored: false);

    _t('F11j the deferred PLAY carries the id the load was given', (t) {
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.elapse(const Duration(seconds: 3));
      final play = t.fake.of('PLAY').single;
      expect(play['mediaSessionId'], t.fake.session);
    });

    _t('F11k a remote pause after the window is followed, no extra PLAY', (t) {
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.elapse(const Duration(seconds: 3));
      t.fake.externalPause();
      t.async.flushMicrotasks();
      expect(t.shown.where((e) => e.startsWith('state')).last, 'state:paused');
      expect(t.fake.count('PLAY'), 1);
    });

    _t('F11l a paused start sends no PLAY', (t) {
      slowLoad(t, play: false);
      t.elapse(const Duration(seconds: 6));
      expect(t.fake.count('PLAY'), 0);
      expect(t.fake.state, 'PAUSED');
    });

    _t('F11m link lost after the ack keeps the gate until the load settles', (
      t,
    ) {
      t.fake.lostReply = true; // the reply is lost with the link
      slowLoad(t, play: false);
      final op = t.run(t.transport.play());
      t.elapse(const Duration(milliseconds: 500));
      t.dropLink();
      t.rig.dialGate!.complete();
      t.elapse(const Duration(milliseconds: 100)); // rejoined, load unanswered
      expect(t.fake.count('PLAY'), 0, reason: 'still BUFFERING');
      t.elapse(const Duration(seconds: 3)); // receiver applies autoplay:false
      expect(op.done, isTrue);
      expect(t.fake.count('PLAY'), 1);
      expect(t.fake.state, 'PLAYING');
    });

    _t('F11s a receiver stuck BUFFERING after a rejoin opens the gate after '
        'one reply timeout', (t) {
      t.fake.stuck = true;
      t.run(t.transport.load(entry(1), entry(2), play: false));
      final op = t.run(t.transport.play());
      t.elapse(const Duration(milliseconds: 500));
      t.dropLink();
      t.rig.dialGate!.complete();
      t.elapse(const Duration(seconds: 1)); // rejoined, never settles
      expect(t.fake.count('PLAY'), 0, reason: 'gate held after the rejoin');
      t.elapse(const Duration(seconds: 10));
      expect(op.done, isTrue, reason: 'no unbounded wait');
      expect(t.fake.count('PLAY'), 1);
    });

    _t('F11n a link that never rejoins ends the wait: no hang, no PLAY', (t) {
      slowLoad(t, play: false);
      final op = t.run(t.transport.play());
      t.dropLink();
      t.elapse(const Duration(seconds: 30));
      expect(op.done, isTrue);
      expect(t.fake.count('PLAY'), 0);
    });

    _t('F11o setVolume is not held behind a deferred media command', (t) {
      t.fake.replyDelay = const Duration(seconds: 20);
      t.load(entry(1), entry(2), play: false);
      t.run(t.transport.play()); // waits for the reply
      t.run(t.transport.setVolume(0.4));
      expect(t.rig.volume['level'], 0.4, reason: 'no time elapsed');
      expect(t.fake.count('PLAY'), 0);
    });

    _t('F11p queued PLAY, SEEK, PAUSE keep their order behind the gate', (t) {
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.run(t.transport.seek(const Duration(seconds: 30)));
      t.run(t.transport.pause());
      t.elapse(const Duration(seconds: 3));
      final sent = t.fake.types.where(
        (e) => const {'PLAY', 'SEEK', 'PAUSE'}.contains(e),
      );
      expect(sent, ['PLAY', 'SEEK', 'PAUSE']);
    });

    _t('F11q a setNext superseded by a load leaves no trace of its entry', (t) {
      slowLoad(t);
      t.run(t.transport.setNext(entry(3)));
      t.run(t.transport.load(entry(5), null));
      t.elapse(const Duration(seconds: 3));
      expect(t.fake.count('QUEUE_INSERT'), 0);
      // Entry 3 was never inserted, so a receiver item of its content that
      // carries no Navis data is foreign, not "one we sent".
      t.fake.push({
        'type': 'MEDIA_STATUS',
        'requestId': 0,
        'status': [
          {
            'mediaSessionId': t.fake.session + 1,
            'playerState': 'PLAYING',
            'currentTime': 0.0,
            'media': {'contentId': 'http://lan/t3.flac', 'duration': 180.0},
          },
        ],
      });
      t.async.flushMicrotasks();
      expect(t.marks, ['takeover']);
    });

    _t('F11r a session id flip in the window: the PLAY carries the new id', (
      t,
    ) {
      slowLoad(t, play: false);
      t.run(t.transport.play());
      t.elapse(_s);
      final old = t.fake.session;
      t.fake.session = old + 1; // session-per-item receiver
      t.fake.broadcast();
      t.async.flushMicrotasks();
      t.elapse(const Duration(seconds: 3));
      expect(t.fake.count('PLAY'), 1, reason: 'no refusal, no retry');
      expect(t.fake.of('PLAY').single['mediaSessionId'], old + 1);
      expect(t.fake.state, 'PLAYING');
    });
  });

  group('slow receiver load (BE-22)', () {
    _t('a LOAD whose final reply takes 6 s is acked at BUFFERING, never fails '
        'and plays after the reply', (t) {
      t.fake.replyDelay = const Duration(seconds: 6);
      final op = t.load(entry(1), entry(2));
      expect(op.done, isTrue, reason: 'BUFFERING acks before the 6 s reply');
      expect(op.error, isNull);
      t.elapse(const Duration(seconds: 7));
      expect(t.fake.state, 'PLAYING');
      expect(t.marks, isNot(contains('failed')));
    });
  });
}
