// ignore_for_file: missing_whitespace_between_adjacent_strings, async_return_with_no_await, XML fixtures are written as adjacent literals.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

const _avt = 'urn:schemas-upnp-org:service:AVTransport:1';
const _rc = 'urn:schemas-upnp-org:service:RenderingControl:1';
const _cm = 'urn:schemas-upnp-org:service:ConnectionManager:1';

/// A renderer over loopback HTTP: description, SCPD and SOAP control. The
/// package builds one HttpClient per action, so a real socket is the seam.
class FakeRenderer {
  late final HttpServer server;
  final calls = <String>[];
  final args = <String, Map<String, String>>{};
  final responses = <String, String>{};
  final faults = <String, int>{};
  final stalled = <String>{};
  final release = Completer<void>();
  int scpdFetches = 0;
  String volumeRange =
      '<allowedValueRange><minimum>0</minimum><maximum>60</maximum>'
      '<step>2</step></allowedValueRange>';
  String? rawReply;
  String avEventSub = '/av/event';
  String rcScpd = '/rc/scpd.xml';
  String avControl = '/av/control';
  bool noServices = false;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(server.forEach(_handle));
  }

  Future<void> stop() async {
    if (!release.isCompleted) release.complete();
    await server.close(force: true);
  }

  String get base => 'http://127.0.0.1:${server.port}';

  MediaRenderer renderer({String? urlBase}) {
    final root = XmlDocument.parse(_description()).rootElement;
    return MediaRenderer.fromXml(
      root.getElement('device')!,
      '$base/desc.xml',
      urlBase ?? '$base/desc.xml',
    );
  }

  String _description() =>
      '''
<root xmlns="urn:schemas-upnp-org:device-1-0"><device>
<deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
<friendlyName>Fake</friendlyName><UDN>uuid:fake-1</UDN>
${noServices ? '' : _services()}
</device></root>''';

  String _services() =>
      '''
<serviceList>
<service><serviceType>$_avt</serviceType><serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
<SCPDURL>/av/scpd.xml</SCPDURL><controlURL>$avControl</controlURL><eventSubURL>$avEventSub</eventSubURL></service>
<service><serviceType>$_rc</serviceType><serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>
<SCPDURL>$rcScpd</SCPDURL><controlURL>/rc/control</controlURL><eventSubURL>/rc/event</eventSubURL></service>
<service><serviceType>$_cm</serviceType><serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId>
<SCPDURL>/cm/scpd.xml</SCPDURL><controlURL>/cm/control</controlURL><eventSubURL>/cm/event</eventSubURL></service>
</serviceList>''';

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    if (request.method == 'GET' && path == '/rc/scpd.xml') {
      scpdFetches++;
      request.response.write(
        '<scpd xmlns="urn:schemas-upnp-org:service-1-0"><serviceStateTable>'
        '<stateVariable><name>Mute</name><dataType>boolean</dataType>'
        '</stateVariable>'
        '<stateVariable><name>Volume</name><dataType>ui2</dataType>'
        '$volumeRange</stateVariable>'
        '</serviceStateTable></scpd>',
      );
      return request.response.close();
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
    calls.add(name);
    args[name] = {
      for (final c in action.childElements) c.name.local: c.innerText,
    };
    if (stalled.contains(name)) await release.future;
    if (rawReply != null) {
      request.response.write(rawReply);
      return request.response.close();
    }
    final fault = faults[name];
    if (fault != null) {
      request.response.statusCode = 500;
      request.response.write(
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
        '<s:Body><s:Fault><faultcode>s:Client</faultcode>'
        '<faultstring>UPnPError</faultstring><detail>'
        '<UPnPError xmlns="urn:schemas-upnp-org:control-1-0">'
        '<errorCode>$fault</errorCode><errorDescription>x</errorDescription>'
        '</UPnPError></detail></s:Fault></s:Body></s:Envelope>',
      );
      return request.response.close();
    }
    request.response.write(
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
      '<s:Body><u:${name}Response xmlns:u="$type">'
      '${responses[name] ?? ''}</u:${name}Response></s:Body></s:Envelope>',
    );
    return request.response.close();
  }
}

void main() {
  late FakeRenderer fake;
  late RendererClient client;

  setUp(() async {
    fake = FakeRenderer();
    await fake.start();
    client = RendererClient(
      fake.renderer(),
      timeout: const Duration(milliseconds: 400),
    );
  });
  tearDown(() => fake.stop());

  test('the default cap is 3 s', () {
    expect(RendererClient(fake.renderer()).timeout, const Duration(seconds: 3));
  });

  test('resolves eventSubUrl against the description location', () {
    expect(client.eventSubUrl, Uri.parse('${fake.base}/av/event'));
  });

  group('eventSubUrl is only ever a same-origin http URL', () {
    for (final (name, value, ok) in [
      ('empty', '', false),
      ('blank', '   ', false),
      ('another host', 'http://203.0.113.9/x', false),
      ('https', 'https://127.0.0.1/x', false),
      ('another scheme', 'ftp://127.0.0.1/x', false),
      ('unparsable', 'http://[bad', false),
      ('another port', 'http://127.0.0.1:9/other', false),
      ('relative', 'ev', true),
    ]) {
      test(name, () {
        fake.avEventSub = value;

        final url = RendererClient(fake.renderer()).eventSubUrl;

        expect(url == null, !ok);
      });
    }
  });

  test('an absolute same-origin eventSubUrl is kept', () {
    fake.avEventSub = '${fake.base}/other';

    expect(
      RendererClient(fake.renderer()).eventSubUrl,
      Uri.parse('${fake.base}/other'),
    );
  });

  test('an SCPDURL off the description origin is never fetched', () async {
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var hits = 0;
    other.listen((r) {
      hits++;
      r.response.close();
    });
    addTearDown(() async => other.close(force: true));
    fake.rcScpd = 'http://127.0.0.1:${other.port}/rc/scpd.xml';

    // The fake has no Volume value; only where the SCPD GET went matters.
    await RendererClient(fake.renderer()).volume().catchError((_) => 0.0);

    expect(hits, 0);
    expect(fake.scpdFetches, 0);
  });

  test('a URLBase on another host cannot move eventSubUrl off the '
      'description host', () {
    fake.avEventSub = '/ev';

    final url = RendererClient(fake.renderer(urlBase: 'http://203.0.113.9/'))
        .eventSubUrl;

    expect(url, isNull);
  });

  group('raw actions (Sonos queue calls)', () {
    test(
      'avAction sends InstanceID first, then the arguments in order',
      () async {
        fake.responses['AddURIToQueue'] = '<NewUpdateID>7</NewUpdateID>';

        final out = await client.avAction('AddURIToQueue', {
          'EnqueuedURI': 'http://x/a',
          'DesiredFirstTrackNumberEnqueued': '1',
        });

        expect(out['NewUpdateID'], '7');
        expect(fake.args['AddURIToQueue']!.keys, [
          'InstanceID',
          'EnqueuedURI',
          'DesiredFirstTrackNumberEnqueued',
        ]);
        expect(fake.args['AddURIToQueue']!['InstanceID'], '0');
      },
    );

    test('avAction keeps the origin rule and the typed errors', () async {
      fake.avControl = 'http://203.0.113.9/av/control';
      final off = await failure0(
        () => RendererClient(fake.renderer()).avAction('Seek', const {}),
      );
      expect(off.kind, RendererErrorKind.io);
      expect(fake.calls, isEmpty);

      fake.avControl = '/av/control';
      fake.faults['RemoveAllTracksFromQueue'] = 804;
      final fault = await failure0(
        () => client.avAction('RemoveAllTracksFromQueue', const {}),
      );
      expect((fault.kind, fault.code), (RendererErrorKind.rejected, 804));
    });

    test('browse without a ContentDirectory is notImplemented', () async {
      final e = await failure0(() => client.browse(const {}));
      expect(e.kind, RendererErrorKind.notImplemented);
      expect(fake.calls, isEmpty);
    });
  });

  group('controlURL stays on the description scheme, host and port', () {
    for (final (name, control) in [
      ('another host', 'http://203.0.113.9/av/control'),
      ('another port', 'http://127.0.0.1:9/av/control'),
      ('another scheme', 'https://127.0.0.1/av/control'),
    ]) {
      test('$name is refused as io without a request', () async {
        fake.avControl = control;
        final c = RendererClient(fake.renderer());

        final e = await failure0(c.play);

        expect(e.kind, RendererErrorKind.io);
        expect(e.message, contains('controlURL names another host'));
        expect(fake.calls, isEmpty);
      });
    }

    test('an absolute controlURL on the same origin works', () async {
      fake.avControl = '${fake.base}/av/control';

      await RendererClient(fake.renderer()).play();

      expect(fake.calls, ['Play']);
    });

    test('a URLBase on another host cannot redirect any service', () async {
      final c = RendererClient(fake.renderer(urlBase: 'http://127.0.0.1:9/'));

      for (final call in [c.play, c.volume, c.sinkProtocols]) {
        final e = await failure0(call);
        expect(e.kind, RendererErrorKind.io);
        expect(e.message, contains('controlURL names another host'));
      }
      expect(fake.calls, isEmpty);
    });
  });

  group('cappedRendererCall', () {
    test('types failures and caps the call for any caller', () async {
      const cap = Duration(milliseconds: 50);
      Future<RendererException> failed(Future<void> Function() f) async {
        try {
          await cappedRendererCall('X', cap, f);
        } on RendererException catch (e) {
          return e;
        }
        fail('expected a RendererException');
      }

      expect(await cappedRendererCall('X', cap, () async => 7), 7);
      expect(
        (await failed(() => Completer<void>().future)).kind,
        RendererErrorKind.timeout,
      );
      expect(
        (await failed(() => throw UPnPException(errorCode: 401))).kind,
        RendererErrorKind.notImplemented,
      );
      expect(
        (await failed(() => throw const FormatException())).kind,
        RendererErrorKind.io,
      );
    });
  });

  test('a renderer without services fails typed as notImplemented', () async {
    fake.noServices = true;
    final bare = RendererClient(fake.renderer());

    expect((await failure0(bare.play)).kind, RendererErrorKind.notImplemented);
    expect(
      (await failure0(bare.volume)).kind,
      RendererErrorKind.notImplemented,
    );
    expect(bare.eventSubUrl, isNull);
  });

  test('seek clamps a negative position to zero', () async {
    await client.seek(const Duration(seconds: -5));

    expect(fake.args['Seek']!['Target'], '0:00:00');
  });

  test('a long reply body is capped in the exception message', () async {
    fake.rawReply = 'x' * 5000;

    final error = await failure0(() => client.play());

    expect(error.message!.length, lessThanOrEqualTo(500));
  });

  test(
    'setUri, setNext, play, pause, stop and seek send the right args',
    () async {
      await client.setUri('http://h/a.mp3?x=1&y=2', '<DIDL-Lite/>');
      await client.setNext('http://h/b.mp3', '<DIDL-Lite id="b"/>');
      await client.play();
      await client.pause();
      await client.seek(const Duration(hours: 1, minutes: 2, seconds: 3));
      await client.stop();

      expect(fake.calls, [
        'SetAVTransportURI',
        'SetNextAVTransportURI',
        'Play',
        'Pause',
        'Seek',
        'Stop',
      ]);
      expect(fake.args['SetAVTransportURI'], {
        'InstanceID': '0',
        'CurrentURI': 'http://h/a.mp3?x=1&y=2',
        'CurrentURIMetaData': '<DIDL-Lite/>',
      });
      expect(fake.args['SetNextAVTransportURI']!['NextURI'], 'http://h/b.mp3');
      expect(fake.args['Play']!['Speed'], '1');
      expect(fake.args['Seek'], {
        'InstanceID': '0',
        'Unit': 'REL_TIME',
        'Target': '1:02:03',
      });
    },
  );

  test('positionInfo parses times and tolerates NOT_IMPLEMENTED', () async {
    fake.responses['GetPositionInfo'] =
        '<Track>1</Track><TrackDuration>0:01:00</TrackDuration>'
        '<TrackURI>http://h/b.flac</TrackURI><RelTime>0:00:57</RelTime>';
    var info = await client.positionInfo();
    expect(info.position, const Duration(seconds: 57));
    expect(info.duration, const Duration(minutes: 1));
    expect(info.trackUri, 'http://h/b.flac');

    fake.responses['GetPositionInfo'] =
        '<TrackDuration>NOT_IMPLEMENTED</TrackDuration><RelTime>x</RelTime>';
    info = await client.positionInfo();
    expect(info.position, isNull);
    expect(info.duration, isNull);
    expect(info.trackUri, isNull);
  });

  test('transportInfo, mediaInfo and actions', () async {
    fake.responses['GetTransportInfo'] =
        '<CurrentTransportState>PAUSED_PLAYBACK</CurrentTransportState>'
        '<CurrentTransportStatus>OK</CurrentTransportStatus>'
        '<CurrentSpeed>1</CurrentSpeed>';
    fake.responses['GetMediaInfo'] =
        '<NrTracks>1</NrTracks><CurrentURI>http://h/a</CurrentURI>'
        '<NextURI>http://h/b</NextURI>';
    fake.responses['GetCurrentTransportActions'] =
        '<Actions>Play, Stop,Seek</Actions>';

    expect(
      (await client.transportInfo()).currentTransportState,
      TransportState.pausedPlayback,
    );
    final media = await client.mediaInfo();
    expect(media.currentUri, 'http://h/a');
    expect(media.nextUri, 'http://h/b');
    expect(await client.actions(), ['Play', 'Stop', 'Seek']);
  });

  test('sinkProtocols parses the ConnectionManager list', () async {
    fake.responses['GetProtocolInfo'] =
        '<Source></Source><Sink>http-get:*:audio/mpeg:*,bad,'
        'http-get:*:audio/x-flac:*</Sink>';

    final sink = await client.sinkProtocols();

    expect(sink.map((e) => e.contentFormat), ['audio/mpeg', 'audio/x-flac']);
  });

  group('volume maps onto the SCPD allowedValueRange', () {
    test(
      '0..60 step 2: fraction to device units, snapped and clamped',
      () async {
        await client.setVolume(0.5);
        expect(fake.args['SetVolume']!['DesiredVolume'], '30');
        await client.setVolume(0.51);
        expect(fake.args['SetVolume']!['DesiredVolume'], '30');
        await client.setVolume(7);
        expect(fake.args['SetVolume']!['DesiredVolume'], '60');
        await client.setVolume(-1);
        expect(fake.args['SetVolume']!['DesiredVolume'], '0');
        expect(fake.args['SetVolume']!['Channel'], 'Master');
      },
    );

    test('getVolume maps device units back to 0..1', () async {
      fake.responses['GetVolume'] = '<CurrentVolume>15</CurrentVolume>';
      expect(await client.volume(), 0.25);
      fake.responses['GetVolume'] = '<CurrentVolume>999</CurrentVolume>';
      expect(await client.volume(), 1);
    });

    test(
      '1.0 reaches the max when the step does not divide the range',
      () async {
        fake.volumeRange =
            '<allowedValueRange><minimum>0</minimum><maximum>10</maximum>'
            '<step>3</step></allowedValueRange>';
        await client.setVolume(1);
        expect(fake.args['SetVolume']!['DesiredVolume'], '10');
      },
    );

    test('small steps from a read level leave a coarse unit', () async {
      fake.volumeRange =
          '<allowedValueRange><minimum>0</minimum><maximum>10</maximum>'
          '</allowedValueRange>';
      Future<double> read(String raw) {
        fake.responses['GetVolume'] = '<CurrentVolume>$raw</CurrentVolume>';
        return client.volume();
      }

      final sent = <String>[];
      var raw = '5';
      for (var i = 0; i < 4; i++) {
        await client.setVolume(await read(raw) - 0.05);
        sent.add(raw = fake.args['SetVolume']!['DesiredVolume']!);
      }
      expect(sent.last, '3', reason: '$sent');
      // Its own remote moved it: the last fraction set no longer counts.
      expect(await read('1'), 0.1);
    });

    test('a non-zero minimum', () async {
      fake.volumeRange =
          '<allowedValueRange><minimum>10</minimum><maximum>50</maximum>'
          '</allowedValueRange>';
      await client.setVolume(0.5);
      expect(fake.args['SetVolume']!['DesiredVolume'], '30');
      fake.responses['GetVolume'] = '<CurrentVolume>30</CurrentVolume>';
      expect(await client.volume(), 0.5);
    });

    test('a renderer coarser than it declares still moves step by step, and '
        'its own remote still counts', () async {
      // 15 real steps, rounded down, reported on an undeclared 0..100.
      fake.volumeRange = '';
      var unit = 8;
      Future<double> read() {
        final raw = unit * 100 ~/ 15;
        fake.responses['GetVolume'] = '<CurrentVolume>$raw</CurrentVolume>';
        return client.volume();
      }

      Future<void> set(double fraction) async {
        await client.setVolume(fraction);
        unit = int.parse(fake.args['SetVolume']!['DesiredVolume']!) * 15 ~/ 100;
      }

      for (var i = 0; i < 6; i++) {
        await set(await read() + 0.05);
      }
      expect(unit, greaterThanOrEqualTo(11));

      // Moved back by its remote after the write was seen to land.
      unit = 3;
      await read();
      await set(0.29);
      expect(await read(), closeTo(0.26, 1e-9));
      unit = 3;
      expect(await read(), closeTo(0.2, 1e-9));

      // Far from what was written: never the written level.
      await set(0.6);
      unit = 3;
      expect(await read(), closeTo(0.2, 1e-9));
    });

    test('a failed set is never the level', () async {
      fake.volumeRange = '';
      for (final (raw, asked) in const [(5, 0.0), (30, 0.39)]) {
        fake.responses['GetVolume'] = '<CurrentVolume>$raw</CurrentVolume>';
        await client.volume();
        fake.faults['SetVolume'] = 501;
        await expectLater(
          client.setVolume(asked),
          throwsA(isA<RendererException>()),
        );
        fake.faults.remove('SetVolume');
        expect(await client.volume(), raw / 100);
      }
    });

    test('no range declared falls back to 0..100', () async {
      fake.volumeRange = '';
      await client.setVolume(0.33);
      expect(fake.args['SetVolume']!['DesiredVolume'], '33');
    });

    test('the SCPD is fetched once', () async {
      fake.responses['GetVolume'] = '<CurrentVolume>3</CurrentVolume>';
      await client.setVolume(0.1);
      await client.setVolume(0.2);
      await client.volume();
      expect(fake.scpdFetches, 1);
    });
  });

  group('error typing', () {
    for (final (code, kind) in [
      (401, RendererErrorKind.notImplemented),
      (602, RendererErrorKind.notImplemented),
      (501, RendererErrorKind.transient),
      (701, RendererErrorKind.transient),
      (714, RendererErrorKind.rejected),
      (710, RendererErrorKind.rejected),
    ]) {
      test('UPnP $code is $kind', () async {
        fake.faults['SetNextAVTransportURI'] = code;

        final error = await failure0(() => client.setNext('u', ''));

        expect(error.kind, kind);
        expect(error.code, code);
        expect(error.action, 'SetNextAVTransportURI');
      });
    }

    test('a stalled renderer times out at the cap, not at 30 s', () async {
      fake.stalled.add('Pause');
      final watch = Stopwatch()..start();

      final error = await failure0(() => client.pause());

      expect(error.kind, RendererErrorKind.timeout);
      expect(error.code, isNull);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('a connection failure and a garbled reply are io errors', () async {
      fake.rawReply = 'not soap';
      expect((await failure0(() => client.play())).kind, RendererErrorKind.io);

      final dead = RendererClient(fake.renderer());
      await fake.server.close(force: true);
      expect((await failure0(dead.stop)).kind, RendererErrorKind.io);
    });
  });
}

Future<RendererException> failure0(Future<void> Function() call) async {
  try {
    await call();
  } on RendererException catch (e) {
    return e;
  }
  fail('expected a RendererException');
}
