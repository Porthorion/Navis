// ignore_for_file: missing_whitespace_between_adjacent_strings, XML fixtures are written as adjacent literals.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/upnp/last_change.dart';
import 'package:upnp_client/upnp_client.dart';

String fixture(String name) =>
    File('test/fixtures/casting/upnp/$name').readAsStringSync();

/// A NOTIFY body the way a renderer sends it: the LastChange event is XML
/// escaped into the property text.
String notify(String eventInner) {
  final event =
      '<Event xmlns="urn:schemas-upnp-org:metadata-1-0/AVT/">'
      '<InstanceID val="0">$eventInner</InstanceID></Event>';
  final escaped = event
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
  return '<e:propertyset xmlns:e="urn:schemas-upnp-org:event-1-0">'
      '<e:property><LastChange>$escaped</LastChange></e:property>'
      '</e:propertyset>';
}

void main() {
  test('seq 7 track flip: URIs change, no transport state in the event', () {
    final change = parseAvTransportNotify(
      fixture('gmrender_notify_seq7_track_flip.xml'),
    );

    expect(change.transportState, isNull);
    expect(change.currentTrackUri, 'http://192.168.1.89:8765/b.flac');
    expect(change.avTransportUri, 'http://192.168.1.89:8765/b.flac');
    // Present but empty: the queued next was consumed. Absent would be null.
    expect(change.nextUri, '');
    expect(change.actions, isNull);
  });

  test('seq 8 STOPPED carries state and actions only', () {
    final change = parseAvTransportNotify(
      fixture('gmrender_notify_seq8_stopped.xml'),
    );

    expect(change.transportState, TransportState.stopped);
    expect(change.actions, ['PLAY', 'SEEK']);
    expect(change.currentTrackUri, isNull);
    expect(change.nextUri, isNull);
  });

  test('initial event with embedded DIDL metadata still parses', () {
    final change = parseAvTransportNotify(fixture('gmrender_notify_seq1.xml'));

    expect(change.avTransportUri, 'http://192.168.1.89:8765/a.mp3');
  });

  test('a vendor-spelled TransportState is trimmed and case-folded', () {
    final change = parseAvTransportNotify(
      notify('<TransportState val=" playing "/>'),
    );

    expect(change.transportState, TransportState.playing);
  });

  for (final state in [
    TransportState.pausedPlayback,
    TransportState.transitioning,
    TransportState.noMediaPresent,
    TransportState.playing,
  ]) {
    test('transport state ${state.value}', () {
      final change = parseAvTransportNotify(
        notify('<TransportState val="${state.value}"/>'),
      );

      expect(change.transportState, state);
    });
  }

  test('duration and an unknown vendor state', () {
    final change = parseAvTransportNotify(
      notify(
        '<CurrentTrackDuration val="0:03:25"/>'
        '<TransportState val="VENDOR_BUSY"/>'
        '<NextAVTransportURI val="http://h/n.mp3?a=1&amp;b=2"/>',
      ),
    );

    expect(change.trackDuration, const Duration(minutes: 3, seconds: 25));
    expect(change.transportState, isNull);
    expect(change.nextUri, 'http://h/n.mp3?a=1&b=2');
  });

  test('a property set without LastChange is an empty change', () {
    final change = parseAvTransportNotify(
      '<e:propertyset xmlns:e="urn:schemas-upnp-org:event-1-0">'
      '<e:property><Other>x</Other></e:property></e:propertyset>',
    );

    expect(change.transportState, isNull);
    expect(change.currentTrackUri, isNull);
  });

  for (final bad in {
    'not xml': 'garbage <<<',
    'empty': '',
    'wrong root': '<html><body/></html>',
    'inner not xml': notify('').replaceFirst('&lt;Event', 'oops &lt;Event<'),
    'inner wrong root':
        '<e:propertyset xmlns:e="urn:schemas-upnp-org:event-1-0"><e:property>'
        '<LastChange>&lt;Nope/&gt;</LastChange></e:property></e:propertyset>',
    'inner text only':
        '<e:propertyset xmlns:e="urn:schemas-upnp-org:event-1-0"><e:property>'
        '<LastChange>hello</LastChange></e:property></e:propertyset>',
  }.entries) {
    test('malformed (${bad.key}) -> LastChangeFormatException', () {
      expect(
        () => parseAvTransportNotify(bad.value),
        throwsA(isA<LastChangeFormatException>()),
      );
    });
  }

  group('parseUpnpTime', () {
    test('forms seen on renderers', () {
      expect(parseUpnpTime('0:00:50'), const Duration(seconds: 50));
      expect(
        parseUpnpTime('01:02:03.500'),
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 500),
      );
      expect(parseUpnpTime('+0:00:05'), const Duration(seconds: 5));
    });

    test('unknown or unusable values are null', () {
      expect(parseUpnpTime('NOT_IMPLEMENTED'), isNull);
      expect(parseUpnpTime(''), isNull);
      expect(parseUpnpTime(null), isNull);
      expect(parseUpnpTime('1:2'), isNull);
      expect(parseUpnpTime('-0:00:05'), isNull);
    });

    test('absurd hours are null, never a throw or a wrapped Duration', () {
      expect(parseUpnpTime('99999999999999999999:00:00'), isNull);
      expect(parseUpnpTime('1000:00:00'), isNull);
      expect(
        parseUpnpTime('999:59:59'),
        const Duration(hours: 999, minutes: 59, seconds: 59),
      );
    });

    test('an absurd duration in a NOTIFY does not throw', () {
      final change = parseAvTransportNotify(
        notify('<CurrentTrackDuration val="99999999999999999999:00:00"/>'),
      );

      expect(change.trackDuration, isNull);
    });
  });
}
