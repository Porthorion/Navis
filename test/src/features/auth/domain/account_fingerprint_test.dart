import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';

void main() {
  // sha256 of 'https://example.com/music|alice', computed outside Dart.
  const alice =
      '4c45eb6e8177314fcb0f8ae2824967ed9e3a33a9309bfa210c9b7dec94d18157';

  test(
    'letter case, user info, query and spaces do not change the fingerprint',
    () {
      for (final (url, username) in [
        ('https://example.com/music', 'alice'),
        ('HTTPS://Example.com/music', 'Alice'),
        ('https://someone:hidden@example.com/music', 'alice'),
        ('https://example.com/music?t=1&s=2', 'alice '),
      ]) {
        expect(accountFingerprintFor(url, username), alice);
      }
      expect(
        accountFingerprintFor('https://example.com/music', 'bob'),
        isNot(alice),
      );
    },
  );
}
