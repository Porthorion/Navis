// ignore_for_file: type_annotate_public_apis, the rig is test-local.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/sonos/sonos_renderer_client.dart';
import 'package:navis/src/features/casting/data/sonos/zone_group_state.dart';
import 'package:navis/src/features/casting/data/station_stream_resolver.dart';
import 'package:navis/src/features/casting/data/upnp/didl.dart';
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

import '../upnp/sonos_test_support.dart';
import 'sonos_transcript.dart';

const _c = 'RINCON_AAA01400';
const _m = 'RINCON_BBB01400';
const _d = 'RINCON_DDD01400';
const _e = 'RINCON_EEE01400';
const _s = Duration(seconds: 1);

/// A real [UpnpTransport] (so the real `AdvanceReducer`) over a
/// [SonosRendererClient] whose coordinator speaks through a [SonosTranscript].
class Rig {
  final c = SonosTranscript(_c, room: 'Living');
  final m = SonosTranscript(_m, room: 'Kitchen');
  final d = SonosTranscript(_d, room: 'Den');
  final e = SonosTranscript(_e, room: 'Hall');

  /// The household the topology answers with; null: it cannot be read.
  List<({String coordinator, List<(String, String, String)> members})>?
  household;
  final time = ManualTime();
  final events = <RemoteTransportEvent>[];
  final persisted = <bool>[];
  final presented = <int, List<String>>{};
  var ampersand = false;
  var _seq = 0;
  late final SonosRendererClient client;
  late final UpnpTransport t;

  List<SonosTranscript> get all => [c, m, d, e];

  late final speakers = <String, RendererClient>{};

  var topologyReads = 0;

  Future<SonosTopology> topology() async {
    topologyReads++;
    final h = household;
    if (h == null) throw const SonosTopologyException('not readable');
    return parseZoneGroupState(zgsPayload(h));
  }

  Future<void> start() async {
    for (final x in all) {
      await x.start();
      speakers[x.rincon] = x.client();
    }
    client = SonosRendererClient(
      coordinator: _c,
      speaker: (id) => speakers[id]!,
      topology: topology,
    );
    t = UpnpTransport(
      client: client,
      present: (entry) async {
        if (entry.media.live) {
          final url = Uri.parse('http://lan/radio/${entry.token}/${++_seq}');
          (presented[entry.token] ??= []).add(url.toString());
          return (
            url: url,
            didl: buildBroadcastDidl(title: 'Station', mime: entry.media.mime),
            art: null,
            meta: null,
            served: null,
          );
        }
        final url = Uri.parse(
          ampersand
              ? 'http://lan/t${entry.token}?a=1&b=${++_seq}'
              : 'http://lan/t${entry.token}/${++_seq}',
        );
        (presented[entry.token] ??= []).add(url.toString());
        return (
          url: url,
          didl: 'didl${entry.token}',
          art: null,
          meta: null,
          served: null,
        );
      },
      unregister: (_) {},
      flags: const {'poll_only', 'plain_protocol_info'},
      persistSupportsSetNext: ({required supported}) =>
          persisted.add(supported),
      clock: () => time.now,
      timer: time.timer,
    );
    t.events.listen(events.add);
  }

  Future<void> stop() async {
    unawaited(t.dispose());
    await settle(all);
    for (final x in all) {
      await x.stop();
    }
  }

  String u(int token) => presented[token]!.last;

  RemoteEntry entry(int token, {int seconds = 180, bool live = false}) =>
      RemoteEntry(
        token: token,
        source: AudioSource.uri(Uri.parse('http://origin/$token.mp3')),
        media: RemoteMedia(
          url: Uri.parse('placeholder:$token'),
          mime: 'audio/mpeg',
          duration: live ? null : Duration(seconds: seconds),
          ranged: !live,
          live: live,
        ),
      );

  Future<void> load(int token, {int? next = 2, int seconds = 180}) async {
    c.duration = seconds;
    unawaited(
      t.load(entry(token, seconds: seconds), next == null ? null : entry(next)),
    );
    await settle(all);
  }

  /// One second of speaker time and transport time, [n] times.
  Future<void> tick(int n) async {
    for (var i = 0; i < n; i++) {
      for (final x in all) {
        x.tick();
      }
      await time.advance(_s, all);
    }
  }

  /// Load, first poll (pushes the next), readback.
  Future<void> playing({int? next = 2, int seconds = 180}) async {
    await load(1, next: next, seconds: seconds);
    await tick(3);
  }

  List<T> ev<T extends RemoteTransportEvent>() =>
      events.whereType<T>().toList();

  /// The playing track flipped on the speaker and the transport saw it.
  Future<void> flipped() async {
    c.flip();
    await tick(3);
  }

  Future<void> setNext(int token) async {
    unawaited(t.setNext(entry(token)));
    await settle(all);
  }

  void expectHealthy() {
    expect(persisted, isEmpty, reason: 'SetNext was never disabled');
    expect(t.setNextSupported, isTrue);
    expect(ev<RemoteExternalTakeover>(), isEmpty);
    expect(ev<RemoteFailed>(), isEmpty);
  }
}

typedef _G = ({String coordinator, List<(String, String, String)> members});

/// One group of the household: [coordinator] first, then the members.
_G _grp(String coordinator, List<String> ids) => (
  coordinator: coordinator,
  members: [for (final id in ids) (id, id, '127.0.0.1')],
);

bool _writes(String call) => RegExp(
  '^(SetAVTransportURI|AddURIToQueue|RemoveAllTracksFromQueue|'
  'RemoveTrackRangeFromQueue|Seek|Play|Pause|Stop)',
).hasMatch(call);

Matcher _kind(RendererErrorKind kind) =>
    throwsA(isA<RendererException>().having((e) => e.kind, 'kind', kind));

/// The two behaviours the plan marks inferred, both variants.
final _variants = [
  for (final enforced in [false, true])
    for (final refused in [false, true]) (enforced: enforced, refused: refused),
];

void main() {
  late Rig rig;

  /// The tests of the follow, volume and restore groups talk to members.
  var membersTalk = false;

  setUp(() async {
    membersTalk = false;
    rig = Rig();
    await rig.start();
  });

  tearDown(() async {
    // Only the coordinator is ever spoken to.
    if (!membersTalk) expect(rig.m.requests, 0);
    await rig.stop();
  });

  group('load', () {
    test('a queue of one, Seek TRACK_NR 1, bare wire ids', () async {
      await rig.load(1, next: null);
      expect(rig.c.log, [
        'RemoveAllTracksFromQueue',
        'AddURIToQueue:${rig.u(1)} @1',
        'SetAVTransportURI:x-rincon-queue:$_c#0',
        'Seek:TRACK_NR 1',
        'Play',
      ]);
      expect(rig.c.queue, [rig.u(1)]);
      expect(rig.c.avUri, isNot(contains('uuid:')));
      expect(rig.c.bodies['SetAVTransportURI']!['CurrentURIMetaData'], '');
    });

    test('an old queue is flushed first', () async {
      rig.c.queue.addAll(['x-sonos-spotify:old1', 'x-sonos-spotify:old2']);
      await rig.load(1, next: null);
      expect(rig.c.queue, [rig.u(1)]);
    });

    test('setUri, setNext(empty), play: no queue edit, no fault', () async {
      final client = SonosRendererClient(
        coordinator: _c,
        speaker: (_) => rig.c.client(),
      );
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('', '');
      await client.play();
      expect(rig.c.log, [
        'RemoveAllTracksFromQueue',
        'AddURIToQueue:http://lan/a @1',
        'SetAVTransportURI:x-rincon-queue:$_c#0',
        'Seek:TRACK_NR 1',
        'Play',
      ]);
      expect(rig.c.queue, ['http://lan/a']);
      final media = await client.mediaInfo();
      expect(media.currentUri, 'http://lan/a');
      expect(media.nextUri, '');
    });

    test(
      'an enriched track DIDL reaches EnqueuedURIMetaData verbatim',
      () async {
        final client = SonosRendererClient(
          coordinator: _c,
          speaker: (_) => rig.c.client(),
        );
        final didl = buildTrackDidl(
          id: '1',
          uri: 'http://lan/a',
          title: 'T',
          artist: 'A',
          album: 'B',
          duration: const Duration(minutes: 3),
          artUri: null,
          format: const FormatMatch(mime: 'audio/mpeg', dlnaProfile: 'MP3'),
          ranged: true,
          meta: (
            albumArtist: 'V',
            track: 3,
            disc: null,
            year: 2001,
            genre: 'G',
          ),
        );
        await client.setUri('http://lan/a', didl);
        expect(didl, contains('originalTrackNumber'));
        expect(rig.c.bodies['AddURIToQueue']!['EnqueuedURIMetaData'], didl);
      },
    );

    test('seek is REL_TIME on the coordinator', () async {
      await rig.playing();
      unawaited(rig.t.seek(const Duration(minutes: 1, seconds: 5)));
      await settle(rig.all);
      expect(rig.c.log.last, 'Seek:REL_TIME 0:01:05');
    });
  });

  group('setNext', () {
    for (final amp in [false, true]) {
      test('readback finds the next URL, no NextRefused (amp: $amp)', () async {
        rig.ampersand = amp;
        await rig.playing();
        expect(rig.c.queue, [rig.u(1), rig.u(2)]);
        expect(
          rig.c.calls('AddURIToQueue').last,
          'AddURIToQueue:${rig.u(2)} @2',
        );
        final media = await rig.client.mediaInfo();
        expect(media.currentUri, rig.u(1));
        expect(media.nextUri, rig.u(2));
        rig.expectHealthy();
      });
    }

    test('readback just after a flip reads empty: not a refusal', () async {
      await rig.load(1);
      rig.c.position = 20;
      await rig.tick(1); // the poll pushes the next
      rig.c.flip();
      // The readback (newest timer) runs before the next poll has seen the
      // flip: it reads the new current and an empty next.
      rig.time.newestFirst = true;
      await rig.tick(1);
      expect(rig.persisted, isEmpty);
      rig.time.newestFirst = false;
      await rig.tick(3);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      rig.expectHealthy();
    });

    test('a natural flip is one RemoteAdvanced', () async {
      await rig.playing();
      await rig.tick(10);
      await rig.flipped();
      await rig.tick(5);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.t.advances, 1);
      rig.expectHealthy();
    });

    for (final v in _variants) {
      test(
        'after an advance the queue is exactly [current, next] '
        '(updateId enforced: ${v.enforced}, head trim refused: ${v.refused})',
        () async {
          rig.c
            ..updateIdEnforced = v.enforced
            ..headTrimRefused = v.refused;
          await rig.playing();
          await rig.tick(5);
          await rig.flipped();
          await rig.setNext(3);
          await rig.tick(2);
          if (v.refused) {
            // The speaker keeps what it will not trim; the add still lands
            // behind the playing item.
            expect(rig.c.queue, [rig.u(1), rig.u(2), rig.u(3)]);
            expect(rig.c.track, 2);
          } else {
            expect(rig.c.queue, [rig.u(2), rig.u(3)]);
            expect(rig.c.track, 1);
            expect(
              rig.c.calls('RemoveTrackRangeFromQueue'),
              ['1+1'].map((r) => 'RemoveTrackRangeFromQueue:$r'),
            );
          }
          expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
          rig.expectHealthy();
        },
      );
    }

    test(
      'a speaker that answers 701 every time gets SetNext switched off',
      () async {
        await rig.playing();
        rig.c.faults['RemoveTrackRangeFromQueue'] = List.filled(
          20,
          701,
          growable: true,
        );
        await rig.setNext(3);
        await rig.tick(10);
        expect(rig.c.calls('RemoveTrackRangeFromQueue'), hasLength(3));
        expect(rig.t.setNextSupported, isFalse);
        expect(rig.ev<RemoteFailed>(), isEmpty);
      },
    );

    test('the near-end replaced next removes the stale tail, adds nothing, '
        'and is queued after a seek back', () async {
      await rig.playing(seconds: 30);
      rig.c.position = 26;
      await rig.setNext(3);
      expect(rig.c.queue, [rig.u(1)]);
      expect(rig.c.calls('AddURIToQueue'), hasLength(2));
      await rig.tick(1);
      expect(rig.c.calls('AddURIToQueue'), hasLength(2));
      unawaited(rig.t.seek(const Duration(seconds: 5)));
      await settle(rig.all);
      await rig.tick(3);
      expect(rig.c.queue, [rig.u(1), rig.u(3)]);
      rig.expectHealthy();
    });

    test(
      'the near-end replaced next: the speaker never plays the old one',
      () async {
        await rig.playing(seconds: 30);
        rig.c.position = 26;
        await rig.setNext(3);
        await rig.tick(4); // the end of the only item
        rig.c
          ..state = 'STOPPED'
          ..position = 0;
        await rig.tick(5);
        expect(
          rig.ev<RemoteAdvanced>().map((e) => e.token),
          isNot(contains(2)),
        );
        expect(rig.c.queue, isNot(contains(rig.u(2))));
      },
    );

    test('the same next again edits nothing', () async {
      await rig.playing();
      final before = rig.c.log.length;
      await rig.client.setNext(rig.u(2), 'didl2');
      expect(rig.c.calls('AddURIToQueue'), hasLength(2));
      expect(
        rig.c.log.skip(before).where((c) => c.startsWith('Remove')),
        isEmpty,
      );
      expect(rig.c.queue, [rig.u(1), rig.u(2)]);
    });

    test('a replaced next removes the old tail first', () async {
      await rig.playing();
      await rig.setNext(3);
      await rig.tick(3);
      expect(rig.c.queue, [rig.u(1), rig.u(3)]);
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), [
        'RemoveTrackRangeFromQueue:2+1',
      ]);
      rig.expectHealthy();
    });

    test(
      'pointer moves between the trims: abort, playing item stays',
      () async {
        await rig.playing();
        // The flip, before any poll saw it (a poll would trim the head).
        rig.c
          ..flip()
          ..queue.add('http://lan/stale');
        rig.c.after['RemoveTrackRangeFromQueue'] = () {
          rig.c.after.remove('RemoveTrackRangeFromQueue');
          rig.c.press(next: false);
        };
        await rig.setNext(3);
        // Only the stale tail went; the head and the item that was playing
        // stay, the add never happened, and it was a retry, not a refusal.
        expect(rig.c.queue, [rig.u(1), rig.u(2)]);
        expect(rig.c.calls('RemoveTrackRangeFromQueue'), hasLength(1));
        expect(rig.c.calls('AddURIToQueue'), hasLength(2));
        rig.expectHealthy();
      },
    );

    test(
      'near the end the next is deferred and ends as a manual load',
      () async {
        await rig.load(1, seconds: 6);
        await rig.tick(5);
        expect(rig.c.calls('AddURIToQueue'), hasLength(1));
        expect(rig.c.queue, [rig.u(1)]);
        // The queue ends: Sonos stops at the end of the only item.
        rig.c
          ..state = 'STOPPED'
          ..position = 0;
        await rig.tick(4);
        expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
        expect(rig.c.queue, [rig.u(2)]);
        expect(rig.c.state, 'PLAYING');
        rig.expectHealthy();
      },
    );

    test('repeat-one: two URLs of one song advance twice', () async {
      await rig.playing();
      await rig.flipped();
      await rig.setNext(3);
      await rig.tick(2);
      await rig.flipped();
      await rig.tick(2);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2, 3]);
      rig.expectHealthy();
    });
  });

  group('the speaker moves', () {
    test('Next on the speaker is one advance', () async {
      await rig.playing();
      await rig.tick(4);
      rig.c.press(next: true);
      await rig.tick(4);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      rig.expectHealthy();
    });

    test(
      'Previous after a trim restarts the current track, no takeover',
      () async {
        await rig.playing();
        await rig.flipped();
        await rig.setNext(3);
        await rig.tick(3);
        expect(rig.c.queue, [rig.u(2), rig.u(3)]);
        rig.c.press(next: false);
        await rig.tick(15);
        expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
        rig.expectHealthy();
      },
    );

    test('Previous on the last track after a flip: no takeover', () async {
      await rig.playing();
      await rig.flipped();
      await rig.tick(3);
      expect(rig.c.queue, [rig.u(2)]);
      expect(rig.c.track, 1);
      rig.c.press(next: false);
      await rig.tick(15);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      rig.expectHealthy();
    });

    test('a foreign queue is an external takeover', () async {
      await rig.playing();
      rig.c.foreignQueue('x-sonos-spotify:abc');
      await rig.tick(5);
      expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });
  });

  group('client edge cases', () {
    SonosRendererClient direct() =>
        SonosRendererClient(coordinator: _c, speaker: (id) => rig.c.client());

    test('pointer moves between the two trims: nothing else removed', () async {
      final client = direct();
      rig.c
        ..queue.addAll(['http://lan/a', 'http://lan/b', 'http://lan/c'])
        ..track = 2
        ..state = 'PLAYING';
      rig.c.after['RemoveTrackRangeFromQueue'] = () {
        rig.c.after.remove('RemoveTrackRangeFromQueue');
        rig.c.press(next: false);
      };
      await expectLater(
        client.setNext('http://lan/d', 'didl'),
        throwsA(
          isA<RendererException>().having(
            (e) => e.kind,
            'kind',
            RendererErrorKind.io,
          ),
        ),
      );
      // Only the tail (c) went; the head (a) and the item playing at the
      // time (b) were not touched after the pointer moved.
      expect(rig.c.queue, ['http://lan/a', 'http://lan/b']);
      expect(rig.c.calls('AddURIToQueue'), isEmpty);
    });

    test('a stale UpdateID (701) is a retry (io), not a refusal', () async {
      final client = direct();
      rig.c
        ..queue.addAll(['http://lan/a', 'http://lan/b'])
        ..track = 1
        ..faults['RemoveTrackRangeFromQueue'] = [701];
      await expectLater(
        client.setNext('http://lan/c', 'didl'),
        throwsA(
          isA<RendererException>().having(
            (e) => e.kind,
            'kind',
            RendererErrorKind.io,
          ),
        ),
      );
    });

    test('other faults keep their kind', () async {
      final client = direct();
      rig.c
        ..queue.addAll(['http://lan/a'])
        ..track = 1
        ..faults['AddURIToQueue'] = [402];
      await expectLater(
        client.setNext('http://lan/c', 'didl'),
        throwsA(
          isA<RendererException>().having(
            (e) => e.kind,
            'kind',
            RendererErrorKind.rejected,
          ),
        ),
      );
    });

    test('UpdateIDs chain between two removes (enforced)', () async {
      final client = direct();
      rig.c
        ..updateIdEnforced = true
        ..queue.addAll(['http://lan/a', 'http://lan/b', 'http://lan/stale'])
        ..track = 2
        ..state = 'PLAYING';
      await client.setNext('http://lan/d', 'didl');
      expect(rig.c.queue, ['http://lan/b', 'http://lan/d']);
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), hasLength(2));
    });

    test('a load waits for a poll head trim still in flight', () async {
      final client = direct();
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c
        ..track = 2
        ..holds['RemoveTrackRangeFromQueue'] = const Duration(
          milliseconds: 400,
        );
      await client.positionInfo(); // starts the background head trim
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await client.setUri('http://lan/z', 'didl');
      await client.setNext('http://lan/y', 'didl');
      // A trim that reached the speaker after the load would have removed z.
      await client.setNext('http://lan/w', 'didl');
      expect(rig.c.queue, ['http://lan/z', 'http://lan/w']);
      await settle(rig.all);
    });

    test('a poll never trims a queue someone else loaded', () async {
      final client = direct();
      rig.c
        ..queue.addAll(['http://lan/x1', 'http://lan/x2', 'http://lan/x3'])
        ..track = 3
        ..state = 'PLAYING';
      await client.positionInfo();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(rig.c.queue, ['http://lan/x1', 'http://lan/x2', 'http://lan/x3']);
      await settle(rig.all);
    });

    test('a queue edit waits for a poll head trim still in flight', () async {
      final client = direct();
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c
        ..track = 2
        ..holds['RemoveTrackRangeFromQueue'] = const Duration(
          milliseconds: 300,
        );
      await client.positionInfo(); // starts the background head trim
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await client.setNext('http://lan/c', 'didl');
      // Past the held trim: a late remove would have taken b.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(rig.c.queue, ['http://lan/b', 'http://lan/c']);
      await settle(rig.all);
    });

    test(
      'a next whose add reply timed out is still trimmed after the flip',
      () async {
        final client = SonosRendererClient(
          coordinator: _c,
          speaker: (_) => sonosSpeakerClient(
            rig.c.root,
            timeout: const Duration(milliseconds: 80),
          ),
        );
        rig.c.state = 'PLAYING';
        await client.setUri('http://lan/a', 'didl');
        rig.c.delays['AddURIToQueue'] = const Duration(milliseconds: 300);
        await expectLater(
          client.setNext('http://lan/b', 'didl'),
          throwsA(isA<RendererException>()),
        );
        await client.setNext('http://lan/b', 'didl'); // already queued
        rig.c.flip();
        await client.positionInfo();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(rig.c.queue, ['http://lan/b']);
        await settle(rig.all);
      },
    );

    Future<SonosRendererClient> flippedToLast() async {
      final client = direct();
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c.flip();
      return client;
    }

    Future<void> poll(SonosRendererClient client) async {
      await client.positionInfo();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    test('one stray fault on the poll head trim is retried', () async {
      final client = await flippedToLast();
      rig.c.faults['RemoveTrackRangeFromQueue'] = [701];
      await poll(client);
      await poll(client);
      expect(rig.c.queue, ['http://lan/b']);
    });

    test('two faults in a row on the head trim are a refusal', () async {
      final client = await flippedToLast();
      rig.c.faults['RemoveTrackRangeFromQueue'] = [701, 701];
      for (var i = 0; i < 3; i++) {
        await poll(client);
      }
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), hasLength(2));
      expect(rig.c.queue, ['http://lan/a', 'http://lan/b']);
    });

    test('failed queue reads never count as head trim refusals', () async {
      final client = await flippedToLast();
      rig.c.faults['Browse'] = [501, 501];
      await poll(client);
      await poll(client);
      await poll(client);
      expect(rig.c.queue, ['http://lan/b']);
    });

    test('a setNext head trim success resets the fault count', () async {
      final client = direct();
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c.flip();
      rig.c.faults['RemoveTrackRangeFromQueue'] = [701];
      await poll(client); // one stray fault
      await client.setNext('http://lan/c', 'didl'); // head trim succeeds
      expect(rig.c.queue, ['http://lan/b', 'http://lan/c']);
      rig.c.flip();
      rig.c.faults['RemoveTrackRangeFromQueue'] = [701];
      await poll(client); // a single fault again: not a refusal
      await poll(client);
      expect(rig.c.queue, ['http://lan/c']);
    });

    test('a speaker move during the poll head trim leaves the head', () async {
      final client = await flippedToLast();
      rig.c.after['Browse'] = () {
        rig.c.after.remove('Browse');
        rig.c.press(next: false);
      };
      await poll(client);
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), isEmpty);
      expect(rig.c.queue, ['http://lan/a', 'http://lan/b']);
    });

    test('a timeout during the head trim propagates as timeout', () async {
      final client = SonosRendererClient(
        coordinator: _c,
        speaker: (_) => sonosSpeakerClient(
          rig.c.root,
          timeout: const Duration(milliseconds: 50),
        ),
      );
      rig.c
        ..queue.addAll(['http://lan/a', 'http://lan/b'])
        ..track = 2
        ..state = 'PLAYING'
        ..delays['RemoveTrackRangeFromQueue'] = const Duration(
          milliseconds: 400,
        );
      await expectLater(
        client.setNext('http://lan/d', 'didl'),
        throwsA(
          isA<RendererException>().having(
            (e) => e.kind,
            'kind',
            RendererErrorKind.timeout,
          ),
        ),
      );
      await settle(rig.all);
    });

    test(
      'the pointer moves between the head trim and the add: no add',
      () async {
        final client = direct();
        rig.c
          ..queue.addAll(['http://lan/a', 'http://lan/b'])
          ..track = 2
          ..state = 'PLAYING';
        rig.c.after['RemoveTrackRangeFromQueue'] = () {
          rig.c
            ..queue.add('http://lan/z')
            ..track = 2;
        };
        await expectLater(
          client.setNext('http://lan/d', 'didl'),
          throwsA(
            isA<RendererException>().having(
              (e) => e.kind,
              'kind',
              RendererErrorKind.io,
            ),
          ),
        );
        expect(rig.c.calls('AddURIToQueue'), isEmpty);
      },
    );

    test('near the end: the stale tail goes, nothing is added, io', () async {
      final client = direct();
      rig.c
        ..queue.addAll(['http://lan/a', 'http://lan/b'])
        ..track = 1
        ..duration = 30
        ..position = 26
        ..state = 'PLAYING';
      await expectLater(
        client.setNext('http://lan/c', 'didl'),
        throwsA(
          isA<RendererException>()
              .having((e) => e.kind, 'kind', RendererErrorKind.io)
              .having((e) => e.message, 'message', contains('near end')),
        ),
      );
      expect(rig.c.queue, ['http://lan/a']);
      expect(rig.c.calls('AddURIToQueue'), isEmpty);
    });

    test('a uuid: coordinator id is stripped on the wire', () async {
      final client = SonosRendererClient(
        coordinator: 'uuid:$_c',
        speaker: (_) => rig.c.client(),
      );
      await client.setUri('http://lan/a', 'didl');
      expect(rig.c.avUri, 'x-rincon-queue:$_c#0');
    });

    test('RemoveAll 804 on an empty queue is success', () async {
      await direct().setUri('http://lan/a', 'didl');
      expect(rig.c.queue, ['http://lan/a']);
    });
  });

  group('coordinator follow', () {
    SonosRendererClient clientOn(String coordinator) => SonosRendererClient(
      coordinator: coordinator,
      speaker: (id) => rig.speakers[id]!,
      topology: rig.topology,
    );

    test('x-rincon:RINCON_X: the next read lands on X', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      rig.d.position = 42;
      final reads = rig.c.calls('GetPositionInfo').length;
      final p = await client.positionInfo();
      expect(p.trackUri, 'http://lan/a');
      expect(p.position, const Duration(seconds: 42));
      expect(client.coordinator, _d);
      final media = await client.mediaInfo();
      expect(media.currentUri, 'http://lan/a');
      expect(media.nextUri, 'http://lan/b');
      expect(
        rig.c.calls('GetPositionInfo'),
        hasLength(reads + 1),
        reason: 'only the first read asked the old coordinator',
      );
    });

    test('two follows to the same new coordinator count one change', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      expect(client.coordinatorChanges, 0);
      await Future.wait([client.positionInfo(), client.positionInfo()]);
      expect(client.coordinator, _d);
      expect(client.coordinatorChanges, 1);
    });

    test('a pointer in AVTransportURI only is followed too', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      rig.d.takeOver(rig.c);
      rig.c
        ..pointTo(_d)
        ..hideTrackUri = true;
      final p = await client.positionInfo();
      expect(p.trackUri, 'http://lan/a');
      expect(client.coordinator, _d);
    });

    test('delegate mid-track: continuous position, no takeover, the queue '
        'work follows', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      await rig.playing();
      await rig.tick(5);
      rig.d
        ..updateIdEnforced = true
        ..updateId = 500;
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      final before = rig.c.log.length;
      await rig.tick(3);
      final position = (await rig.client.positionInfo()).position!;
      expect(position.inSeconds, greaterThan(5), reason: 'not restarted');
      expect(rig.client.coordinator, _d);
      rig.d.flip();
      await rig.tick(3);
      // The items passed on D are trimmed: the queue is still ours there.
      expect(rig.d.queue, [rig.u(2)]);
      await rig.setNext(3);
      await rig.tick(2);
      expect(rig.d.queue, [rig.u(2), rig.u(3)]);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.c.log.skip(before).where(_writes), isEmpty);
      rig.expectHealthy();
    });

    test('the coordinator is removed (standalone, empty, STOPPED, no fault): '
        'the queue is found on D, nothing is loaded on C', () async {
      membersTalk = false;
      rig.household = [
        _grp(_c, [_c, _d, _e]),
      ];
      await rig.client.prepare();
      await rig.playing();
      await rig.tick(5);
      rig.d.takeOver(rig.c);
      rig.c.leaveEmpty();
      rig.household = [
        _grp(_c, [_c]),
        _grp(_d, [_d, _e]),
      ];
      final before = rig.c.log.length;
      await rig.tick(4);
      expect(rig.client.coordinator, _d);
      expect(rig.c.log.skip(before).where(_writes), isEmpty);
      rig.d.flip();
      await rig.tick(3);
      expect(rig.ev<RemoteAdvanced>().map((e) => e.token), [2]);
      expect(rig.e.requests, 0, reason: 'only the coordinator is asked');
      rig.expectHealthy();
    });

    test('a foreign playing item is probed on each of the first four reads '
        '(the grace window), then every fifth', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      rig.c
        ..queue.add('x-sonos-spotify:z')
        ..track = 1
        ..state = 'PLAYING';
      for (var i = 0; i < 10; i++) {
        await rig.client.positionInfo();
      }
      expect(rig.topologyReads, 5); // reads 0, 1, 2, 3 and 5
      expect(rig.d.requests, 0, reason: 'the other group had no coordinator');
    });

    test(
      'an old STOPPED blip does not mute a later coordinator move',
      () async {
        rig.household = [
          _grp(_c, [_c, _d]),
        ];
        await rig.playing();
        for (var i = 0; i < 6; i++) {
          rig.c.state = 'STOPPED';
          await rig.tick(1);
          rig.c.state = 'PLAYING';
          await rig.tick(3);
        }
        await rig.tick(15);
        // C leaves its group keeping the queue (stopped); D takes it over.
        rig.d.takeOver(rig.c);
        rig.d.state = 'PLAYING';
        rig.c.state = 'STOPPED';
        rig.household = [
          _grp(_c, [_c]),
          _grp(_d, [_d]),
        ];
        await rig.tick(5);
        expect(rig.client.coordinator, _d);
        expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
        expect(rig.ev<RemoteFailed>(), isEmpty);
      },
    );

    test('a topology read that comes one read late still finds the '
        'coordinator', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      await rig.playing();
      await rig.tick(5);
      rig.d.takeOver(rig.c);
      rig.c.leaveEmpty();
      await rig.tick(1); // the household still says C
      rig.household = [
        _grp(_c, [_c]),
        _grp(_d, [_d]),
      ];
      // The very next reads find D: a probe only on a changed value (then
      // every fifth read) would stay blind for another two seconds or more.
      await rig.tick(1);
      expect(rig.client.coordinator, _d);
      await rig.tick(3);
      expect(rig.client.coordinator, _d);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    for (final (name, command)
        in <(String, Future<void> Function(SonosRendererClient))>[
          ('Seek', (c) => c.seek(const Duration(seconds: 5))),
          ('SetGroupVolume', (c) => c.setVolume(0.5)),
        ]) {
      test('a 701 on $name after the coordinator joined a foreign group '
          'writes nothing there', () async {
        rig.household = [
          _grp(_e, [_e, _c]),
        ];
        rig.e
          ..queue.add('x-sonos-spotify:z')
          ..track = 1
          ..state = 'PLAYING'
          ..avUri = 'x-rincon-queue:$_e#0';
        rig.c
          ..pointTo(_e)
          ..faults['Seek'] = [701]
          ..faults['SnapshotGroupVolume'] = [701];
        final client = clientOn(_c);
        await expectLater(command(client), _kind(RendererErrorKind.transient));
        expect(client.coordinator, _e, reason: 'followed');
        expect(rig.e.log.where(_writes), isEmpty);
        expect(rig.e.calls('SetGroupVolume'), isEmpty);
        expect(rig.e.calls('SnapshotGroupVolume'), isEmpty);
      });
    }

    for (final (name, command)
        in <(String, Future<void> Function(SonosRendererClient))>[
          ('seek', (c) => c.seek(const Duration(seconds: 5))),
          ('play', (c) => c.play()),
          ('pause', (c) => c.pause()),
          ('setVolume', (c) => c.setVolume(0.5)),
        ]) {
      test('a later $name on a coordinator not proven ours is io and sends '
          'nothing there', () async {
        rig.household = [
          _grp(_e, [_e, _c]),
        ];
        rig.e
          ..queue.add('x-sonos-spotify:z')
          ..track = 1
          ..state = 'PLAYING'
          ..avUri = 'x-rincon-queue:$_e#0';
        rig.c
          ..pointTo(_e)
          ..faults['Seek'] = [701];
        final client = clientOn(_c);
        await expectLater(
          client.seek(const Duration(seconds: 5)),
          _kind(RendererErrorKind.transient),
        );
        expect(client.coordinator, _e, reason: 'followed, not proven ours');
        final asked = rig.e.requests; // the move's own read
        await expectLater(command(client), _kind(RendererErrorKind.io));
        expect(rig.e.requests, asked, reason: 'no SOAP to the unverified one');
      });
    }

    test('a position read answered by the old coordinator never proves a '
        'move to a foreign one ours', () async {
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      rig.household = [
        _grp(_e, [_e, _c]),
      ];
      rig.e
        ..queue.add('x-sonos-spotify:z')
        ..track = 1
        ..state = 'PLAYING'
        ..avUri = 'x-rincon-queue:$_e#0';
      rig.c
        ..faults['Play'] = [701]
        // A delay, not a hold: the reply reflects the state before the move.
        ..delays['GetPositionInfo'] = const Duration(milliseconds: 400);
      final read = client.positionInfo();
      await expectLater(client.play(), _kind(RendererErrorKind.transient));
      expect(client.coordinator, _e, reason: 'followed, not proven ours');
      await read;
      await expectLater(client.play(), _kind(RendererErrorKind.io));
      expect(rig.e.calls('Play'), isEmpty);
      await settle(rig.all);
    });

    test('a stop refused on a coordinator not proven ours is not a stop we '
        'asked for', () async {
      rig.household = [
        _grp(_e, [_e, _c]),
      ];
      rig.e
        ..queue.add('x-sonos-spotify:z')
        ..track = 1
        ..state = 'STOPPED'
        ..avUri = 'x-rincon-queue:$_e#0';
      rig.c
        ..pointTo(_e)
        ..faults['Seek'] = [701];
      final client = clientOn(_c);
      await expectLater(
        client.seek(const Duration(seconds: 5)),
        _kind(RendererErrorKind.transient),
      );
      await expectLater(client.stop(), _kind(RendererErrorKind.io));
      final reads = rig.topologyReads;
      await client.transportInfo();
      expect(
        rig.topologyReads,
        greaterThan(reads),
        reason: 'not a stop of ours',
      );
    });

    test('writes resume once a poll proves the new coordinator ours', () async {
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      rig.c.faults['Play'] = [701];
      await expectLater(client.play(), _kind(RendererErrorKind.transient));
      expect(client.coordinator, _d, reason: 'D has nothing of ours yet');
      await expectLater(client.play(), _kind(RendererErrorKind.io));
      expect(rig.d.calls('Play'), isEmpty);
      rig.d.takeOver(rig.c); // the queue arrives on D
      await client.positionInfo(); // the poll proves it ours
      await client.play();
      expect(rig.d.calls('Play'), hasLength(1));
    });

    test('a setNext read answered by the old coordinator never proves a '
        'move to a foreign one ours', () async {
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      rig.household = [
        _grp(_e, [_e, _c]),
      ];
      rig.e
        ..queue.add('x-sonos-spotify:z')
        ..track = 1
        ..state = 'PLAYING'
        ..avUri = 'x-rincon-queue:$_e#0';
      rig.c
        ..faults['Play'] = [701]
        // A delay, not a hold: the reply reflects the state before the move.
        ..delays['GetPositionInfo'] = const Duration(milliseconds: 400);
      final edit = expectLater(
        client.setNext('http://lan/b', 'didl'),
        _kind(RendererErrorKind.io),
      );
      await expectLater(client.play(), _kind(RendererErrorKind.transient));
      expect(client.coordinator, _e, reason: 'followed, not proven ours');
      await edit;
      await expectLater(client.play(), _kind(RendererErrorKind.io));
      expect(rig.e.calls('Play'), isEmpty);
      await settle(rig.all);
    });

    test('a timeout is never retried on another coordinator', () async {
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      final client = SonosRendererClient(
        coordinator: _c,
        speaker: (id) => id == _c
            ? sonosSpeakerClient(
                rig.c.root,
                timeout: const Duration(milliseconds: 50),
              )
            : rig.speakers[id]!,
        topology: rig.topology,
      );
      rig.c.delays['Seek'] = const Duration(milliseconds: 400);
      await expectLater(
        client.seek(const Duration(seconds: 5)),
        _kind(RendererErrorKind.timeout),
      );
      expect(rig.topologyReads, 0);
      expect(rig.d.requests, 0);
      expect(client.coordinator, _c);
      await settle(rig.all);
    });

    test('a move waits for the head trim in flight', () async {
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c
        ..flip()
        ..delays['RemoveTrackRangeFromQueue'] = const Duration(
          milliseconds: 400,
        );
      await client.positionInfo(); // starts the trim
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), hasLength(1));
      rig.d.takeOver(rig.c);
      rig.c.faults['Play'] = [701];
      await client.play();
      expect(client.coordinator, _d);
      expect(rig.c.idle, isTrue, reason: 'the move waited for the trim');
    });

    test(
      'a verified move keeps only what the new queue holds as ours',
      () async {
        rig.household = [
          _grp(_d, [_d, _c]),
        ];
        final client = rig.client;
        rig.c.state = 'PLAYING';
        await client.setUri('http://lan/a', 'didl');
        await client.setNext('http://lan/b', 'didl');
        rig.d.takeOver(rig.c);
        rig.d.queue.removeLast(); // b is not in D's queue
        rig.c.pointTo(_d);
        await client.positionInfo();
        expect(client.coordinator, _d);
        rig.d.foreignQueue('http://lan/b'); // a foreign queue that reuses b
        final reads = rig.topologyReads;
        await client.positionInfo();
        expect(rig.topologyReads, reads + 1, reason: 'b is no longer ours');
      },
    );

    test('a setNext that outlives a move reports io and touches nothing '
        'there', () async {
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      rig.c.holds['AddURIToQueue'] = const Duration(milliseconds: 400);
      final edit = expectLater(
        client.setNext('http://lan/b', 'didl'),
        _kind(RendererErrorKind.io),
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      await client.positionInfo(); // follows the pointer mid-edit
      expect(client.coordinator, _d);
      await edit;
      expect(rig.d.log.where(_writes), isEmpty);
      expect(rig.d.queue, ['http://lan/a']);
    });

    /// A setNext in flight at a move to D: the move is made by a poll that
    /// follows C's pointer, [delay] after the edit started.
    Future<void> moveToD(SonosRendererClient client) async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      await client.positionInfo();
      expect(client.coordinator, _d);
    }

    test('a move while the first position read is out: no edit at all '
        '(the check opening still())', () async {
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c.delays['GetPositionInfo'] = const Duration(milliseconds: 400);
      final edit = expectLater(
        client.setNext('http://lan/c', 'didl'),
        _kind(RendererErrorKind.io),
      );
      await moveToD(client);
      await edit;
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), isEmpty);
      expect(rig.c.calls('AddURIToQueue'), hasLength(2)); // a, b: not c
      expect(rig.d.log.where(_writes), isEmpty);
    });

    test('a move while a later position read is out: the next edit is '
        'never sent (the check after _where in still())', () async {
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c.flip(); // playing b: the head trim goes, then c is added
      // The first edit's reply arms a slow read for the one that follows it.
      rig.c.after['RemoveTrackRangeFromQueue'] = () =>
          rig.c.delays['GetPositionInfo'] = const Duration(milliseconds: 400);
      final edit = expectLater(
        client.setNext('http://lan/c', 'didl'),
        _kind(RendererErrorKind.io),
      );
      await moveToD(client);
      await edit;
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), hasLength(1));
      expect(rig.c.calls('AddURIToQueue'), hasLength(2), reason: 'not c');
      expect(rig.d.log.where(_writes), isEmpty);
    });

    test('a removal whose reply comes after a move is io, never success '
        '(the generation check in _remove)', () async {
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c.holds['RemoveTrackRangeFromQueue'] = const Duration(
        milliseconds: 400,
      );
      final edit = expectLater(
        client.setNext('', ''),
        _kind(RendererErrorKind.io),
      );
      await moveToD(client);
      await edit;
      expect(rig.d.log.where(_writes), isEmpty);
    });

    test(
      'a speaker that cannot be built is an io error, not a crash',
      () async {
        final client = SonosRendererClient(
          coordinator: _c,
          speaker: (_) => throw StateError('unknown speaker'),
        );
        await expectLater(client.positionInfo(), _kind(RendererErrorKind.io));
      },
    );

    test('a stop of ours is not a coordinator that left', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
        _grp(_e, [_e]),
      ];
      await rig.playing();
      await rig.client.prepare();
      final reads = rig.c.requests;
      final topologyReads = rig.topologyReads;
      await rig.client.stop();
      for (var i = 0; i < 4; i++) {
        await rig.client.transportInfo();
      }
      expect(rig.client.coordinator, _c);
      expect(rig.d.requests + rig.e.requests, 0);
      expect(rig.c.requests, greaterThan(reads));
      expect(
        rig.topologyReads,
        topologyReads,
        reason: 'a STOPPED we asked for',
      );
    });

    test('the coordinator joins another group: takeover, nothing written to '
        'the other group', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      await rig.playing();
      await rig.tick(3);
      rig.e.queue.add('x-sonos-spotify:z');
      rig.e
        ..track = 1
        ..state = 'PLAYING'
        ..avUri = 'x-rincon-queue:$_e#0';
      rig.c.pointTo(_e);
      rig.household = [
        _grp(_e, [_e, _c]),
        _grp(_d, [_d]),
      ];
      await rig.tick(5);
      expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.e.log.where(_writes), isEmpty);
      expect(rig.e.queue, ['x-sonos-spotify:z']);
      expect(rig.client.coordinator, _c);
    });

    test('a member answering 701 gets one retry on the coordinator that has '
        'our queue', () async {
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      rig.d.takeOver(rig.c);
      rig.c.faults['Play'] = [701];
      await client.play();
      expect(rig.c.calls('Play'), hasLength(1));
      expect(rig.d.calls('Play'), hasLength(1));
      expect(client.coordinator, _d);
    });

    test(
      'the coordinator answering 701 is not retried by the client',
      () async {
        membersTalk = true;
        rig.household = [
          _grp(_c, [_c, _m]),
        ];
        final client = clientOn(_c);
        rig.c.faults['Seek'] = [701];
        await expectLater(
          client.seek(const Duration(seconds: 5)),
          _kind(RendererErrorKind.transient),
        );
        expect(rig.c.calls('Seek'), hasLength(1));
        expect(rig.m.requests, 0);
      },
    );

    test('a moved client edits no queue it cannot prove ours', () async {
      membersTalk = true;
      rig.household = [
        _grp(_c, [_c, _m]),
      ];
      rig.c
        ..queue.add('x-sonos-spotify:abc')
        ..track = 1
        ..state = 'PLAYING';
      final client = clientOn(_m);
      rig.m.faults['Play'] = [701];
      await expectLater(client.play(), _kind(RendererErrorKind.transient));
      expect(client.coordinator, _c, reason: 'followed, not written to');
      await expectLater(
        client.setNext('http://lan/n', 'didl'),
        _kind(RendererErrorKind.io),
      );
      expect(rig.c.queue, ['x-sonos-spotify:abc']);
      expect(rig.c.log.where(_writes), isEmpty);
    });

    test('a head trim in flight at a move never reaches the old '
        'coordinator', () async {
      membersTalk = false;
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c
        ..flip()
        ..delays['Browse'] = const Duration(milliseconds: 300);
      await client.positionInfo(); // starts the trim; its Browse is slow
      rig.d.takeOver(rig.c);
      rig.c.faults['Play'] = [701]; // the member answer: refresh, move to D
      await client.play();
      expect(client.coordinator, _d);
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), isEmpty);
      expect(rig.c.queue, ['http://lan/a', 'http://lan/b']);
      await settle(rig.all);
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), isEmpty);
    });

    test('a move forgets what the old speaker refused', () async {
      final client = rig.client;
      rig.c
        ..state = 'PLAYING'
        ..headTrimRefused = true;
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c.flip();
      for (var i = 0; i < 3; i++) {
        await client.positionInfo();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), hasLength(2));
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      await client.positionInfo();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(client.coordinator, _d);
      expect(rig.d.queue, ['http://lan/b'], reason: 'refusal was the old one');
    });

    test('restore: no trim is sent after it, and none starts', () async {
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c
        ..flip()
        ..delays['Browse'] = const Duration(milliseconds: 300);
      await client.positionInfo();
      await client.restore();
      await client.positionInfo();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), isEmpty);
      await settle(rig.all);
    });
  });

  group('radio', () {
    test('a station: mp3radio URI, broadcast DIDL, no queue, mapped back, '
        'no takeover', () async {
      unawaited(rig.t.load(rig.entry(1, live: true), null));
      await settle(rig.all);
      const radio = 'x-rincon-mp3radio://lan/radio/1/1';
      expect(rig.c.avUri, radio);
      final meta = rig.c.bodies['SetAVTransportURI']!['CurrentURIMetaData']!;
      expect(meta, contains('id="R:0/0/0" parentID="R:0/0"'));
      expect(meta, contains('object.item.audioItem.audioBroadcast'));
      expect(meta, contains('<dc:title>Station</dc:title>'));
      await rig.tick(8);
      final p = await rig.client.positionInfo();
      expect(p.trackUri, 'http://lan/radio/1/1');
      final media = await rig.client.mediaInfo();
      expect(media.currentUri, 'http://lan/radio/1/1');
      expect(media.nextUri, '');
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.c.log.where(_writes), ['SetAVTransportURI:$radio', 'Play']);
      expect(rig.c.calls('Browse'), isEmpty);
    });

    test('a station after a queue: no trim, no queue call', () async {
      final client = rig.client;
      rig.c.state = 'PLAYING';
      await client.setUri('http://lan/a', 'didl');
      await client.setNext('http://lan/b', 'didl');
      rig.c.flip();
      await client.setUri(
        'http://lan/radio/9',
        buildBroadcastDidl(title: 'S', mime: 'audio/aac'),
      );
      final before = rig.c.log.length;
      await client.positionInfo();
      await client.positionInfo();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        rig.c.log.skip(before).where((c) => c.startsWith('Remove')),
        isEmpty,
      );
      expect(rig.c.queue, [
        'http://lan/a',
        'http://lan/b',
      ], reason: 'untouched');
    });

    test('a station with a next: no queue edit, SetNext off for the session '
        'only', () async {
      unawaited(rig.t.load(rig.entry(1, live: true), rig.entry(2)));
      await settle(rig.all);
      await rig.tick(6);
      for (final call in [
        'Browse',
        'AddURIToQueue',
        'RemoveTrackRangeFromQueue',
      ]) {
        expect(rig.c.calls(call), isEmpty, reason: call);
      }
      expect(rig.persisted, isEmpty);
      expect(rig.ev<RemoteFailed>(), isEmpty);
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    test(
      'on a station setNext is rejected and clearing it is a no-op',
      () async {
        final client = rig.client;
        await client.setUri(
          'http://lan/radio/9',
          buildBroadcastDidl(title: 'S', mime: 'audio/aac'),
        );
        final before = rig.c.log.length;
        await client.setNext('', '');
        await expectLater(
          client.setNext('http://lan/n', 'didl'),
          _kind(RendererErrorKind.rejected),
        );
        expect(rig.c.log.length, before);
      },
    );

    test('a relay that is not http is a rejected load', () async {
      await expectLater(
        rig.client.setUri(
          'https://lan/radio/9',
          buildBroadcastDidl(title: 'S', mime: 'audio/mpeg'),
        ),
        _kind(RendererErrorKind.rejected),
      );
      expect(rig.c.requests, 0);
    });

    test('only an http relay becomes an mp3radio URI', () {
      expect(
        sonosRadioUri('http://h:80/p?x=1&y=2'),
        'x-rincon-mp3radio://h:80/p?x=1&y=2',
      );
      expect(
        () => sonosRadioUri('https://h/p'),
        throwsA(isA<StationNotCastable>()),
      );
    });

    test('a FLAC or Opus station is refused', () {
      for (final mime in ['audio/flac', 'audio/ogg', 'audio/opus']) {
        expect(
          () => buildBroadcastDidl(title: 't', mime: mime),
          throwsA(isA<StationNotCastable>()),
        );
      }
    });
  });

  group('volume', () {
    test(
      'group volume: a snapshot first; volume() is GetGroupVolume',
      () async {
        rig.c.groupVolume = 37;
        expect(await rig.client.volume(), 0.37);
        await rig.client.setVolume(0.42);
        expect(rig.c.log, [
          'GetOutputFixed',
          'GetGroupVolume',
          'SnapshotGroupVolume',
          'SetGroupVolume:42',
        ]);
        expect(rig.c.groupVolume, 42);
        expect(rig.c.calls('GetVolume'), isEmpty);
      },
    );

    test('a drag snapshots once; idle or a room set snapshots again', () async {
      var now = DateTime(2026);
      final client = SonosRendererClient(
        coordinator: _c,
        speaker: (_) => rig.c.client(),
        now: () => now,
      );
      for (final v in [0.5, 0.3, 0.1, 0.0, 0.1, 0.3, 0.5, 0.3, 0.1, 0.0]) {
        await client.setVolume(v);
        now = now.add(const Duration(milliseconds: 200));
      }
      expect(rig.c.calls('SnapshotGroupVolume'), hasLength(1));
      expect(rig.c.calls('SetGroupVolume'), hasLength(10));
      now = now.add(const Duration(seconds: 4));
      await client.setVolume(0.2);
      expect(rig.c.calls('SnapshotGroupVolume'), hasLength(2));
      // A room moved on its own: the proportions changed, snapshot again.
      await client.setVolume(0.3);
      expect(rig.c.calls('SnapshotGroupVolume'), hasLength(2));
      await client.setRoomVolume(_c, 0.5);
      await client.setVolume(0.4);
      expect(rig.c.calls('SnapshotGroupVolume'), hasLength(3));
    });

    test('a room set during a group set keeps the snapshot due', () async {
      final client = SonosRendererClient(
        coordinator: _c,
        speaker: (_) => rig.c.client(),
        now: () => DateTime(2026),
      );
      rig.c.holds['SetGroupVolume'] = const Duration(milliseconds: 300);
      final group = client.setVolume(0.5);
      while (!rig.c.log.contains('SnapshotGroupVolume')) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await client.setRoomVolume(_c, 0.5);
      await group;
      await client.setVolume(0.4);
      expect(rig.c.calls('SnapshotGroupVolume'), hasLength(2));
    });

    test('a failed group set does not start the snapshot clock', () async {
      final client = SonosRendererClient(
        coordinator: _c,
        speaker: (_) => rig.c.client(),
        now: () => DateTime(2026),
      );
      rig.c.faults['SetGroupVolume'] = [701];
      await expectLater(client.setVolume(0.5), throwsA(anything));
      await client.setVolume(0.5);
      expect(rig.c.calls('SnapshotGroupVolume'), hasLength(2));
    });

    test('a fixed output has no volume (asked once)', () async {
      rig.c.outputFixed = true;
      await expectLater(
        rig.client.volume(),
        _kind(RendererErrorKind.notImplemented),
      );
      await expectLater(
        rig.client.setVolume(0.5),
        _kind(RendererErrorKind.notImplemented),
      );
      expect(rig.c.log, ['GetOutputFixed']);
    });

    test(
      'a room volume is the member RenderingControl, not the group',
      () async {
        membersTalk = true;
        rig.m.volume = 20;
        expect(await rig.client.roomVolume('uuid:$_m'), 0.2);
        await rig.client.setRoomVolume(_m, 0.5);
        expect(rig.m.volume, 50);
        expect(rig.c.requests, 0);
        expect(rig.m.calls('SetGroupVolume'), isEmpty);
      },
    );
  });

  group('speaker state', () {
    test(
      'play mode and crossfade are set normal/off and written back',
      () async {
        rig.c
          ..playMode = 'REPEAT_ALL'
          ..crossfade = true;
        await rig.client.prepare();
        expect(rig.c.playMode, 'NORMAL');
        expect(rig.c.crossfade, isFalse);
        await rig.client.restore();
        expect(rig.c.playMode, 'REPEAT_ALL');
        expect(rig.c.crossfade, isTrue);
      },
    );

    test('prepare twice keeps the first snapshot', () async {
      rig.c
        ..playMode = 'REPEAT_ALL'
        ..crossfade = true;
      await rig.client.prepare();
      await rig.client.prepare();
      await rig.client.restore();
      expect(rig.c.playMode, 'REPEAT_ALL');
      expect(rig.c.crossfade, isTrue);
    });

    test('a coordinator that took over is normalised and each speaker gets '
        'its own values back', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      rig.c
        ..playMode = 'REPEAT_ALL'
        ..crossfade = true;
      rig.d
        ..playMode = 'SHUFFLE'
        ..crossfade = true;
      final client = rig.client;
      await client.prepare();
      await client.setUri('http://lan/a', 'didl');
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      await client.positionInfo();
      expect(client.coordinator, _d);
      expect(rig.d.playMode, 'NORMAL');
      expect(rig.d.crossfade, isFalse);
      await client.restore();
      expect(rig.d.playMode, 'SHUFFLE');
      expect(rig.d.crossfade, isTrue);
      expect(rig.c.playMode, 'REPEAT_ALL');
      expect(rig.c.crossfade, isTrue);
    });

    test(
      'a handover normalise that a restore overtook writes nothing',
      () async {
        rig.household = [
          _grp(_c, [_c, _d]),
        ];
        rig.d
          ..playMode = 'NORMAL'
          ..crossfade = true;
        final client = rig.client;
        await client.prepare();
        await client.setUri('http://lan/a', 'didl');
        rig.d.takeOver(rig.c);
        rig.c.pointTo(_d);
        rig.household = [
          _grp(_d, [_d, _c]),
        ];
        rig.d.holds['GetCrossfadeMode'] = const Duration(milliseconds: 300);
        final moving = client.positionInfo();
        while (!rig.d.log.contains('GetCrossfadeMode')) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await client.restore();
        await moving;
        await settle(rig.all);
        expect(rig.d.calls('SetCrossfadeMode'), isEmpty);
        expect(rig.d.crossfade, isTrue);
      },
    );

    test('a handover write that a restore overtook is given back', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      rig.d
        ..playMode = 'NORMAL'
        ..crossfade = true;
      final client = rig.client;
      await client.prepare();
      await client.setUri('http://lan/a', 'didl');
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      rig.d.holds['SetCrossfadeMode'] = const Duration(milliseconds: 300);
      final moving = client.positionInfo();
      while (!rig.d.log.contains('SetCrossfadeMode:0')) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await client.restore();
      await moving;
      await settle(rig.all);
      expect(rig.d.crossfade, isTrue);
    });

    test('a restore waits for the handover write, so the next client sees '
        'the speaker as it was', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      rig.d
        ..playMode = 'NORMAL'
        ..crossfade = true;
      final client = rig.client;
      await client.prepare();
      await client.setUri('http://lan/a', 'didl');
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      rig.d.holds['SetCrossfadeMode'] = const Duration(milliseconds: 300);
      final moving = client.positionInfo();
      while (!rig.d.log.contains('SetCrossfadeMode:0')) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await client.restore();
      // Nothing of the old client reaches the speaker after its restore.
      final writes = rig.d.calls('SetCrossfadeMode').length;
      expect(rig.d.crossfade, isTrue);
      final next = SonosRendererClient(
        coordinator: _d,
        speaker: (id) => rig.speakers[id]!,
        topology: rig.topology,
      );
      await next.prepare();
      expect(rig.d.crossfade, isFalse, reason: 'normalised for the new client');
      await next.restore();
      expect(rig.d.crossfade, isTrue);
      expect(rig.d.calls('SetCrossfadeMode'), hasLength(writes + 2));
      await moving;
      await settle(rig.all);
      expect(rig.d.crossfade, isTrue);
      expect(rig.d.calls('SetCrossfadeMode'), hasLength(writes + 2));
    });

    test('nothing changed, nothing written back', () async {
      await rig.client.prepare();
      await rig.client.restore();
      expect(rig.c.log, ['GetTransportSettings', 'GetCrossfadeMode']);
    });

    test(
      'a value that could not be read is neither set nor restored',
      () async {
        rig.c
          ..playMode = 'SHUFFLE'
          ..crossfade = true
          ..faults['GetCrossfadeMode'] = [501];
        await rig.client.prepare();
        await rig.client.restore();
        expect(rig.c.crossfade, isTrue);
        expect(rig.c.playMode, 'SHUFFLE');
        expect(rig.c.calls('SetCrossfadeMode'), isEmpty);
      },
    );

    test(
      'a member refusing SetPlayMode (712) is retried on the coordinator',
      () async {
        membersTalk = true;
        rig.household = [
          _grp(_c, [_c, _m]),
        ];
        final client = SonosRendererClient(
          coordinator: _m,
          speaker: (id) => rig.speakers[id]!,
          topology: rig.topology,
        );
        rig.m
          ..playMode = 'REPEAT_ONE'
          ..faults['SetPlayMode'] = [712];
        rig.c.playMode = 'SHUFFLE';
        await client.prepare();
        expect(rig.c.playMode, 'NORMAL');
        expect(rig.m.calls('SetPlayMode'), hasLength(1));
        expect(rig.c.calls('SetPlayMode'), hasLength(1));
        await client.restore();
        expect(rig.c.playMode, 'SHUFFLE', reason: "its own, not the member's");
        expect(rig.m.playMode, 'REPEAT_ONE');
      },
    );

    test('restore is capped at one second', () async {
      rig.c.playMode = 'REPEAT_ALL';
      await rig.client.prepare();
      rig.c.delays['SetPlayMode'] = const Duration(milliseconds: 1500);
      final clock = Stopwatch()..start();
      await rig.client.restore();
      expect(clock.elapsedMilliseconds, lessThan(1400));
      await settle(rig.all);
    });
  });

  group('S1 and S2', () {
    SonosMember member({required bool s1}) => SonosMember(
      uuid: 'RINCON_X',
      name: 'x',
      location: null,
      invisible: false,
      s1: s1,
    );
    SonosMember invisibleMember({required bool s1}) => SonosMember(
      uuid: 'RINCON_Y',
      name: 'y',
      location: null,
      invisible: true,
      s1: s1,
    );
    SonosGroup of(List<SonosMember> ms) =>
        SonosGroup(id: 'g', coordinatorUuid: 'RINCON_X', members: ms);

    test('a join across generations is refused before any call', () {
      expect(
        () => requireSameSonosGeneration(
          member(s1: true),
          of([member(s1: false)]),
        ),
        _kind(RendererErrorKind.rejected),
      );
      expect(
        () => requireSameSonosGeneration(
          member(s1: false),
          of([member(s1: true), member(s1: true)]),
        ),
        _kind(RendererErrorKind.rejected),
      );
      requireSameSonosGeneration(member(s1: true), of([member(s1: true)]));
      requireSameSonosGeneration(
        member(s1: false),
        of([member(s1: false), invisibleMember(s1: true)]),
      );
      requireSameSonosGeneration(member(s1: false), of([member(s1: false)]));
      expect(rig.all.fold<int>(0, (a, t) => a + t.requests), 0);
    });
  });

  group('hand over', () {
    const delegate = 'DelegateGroupCoordinationTo';
    SonosRendererClient clientOn(String coordinator, {Duration? cap}) =>
        SonosRendererClient(
          coordinator: coordinator,
          speaker: (id) => rig.speakers[id]!,
          topology: rig.topology,
          handOverCap: cap ?? const Duration(seconds: 4),
        );

    /// The speaker moves the queue to D when the delegate lands.
    void delegatesToD() => rig.c.after[delegate] = () {
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      rig.household = [
        _grp(_d, [_d]),
        _grp(_c, [_c]),
      ];
    };

    setUp(() => membersTalk = true);

    test('during a held setUri it waits, then follows the queue', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      rig.c.holds['AddURIToQueue'] = const Duration(milliseconds: 300);
      delegatesToD();
      final client = clientOn(_c);
      final load = client.setUri('http://lan/a', 'didl');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final handed = client.handOver(_d);
      await load;
      await handed;
      final log = rig.c.log;
      expect(log.indexOf('$delegate:$_d 0'), greaterThan(log.indexOf('Seek')));
      expect(rig.c.bodies[delegate], containsPair('NewCoordinator', _d));
      expect(rig.c.bodies[delegate], containsPair('RejoinGroup', '0'));
      expect(client.coordinator, _d);
    });

    test(
      'a fault is refreshed and rethrown, never retried elsewhere',
      () async {
        rig.household = [
          _grp(_c, [_c, _d]),
        ];
        final client = clientOn(_c);
        await client.setUri('http://lan/a', 'didl');
        rig.c.faults[delegate] = [800];
        final reads = rig.topologyReads;
        await expectLater(
          client.handOver(_d),
          _kind(RendererErrorKind.rejected),
        );
        expect(rig.topologyReads, reads + 1);
        expect(rig.c.calls(delegate), hasLength(1));
        expect(rig.d.calls(delegate), isEmpty);
        expect(client.coordinator, _c);
      },
    );

    test('a refresh that throws an Error keeps the delegate fault', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      final client = SonosRendererClient(
        coordinator: _c,
        speaker: (id) => rig.speakers[id]!,
        topology: () async => throw StateError('topology bug'),
      );
      await client.setUri('http://lan/a', 'didl');
      rig.c.faults[delegate] = [800];
      await expectLater(client.handOver(_d), _kind(RendererErrorKind.rejected));
    });

    test('after restore: rejected, nothing sent', () async {
      final client = clientOn(_c);
      await client.restore();
      final asked = rig.all.fold<int>(0, (a, t) => a + t.requests);
      await expectLater(client.handOver(_d), _kind(RendererErrorKind.rejected));
      expect(rig.all.fold<int>(0, (a, t) => a + t.requests), asked);
    });

    test('queued behind a held setUri, a restore cancels it', () async {
      rig.c.holds['AddURIToQueue'] = const Duration(milliseconds: 300);
      final client = clientOn(_c);
      final load = client.setUri('http://lan/a', 'didl');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final handed = client.handOver(_d);
      final refused = expectLater(handed, _kind(RendererErrorKind.rejected));
      await client.restore();
      await load;
      await refused;
      expect(rig.c.calls(delegate), isEmpty);
    });

    test(
      'a command while the delegate is held lands where the queue went',
      () async {
        rig.household = [
          _grp(_c, [_c, _d]),
        ];
        final client = clientOn(_c);
        await client.setUri('http://lan/a', 'didl');
        rig.c.delays[delegate] = const Duration(milliseconds: 300);
        delegatesToD();
        final handed = client.handOver(_d);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await client.pause();
        await handed;
        expect(rig.d.calls('Pause'), hasLength(1));
        expect(rig.c.calls('Pause'), isEmpty);
      },
    );

    test(
      'a load while the delegate is held ends on the new coordinator',
      () async {
        rig.household = [
          _grp(_c, [_c, _d]),
        ];
        final client = clientOn(_c);
        await client.setUri('http://lan/a', 'didl');
        rig.c.delays[delegate] = const Duration(milliseconds: 300);
        delegatesToD();
        final handed = client.handOver(_d);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await client.setUri('http://lan/b', 'didl');
        await handed;
        expect(rig.c.calls('AddURIToQueue'), hasLength(1));
        expect(rig.d.calls('AddURIToQueue').single, contains('http://lan/b'));
      },
    );

    test('a delegate held past the cap frees the chain; its late follow '
        'commits nothing under a load that started meanwhile', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      final client = clientOn(_c, cap: const Duration(milliseconds: 200));
      await client.setUri('http://lan/a', 'didl');
      rig.c.delays[delegate] = const Duration(milliseconds: 600);
      // The late topology says D coordinates the group (C still in it).
      rig.c.after[delegate] = () => rig.household = [
        _grp(_d, [_d, _c]),
      ];
      await expectLater(client.handOver(_d), _kind(RendererErrorKind.timeout));
      // The chain is free: a load runs while the late reply is still out,
      // and its queue add outlasts the reply.
      rig.c.holds['AddURIToQueue'] = const Duration(milliseconds: 700);
      await client.setUri('http://lan/b', 'didl');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(client.coordinator, _c);
      expect(client.unverified, isFalse);
      expect(
        rig.c.calls('SetAVTransportURI'),
        isNot(contains('SetAVTransportURI:x-rincon-queue:$_d#0')),
      );
      expect(
        rig.c.calls('SetAVTransportURI'),
        contains('SetAVTransportURI:x-rincon-queue:$_c#0'),
      );
    });

    test('a hand-over abandoned while its follow reads the new coordinator '
        'commits nothing', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      final client = clientOn(_c, cap: const Duration(milliseconds: 200));
      await client.setUri('http://lan/a', 'didl');
      rig.d.delays['GetPositionInfo'] = const Duration(milliseconds: 600);
      // D coordinates the group C stays in: the follow is `_moveTo(D)`.
      rig.c.after[delegate] = () {
        rig.d.takeOver(rig.c);
        rig.c.pointTo(_d);
        rig.household = [
          _grp(_d, [_d, _c]),
        ];
      };
      await expectLater(client.handOver(_d), _kind(RendererErrorKind.timeout));
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(client.coordinator, _c);
    });

    test('a queue edit asked while the delegate is held lands after the '
        'hand-over, at the new coordinator only', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      final client = clientOn(_c);
      await client.setUri('http://lan/a', 'didl');
      final added = rig.c.calls('AddURIToQueue').length;
      final removed = rig.c.calls('RemoveTrackRangeFromQueue').length;
      rig.c.delays[delegate] = const Duration(milliseconds: 300);
      delegatesToD();
      final handed = client.handOver(_d);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await client.setNext('http://lan/n', 'didl');
      await handed;
      expect(rig.c.calls('AddURIToQueue'), hasLength(added));
      expect(rig.c.calls('RemoveTrackRangeFromQueue'), hasLength(removed));
      expect(rig.d.calls('AddURIToQueue').single, contains('http://lan/n'));
    });

    test('a topology one read late still follows the queue', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      final client = clientOn(_c);
      await client.setUri('http://lan/a', 'didl');
      // The queue moved; the topology still says C coordinates.
      rig.c.after[delegate] = () {
        rig.d.takeOver(rig.c);
        rig.c.pointTo(_d);
      };
      await client.handOver(_d);
      expect(client.coordinator, _d);
      expect(client.unverified, isFalse);
    });

    test('where the queue stays, the client stays', () async {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
      final client = clientOn(_c);
      await client.setUri('http://lan/a', 'didl');
      rig.c.after[delegate] = () => rig.household = [
        _grp(_c, [_c]),
        _grp(_d, [_d]),
      ];
      await client.handOver(_d);
      expect(client.coordinator, _c);
      await client.pause();
      expect(rig.c.calls('Pause'), hasLength(1));
    });

    test('a coordinator not proven ours is refused, nothing sent', () async {
      rig.household = [
        _grp(_e, [_e, _c]),
      ];
      rig.e
        ..queue.add('x-sonos-spotify:z')
        ..track = 1
        ..state = 'PLAYING'
        ..avUri = 'x-rincon-queue:$_e#0';
      rig.c
        ..pointTo(_e)
        ..faults['Seek'] = [701];
      final client = clientOn(_c);
      await expectLater(
        client.seek(const Duration(seconds: 5)),
        _kind(RendererErrorKind.transient),
      );
      expect(client.unverified, isTrue);
      final asked = rig.all.fold<int>(0, (a, t) => a + t.requests);
      await expectLater(client.handOver(_d), _kind(RendererErrorKind.rejected));
      expect(rig.all.fold<int>(0, (a, t) => a + t.requests), asked);
    });
  });

  group('S7b: a member is never the poll state', () {
    const delegate = 'DelegateGroupCoordinationTo';
    const foreign = 'x-sonos-spotify:z';

    setUp(() {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
    });

    /// An external Delegate{D, rejoin} under "stays": C is a member pointing
    /// at D (always PLAYING, refuses queue edits), D keeps its own empty queue.
    void staysOnD({String track = '1', String dState = 'STOPPED'}) {
      rig.c
        ..memberTrack = track
        ..pointTo(_d)
        ..faults['AddURIToQueue'] = [701, 701, 701, 701];
      rig.d
        ..leaveEmpty()
        ..state = dState;
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
    }

    /// The queue moved to D (a Delegate that "follows").
    void followsToD({String track = '1'}) {
      rig.c.memberTrack = track;
      rig.d.takeOver(rig.c);
      rig.c.pointTo(_d);
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
    }

    /// D plays someone else's queue: a pointer to it is never followed.
    void foreignOnD() {
      rig.c.pointTo(_d);
      rig.d.foreignQueue(foreign);
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
    }

    int allRequests() => rig.all.fold<int>(0, (a, t) => a + t.requests);

    for (final track in ['0', '1']) {
      test('T1 stays before the first poll (member Track $track): the '
          'watchdog reloads onto D, nothing earlier', () async {
        await rig.load(1);
        final cInfo = rig.c.calls('GetTransportInfo').length;
        staysOnD(track: track);
        await rig.tick(13);
        expect(
          rig.d.log.where(_writes),
          isEmpty,
          reason: 'no write before 15 s',
        );
        await rig.tick(12);
        expect(rig.t.watchdogRecoveries, 1);
        expect(rig.d.state, 'PLAYING');
        expect(rig.d.queue.first, rig.u(1));
        expect(rig.client.coordinator, _d);
        expect(rig.client.unverified, isFalse);
        expect(rig.c.calls('GetTransportInfo'), hasLength(cInfo));
        expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
        await rig.tick(35);
        expect(rig.ev<RemoteFailed>(), isEmpty);
      });
    }

    test(
      'T1 station: stays before the first poll reloads the station on D',
      () async {
        unawaited(rig.t.load(rig.entry(1, live: true), null));
        await settle(rig.all);
        staysOnD();
        await rig.tick(25);
        expect(rig.t.watchdogRecoveries, 1);
        expect(rig.d.state, 'PLAYING');
        expect(rig.d.avUri, startsWith('x-rincon-mp3radio:'));
        expect(rig.ev<RemoteFailed>(), isEmpty);
      },
    );

    test(
      'T2 stays mid-play: one takeover, no recovery, nothing written to D',
      () async {
        await rig.playing();
        await rig.tick(2);
        staysOnD();
        await rig.tick(8);
        expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
        expect(rig.t.watchdogRecoveries, 0);
        expect(rig.d.log.where(_writes), isEmpty);
      },
    );

    for (final track in ['0', '1']) {
      test('T3 follows before the first poll (member Track $track)', () async {
        await rig.load(1);
        followsToD(track: track);
        await rig.tick(20);
        expect(rig.client.coordinator, _d);
        expect(rig.client.unverified, isFalse);
        rig.expectHealthy();
      });

      test('T3 follows mid-play (member Track $track): continuous', () async {
        await rig.playing();
        await rig.tick(5);
        followsToD(track: track);
        await rig.tick(3);
        final position = (await rig.client.positionInfo()).position!;
        expect(position.inSeconds, greaterThan(5), reason: 'not restarted');
        expect(rig.client.coordinator, _d);
        expect(rig.client.unverified, isFalse);
        rig.expectHealthy();
      });
    }

    test(
      'T4 a pointer chain C -> D -> E ends on our queue: follow to E',
      () async {
        rig.household = [
          _grp(_c, [_c, _d, _e]),
        ];
        await rig.load(1);
        rig.e.takeOver(rig.c);
        rig.c.pointTo(_d);
        rig.d.pointTo(_e);
        rig.household = [
          _grp(_e, [_e, _c, _d]),
        ];
        await rig.tick(20);
        expect(rig.client.coordinator, _e);
        rig.expectHealthy();
      },
    );

    test('T4 a pointer cycle drops the poll: no move, no member state, no '
        'takeover', () async {
      await rig.load(1);
      final cInfo = rig.c.calls('GetTransportInfo').length;
      rig.c.pointTo(_d);
      rig.d.pointTo(_c);
      final polls = rig.t.polls;
      await rig.tick(10);
      expect(rig.t.polls, greaterThan(polls + 5), reason: 'the loop goes on');
      expect(rig.client.coordinator, _c);
      expect(rig.client.coordinatorChanges, 0);
      expect(rig.c.calls('GetTransportInfo'), hasLength(cInfo));
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    test('T4 a chain past the hop cap drops the poll the same way', () async {
      membersTalk = true;
      final x1 = SonosTranscript('RINCON_X1', room: 'X1');
      final x2 = SonosTranscript('RINCON_X2', room: 'X2');
      for (final x in [x1, x2]) {
        await x.start();
        rig.speakers[x.rincon] = x.client();
        addTearDown(x.stop);
      }
      await rig.load(1);
      final cInfo = rig.c.calls('GetTransportInfo').length;
      rig.c.pointTo(_d);
      rig.d.pointTo(_e);
      rig.e.pointTo(_m);
      rig.m.pointTo(x1.rincon);
      x1.pointTo(x2.rincon);
      x2.leaveEmpty();
      await rig.tick(10);
      expect(rig.client.coordinator, _c);
      expect(rig.client.coordinatorChanges, 0);
      expect(rig.c.calls('GetTransportInfo'), hasLength(cInfo));
      expect(rig.ev<RemoteExternalTakeover>(), isEmpty);
    });

    test('T5 a member PLAYING never reaches the transport, D paused and '
        'empty included: reload on D, nothing written to C', () async {
      await rig.load(1);
      final cInfo = rig.c.calls('GetTransportInfo').length;
      final cLog = rig.c.log.length;
      staysOnD(dState: 'PAUSED_PLAYBACK');
      await rig.tick(25);
      expect(rig.c.calls('GetTransportInfo'), hasLength(cInfo));
      expect(rig.c.log.skip(cLog).where(_writes), isEmpty);
      expect(rig.t.watchdogRecoveries, 1);
      expect(rig.d.state, 'PLAYING');
      expect(rig.d.queue.first, rig.u(1));
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    test('T6 the coordinator flips (stays) during the position read: not '
        'stuck within 20 s', () async {
      await rig.playing();
      await rig.tick(2);
      rig.c.after['GetPositionInfo'] = () {
        rig.c.after.remove('GetPositionInfo');
        staysOnD();
      };
      await rig.tick(20);
      expect(
        rig.ev<RemoteExternalTakeover>().length + rig.t.watchdogRecoveries,
        greaterThan(0),
        reason: 'a silent casting session on a silent coordinator',
      );
    });

    test(
      'T6 the coordinator flips (follows) during the position read',
      () async {
        await rig.playing();
        await rig.tick(2);
        rig.c.after['GetPositionInfo'] = () {
          rig.c.after.remove('GetPositionInfo');
          followsToD();
        };
        await rig.tick(20);
        expect(rig.client.coordinator, _d);
        rig.expectHealthy();
      },
    );

    test(
      'T7a a pointer gone before a load: the state is read from C',
      () async {
        final client = rig.client;
        await client.setUri('http://lan/a', 'didl');
        foreignOnD();
        await client.positionInfo();
        expect(client.unverified, isTrue);
        rig.c
          ..avUri = 'x-rincon-queue:$_c#0'
          ..state = 'STOPPED';
        rig.household = [
          _grp(_c, [_c]),
          _grp(_d, [_d]),
        ];
        await client.setUri('http://lan/b', 'didl');
        final info = await client.transportInfo();
        expect(info.currentTransportState?.name, 'stopped');
        expect(rig.d.calls('GetTransportInfo'), isEmpty);
      },
    );

    test(
      'T7b a load while C still points at D: a takeover, D untouched',
      () async {
        await rig.load(1);
        foreignOnD();
        rig.household = [
          _grp(_c, [_c, _d]), // the topology lags: a load re-reads, no move
        ];
        await rig.tick(1);
        rig.c.after['SetAVTransportURI'] = () => rig.c.pointTo(_d);
        await rig.load(2);
        await rig.tick(30);
        expect(rig.ev<RemoteExternalTakeover>(), isNotEmpty);
        expect(rig.d.queue, [foreign]);
        expect(rig.d.log.where(_writes), isEmpty);
      },
    );

    test('T8 while a pointer to a foreign group is seen: unverified, a '
        'hand-over is refused with zero SOAP', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      foreignOnD();
      expect(client.unverified, isFalse);
      await client.positionInfo();
      expect(client.unverified, isTrue);
      final asked = allRequests();
      await expectLater(client.handOver(_d), _kind(RendererErrorKind.rejected));
      expect(allRequests(), asked);
    });

    test('T9 the gen moved between the position and the state: the poll is '
        'dropped, C is never asked', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      foreignOnD();
      await client.positionInfo();
      // A coded fault on a read re-reads the topology: the client moves on.
      rig.household = [
        _grp(_e, [_e, _c]),
      ];
      rig.c.faults['GetGroupVolume'] = [701];
      await client.volume();
      expect(client.coordinator, _e);
      final cInfo = rig.c.calls('GetTransportInfo').length;
      await expectLater(
        client.transportInfo(),
        _kind(RendererErrorKind.rejected),
      );
      expect(rig.c.calls('GetTransportInfo'), hasLength(cInfo));
    });

    test('T9 a hand-over that timed out between the reads: dropped, C is '
        'never asked', () async {
      final client = SonosRendererClient(
        coordinator: _c,
        speaker: (id) => rig.speakers[id]!,
        topology: rig.topology,
        handOverCap: const Duration(milliseconds: 200),
      );
      await client.setUri('http://lan/a', 'didl');
      rig.c.delays[delegate] = const Duration(milliseconds: 600);
      rig.c.after[delegate] = foreignOnD;
      final cInfo = rig.c.calls('GetTransportInfo').length;
      final handed = expectLater(
        client.handOver(_d),
        _kind(RendererErrorKind.timeout),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final read = expectLater(
        client.positionInfo(),
        _kind(RendererErrorKind.rejected),
      );
      await handed;
      await read;
      expect(rig.c.calls('GetTransportInfo'), hasLength(cInfo));
      await settle(rig.all);
    });

    test('T10 while the next position read is held, the pointer seen before '
        'still refuses a hand-over', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      foreignOnD();
      await client.positionInfo();
      rig.c.delays['GetPositionInfo'] = const Duration(milliseconds: 400);
      final held = client.positionInfo();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(client.unverified, isTrue);
      final asked = allRequests();
      await expectLater(client.handOver(_d), _kind(RendererErrorKind.rejected));
      expect(allRequests(), asked);
      await held;
      expect(client.unverified, isTrue);
    });

    test('T11 a foreign group joined before the first poll, D stopped with '
        'its queue: a takeover, zero writes, D intact', () async {
      await rig.load(1);
      final cLog = rig.c.log.length;
      rig.c.pointTo(_d);
      rig.d
        ..queue.add(foreign)
        ..track = 1
        ..state = 'STOPPED'
        ..avUri = 'x-rincon-queue:$_d#0';
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      await rig.tick(30);
      expect(rig.ev<RemoteExternalTakeover>(), hasLength(1));
      expect(rig.d.log.where(_writes), isEmpty);
      expect(rig.d.queue, [foreign]);
      expect(rig.c.log.skip(cLog).where(_writes), isEmpty);
    });
  });

  group('S7b fix round 1', () {
    const delegate = 'DelegateGroupCoordinationTo';
    const foreign = 'x-sonos-spotify:z';

    setUp(() {
      rig.household = [
        _grp(_c, [_c, _d]),
      ];
    });

    /// C is a member pointing at D, which has left empty and stopped.
    void staysOnD({String track = '1'}) {
      rig.c
        ..memberTrack = track
        ..pointTo(_d);
      rig.d.leaveEmpty();
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
    }

    void foreignOnD() {
      rig.c.pointTo(_d);
      rig.d.foreignQueue(foreign);
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
    }

    int allRequests() => rig.all.fold<int>(0, (a, t) => a + t.requests);

    test(
      'X1 SetNext while a pointer was seen: refused, zero SOAP to C',
      () async {
        final client = rig.client;
        await client.setUri('http://lan/a', 'didl');
        rig.c.memberTrack = '1';
        foreignOnD();
        await client.positionInfo();
        expect(client.unverified, isTrue);
        final asked = allRequests();
        await expectLater(
          client.setNext('http://lan/n', 'didl'),
          _kind(RendererErrorKind.io),
        );
        expect(allRequests(), asked);
      },
    );

    test('N1 no topology (ungrouped room): a load after a pointer was seen '
        'never null-derefs', () async {
      final client = SonosRendererClient(
        coordinator: _c,
        speaker: (id) => rig.speakers[id]!,
      );
      rig.c.pointTo(_d);
      try {
        await client.positionInfo();
      } on RendererException catch (_) {}
      Object? error;
      try {
        await client.setUri('http://lan/a', 'didl');
      } catch (e) {
        error = e;
      }
      expect(error, anyOf(isNull, isA<RendererException>()));
      await settle(rig.all);
    });

    test('X2 a load after a pointer was seen re-reads the topology first: '
        'it lands on D, C is never written', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      staysOnD();
      rig.household = [
        _grp(_c, [_c, _d]), // the topology still lags
      ];
      await client.positionInfo();
      expect(client.unverified, isTrue);
      rig.household = [
        _grp(_d, [_d, _c]),
      ];
      final cLog = rig.c.log.length;
      await client.setUri('http://lan/b', 'didl');
      expect(rig.c.log.skip(cLog).where(_writes), isEmpty);
      expect(client.coordinator, _d);
      expect(rig.d.queue, ['http://lan/b']);
    });

    for (final cycle in [false, true]) {
      test('X3 a persistent pointer ${cycle ? 'cycle' : 'to itself'}: the '
          'session ends in bounded polls, no speaker is written', () async {
        await rig.load(1);
        final logs = [for (final x in rig.all) x.log.length];
        final reads = rig.topologyReads;
        final polls = rig.t.polls;
        if (cycle) {
          rig.c.pointTo(_d);
          rig.d.pointTo(_c);
        } else {
          rig.c.pointTo(_c);
        }
        await rig.tick(100);
        expect(rig.ev<RemoteFailed>(), hasLength(1));
        expect(rig.t.polls - polls, lessThan(20));
        expect(rig.topologyReads, greaterThan(reads), reason: 'probed');
        for (final (i, x) in rig.all.indexed) {
          expect(x.log.skip(logs[i]).where(_writes), isEmpty, reason: x.room);
        }
      });
    }

    test('X3 a poll that resolves resets the drop streak', () async {
      await rig.load(1);
      void cycle() {
        rig.c.pointTo(_d);
        rig.d.pointTo(_c);
      }

      cycle();
      await rig.tick(35);
      rig.c
        ..avUri = 'x-rincon-queue:$_c#0'
        ..state = 'PLAYING';
      rig.d.leaveEmpty();
      await rig.tick(10);
      cycle();
      await rig.tick(35);
      expect(rig.ev<RemoteFailed>(), isEmpty);
    });

    // X4: an external regroup that lands inside a load's own window
    // (after SetAVTransportURI, before _waitPlaying) is a known limit:
    // _waitPlaying may read the member's PLAYING and send it one timed Seek
    // (a member refuses it). The next poll sees the pointer, so the session
    // never sticks and D is never written.
    test('X4 a regroup inside a load: no stuck session, D untouched', () async {
      await rig.load(1);
      foreignOnD();
      rig.household = [
        _grp(_c, [_c, _d]), // the topology lags: a load re-reads, no move
      ];
      await rig.tick(1);
      rig.c.after['SetAVTransportURI'] = () => rig.c.pointTo(_d);
      unawaited(
        rig.t.load(rig.entry(2), null, position: const Duration(seconds: 30)),
      );
      await settle(rig.all);
      await rig.tick(30);
      expect(rig.d.queue, [foreign]);
      expect(rig.d.log.where(_writes), isEmpty);
      expect(
        rig.ev<RemoteExternalTakeover>().length +
            rig.ev<RemoteFailed>().length +
            rig.t.watchdogRecoveries,
        greaterThan(0),
        reason: 'the session must not stay casting on a member',
      );
    });

    test('S1 the hop cap: the chain is never read past it', () async {
      membersTalk = true;
      final x1 = SonosTranscript('RINCON_X1', room: 'X1');
      final x2 = SonosTranscript('RINCON_X2', room: 'X2');
      for (final x in [x1, x2]) {
        await x.start();
        rig.speakers[x.rincon] = x.client();
        addTearDown(x.stop);
      }
      await rig.load(1);
      rig.c.pointTo(_d);
      rig.d.pointTo(_e);
      rig.e.pointTo(_m);
      rig.m.pointTo(x1.rincon);
      x1.pointTo(x2.rincon);
      x2.leaveEmpty();
      await expectLater(
        rig.client.positionInfo(),
        _kind(RendererErrorKind.rejected),
      );
      expect(x2.calls('GetPositionInfo'), isEmpty);
      expect(rig.client.unverified, isFalse);
    });

    test('S2 a state read waits for a hand-over in flight', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      rig.c
        ..memberTrack = '1'
        ..pointTo(_d);
      rig.d.foreignQueue(foreign);
      rig.c.delays['GetPositionInfo'] = const Duration(milliseconds: 300);
      rig.c.delays[delegate] = const Duration(milliseconds: 700);
      final read = client.positionInfo();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final handed = client.handOver(_d);
      await read;
      expect(client.unverified, isTrue);
      final info = client.transportInfo();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(rig.d.calls('GetTransportInfo'), isEmpty);
      await handed;
      await info;
      await settle(rig.all);
    });

    test('S3 a pointer seen: pause, stop, seek and play are refused with '
        'zero SOAP, and a refused stop is no stop of ours', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      staysOnD();
      await client.positionInfo();
      expect(client.unverified, isTrue);
      final asked = allRequests();
      for (final call in [
        client.pause,
        client.play,
        () => client.seek(const Duration(seconds: 3)),
        client.stop, // last: play() clears the flag a stop would set
      ]) {
        await expectLater(call(), _kind(RendererErrorKind.io));
      }
      expect(allRequests(), asked);
      // D is stopped and the topology shows it: the probe must run.
      await client.transportInfo();
      expect(client.coordinator, _d);
    });

    test('S4 a pointer to a foreign group, then to our queue: verified and '
        'the next state read is not dropped', () async {
      final client = rig.client;
      await client.setUri('http://lan/a', 'didl');
      foreignOnD();
      await client.positionInfo();
      expect(client.unverified, isTrue);
      rig.d.takeOver(rig.c);
      await client.positionInfo();
      expect(client.coordinator, _d);
      expect(client.unverified, isFalse);
      await client.transportInfo();
    });
  });
}
