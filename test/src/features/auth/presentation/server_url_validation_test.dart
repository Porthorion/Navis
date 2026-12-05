import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations_en.dart';
import 'package:navis/src/features/auth/presentation/server_url_validation.dart';

void main() {
  final l10n = AppLocalizationsEn();

  test('normalizeServerUrl trims whitespace and one trailing slash', () {
    expect(normalizeServerUrl('  https://a.example/  '), 'https://a.example');
    expect(normalizeServerUrl('https://a.example//'), 'https://a.example/');
    expect(normalizeServerUrl('https://a.example/x'), 'https://a.example/x');
  });

  test('parseServerUrl requires a scheme and a host', () {
    expect(parseServerUrl('https://a.example/')?.host, 'a.example');
    expect(parseServerUrl('HTTPS://A.example')?.scheme, 'https');
    expect(parseServerUrl('a.example'), isNull);
    expect(parseServerUrl('a.example:4533'), isNull);
    expect(parseServerUrl('https://'), isNull);
    expect(parseServerUrl(''), isNull);
  });

  test('validateServerUrl', () {
    expect(
      validateServerUrl(null, l10n),
      l10n.loginValidationServerUrlRequired,
    );
    expect(
      validateServerUrl('  ', l10n),
      l10n.loginValidationServerUrlRequired,
    );
    expect(
      validateServerUrl('a.example', l10n),
      l10n.loginValidationServerUrlInvalid,
    );
    expect(
      validateServerUrl('ftp://a.example', l10n),
      l10n.loginValidationServerUrlInvalid,
    );
    expect(validateServerUrl(' HTTP://a.example/ ', l10n), isNull);
    expect(validateServerUrl('https://a.example', l10n), isNull);
  });

  test('isInsecureHttpUrl is true for any http host, any case', () {
    expect(isInsecureHttpUrl('http://a.example'), isTrue);
    expect(isInsecureHttpUrl('HTTP://a.example'), isTrue);
    expect(isInsecureHttpUrl('http://localhost'), isTrue);
    expect(isInsecureHttpUrl('https://a.example'), isFalse);
    expect(isInsecureHttpUrl('a.example'), isFalse);
  });

  group('isInsecureRemoteHttpUrl', () {
    const loopback = [
      'http://localhost',
      'http://LOCALHOST:4533/',
      'http://127.0.0.1',
      'http://127.1.2.3:4533',
      'http://[::1]',
      'http://[::1]:4533/',
      ' HTTP://127.0.0.1/ ',
    ];
    for (final url in loopback) {
      test('loopback is not remote: $url', () {
        expect(isInsecureRemoteHttpUrl(url), isFalse);
      });
    }

    const remote = [
      'http://a.example',
      'http://192.168.1.10:4533',
      'http://10.0.0.5',
      'http://172.16.0.1',
      'http://8.8.8.8',
      'http://navidrome.local',
      'http://127.0.0.1.evil.example',
      'http://localhost.evil.example',
      'http://0.0.0.0',
      'http://[::ffff:8.8.8.8]',
    ];
    for (final url in remote) {
      test('remote over http is flagged: $url', () {
        expect(isInsecureRemoteHttpUrl(url), isTrue);
      });
    }

    test('https and unparseable input are never flagged', () {
      expect(isInsecureRemoteHttpUrl('https://a.example'), isFalse);
      expect(isInsecureRemoteHttpUrl('https://192.168.1.10'), isFalse);
      expect(isInsecureRemoteHttpUrl('a.example'), isFalse);
      expect(isInsecureRemoteHttpUrl(''), isFalse);
    });

    // Pins current behaviour: a trailing dot is not recognised as localhost.
    test('localhost. (trailing dot) is treated as remote', () {
      expect(isInsecureRemoteHttpUrl('http://localhost.'), isTrue);
    });
  });

  test('validateAlternateServerUrl', () {
    const primary = 'https://music.example.com/nd';
    String? check(String? v) => validateAlternateServerUrl(v, primary, l10n);
    expect(check(null), isNull);
    expect(check('  '), isNull);
    expect(check('http://192.168.1.5:4533'), isNull);
    expect(check('nonsense'), l10n.loginValidationServerUrlInvalid);
    expect(check('ftp://192.168.1.5'), l10n.loginValidationServerUrlInvalid);
    expect(check('http://u:p@192.168.1.5'), l10n.loginAlternateUserInfo);
    expect(
      check('https://music.example.com/nd/'),
      l10n.loginAlternateSameAsPrimary,
    );
    expect(
      check('HTTPS://MUSIC.example.com:443/nd'),
      l10n.loginAlternateSameAsPrimary,
    );
  });

  test('looksInternal', () {
    for (final host in [
      '10.0.0.1',
      '172.16.0.1',
      '172.31.255.255',
      '192.168.1.5',
      '169.254.1.1',
      '127.0.0.1',
      '127.9.9.9',
      '::1',
      'fc00::1',
      'fd00::5',
      'fe80::1',
      '[fd00::5]',
      'nas',
      'nas.local',
      'NAS.LAN',
      'router.home.arpa',
      'box.internal',
    ]) {
      expect(looksInternal(host), isTrue, reason: host);
    }
    for (final host in [
      '172.15.0.1',
      '172.32.0.1',
      '8.8.8.8',
      '100.64.0.1', // CGNAT stays external for the login rule
      '100.127.255.255',
      '2001:db8::1',
      '2606:4700::1111',
      'music.example.com',
      'localhostile.example.com',
    ]) {
      expect(looksInternal(host), isFalse, reason: host);
    }
  });
}
