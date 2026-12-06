import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show AudioSource;
import 'package:navis/src/features/casting/data/upnp/advance_reducer.dart';
import 'package:navis/src/features/casting/data/upnp/last_change.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:upnp_client/upnp_client.dart' show TransportState;

const _host = 'http://192.168.1.89:8765/';

RemoteEntry entry(int token, String file, {Duration? duration}) {
  final url = Uri.parse('$_host$file');
  return RemoteEntry(
    token: token,
    source: AudioSource.uri(url),
    media: RemoteMedia(url: url, mime: 'audio/flac', duration: duration),
  );
}

String uri(String file) => '$_host$file';

Duration s(int seconds) => Duration(seconds: seconds);

AvTransportChange fixtureChange(String name) => parseAvTransportNotify(
  File('test/fixtures/casting/upnp/$name').readAsStringSync(),
);

/// Outputs as short strings, so tests read as the sequence they expect.
List<String> describe(List<AdvanceOutput> outputs) => [
  for (final o in outputs)
    switch (o) {
      AdvanceEvent(:final event) => switch (event) {
        RemoteAdvanced(:final token) => 'advanced:$token',
        RemoteStateChanged(:final state) => 'state:${state.name}',
        RemotePositionChanged(:final position) => 'pos:${position.inSeconds}',
        RemoteEnded() => 'ended',
        RemoteFailed() => 'failed',
        RemoteExternalTakeover() => 'takeover',
      },
      IgnoredNext() => 'ignoredNext',
      NextRefused() => 'refused',
      ReissueNext() => 'reissue',
      ReadMediaInfo() => 'readMedia',
    },
];

void main() {
  const trackLength = Duration(seconds: 180);
  late AdvanceReducer reducer;

  // The track is 180 s; a is playing with b queued.
  final a = entry(1, 'a.flac', duration: trackLength);
  final b = entry(2, 'b.flac', duration: trackLength);

  List<String> feed(
    int at, {
    TransportState? state,
    String? track,
    int? position,
    Duration? duration,
    String? next,
    String? avTransport,
    bool readback = false,
    int? readbackEpoch,
  }) => describe(
    reducer.report(
      RendererReport(
        now: s(at),
        state: state,
        trackUri: track,
        avTransportUri: avTransport,
        position: position == null ? null : s(position),
        duration: duration,
        nextUri: next,
        readbackEpoch: readback ? (readbackEpoch ?? reducer.epoch) : null,
      ),
    ),
  );

  List<String> gena(int at, AvTransportChange change) =>
      describe(reducer.report(RendererReport.fromChange(change, now: s(at))));

  /// a is PLAYING at [seconds] into the track, b queued and not consumed.
  void playingAt(int seconds) {
    feed(
      seconds,
      state: TransportState.playing,
      track: uri('a.flac'),
      position: seconds,
      duration: trackLength,
      next: uri('b.flac'),
    );
  }

  setUp(() {
    reducer = AdvanceReducer()..load(a, b);
    playingAt(0);
  });

  group('advance', () {
    test('seq-7 flip with a stale position: one advance, only at the '
        'rollover', () {
      playingAt(178);
      // gmrender's flip: new CurrentTrackURI, NextAVTransportURI cleared, no
      // state and no position.
      expect(
        gena(179, fixtureChange('gmrender_notify_seq7_track_flip.xml')),
        isEmpty,
      );
      // Still the old track's end: ignored, the triggering one included.
      expect(feed(180, track: uri('b.flac'), position: 178), isEmpty);
      expect(feed(181, track: uri('b.flac'), position: 179), isEmpty);
      expect(feed(182, track: uri('b.flac'), position: 1), [
        'advanced:2',
        'pos:1',
      ]);
      expect(feed(183, track: uri('b.flac'), position: 2), ['pos:2']);
    });

    test('seq-7 flip never confirmed by a position advances after the '
        'window', () {
      playingAt(178);
      gena(179, fixtureChange('gmrender_notify_seq7_track_flip.xml'));
      expect(feed(183, track: uri('b.flac'), position: 179), isEmpty);
      expect(feed(184, track: uri('b.flac'), position: 180), ['advanced:2']);
      expect(feed(185, track: uri('b.flac'), position: 6), ['pos:6']);
    });

    test('GENA and a poll reporting the same flip: one advance', () {
      playingAt(178);
      gena(179, fixtureChange('gmrender_notify_seq7_track_flip.xml'));
      final outputs = [
        ...feed(180, track: uri('b.flac'), position: 0, next: ''),
        // Replays of the same flip from both sources.
        ...gena(181, fixtureChange('gmrender_notify_seq7_track_flip.xml')),
        ...feed(182, track: uri('b.flac'), position: 2),
        ...feed(183, track: uri('b.flac'), position: 0, next: ''),
      ];
      expect(outputs.where((o) => o.startsWith('advanced')), ['advanced:2']);
    });

    test('NextURI cleared alone: no advance', () {
      playingAt(100);
      expect(gena(101, const AvTransportChange(nextUri: '')), isEmpty);
      expect(feed(102, track: uri('a.flac'), position: 102), ['pos:102']);
      expect(feed(103, track: uri('a.flac'), position: 103, next: ''), [
        'pos:103',
      ]);
    });

    test('the next URI as current with a stale position and no proof it '
        'advanced asks for GetMediaInfo once', () {
      playingAt(178);
      expect(feed(179, track: uri('b.flac'), position: 178), ['readMedia']);
      expect(feed(180, track: uri('b.flac'), position: 179), isEmpty);
      // The readback finds it consumed: now it is a candidate.
      expect(
        feed(
          181,
          track: uri('b.flac'),
          avTransport: uri('b.flac'),
          next: '',
          readback: true,
        ),
        isEmpty,
      );
      expect(feed(186, track: uri('b.flac'), position: 180), ['advanced:2']);
    });

    test('duplicate SEQ and replayed snapshots: nothing extra', () {
      playingAt(178);
      final flip = fixtureChange('gmrender_notify_seq7_track_flip.xml');
      expect(gena(179, flip), isEmpty);
      expect(gena(179, flip), isEmpty); // duplicate SEQ delivered twice
      expect(feed(180, track: uri('b.flac'), position: 1), [
        'advanced:2',
        'pos:1',
      ]);
      expect(gena(181, flip), isEmpty); // replayed after the advance
      // A replayed snapshot of the track we advanced past is stale, silent.
      expect(
        gena(
          181,
          AvTransportChange(
            transportState: TransportState.playing,
            currentTrackUri: uri('a.flac'),
            nextUri: uri('b.flac'),
          ),
        ),
        isEmpty,
      );
    });

    test('repeat-one and the same song queued twice (distinct occurrence '
        'URLs): two advances', () {
      final one = entry(1, 'song-1.flac', duration: trackLength);
      final two = entry(2, 'song-2.flac', duration: trackLength);
      final three = entry(3, 'song-3.flac', duration: trackLength);
      reducer.load(one, two);
      feed(
        0,
        state: TransportState.playing,
        track: uri('song-1.flac'),
        position: 0,
      );
      feed(178, track: uri('song-1.flac'), position: 178);
      expect(feed(179, track: uri('song-2.flac'), position: 0, next: ''), [
        'advanced:2',
      ]);
      reducer.setNext(three);
      feed(180, track: uri('song-2.flac'), position: 178);
      expect(feed(181, track: uri('song-3.flac'), position: 1, next: ''), [
        'advanced:3',
        'pos:1',
      ]);
    });

    test('the same URL as current and next never advances: a seek-back or a '
        'STOPPED 0:00 is not a flip', () {
      final one = entry(1, 'loop.flac', duration: trackLength);
      final two = entry(2, 'loop.flac', duration: trackLength);
      reducer.load(one, two);
      feed(
        0,
        state: TransportState.playing,
        track: uri('loop.flac'),
        position: 100,
        next: '',
      );
      expect(feed(178, track: uri('loop.flac'), position: 150), ['pos:150']);
      // Seek back (and NextURI known empty): still the current track.
      expect(feed(179, track: uri('loop.flac'), position: 10, next: ''), [
        'pos:10',
      ]);
      expect(
        feed(
          180,
          state: TransportState.stopped,
          track: uri('loop.flac'),
          position: 0,
        ),
        isEmpty,
      );
      expect(
        feed(
          181,
          state: TransportState.playing,
          track: uri('loop.flac'),
          position: 1,
        ),
        ['pos:1'],
      );
    });
  });

  group('epochs', () {
    test("a replaced NEXT the renderer flips to advances with that entry's "
        'token, and its reports still flow', () {
      playingAt(178);
      final epoch = reducer.epoch;
      reducer.setNext(entry(3, 'c.flac'));
      expect(reducer.epoch, epoch + 1);
      // The renderer flipped to the replaced b before the new SetNext landed.
      expect(
        feed(
          179,
          state: TransportState.pausedPlayback,
          track: uri('b.flac'),
          position: 1,
          next: '',
        ),
        ['advanced:2', 'state:paused', 'pos:1'],
      );
      expect(feed(180, track: uri('b.flac'), position: 2), ['pos:2']);
      // Once per token: replays of the flip do nothing more.
      expect(feed(181, track: uri('b.flac'), position: 0, next: ''), ['pos:0']);
    });

    test('a replaced next only QUEUED on the renderer is re-issued once per '
        'URI, not once per epoch', () {
      playingAt(100);
      reducer.setNext(entry(3, 'c.flac'));
      expect(
        feed(101, track: uri('a.flac'), position: 101, next: uri('b.flac')),
        ['reissue', 'pos:101'],
      );
      expect(
        feed(102, track: uri('a.flac'), position: 102, next: uri('b.flac')),
        ['pos:102'],
      );
      // Another edit bumps the epoch; b was already re-issued, c is new.
      reducer.setNext(entry(4, 'd.flac'));
      expect(
        feed(103, track: uri('a.flac'), position: 103, next: uri('b.flac')),
        ['pos:103'],
      );
      expect(
        feed(104, track: uri('a.flac'), position: 104, next: uri('c.flac')),
        ['reissue', 'pos:104'],
      );
      expect(
        feed(105, track: uri('a.flac'), position: 105, next: uri('d.flac')),
        ['pos:105'],
      );
    });

    test('a flip seen before a queue edit still completes once', () {
      playingAt(178);
      gena(179, fixtureChange('gmrender_notify_seq7_track_flip.xml'));
      reducer.setNext(entry(3, 'c.flac'));
      expect(feed(180, track: uri('b.flac'), position: 1), [
        'advanced:2',
        'pos:1',
      ]);
      // c stays queued as the next; b is not queued again.
      expect(feed(181, track: uri('b.flac'), position: 2), ['pos:2']);
    });

    test('a stale report of a replaced CURRENT after a load is silent', () {
      reducer.load(entry(7, 'x.flac'), null);
      expect(feed(1, track: uri('a.flac'), position: 90), isEmpty);
      expect(
        feed(2, state: TransportState.stopped, track: uri('a.flac')),
        isEmpty,
      );
      expect(feed(9, track: uri('a.flac'), position: 91), isEmpty);
    });

    test('a URI nothing queued is a takeover, once', () {
      expect(feed(5, track: 'http://other/stream.mp3'), ['takeover']);
      expect(feed(6, track: uri('a.flac'), position: 6), isEmpty);
    });

    test('a passed URI is silent inside the stale window, foreign after it '
        '(takeover after the grace)', () {
      playingAt(178);
      feed(179, track: uri('b.flac'), position: 0, next: '');
      final c = entry(3, 'c.flac');
      reducer.setNext(c);
      // advanced at 179; a stale poll inside the window is silent.
      expect(
        feed(182, track: uri('a.flac'), position: 178, next: uri('b.flac')),
        isEmpty,
      );
      // Past the window: a stray, tolerated for the grace.
      expect(feed(185, track: uri('a.flac'), position: 5), isEmpty);
      // The renderer shows the current track again: the stray is forgiven.
      expect(feed(186, track: uri('b.flac'), position: 7), ['pos:7']);
      expect(feed(190, track: uri('a.flac'), position: 5), isEmpty);
      expect(feed(192, track: uri('a.flac'), position: 7), isEmpty);
      expect(feed(193, track: uri('a.flac'), position: 8), ['takeover']);
    });
  });

  group('stopped', () {
    test('STOPPED at 0:00:00 then PLAYING within the grace: no takeover', () {
      playingAt(60);
      expect(
        feed(
          61,
          state: TransportState.stopped,
          track: uri('a.flac'),
          position: 0,
        ),
        isEmpty,
      );
      expect(feed(63, state: TransportState.stopped, position: 0), isEmpty);
      expect(
        feed(
          64,
          state: TransportState.playing,
          track: uri('a.flac'),
          position: 62,
        ),
        ['pos:62'],
      );
      // Grace restarts for a later stop.
      expect(feed(100, state: TransportState.stopped), isEmpty);
      expect(feed(102, state: TransportState.stopped), isEmpty);
    });

    test('an unrequested STOPPED before the end past the grace is a takeover, '
        'once', () {
      playingAt(60);
      expect(feed(61, state: TransportState.stopped, position: 0), isEmpty);
      expect(feed(64, state: TransportState.stopped, position: 0), [
        'takeover',
      ]);
      expect(feed(70, state: TransportState.stopped, position: 0), isEmpty);
    });

    test('TRANSITIONING is never stopped', () {
      playingAt(60);
      expect(feed(61, state: TransportState.transitioning), [
        'state:transitioning',
      ]);
      expect(feed(70, state: TransportState.transitioning), isEmpty);
      expect(feed(75, state: TransportState.stopped, position: 0), isEmpty);
      expect(feed(76, state: TransportState.transitioning), isEmpty);
      expect(feed(90, state: TransportState.transitioning), isEmpty);
    });

    test('duration 0 from the renderer falls back to the metadata duration, no '
        'skip', () {
      playingAt(10);
      // Position 10 of a 180 s track is not the end, whatever it reports.
      expect(
        feed(
          11,
          state: TransportState.stopped,
          track: uri('a.flac'),
          position: 10,
          duration: Duration.zero,
        ),
        isEmpty,
      );
      expect(
        feed(
          12,
          state: TransportState.playing,
          track: uri('a.flac'),
          position: 11,
        ),
        ['pos:11'],
      );
      // And at the real end the metadata duration decides.
      feed(178, track: uri('a.flac'), position: 178);
      expect(
        feed(
          179,
          state: TransportState.stopped,
          position: 179,
          duration: Duration.zero,
        ),
        // b is queued and the URI did not change.
        ['ignoredNext'],
      );
    });

    test('no duration anywhere never counts as the end', () {
      reducer.load(entry(5, 'unknown.flac'), null);
      feed(
        0,
        state: TransportState.playing,
        track: uri('unknown.flac'),
        position: 500,
      );
      expect(
        feed(1, state: TransportState.stopped, duration: Duration.zero),
        isEmpty,
      );
      expect(feed(5, state: TransportState.stopped), ['takeover']);
    });

    test('NO_MEDIA_PRESENT at the end of the last track: ended', () {
      reducer.load(a, null);
      feed(
        0,
        state: TransportState.playing,
        track: uri('a.flac'),
        position: 178,
      );
      expect(
        feed(
          179,
          state: TransportState.noMediaPresent,
          track: 'NOT_IMPLEMENTED',
          position: 0,
          duration: trackLength,
        ),
        ['ended'],
      );
      expect(feed(180, state: TransportState.noMediaPresent), isEmpty);
    });

    test('gmrender seq-8 STOPPED (no URI, position reset) at the end: '
        'ended', () {
      reducer.load(a, null);
      feed(
        0,
        state: TransportState.playing,
        track: uri('a.flac'),
        position: 179,
      );
      expect(gena(1, fixtureChange('gmrender_notify_seq8_stopped.xml')), [
        'ended',
      ]);
    });

    test('STOPPED at the end with a next queued and the URI unchanged: '
        'ignoredNext once', () {
      playingAt(179);
      expect(feed(180, state: TransportState.stopped, track: uri('a.flac')), [
        'ignoredNext',
      ]);
      expect(
        feed(181, state: TransportState.stopped, track: uri('a.flac')),
        isEmpty,
      );
    });

    test('a bare PLAYING report does not clear a requested stop; play() '
        'does', () {
      playingAt(60);
      reducer.stop();
      feed(61, state: TransportState.playing, track: uri('a.flac'));
      expect(feed(62, state: TransportState.stopped, position: 0), [
        'state:stopped',
      ]);
      expect(feed(70, state: TransportState.stopped, position: 0), isEmpty);
      reducer.play();
      feed(71, state: TransportState.playing, track: uri('a.flac'));
      feed(72, state: TransportState.stopped, position: 0);
      expect(feed(76, state: TransportState.stopped, position: 0), [
        'takeover',
      ]);
    });

    test('after a load STOPPED is expected until the first PLAYING or '
        'PAUSED: no takeover, ended or ignoredNext', () {
      reducer.load(a, b, position: s(178));
      // Even at the end of the track and past the grace.
      expect(
        feed(
          1,
          state: TransportState.stopped,
          track: uri('a.flac'),
          position: 179,
        ),
        isEmpty,
      );
      expect(
        feed(20, state: TransportState.noMediaPresent, position: 0),
        isEmpty,
      );
      // TRANSITIONING is not the start.
      expect(feed(21, state: TransportState.transitioning), [
        'state:transitioning',
      ]);
      expect(feed(30, state: TransportState.stopped, position: 0), isEmpty);
      expect(feed(40, state: TransportState.stopped, position: 0), isEmpty);
      feed(41, state: TransportState.pausedPlayback, track: uri('a.flac'));
      // Started: from here an unrequested stop counts (after the grace).
      feed(42, state: TransportState.stopped, position: 0);
      expect(feed(46, state: TransportState.stopped, position: 0), [
        'takeover',
      ]);
    });

    test('the load position is not an observed position for end detection', () {
      reducer.load(a, null, position: s(178));
      feed(1, state: TransportState.playing, track: uri('a.flac'));
      // Nothing was ever observed near the end: a stop is a takeover.
      expect(feed(2, state: TransportState.stopped, position: 0), isEmpty);
      expect(feed(6, state: TransportState.stopped, position: 0), ['takeover']);
    });

    test('a RelTime reset or split report cannot turn a real end into a '
        'takeover: the peak position decides', () {
      reducer.load(a, null);
      feed(
        0,
        state: TransportState.playing,
        track: uri('a.flac'),
        position: 178,
      );
      expect(feed(179, track: uri('a.flac'), position: 0), ['pos:0']);
      expect(feed(180, state: TransportState.stopped), ['ended']);
    });

    test('a seek back lowers the peak: a later stop is a takeover', () {
      playingAt(178);
      reducer.seek(s(10));
      feed(
        179,
        state: TransportState.playing,
        track: uri('a.flac'),
        position: 11,
      );
      expect(feed(180, state: TransportState.stopped, position: 0), isEmpty);
      expect(feed(184, state: TransportState.stopped, position: 0), [
        'takeover',
      ]);
    });

    test("an old track's peak is never judged against the new track", () {
      playingAt(178);
      expect(feed(179, track: uri('b.flac'), position: 0, next: ''), [
        'advanced:2',
      ]);
      feed(180, track: uri('b.flac'), position: 1);
      // b stopped at its start (not the end, a's peak was 178): takeover.
      expect(feed(181, state: TransportState.stopped, position: 0), isEmpty);
      expect(feed(184, state: TransportState.stopped, position: 0), [
        'takeover',
      ]);
    });

    test('a load with play: true clears an earlier requested stop', () {
      playingAt(60);
      reducer.stop();
      reducer.load(a, b);
      feed(61, state: TransportState.playing, track: uri('a.flac'));
      feed(62, state: TransportState.stopped, position: 0);
      expect(feed(66, state: TransportState.stopped, position: 0), [
        'takeover',
      ]);
    });

    test('a STOPPED naming the unproven next is not the end with the URI '
        'unchanged', () {
      playingAt(179);
      expect(
        feed(
          180,
          state: TransportState.stopped,
          track: uri('b.flac'),
          position: 179,
        ),
        ['readMedia'],
      );
    });

    test('the grace also runs on tick reports', () {
      playingAt(60);
      expect(feed(61, state: TransportState.stopped, position: 0), isEmpty);
      expect(feed(63, track: uri('a.flac')), isEmpty);
      expect(feed(64), ['takeover']);
    });

    test('STOPPED while a flip is pending is left to the window', () {
      playingAt(178);
      gena(179, fixtureChange('gmrender_notify_seq7_track_flip.xml'));
      expect(feed(180, state: TransportState.stopped), isEmpty);
      expect(feed(183, state: TransportState.stopped), isEmpty);
      expect(feed(184, state: TransportState.stopped, position: 0), [
        'advanced:2',
      ]);
    });

    test('a requested stop or a paused load is not a takeover', () {
      playingAt(60);
      reducer.stop();
      expect(feed(61, state: TransportState.stopped, position: 0), [
        'state:stopped',
      ]);
      expect(feed(70, state: TransportState.stopped), isEmpty);

      reducer.load(a, b, play: false);
      expect(feed(80, state: TransportState.stopped, position: 0), [
        'state:stopped',
      ]);
      expect(feed(90, state: TransportState.stopped, position: 0), isEmpty);
      // Once it plays (play() issued), an unrequested stop counts again.
      reducer.play();
      feed(91, state: TransportState.playing, track: uri('a.flac'));
      feed(92, state: TransportState.stopped, position: 0);
      expect(feed(96, state: TransportState.stopped, position: 0), [
        'takeover',
      ]);
    });
  });

  group('readback and snapshots', () {
    test('NextURI empty on a readback after setNext: refused, once per '
        'epoch', () {
      playingAt(10);
      expect(
        feed(
          11,
          track: uri('a.flac'),
          avTransport: uri('a.flac'),
          next: '',
          readback: true,
        ),
        ['refused'],
      );
      reducer.setNext(b);
      expect(
        feed(12, track: uri('a.flac'), next: uri('b.flac'), readback: true),
        isEmpty,
      );
      expect(feed(13, track: uri('a.flac'), next: '', readback: true), isEmpty);
    });

    test('a refused next does not swallow the end-of-track ignoredNext', () {
      playingAt(10);
      expect(feed(11, track: uri('a.flac'), next: '', readback: true), [
        'refused',
      ]);
      playingAt(179);
      expect(feed(180, state: TransportState.stopped, track: uri('a.flac')), [
        'ignoredNext',
      ]);
      expect(
        feed(181, state: TransportState.stopped, track: uri('a.flac')),
        isEmpty,
      );
    });

    test('a readback for an older epoch is ignored', () {
      playingAt(10);
      final old = reducer.epoch;
      reducer.setNext(entry(3, 'c.flac'));
      expect(
        feed(
          11,
          track: uri('a.flac'),
          next: '',
          readback: true,
          readbackEpoch: old,
        ),
        isEmpty,
      );
      // It did not consume the awaited readback of the current epoch.
      expect(feed(12, track: uri('a.flac'), next: '', readback: true), [
        'refused',
      ]);
    });

    test('NextURI empty on a readback that shows the next consumed is not '
        'refused, mid-track included', () {
      playingAt(10);
      expect(
        feed(
          11,
          track: uri('a.flac'),
          avTransport: uri('b.flac'),
          next: '',
          readback: true,
        ),
        isEmpty,
      );
    });

    test('NextURI empty on a readback within the last seconds is left to the '
        'STOPPED-at-end rule', () {
      playingAt(178);
      expect(
        feed(179, track: uri('a.flac'), next: '', readback: true),
        isEmpty,
      );
      expect(feed(180, state: TransportState.stopped, track: uri('a.flac')), [
        'ignoredNext',
      ]);
    });

    test('the next URI as current on a readback for an older epoch proves '
        'nothing', () {
      playingAt(178);
      final old = reducer.epoch;
      reducer.setNext(entry(3, 'c.flac'));
      expect(
        feed(
          179,
          track: uri('b.flac'),
          next: '',
          readback: true,
          readbackEpoch: old,
        ),
        isEmpty,
      );
    });

    test('a new-SID snapshot mid-track: no event', () {
      playingAt(100);
      // First NOTIFY after a resubscribe: the full state, nothing changed.
      expect(
        gena(
          101,
          AvTransportChange(
            transportState: TransportState.playing,
            currentTrackUri: uri('a.flac'),
            avTransportUri: uri('a.flac'),
            nextUri: uri('b.flac'),
            trackDuration: trackLength,
          ),
        ),
        isEmpty,
      );
    });
  });

  group('window', () {
    test('positions from reports inside the window are not emitted', () {
      playingAt(178);
      gena(179, fixtureChange('gmrender_notify_seq7_track_flip.xml'));
      final inside = [
        ...feed(180, track: uri('b.flac'), position: 178),
        ...feed(181, track: uri('b.flac'), position: 179),
        // A stale poll that still names the old URI.
        ...feed(182, track: uri('a.flac'), position: 179),
      ];
      expect(inside, isEmpty);
    });

    test('an out-of-order poll of the old URI below the old last position '
        'is not a fresh position', () {
      playingAt(178);
      gena(179, fixtureChange('gmrender_notify_seq7_track_flip.xml'));
      expect(feed(180, track: uri('a.flac'), position: 170), isEmpty);
      expect(feed(181, track: uri('a.flac'), position: 171), isEmpty);
      expect(feed(182, track: uri('b.flac'), position: 1), [
        'advanced:2',
        'pos:1',
      ]);
    });
  });
}
