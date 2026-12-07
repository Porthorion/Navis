import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/sonos/zone_group_state.dart';
import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:upnp_client/upnp_client.dart';
import 'package:xml/xml.dart';

import 'sonos_test_support.dart';

String _soap(String inner) =>
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
    '<s:Body>$inner</s:Body></s:Envelope>';

String _escape(String xml) => xml
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

void main() {
  late HttpServer server;
  late Uri location;
  var descriptionStatus = 200;
  late String Function() soapBody;
  var soapStatus = 200;
  final soapActions = <String>[];

  setUp(() async {
    descriptionStatus = 200;
    soapStatus = 200;
    soapActions.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    location = Uri.parse(
      'http://127.0.0.1:${server.port}/xml/device_description.xml',
    );
    soapBody = () => '';
    server.listen((request) async {
      if (request.method == 'GET') {
        request.response.statusCode = descriptionStatus;
        if (descriptionStatus == 200) {
          request.response.write(sonosDescription('RINCON_AA01400', 'Kitchen'));
        }
      } else {
        soapActions.add(request.headers.value('soapaction') ?? '');
        await utf8.decoder.bind(request).join();
        request.response.statusCode = soapStatus;
        request.response.write(soapBody());
      }
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
  });

  test('a ZonePlayer root becomes one Sonos find with the room renderer', () {
    final found = foundRendererOf(
      sonosRoot('RINCON_AA01400', 'Kitchen', location),
    )!;
    expect(found.udn, 'uuid:RINCON_AA01400');
    expect(found.name, 'Kitchen');
    expect(found.location, location);
    expect(found.sonos!.rincon, 'RINCON_AA01400');
    expect(found.sonos!.s1, isFalse);
    // The root keeps the topology service the embedded device lacks.
    expect(found.sonos!.root.services.any((s) => s.type == zgtType), isTrue);
  });

  test('a plain MediaRenderer root has no sonos part', () {
    final root = Device.fromXmlTyped(
      XmlDocument.parse(
        '<device><deviceType>urn:schemas-upnp-org:device:MediaRenderer:1'
        '</deviceType><friendlyName>TV</friendlyName><UDN>uuid:tv</UDN></device>',
      ).rootElement,
      location.toString(),
    );
    final found = foundRendererOf(root)!;
    expect(found.udn, 'uuid:tv');
    expect(found.sonos, isNull);
  });

  test(
    'fetchRenderer keeps the ZonePlayer and rebuilds its renderer',
    () async {
      final io = DartSsdpIo();
      final found = (await io.fetchRenderer(location))!;
      expect(found.sonos!.rincon, 'RINCON_AA01400');
      expect(found.location, location);
      final mr = (await io.fetchMediaRenderer(location))!;
      // Rebuilt with the location URL: SOAP resolves against it.
      expect(mr.url, location.toString());
      expect(mr.description!.udn, 'uuid:RINCON_AA01400_MR');
      expect(mr.avTransport, isNotNull);
    },
  );

  test('a 403 description is a typed forbidden error', () async {
    descriptionStatus = 403;
    await expectLater(
      DartSsdpIo().fetchRenderer(location),
      throwsA(
        isA<DescriptionForbiddenException>().having(
          (e) => e.location,
          'location',
          location,
        ),
      ),
    );
  });

  test(
    'zoneGroupState calls the root topology service and unescapes once',
    () async {
      final payload = zgsPayload([
        (
          coordinator: 'RINCON_AA01400',
          members: [('RINCON_AA01400', 'Kitchen', '127.0.0.1')],
        ),
      ]);
      soapBody = () => _soap(
        '<u:GetZoneGroupStateResponse xmlns:u="$zgtType">'
        '<ZoneGroupState>${_escape(payload)}</ZoneGroupState>'
        '</u:GetZoneGroupStateResponse>',
      );
      final io = DartSsdpIo();
      final found = (await io.fetchRenderer(location))!;
      final text = await io.zoneGroupState(found);
      expect(soapActions.single, '"$zgtType#GetZoneGroupState"');
      expect(parseZoneGroupState(text).rooms.single.name, 'Kitchen');
    },
  );

  test(
    'zoneGroupState passes a double-escaped payload on for the parser',
    () async {
      final payload = zgsPayload([
        (
          coordinator: 'RINCON_AA01400',
          members: [('RINCON_AA01400', 'Kitchen', '127.0.0.1')],
        ),
      ]);
      soapBody = () => _soap(
        '<u:GetZoneGroupStateResponse xmlns:u="$zgtType">'
        '<ZoneGroupState>${_escape(_escape(payload))}</ZoneGroupState>'
        '</u:GetZoneGroupStateResponse>',
      );
      final io = DartSsdpIo();
      final found = (await io.fetchRenderer(location))!;
      final text = await io.zoneGroupState(found);
      expect(parseZoneGroupState(text).rooms.single.name, 'Kitchen');
    },
  );

  test('a fault 501 surfaces as UPnPException 501', () async {
    soapStatus = 500;
    soapBody = () => _soap(
      '<s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring>'
      '<detail><UPnPError xmlns="urn:schemas-upnp-org:control-1-0">'
      '<errorCode>501</errorCode></UPnPError></detail></s:Fault>',
    );
    final io = DartSsdpIo();
    final found = (await io.fetchRenderer(location))!;
    await expectLater(
      io.zoneGroupState(found),
      throwsA(isA<UPnPException>().having((e) => e.errorCode, 'code', 501)),
    );
  });
}
