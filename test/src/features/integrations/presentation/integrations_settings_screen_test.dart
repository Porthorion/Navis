import 'package:navis/src/features/settings/presentation/settings_search.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:drift/drift.dart' show Value;
import 'package:navis/src/features/integrations/presentation/integrations_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_theme.dart';

import 'integrations_test_harness.dart';
import '../../../../helpers/test_theme.dart';

void main() {
  Finder row(IntegrationService s) =>
      find.byKey(ValueKey<String>('integrations-row-${s.key}'));
  final scrobble = find.byKey(const ValueKey('playbackSettingsScrobbleToggle'));

  testWidgets('opens on its search targets', (tester) async {
    for (final item in [
      SettingsSearchItem.onlineServices,
      SettingsSearchItem.scrobbling,
    ]) {
      await pumpIntegrations(tester, focus: item);
      expect(
        find.byWidgetPredicate(
          (w) => w is SettingsSearchTarget && w.item == item,
        ),
        findsOneWidget,
        reason: item.name,
      );
      await tester.pump(const Duration(seconds: 3));
    }
  });

  testWidgets('lists every service once, grouped in order', (tester) async {
    final h = await pumpIntegrations(tester);
    // Heading text, then the services listed under it.
    final groups = <(String, List<IntegrationService>)>[
      ('Discovery', [IntegrationService.deezer]),
      (
        'Listening History',
        [IntegrationService.lastFm, IntegrationService.listenBrainz],
      ),
      (
        'Lyrics & Radio',
        [
          IntegrationService.lrclib,
          IntegrationService.radioMetadata,
          IntegrationService.serverLinkedArtwork,
        ],
      ),
      ('Navis', [IntegrationService.updates, IntegrationService.autoEq]),
    ];
    var previous = tester.getTopLeft(find.text('Online Services')).dy;
    var listed = 0;
    for (final (title, services) in groups) {
      expect(find.text(title), findsOneWidget, reason: title);
      final headingY = tester.getTopLeft(find.text(title)).dy;
      expect(headingY, greaterThan(previous), reason: title);
      previous = headingY;
      for (final service in services) {
        expect(row(service), findsOneWidget, reason: service.key);
        expect(h.service(service), findsOneWidget, reason: service.key);
        final y = tester.getTopLeft(row(service)).dy;
        expect(y, greaterThan(previous), reason: service.key);
        previous = y;
        listed++;
      }
    }
    expect(listed, IntegrationService.values.length);
    // Instant Mix sits under Navis, above the app services.
    expect(
      tester.getTopLeft(find.text('Instant Mix')).dy,
      lessThan(tester.getTopLeft(row(IntegrationService.updates)).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Scrobbling sits under Listening History, after the services', (
    tester,
  ) async {
    await pumpIntegrations(tester);
    expect(
      tester.getTopLeft(scrobble).dy,
      greaterThan(tester.getTopLeft(row(IntegrationService.listenBrainz)).dy),
    );
    expect(
      tester.getTopLeft(scrobble).dy,
      lessThan(tester.getTopLeft(find.text('Lyrics & Radio')).dy),
    );
  });

  testWidgets('each row says how many features are on, or why it is locked', (
    tester,
  ) async {
    await pumpIntegrations(
      tester,
      lastFmBundled: false,
      lastFmApiKey: '',
      seed: (dao) => dao.setIntegrationEnabled('deezer', enabled: false),
    );
    String subtitle(IntegrationService s) =>
        (tester.widget<ListTile>(row(s)).subtitle! as Text).data!;
    expect(subtitle(IntegrationService.deezer), 'No features on');
    expect(
      subtitle(IntegrationService.lastFm),
      'Needs a verified Last.fm API key.',
    );
    expect(
      subtitle(IntegrationService.listenBrainz),
      'Needs a verified ListenBrainz token.',
    );
    expect(
      subtitle(IntegrationService.lrclib),
      '${IntegrationFeature.forService(IntegrationService.lrclib).length} '
      'feature${IntegrationFeature.forService(IntegrationService.lrclib).length == 1 ? '' : 's'} on',
    );
  });

  testWidgets('every service row shows a chevron before its divider and '
      'switch, so it reads as a link to its page (OF2 IN2)', (tester) async {
    final h = await pumpIntegrations(tester);
    for (final service in IntegrationService.values) {
      final tile = row(service);
      expect(tester.widget<ListTile>(tile).onTap, isNotNull);
      final chevron = find.descendant(
        of: tile,
        matching: find.byIcon(Icons.chevron_right),
      );
      expect(chevron, findsOneWidget, reason: service.key);
      final divider = find.descendant(
        of: tile,
        matching: find.byType(VerticalDivider),
      );
      expect(
        tester.getCenter(chevron).dx,
        lessThan(tester.getCenter(divider).dx),
        reason: service.key,
      );
      expect(
        tester.getCenter(divider).dx,
        lessThan(tester.getCenter(h.service(service)).dx),
        reason: service.key,
      );
    }
  });

  for (final (width, scale) in <(double, double)>[(320, 1), (412, 2), (320, 2)])
    testWidgets('service rows fit at ${width.toInt()} wide, text ${scale}x '
        '(OF2 IN2)', (tester) async {
      await pumpIntegrations(tester, size: Size(width, 6000), textScale: scale);
      expect(tester.takeException(), isNull);
      for (final service in IntegrationService.values) {
        final rect = tester.getRect(row(service));
        expect(rect.right, lessThanOrEqualTo(width), reason: service.key);
      }
    });

  testWidgets('a service row opens its page; the switch does not', (
    tester,
  ) async {
    final h = await pumpIntegrations(tester);
    await h.tap(h.service(IntegrationService.serverLinkedArtwork));
    expect(parseDisabledIntegrationKeys((await h.row()).disabledIntegrations), {
      'artwork',
    });
  });

  testWidgets('master off dims the services, not the scrobble switch', (
    tester,
  ) async {
    final h = await pumpIntegrations(
      tester,
      seed: (dao) => dao.setExternalIntegrationsEnabled(enabled: false),
    );
    final master = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey<String>('integrations-master')),
    );
    expect(master.value, isFalse);
    expect(master.onChanged, isNotNull);
    for (final service in IntegrationService.values) {
      expect(h.serviceSwitch(service).onChanged, isNull, reason: service.key);
      expect(
        find.ancestor(of: row(service), matching: find.byType(Opacity)),
        findsOneWidget,
        reason: service.key,
      );
      expect(
        (tester.widget<ListTile>(row(service)).subtitle! as Text).data,
        'Online services are off.',
        reason: service.key,
      );
    }
    // The server switch is not an online service.
    final tile = tester.widget<SwitchListTile>(scrobble);
    expect(tile.onChanged, isNotNull);
    expect(tile.value, isTrue);
    expect(
      find.ancestor(of: scrobble, matching: find.byType(Opacity)),
      findsNothing,
    );
    await h.tap(scrobble);
    expect((await h.row()).scrobbleEnabled, isFalse);
  });

  testWidgets('the master switch writes at once', (tester) async {
    final h = await pumpIntegrations(tester);
    await h.tap(find.byKey(const ValueKey<String>('integrations-master')));
    expect((await h.row()).externalIntegrationsEnabled, isFalse);
  });

  testWidgets('the scrobble switch writes only itself', (tester) async {
    final h = await pumpIntegrations(
      tester,
      seed: (dao) => dao.updateSetupListeningPreferences(
        cachedPlaybackFirst: const Value(true),
        crossfadeDurationSeconds: const Value(9),
      ),
    );
    expect(tester.widget<SwitchListTile>(scrobble).value, isTrue);
    await h.tap(scrobble);
    final row = await h.row();
    expect(row.scrobbleEnabled, isFalse);
    expect(tester.widget<SwitchListTile>(scrobble).value, isFalse);
    // Nothing else in the row moved.
    expect(row.cachedPlaybackFirst, isTrue);
    expect(row.crossfadeDurationSeconds, 9);
    await h.tap(scrobble);
    expect((await h.row()).scrobbleEnabled, isTrue);
  });

  testWidgets('Same Vibes From Search sits under the source and is on', (
    tester,
  ) async {
    final h = await pumpIntegrations(tester);
    final toggle = find.byKey(
      const ValueKey<String>('integrations-same-vibes-from-search'),
    );
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(
      tester.getTopLeft(toggle).dy,
      greaterThan(tester.getTopLeft(find.text('Instant Mix')).dy),
    );
    expect(
      tester.getTopLeft(toggle).dy,
      lessThan(tester.getTopLeft(row(IntegrationService.updates)).dy),
    );
    await h.tap(toggle);
    expect(
      sameVibesFromSearchEnabled((await h.row()).disabledIntegrations),
      isFalse,
    );
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
  });

  group('Instant Mix source', () {
    final mixRow = find.byKey(const ValueKey<String>('integrations-mix-mode'));
    Finder option(PreferredMixMode mode) =>
        find.byKey(ValueKey<String>('integrations-mix-mode-$mode'));
    RadioListTile<PreferredMixMode> tile(
      WidgetTester tester,
      PreferredMixMode mode,
    ) => tester.widget<RadioListTile<PreferredMixMode>>(option(mode));
    String current(WidgetTester tester) =>
        (tester.widget<ListTile>(mixRow).subtitle! as Text).data!;

    testWidgets('hides Last.fm without a key and defaults to Deezer', (
      tester,
    ) async {
      final h = await pumpIntegrations(
        tester,
        lastFmBundled: false,
        lastFmApiKey: '',
      );
      expect(current(tester), 'Same Vibes (Deezer)');
      await h.tap(mixRow);
      expect(option(PreferredMixMode.sameVibesDeezer), findsOneWidget);
      expect(option(PreferredMixMode.legacyInstantMix), findsOneWidget);
      expect(option(PreferredMixMode.sameVibesLastFm), findsNothing);
    });

    testWidgets('with a key offers all three and persists each choice', (
      tester,
    ) async {
      final h = await pumpIntegrations(tester);
      expect(current(tester), 'Same Vibes (Deezer)');

      await h.tap(mixRow);
      await h.tap(option(PreferredMixMode.sameVibesLastFm));
      var row = await h.row();
      expect(row.legacyInstantMixEnabled, isFalse);
      expect(sameVibesLastFmChosen(row.disabledIntegrations), isTrue);
      expect(current(tester), 'Same Vibes (Last.fm)');
      expect(
        h.container.read(preferredMixModeProvider),
        PreferredMixMode.sameVibesLastFm,
      );

      await h.tap(mixRow);
      await h.tap(option(PreferredMixMode.legacyInstantMix));
      row = await h.row();
      expect(row.legacyInstantMixEnabled, isTrue);
      expect(current(tester), 'Server Mix');

      await h.tap(mixRow);
      await h.tap(option(PreferredMixMode.sameVibesDeezer));
      row = await h.row();
      expect(row.legacyInstantMixEnabled, isFalse);
      expect(sameVibesLastFmChosen(row.disabledIntegrations), isFalse);
    });

    testWidgets('a source that is off is disabled with its reason', (
      tester,
    ) async {
      final h = await pumpIntegrations(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(disabledJson: '["deezer"]'),
      );
      // The resolved mode falls to Last.fm.
      expect(current(tester), 'Same Vibes (Last.fm)');
      await h.tap(mixRow);
      expect(tile(tester, PreferredMixMode.sameVibesDeezer).enabled, isFalse);
      expect(tile(tester, PreferredMixMode.sameVibesLastFm).enabled, isTrue);
      expect(find.text('Deezer is off.'), findsOneWidget);
    });

    testWidgets('tapping the shown fallback records it as the choice', (
      tester,
    ) async {
      final h = await pumpIntegrations(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(disabledJson: '["deezer"]'),
      );
      expect(current(tester), 'Same Vibes (Last.fm)');
      await h.tap(mixRow);
      await h.tap(option(PreferredMixMode.sameVibesLastFm));
      expect(
        sameVibesLastFmChosen((await h.row()).disabledIntegrations),
        isTrue,
      );
    });

    testWidgets('tapping the shown Deezer fallback records it too', (
      tester,
    ) async {
      final h = await pumpIntegrations(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(
          disabledJson: '["lastfm","$sameVibesLastFmSettingsKey"]',
        ),
      );
      expect(current(tester), 'Same Vibes (Deezer)');
      await h.tap(mixRow);
      await h.tap(option(PreferredMixMode.sameVibesDeezer));
      expect(
        sameVibesLastFmChosen((await h.row()).disabledIntegrations),
        isFalse,
      );
    });

    testWidgets('master off selects Server Mix and disables the choices', (
      tester,
    ) async {
      final h = await pumpIntegrations(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(master: false),
      );
      expect(current(tester), 'Server Mix');
      await h.tap(mixRow);
      for (final mode in PreferredMixMode.values) {
        expect(tile(tester, mode).enabled, isFalse, reason: mode.name);
      }
    });
  });

  testWidgets('hides update checks where Navis cannot update itself', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final h = await pumpIntegrations(tester);
      expect(h.service(IntegrationService.updates), findsNothing);
      expect(h.service(IntegrationService.autoEq), findsOneWidget);
      expect(find.text('Navis'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  group('golden', () {
    Future<void> seedVerified(AppSettingsDao dao) =>
        dao.updateListenBrainzScrobblingState(
          enabled: true,
          tokenValid: true,
          userName: 'navis-user',
        );

    testWidgets('phone', (tester) async {
      await pumpIntegrations(
        tester,
        seed: seedVerified,
        size: const Size(390, 844),
        theme: testTheme(buildLightTheme(defaultColorSchemeSeedColor)),
      );
      await expectLater(
        find.byType(IntegrationsSettingsScreen),
        matchesGoldenFile('goldens/integrations_settings_phone.png'),
      );
    });

    testWidgets('desktop', (tester) async {
      await pumpIntegrations(
        tester,
        seed: seedVerified,
        size: const Size(1280, 800),
        desktop: true,
        theme: testTheme(buildDarkTheme(defaultColorSchemeSeedColor)),
      );
      await expectLater(
        find.byType(IntegrationsSettingsScreen),
        matchesGoldenFile('goldens/integrations_settings_desktop.png'),
      );
    });
  });
}
