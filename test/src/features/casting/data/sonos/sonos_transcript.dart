// ignore_for_file: type_annotate_public_apis, missing_whitespace_between_adjacent_strings, XML is written as adjacent literals.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:navis/src/features/casting/data/sonos/sonos_renderer_client.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:upnp_client/upnp_client.dart' show Device;
import 'package:xml/xml.dart';

import '../upnp/sonos_test_support.dart';

String _time(int seconds) =>
    '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:'
    '${(seconds % 60).toString().padLeft(2, '0')}';

/// One Sonos speaker over loopback HTTP, scripted by the test: a queue, the
/// `Track` pointer and a transport, answering the AVTransport and
/// ContentDirectory actions the client uses with the wire shapes of the public
/// captures (1-based `Track` and queue indexes, `x-rincon-queue:<bare id>#0`,
/// 804 on `RemoveAllTracksFromQueue` of an empty queue). It is a transcript,
/// not a household: grouping and topology are not modelled. The two behaviours
/// the plan marks inferred are switches ([updateIdEnforced], [headTrimRefused])
/// and the tests run under both.
class SonosTranscript {
  new(this.rincon, {this.room = 'Room'});

  final String rincon;
  final String room;
  late final HttpServer _server;

  /// Every SOAP call as `Action` or `Action:detail`, in order.
  final log = <String>[];
  final bodies = <String, Map<String, String>>{};

  // Transport state.
  final queue = <String>[];
  var track = 1;
  var state = 'STOPPED';
  var position = 0;
  var duration = 180;
  var avUri = '';
  var updateId = 10;

  // Speaker settings (the ones the client prepares and restores).
  var playMode = 'NORMAL';
  var crossfade = false;
  var outputFixed = false;
  var groupVolume = 30;

  /// A member that names its coordinator in AVTransportURI only.
  var hideTrackUri = false;

  /// The `Track` a member answers while it names its coordinator (a real
  /// member answers 0 or 1; the emulator answers 1).
  var memberTrack = '0';
  var volume = 20;

  /// A queue edit carrying a stale non-zero `UpdateID` answers 701.
  var updateIdEnforced = false;

  /// Removing items before the playing one answers 701 instead of renumbering.
  var headTrimRefused = false;

  /// Faults to answer for an action, consumed in order.
  final faults = <String, List<int>>{};

  /// Runs after an action was applied and before its reply: models the
  /// speaker moving between two of the client's calls.
  final after = <String, void Function()>{};

  /// Time to hold the reply of an action (one shot): a client with a shorter
  /// timeout gives up first.
  final delays = <String, Duration>{};

  /// One-shot hold before the action is applied (models a request that
  /// reaches the speaker late).
  final holds = <String, Duration>{};

  /// The ConnectionManager sink (comma-separated protocolInfo); null answers
  /// 401, as a speaker whose probe fails.
  String? sink;

  var _inflight = 0;
  var requests = 0;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(_server.forEach(_handle));
  }

  Future<void> stop() => _server.close(force: true);

  Uri get location =>
      Uri.parse('http://127.0.0.1:${_server.port}/xml/device_description.xml');

  /// The inner per-speaker client, built like production builds it.
  RendererClient client() =>
      sonosSpeakerClient(sonosRoot(rincon, room, location));

  Device get root => sonosRoot(rincon, room, location);

  bool get idle => _inflight == 0;

  List<String> calls(String action) =>
      log.where((c) => c == action || c.startsWith('$action:')).toList();

  // ---- the speaker moves on its own --------------------------------------

  /// The queue flips to the next item at the end of the current one.
  void flip() {
    track++;
    position = 0;
  }

  /// A button press on the speaker (or the Sonos app) moves the pointer.
  void press({required bool next}) {
    track = (track + (next ? 1 : -1)).clamp(1, queue.length);
    position = 0;
  }

  /// The Sonos app replaced the queue with something that is not ours.
  void foreignQueue(String uri) {
    queue
      ..clear()
      ..add(uri);
    track = 1;
    position = 0;
    avUri = 'x-rincon-queue:$rincon#0';
    state = 'PLAYING';
  }

  void tick() {
    if (state == 'PLAYING' && !avUri.startsWith('x-rincon:')) position++;
  }

  /// A member of another speaker's group: its transport points at the
  /// coordinator ([rincon], bare) and always reports PLAYING.
  void pointTo(String rincon) {
    avUri = 'x-rincon:$rincon';
    state = 'PLAYING';
  }

  /// [from] handed its queue and position to this speaker (a delegate or
  /// the new coordinator of what is left of the group) and plays on here.
  void takeOver(SonosTranscript from) {
    queue
      ..clear()
      ..addAll(from.queue);
    track = from.track;
    position = from.position;
    duration = from.duration;
    state = from.state;
    avUri = 'x-rincon-queue:$rincon#0';
    updateId = from.updateId;
  }

  /// Left its group and stopped: a standalone speaker with nothing to play.
  void leaveEmpty() {
    queue.clear();
    track = 0;
    position = 0;
    state = 'STOPPED';
    avUri = 'x-rincon-queue:$rincon#0';
  }

  bool get _radio => avUri.startsWith('x-rincon-mp3radio:');
  bool get _pointer => avUri.startsWith('x-rincon:');

  // ---- HTTP ---------------------------------------------------------------

  Future<void> _handle(HttpRequest request) async {
    _inflight++;
    requests++;
    try {
      if (request.method == 'GET') {
        // The RenderingControl SCPD (the volume range), for any SCPDURL.
        request.response.write(
          '<scpd xmlns="urn:schemas-upnp-org:service-1-0"><serviceStateTable>'
          '<stateVariable><name>Volume</name><allowedValueRange>'
          '<minimum>0</minimum><maximum>100</maximum><step>1</step>'
          '</allowedValueRange></stateVariable></serviceStateTable></scpd>',
        );
        await request.response.close();
        return;
      }
      final body = await utf8.decodeStream(request);
      final action = XmlDocument.parse(body).descendantElements
          .firstWhere((e) => e.name.local == 'Body')
          .childElements
          .first;
      final name = action.name.local;
      final type = request.headers
          .value('soapaction')!
          .replaceAll('"', '')
          .split('#')
          .first;
      final args = {
        for (final c in action.childElements) c.name.local: c.innerText,
      };
      final detail = switch (name) {
        'Seek' => '${args['Unit']} ${args['Target']}',
        'SetAVTransportURI' => args['CurrentURI'],
        'AddURIToQueue' =>
          '${args['EnqueuedURI']} @${args['DesiredFirstTrackNumberEnqueued']}',
        'RemoveTrackRangeFromQueue' =>
          '${args['StartingIndex']}+${args['NumberOfTracks']}',
        'SetPlayMode' => args['NewPlayMode'],
        'SetCrossfadeMode' => args['CrossfadeMode'],
        'SetVolume' => args['DesiredVolume'],
        'SetGroupVolume' => args['DesiredVolume'],
        'DelegateGroupCoordinationTo' =>
          '${args['NewCoordinator']} ${args['RejoinGroup']}',
        _ => null,
      };
      log.add(detail == null ? name : '$name:$detail');
      bodies[name] = args;
      final scripted = faults[name];
      int? fault;
      if (scripted != null && scripted.isNotEmpty) {
        fault = scripted.removeAt(0);
      }
      var out = const <String, String>{};
      try {
        if (fault != null) throw _Fault(fault);
        final hold = holds.remove(name);
        if (hold != null) await Future<void>.delayed(hold);
        out = _apply(name, args);
      } on _Fault catch (f) {
        request.response.statusCode = 500;
        request.response.write(_fault(f.code));
        await request.response.close();
        return;
      }
      after[name]?.call();
      final delay = delays.remove(name);
      if (delay != null) await Future<void>.delayed(delay);
      request.response.write(
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
        '<s:Body><u:${name}Response xmlns:u="$type">'
        '${[for (final e in out.entries) '<${e.key}>${const HtmlEscape(HtmlEscapeMode.element).convert(e.value)}</${e.key}>'].join()}'
        '</u:${name}Response></s:Body></s:Envelope>',
      );
      await request.response.close();
    } on Exception {
      // The client gave up on a delayed reply and closed the socket.
    } finally {
      _inflight--;
    }
  }

  String _fault(int code) =>
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
      '<s:Body><s:Fault><faultcode>s:Client</faultcode>'
      '<faultstring>UPnPError</faultstring><detail>'
      '<UPnPError xmlns="urn:schemas-upnp-org:control-1-0">'
      '<errorCode>$code</errorCode><errorDescription>x</errorDescription>'
      '</UPnPError></detail></s:Fault></s:Body></s:Envelope>';

  void _checkUpdateId(Map<String, String> args) {
    final id = int.tryParse(args['UpdateID'] ?? '') ?? 0;
    if (updateIdEnforced && id != 0 && id != updateId) throw _Fault(701);
  }

  Map<String, String> _apply(String name, Map<String, String> args) {
    switch (name) {
      case 'RemoveAllTracksFromQueue':
        if (queue.isEmpty) throw _Fault(804);
        queue.clear();
        updateId++;
        return const {};
      case 'AddURIToQueue':
        final desired = int.parse(args['DesiredFirstTrackNumberEnqueued']!);
        final at = desired == 0 || desired > queue.length
            ? queue.length
            : desired - 1;
        queue.insert(at, args['EnqueuedURI']!);
        if (at + 1 <= track && queue.length > 1) track++;
        updateId++;
        return {
          'FirstTrackNumberEnqueued': '${at + 1}',
          'NumTracksAdded': '1',
          'NewQueueLength': '${queue.length}',
          'NewUpdateID': '$updateId',
        };
      case 'RemoveTrackRangeFromQueue':
        _checkUpdateId(args);
        final start = int.parse(args['StartingIndex']!);
        final count = int.parse(args['NumberOfTracks']!);
        if (start < 1 || start + count - 1 > queue.length) throw _Fault(402);
        if (start < track && headTrimRefused) throw _Fault(701);
        queue.removeRange(start - 1, start - 1 + count);
        if (start < track) track = (track - count).clamp(1, 1 << 20);
        updateId++;
        return {'NewUpdateID': '$updateId'};
      case 'SetAVTransportURI':
        avUri = args['CurrentURI']!;
        position = 0;
        return const {};
      case 'Seek':
        if (args['Unit'] == 'TRACK_NR') {
          track = int.parse(args['Target']!);
          position = 0;
        } else {
          final p = args['Target']!.split(':').map(int.parse).toList();
          position = p[0] * 3600 + p[1] * 60 + p[2];
        }
        return const {};
      case 'Play':
        state = 'PLAYING';
        return const {};
      case 'Pause':
        state = 'PAUSED_PLAYBACK';
        return const {};
      case 'Stop':
        state = 'STOPPED';
        return const {};
      case 'GetTransportSettings':
        return {'PlayMode': playMode, 'RecQualityMode': 'NOT_IMPLEMENTED'};
      case 'SetPlayMode':
        playMode = args['NewPlayMode']!;
        return const {};
      case 'GetCrossfadeMode':
        return {'CrossfadeMode': crossfade ? '1' : '0'};
      case 'SetCrossfadeMode':
        crossfade = args['CrossfadeMode'] == '1';
        return const {};
      case 'GetOutputFixed':
        return {'CurrentFixed': outputFixed ? '1' : '0'};
      case 'GetVolume':
        return {'CurrentVolume': '$volume'};
      case 'SetVolume':
        volume = int.parse(args['DesiredVolume']!);
        return const {};
      case 'SnapshotGroupVolume':
        return const {};
      case 'GetGroupVolume':
        return {'CurrentVolume': '$groupVolume'};
      case 'SetGroupVolume':
        groupVolume = int.parse(args['DesiredVolume']!);
        return const {};
      case 'BecomeCoordinatorOfStandaloneGroup':
      case 'DelegateGroupCoordinationTo':
        // The topology moves in the test (the `after` hook and the house).
        return const {};
      case 'GetTransportInfo':
        return {
          'CurrentTransportState': state,
          'CurrentTransportStatus': 'OK',
          'CurrentSpeed': '1',
        };
      case 'GetPositionInfo':
        if (_radio || _pointer) {
          // A station has no duration and no RelTime worth reading; a member
          // names its coordinator instead of a track.
          return {
            'Track': _radio ? '1' : memberTrack,
            'TrackDuration': _radio ? '0:00:00' : 'NOT_IMPLEMENTED',
            'TrackMetaData': '',
            'TrackURI': hideTrackUri && _pointer ? '' : avUri,
            'RelTime': 'NOT_IMPLEMENTED',
            'AbsTime': 'NOT_IMPLEMENTED',
            'RelCount': '2147483647',
            'AbsCount': '2147483647',
          };
        }
        return {
          'Track': '$track',
          'TrackDuration': _time(duration),
          'TrackMetaData': '',
          'TrackURI': track >= 1 && track <= queue.length
              ? queue[track - 1]
              : '',
          'RelTime': _time(position),
          'AbsTime': 'NOT_IMPLEMENTED',
          'RelCount': '2147483647',
          'AbsCount': '2147483647',
        };
      case 'GetMediaInfo':
        return {
          'NrTracks': '${queue.length}',
          'MediaDuration': 'NOT_IMPLEMENTED',
          'CurrentURI': avUri,
          'CurrentURIMetaData': '',
          'NextURI': '',
          'NextURIMetaData': '',
          'PlayMedium': 'NETWORK',
          'RecordMedium': 'NOT_IMPLEMENTED',
          'WriteStatus': 'NOT_IMPLEMENTED',
        };
      case 'GetProtocolInfo':
        final sink = this.sink;
        if (sink == null) throw _Fault(401);
        return {'Source': '', 'Sink': sink};
      case 'Browse':
        final start = int.parse(args['StartingIndex']!);
        final count = int.parse(args['RequestedCount']!);
        final items = [
          for (
            var i = start;
            i < queue.length && (count == 0 || i < start + count);
            i++
          )
            i,
        ];
        return {
          'Result':
              '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
              'xmlns:dc="http://purl.org/dc/elements/1.1/" '
              'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
              '${[for (final i in items) '<item id="Q:0/${i + 1}" parentID="Q:0" restricted="true"><dc:title>t</dc:title><upnp:class>object.item.audioItem.musicTrack</upnp:class><res protocolInfo="http-get:*:audio/mpeg:*">${const HtmlEscape(HtmlEscapeMode.element).convert(queue[i])}</res></item>'].join()}'
              '</DIDL-Lite>',
          'NumberReturned': '${items.length}',
          'TotalMatches': '${queue.length}',
          'UpdateID': '$updateId',
        };
    }
    throw _Fault(401);
  }
}

class _Fault implements Exception {
  new(this.code);
  final int code;
}

/// Manual time for a transport whose renderer is a real socket (fake_async
/// cannot pump sockets): [advance] moves the clock and fires due timers, then
/// waits until [transcripts] are quiet.
class ManualTime {
  Duration now = Duration.zero;
  final _timers = <_ManualTimer>[];
  var _seq = 0;

  /// Timers due at the same instant fire newest first (default: oldest).
  var newestFirst = false;

  Timer timer(Duration d, void Function() cb) {
    final t = _ManualTimer(now + d, cb, ++_seq);
    _timers.add(t);
    return t;
  }

  Future<void> advance(Duration d, List<SonosTranscript> transcripts) async {
    final target = now + d;
    for (;;) {
      final due = _timers.where((t) => t.active && t.at <= target).toList()
        ..sort((a, b) {
          final byTime = a.at.compareTo(b.at);
          return byTime != 0
              ? byTime
              : (newestFirst ? b.seq - a.seq : a.seq - b.seq);
        });
      if (due.isEmpty) break;
      final t = due.first;
      now = t.at > now ? t.at : now;
      t
        ..active = false
        ..cb();
      await settle(transcripts);
    }
    now = target;
    await settle(transcripts);
  }
}

/// Waits (real time) until no transcript got a request for two checks.
Future<void> settle(List<SonosTranscript> transcripts) async {
  var stable = 0;
  var last = -1;
  while (stable < 3) {
    await Future<void>.delayed(const Duration(milliseconds: 8));
    final seen = transcripts.fold<int>(0, (a, t) => a + t.requests);
    final idle = transcripts.every((t) => t.idle);
    if (idle && seen == last) {
      stable++;
    } else {
      stable = 0;
    }
    last = seen;
  }
}

class _ManualTimer implements Timer {
  new(this.at, this.cb, this.seq);

  final Duration at;
  final void Function() cb;
  final int seq;
  bool active = true;

  @override
  void cancel() => active = false;
  @override
  bool get isActive => active;
  @override
  int get tick => 0;
}
