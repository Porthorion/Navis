import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/data/linux_mpris_identity.dart';
import 'package:navis/src/utils/linux_runtime_app_id.dart';

void main() {
  test('the default app id keeps the stock MPRIS identity', () {
    for (final id in <String?>[null, 'com.navis.app.navis']) {
      final identity = MprisIdentity.forAppId(id);
      expect(identity.busName, 'org.mpris.MediaPlayer2.navis');
      expect(identity.identity, 'Navis');
      expect(identity.desktopEntry, isNull);
    }
  });

  test(
    'a suffixed app id gets its own bus name, Identity and DesktopEntry',
    () {
      final identity = MprisIdentity.forAppId('com.navis.app.navis.dev');
      expect(identity.busName, 'org.mpris.MediaPlayer2.navis_dev');
      expect(identity.identity, 'Navis Dev');
      expect(identity.desktopEntry, 'com.navis.app.navis.dev');
      expect(
        identity.fallbackBusName(42),
        'org.mpris.MediaPlayer2.navis_dev.instance42',
      );
    },
  );

  test('the default identity keeps the stock instance fallback name', () {
    expect(
      MprisIdentity.forAppId(null).fallbackBusName(42),
      'org.mpris.MediaPlayer2.navis.instance42',
    );
  });

  test('underscores in the suffix are accepted like CMake does', () {
    final identity = MprisIdentity.forAppId('com.navis.app.navis.dev_x');
    expect(identity.busName, 'org.mpris.MediaPlayer2.navis_dev_x');
    expect(identity.identity, 'Navis Dev X');
    expect(identity.desktopEntry, 'com.navis.app.navis.dev_x');
  });

  test('unrecognised or unsafe ids fall back to the default identity', () {
    for (final id in [
      '',
      'org.other.app',
      'com.navis.app.navis.',
      'com.navis.app.navis.Dev',
      'com.navis.app.navis.dev;rm',
      'com.navis.app.navisdev',
      // CMake rejects these suffixes, so no build carries them.
      'com.navis.app.navis.dev.two',
      'com.navis.app.navis.1dev',
      'com.navis.app.navis._dev',
    ]) {
      expect(
        MprisIdentity.forAppId(id).busName,
        'org.mpris.MediaPlayer2.navis',
        reason: id,
      );
    }
  });

  test('the runtime app id is null without a GApplication (flutter test)', () {
    expect(linuxRuntimeApplicationId(), isNull);
  });
}
