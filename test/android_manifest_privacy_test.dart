import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

void main() {
  final manifest = XmlDocument.parse(
    File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
  );
  test('application disables backup and declares extraction rules', () {
    final app = manifest.findAllElements('application').single;
    expect(app.getAttribute('android:allowBackup'), 'false');
    expect(
      app.getAttribute('android:dataExtractionRules'),
      '@xml/data_extraction_rules',
    );
    final rules = XmlDocument.parse(
      File('android/app/src/main/res/xml/data_extraction_rules.xml')
          .readAsStringSync(),
    );
    for (final kind in ['cloud-backup', 'device-transfer']) {
      final exclusions = rules
          .findAllElements(kind)
          .single
          .findElements('exclude');
      expect(
        exclusions.map((entry) => entry.getAttribute('domain')),
        unorderedEquals(['root', 'file', 'database', 'sharedpref', 'external']),
      );
      expect(
        exclusions.every((entry) => entry.getAttribute('path') == '.'),
        isTrue,
      );
    }
  });
  test('mailto handlers are visible to url_launcher', () {
    final intents = manifest
        .findAllElements('queries')
        .single
        .findElements('intent');
    expect(
      intents.any(
        (intent) =>
            intent
                .findElements('action')
                .any(
                  (action) =>
                      action.getAttribute('android:name') ==
                      'android.intent.action.SENDTO',
                ) &&
            intent
                .findElements('data')
                .any((data) => data.getAttribute('android:scheme') == 'mailto'),
      ),
      isTrue,
    );
  });
  test('casting needs the Wi-Fi, wake and multicast permissions only', () {
    final permissions = manifest
        .findAllElements('uses-permission')
        .map((e) => e.getAttribute('android:name'))
        .toSet();
    expect(
      permissions,
      containsAll([
        'android.permission.ACCESS_WIFI_STATE',
        'android.permission.WAKE_LOCK',
        'android.permission.CHANGE_WIFI_MULTICAST_STATE',
      ]),
    );
    // The local-network runtime permission is not needed yet (phase 5).
    expect(
      permissions,
      isNot(
        anyOf(
          contains('android.permission.NEARBY_WIFI_DEVICES'),
          contains('android.permission.ACCESS_LOCAL_NETWORK'),
        ),
      ),
    );
    final kotlin = File(
      'android/app/src/main/kotlin/com/navis/app/navis/MainActivity.kt',
    ).readAsStringSync();
    // The cast Wi-Fi lock comes with a CPU wake lock; discovery has its own
    // multicast lock, both on the one power channel.
    expect(kotlin, contains('PARTIAL_WAKE_LOCK, "navis:cast"'));
    expect(kotlin, contains('createMulticastLock("navis:ssdp")'));
    // The wake lock times out (re-armed on every acquire). Engine cleanup
    // drops only the discovery lock: the cached audio_service engine keeps a
    // cast running after the activity goes.
    expect(kotlin, contains('wake.acquire(CAST_WAKE_LOCK_TIMEOUT_MS)'));
    final cleanup = RegExp(
      r'override fun cleanUpFlutterEngine\(flutterEngine: FlutterEngine\) \{([\s\S]*?)\n    \}',
    ).firstMatch(kotlin)!.group(1)!;
    expect(cleanup, contains('releaseMulticastLock()'));
    expect(cleanup, isNot(contains('releaseCastWifiLock')));
    final release = RegExp(r'fun releaseCastWifiLock\(\)\s*\{([\s\S]*?)\n\s*\}')
        .firstMatch(kotlin)!
        .group(1)!;
    expect('runCatching'.allMatches(release), hasLength(2));
    // Dart can't release once the engine is gone (task swiped, then the cast
    // ends): the engine-destroy hook releases the cast locks natively.
    expect(
      kotlin,
      contains('addEngineLifecycleListener(CastLockEngineListener {'),
    );
    final service = manifest
        .findAllElements('service')
        .where((e) => e.getAttribute('android:foregroundServiceType') != null)
        .map((e) => e.getAttribute('android:foregroundServiceType'));
    expect(service, everyElement('mediaPlayback'));
    expect(service, isNotEmpty);
  });
}
