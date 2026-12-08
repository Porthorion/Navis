import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

/// A plist's top-level dict as key -> value element.
Map<String, XmlElement> _plist(String path) {
  final dict = XmlDocument.parse(File(path).readAsStringSync())
      .findAllElements('dict')
      .first;
  final items = dict.childElements.toList();
  return {
    for (var i = 0; i + 1 < items.length; i += 2)
      items[i].innerText: items[i + 1],
  };
}

void main() {
  test('iOS allows local networking and says why, without arbitrary loads', () {
    final plist = _plist('ios/Runner/Info.plist');
    expect(
      plist['NSLocalNetworkUsageDescription']!.innerText,
      'Navis connects to music servers, TVs and speakers on your local '
      'network.',
    );
    final ats = plist['NSAppTransportSecurity']!.childElements.toList();
    final keys = {
      for (var i = 0; i + 1 < ats.length; i += 2)
        ats[i].innerText: ats[i + 1].name.local,
    };
    expect(keys['NSAllowsLocalNetworking'], 'true');
    expect(keys['NSAllowsArbitraryLoads'], 'false');
    // UPnP discovers by SSDP (UDP 1900, no Bonjour); Google Cast discovery
    // browses _googlecast._tcp, which iOS only allows when it is listed here.
    // The multicast entitlement still waits for O62.
    expect(
      plist['NSBonjourServices']!
          .findElements('string')
          .map((e) => e.innerText),
      ['_googlecast._tcp'],
    );
  });

  test('macOS Release can listen for the cast media server', () {
    final plist = _plist('macos/Runner/Release.entitlements');
    expect(plist['com.apple.security.network.server']!.name.local, 'true');
    expect(plist['com.apple.security.network.client']!.name.local, 'true');
  });
}
