import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';

Map<String, Object?> _octo({Object? code = 40, Object? message = 'Missing'}) =>
    {
      'status': 'failed',
      'version': '1.16.1',
      'error': {'code': code, 'message': message},
    };

void main() {
  test(
    'weak fingerprint round-trips through storage and equals a fresh parse',
    () {
      final fresh = serverFingerprintFromEnvelope(_octo());
      expect(canIdentifyServer(fresh), isTrue);
      expect(
        storedServerFingerprint(withStoredServerFingerprint(null, fresh)),
        fresh,
      );
    },
  );

  test(
    'an old three-key Navidrome row still equals a fresh Navidrome parse',
    () {
      final old = jsonEncode({
        'serverFingerprint': {
          'type': 'navidrome',
          'serverVersion': '0.53.3',
          'openSubsonic': true,
        },
      });
      final fresh = serverFingerprintFromEnvelope({
        'status': 'failed',
        'version': '1.16.1',
        'type': 'navidrome',
        'serverVersion': '0.53.3',
        'openSubsonic': true,
        'error': {'code': 40, 'message': 'x'},
      });
      expect(storedServerFingerprint(old), fresh);
      expect(fresh.version, isNull);
      expect(fresh.error, isNull);
    },
  );

  test('an int and a string error code fold to the same fingerprint', () {
    expect(
      serverFingerprintFromEnvelope(_octo(code: 40)),
      serverFingerprintFromEnvelope(_octo(code: '40')),
    );
  });

  for (final (name, envelope) in [
    ('empty message', _octo(message: '')),
    ('long message', _octo(message: 'x' * 201)),
    ('missing message', _octo(message: null)),
    ('no error', {'status': 'ok', 'version': '1.16.1'}),
    ('empty names', {'status': 'ok', 'type': '', 'serverVersion': ''}),
    (
      'no version',
      {
        'status': 'failed',
        'error': {'code': 40, 'message': 'm'},
      },
    ),
  ]) {
    test('$name is unidentifiable', () {
      expect(
        canIdentifyServer(serverFingerprintFromEnvelope(envelope)),
        isFalse,
      );
    });
  }

  test('empty names fall back to the weak fingerprint', () {
    final fingerprint = serverFingerprintFromEnvelope({
      ..._octo(),
      'type': '',
      'serverVersion': '',
    });
    expect(fingerprint.type, isNull);
    expect(fingerprint.error, isNotNull);
    expect(canIdentifyServer(fingerprint), isTrue);
  });
}
