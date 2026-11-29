import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/utils/connectivity.dart';

ServerConfigModel _config({
  String url = 'https://music.example.com',
  String? alternateUrl = 'http://192.168.1.20:4533',
  bool alternateIsInternal = true,
  bool useLegacyAuth = false,
}) => ServerConfigModel(
  url: url,
  alternateUrl: alternateUrl,
  alternateIsInternal: alternateIsInternal,
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
  useLegacyAuth: useLegacyAuth,
);

void main() {
  const both = [ServerAddressRole.internal, ServerAddressRole.external];
  const awayFirst = [ServerAddressRole.external, ServerAddressRole.internal];

  group('addressOrder', () {
    test('tries home first except cellular-only without a VPN', () {
      final config = _config();
      expect(addressOrder(config, NetworkType.wifi), both);
      expect(addressOrder(config, NetworkType.other), both);
      expect(addressOrder(config, NetworkType.offline), both);
      expect(addressOrder(config, NetworkType.cellular), awayFirst);
      expect(addressOrder(config, NetworkType.cellular, vpn: true), both);
    });

    test('a single address yields the one role of url', () {
      final single = _config(alternateUrl: null, alternateIsInternal: false);
      expect(addressOrder(single, NetworkType.wifi), [
        ServerAddressRole.internal,
      ]);
      expect(addressOrder(single, NetworkType.cellular), [
        ServerAddressRole.internal,
      ]);
      expect(urlFor(single, ServerAddressRole.external), single.url);
    });

    test('legacy auth never resolves to a remote http address', () {
      // The alternate is http on a LAN address: legacy auth would send the
      // password in clear text there.
      final legacy = _config(useLegacyAuth: true);
      expect(addressOrder(legacy, NetworkType.wifi), [
        ServerAddressRole.external,
      ]);
      // Nothing usable left: keep the configured order rather than empty.
      final onlyHttp = _config(
        url: 'http://music.example.com',
        useLegacyAuth: true,
      );
      expect(addressOrder(onlyHttp, NetworkType.wifi), both);
    });
  });

  group('urlFor', () {
    test('maps roles to the right address in both orientations', () {
      final homeAlternate = _config();
      expect(
        urlFor(homeAlternate, ServerAddressRole.internal),
        'http://192.168.1.20:4533',
      );
      expect(
        urlFor(homeAlternate, ServerAddressRole.external),
        'https://music.example.com',
      );
      final outsideAlternate = _config(
        url: 'http://192.168.1.20:4533',
        alternateUrl: 'https://music.example.com',
        alternateIsInternal: false,
      );
      expect(
        urlFor(outsideAlternate, ServerAddressRole.internal),
        'http://192.168.1.20:4533',
      );
      expect(
        urlFor(outsideAlternate, ServerAddressRole.external),
        'https://music.example.com',
      );
    });

    test('keeps a base path that exists on one address only', () {
      final config = _config(
        url: 'https://example.com/navidrome',
        alternateUrl: 'http://192.168.1.20:4533',
      );
      expect(
        urlFor(config, ServerAddressRole.external),
        'https://example.com/navidrome',
      );
      expect(
        urlFor(config, ServerAddressRole.internal),
        'http://192.168.1.20:4533',
      );
    });

    test('a removed alternate falls back to the primary for any role', () {
      final single = _config(alternateUrl: null);
      for (final role in ServerAddressRole.values) {
        expect(urlFor(single, role), single.url);
      }
    });
  });
}
