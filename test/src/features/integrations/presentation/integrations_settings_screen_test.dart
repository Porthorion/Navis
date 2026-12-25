import 'dart:async';

import 'package:dio/dio.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/lastfm_api_client.dart';
import 'package:navis/src/api/listenbrainz_api_client.dart';
import 'package:navis/src/api/models/listenbrainz_playlist.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/integrations/domain/update_source.dart';
import 'package:navis/src/features/integrations/presentation/integrations_settings_screen.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:navis/src/features/settings/data/update_check_store.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class _FakeLastFmApiClient extends LastFmApiClient {
  new(this._result) : super(apiKey: 'typed-key');

  final LastFmApiKeyValidationResult _result;

  @override
  Future<LastFmApiKeyValidationResult> validateApiKey() async => _result;
}

class _FakeListenBrainzApiClient extends ListenBrainzApiClient {
  new({required this.valid, this.failure});

  final Exception? failure;

  final bool valid;
  final userInitiatedCalls = <bool>[];

  @override
  Future<ListenBrainzTokenDetails> validateTokenDetails(
    String userToken, {
    bool userInitiated = false,
    CancelToken? cancelToken,
  }) async {
    userInitiatedCalls.add(userInitiated);
    if (failure != null) throw failure!;
    return ListenBrainzTokenDetails(
      valid: valid,
      userName: valid ? 'navis-user' : null,
    );
  }
}

class _MemoryCredentialStore implements ExternalScrobbleCredentialStore {
  new([this.listenBrainzToken]);

  String? listenBrainzToken;
  bool failDelete = false;

  @override
  Future<void> clearListenBrainzToken() async {
    if (failDelete) throw StateError('fixture deletion failure');
    listenBrainzToken = null;
  }

  @override
  Future<String?> readListenBrainzToken() async => listenBrainzToken;

  @override
  Future<void> saveListenBrainzToken(String value) async {
    listenBrainzToken = value;
  }
}

class _NoopUpdateCheckStore extends UpdateCheckStore {
  @override
  Future<bool> selectSource(String identity) async => false;
}

class _Harness {
  const new(this.tester, this.database, this.container);

  final WidgetTester tester;
  final NavisDatabase database;
  final ProviderContainer container;

  Future<AppSettingsTableData> row() async =>
      (await tester.runAsync(database.appSettingsDao.getSettings))!;

  Finder feature(IntegrationFeature feature) =>
      find.byKey(ValueKey<String>('integrations-feature-${feature.key}'));

  Finder service(IntegrationService service) =>
      find.byKey(ValueKey<String>('integrations-service-${service.key}'));

  SwitchListTile featureTile(IntegrationFeature feature) =>
      tester.widget<SwitchListTile>(this.feature(feature));

  Switch serviceSwitch(IntegrationService service) =>
      tester.widget<Switch>(this.service(service));

  Future<void> tap(Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(finder);
    await settle();
  }

  /// Lets a database write finish and the settings stream deliver it.
  Future<void> settle() async {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

Future<_Harness> _pump(
  WidgetTester tester, {
  Future<void> Function(AppSettingsDao dao)? seed,
  AppNoticeController? notices,
  bool lastFmBundled = true,
  String lastFmApiKey = 'bundled-key',
  ExternalScrobbleCredentialStore? credentialStore,
  ListenBrainzApiClient? listenBrainzClient,
  LastFmApiClient Function(String)? lastFmClientFactory,
  // Tall enough to build every row of the lazy list.
  Size size = const Size(600, 5000),
  bool desktop = false,
  String? updateHost,
  double textScale = 1,
  ThemeData? theme,
  Future<UpdateSourceAvailability> Function()? updateAvailability,
}) async {
  setAdaptiveTestViewport(tester, size);
  final database = createTestDatabase();
  await tester.runAsync(() async {
    await database.appSettingsDao.getSettings();
    await seed?.call(database.appSettingsDao);
  });
  final container = ProviderContainer(
    overrides: withTestDatabase(
      database,
      overrides: <Override>[
        lastFmBundledKeyProvider.overrideWithValue(lastFmBundled),
        lastFmApiKeyProvider.overrideWithValue(lastFmApiKey),
        externalScrobbleCredentialStoreProvider.overrideWithValue(
          credentialStore ?? _MemoryCredentialStore(),
        ),
        if (updateHost != null)
          updateHostProvider.overrideWithValue(updateHost),
        updateCheckStoreProvider.overrideWithValue(_NoopUpdateCheckStore()),
        updateSourceAvailabilityProvider.overrideWith(
          (ref) =>
              (updateAvailability ??
              () async => UpdateSourceAvailability.available)(),
        ),
        if (listenBrainzClient != null)
          listenBrainzApiClientProvider.overrideWithValue(listenBrainzClient),
        if (lastFmClientFactory != null)
          lastFmApiClientFactoryProvider.overrideWithValue(lastFmClientFactory),
      ],
    ),
  );
  addTearDown(() async {
    container.dispose();
    await database.close();
  });
  const screen = IntegrationsSettingsScreen();
  await tester.pumpWidget(
    AppNoticeScope(
      notifier: notices,
      child: UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme ?? testTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: desktop
              ? AdaptiveContextScope(
                  adaptiveContext: resolveAdaptiveContext(
                    desktopRuntime: true,
                    viewportSize: size,
                    safePadding: EdgeInsets.zero,
                  ),
                  child: screen,
                )
              : screen,
        ),
      ),
    ),
  );
  final harness = _Harness(tester, database, container);
  await harness.settle();
  return harness;
}

Finder _textFieldWithLabel(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

void main() {
  testWidgets('credential fields remain reachable at 200 percent text scale', (
    tester,
  ) async {
    await _pump(
      tester,
      lastFmBundled: false,
      lastFmApiKey: '',
      size: const Size(390, 844),
      textScale: 2,
    );
    for (final label in ['API Key', 'User Token']) {
      final field = _textFieldWithLabel(label);
      await tester.scrollUntilVisible(
        field,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, 'test-credential');
      await tester.pump();
      expect(
        tester.widget<TextField>(field).controller!.text,
        'test-credential',
      );
      final rect = tester.getRect(field);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(390));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(844));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('lists every service with what it sends and where', (
    tester,
  ) async {
    final h = await _pump(tester);

    for (final line in <String>[
      'Online Services',
      'Off: Navis only talks to your server.',
      "Sends artist, album and track names, and what you type in Search, to api.deezer.com and loads images from Deezer's image servers.",
      'Sends track and artist names to ws.audioscrobbler.com, using your own API key.',
      'Key included with this build',
      'Sends your listens and likes to api.listenbrainz.org.',
      'Sends track title, artist, album and duration to lrclib.net.',
      'Sends an app version check to downloads.porthorion.com.',
      'Downloads headphone profiles from raw.githubusercontent.com and api.github.com, only when you ask.',
      "Reads now-playing info from the station's server.",
      'Loads images your server links from other sites, such as artist photos.',
    ]) {
      await tester.scrollUntilVisible(
        find.text(line),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(line), findsOneWidget, reason: line);
    }
    for (final feature in IntegrationFeature.values) {
      expect(h.feature(feature), findsOneWidget, reason: feature.key);
    }
    for (final service in IntegrationService.values) {
      expect(h.service(service), findsOneWidget, reason: service.key);
    }
    // A bundled key needs no field.
    expect(_textFieldWithLabel('API Key'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('groups the services under section headings in order', (
    tester,
  ) async {
    final h = await _pump(tester);

    // Group key, heading text, then the services listed under it.
    final groups = <(String, String, List<IntegrationService>)>[
      (
        'discovery',
        'Discovery',
        [IntegrationService.deezer, IntegrationService.lastFm],
      ),
      ('history', 'Listening History', [IntegrationService.listenBrainz]),
      (
        'now-playing',
        'Now Playing',
        [
          IntegrationService.lrclib,
          IntegrationService.radioMetadata,
          IntegrationService.serverLinkedArtwork,
        ],
      ),
      ('app', 'App', [IntegrationService.updates, IntegrationService.autoEq]),
    ];
    final master = tester.getTopLeft(find.text('Online Services')).dy;
    var previous = master;
    for (final (id, title, services) in groups) {
      final heading = find.byKey(ValueKey<String>('integrations-group-$id'));
      expect(tester.widget<Text>(heading).data, title);
      expect(heading, findsOneWidget, reason: title);
      expect(
        tester.getSemantics(heading),
        matchesSemantics(label: title, isHeader: true),
      );
      final headingY = tester.getTopLeft(heading).dy;
      expect(headingY, greaterThan(previous), reason: title);
      previous = headingY;
      for (final service in services) {
        final y = tester.getTopLeft(h.service(service)).dy;
        expect(y, greaterThan(previous), reason: service.key);
        previous = y;
      }
    }
  });

  testWidgets('keeps the App group when only updates are unavailable', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await _pump(tester);
      expect(find.text('App'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('every switch is on by default once credentials are verified', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      seed: (dao) => dao.updateListenBrainzScrobblingState(
        enabled: true,
        tokenValid: true,
      ),
    );

    for (final feature in IntegrationFeature.values) {
      final tile = h.featureTile(feature);
      expect(tile.value, isTrue, reason: feature.key);
      expect(tile.onChanged, isNotNull, reason: feature.key);
    }
    for (final service in IntegrationService.values) {
      expect(h.serviceSwitch(service).value, isTrue, reason: service.key);
      expect(h.serviceSwitch(service).onChanged, isNotNull);
    }
  });

  testWidgets('Same Vibes says plainly what on and off mean', (tester) async {
    final h = await _pump(tester);

    await tester.scrollUntilVisible(
      h.feature(IntegrationFeature.lastFmSameVibes),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Same Vibes through Last.fm'), findsOneWidget);
    expect(
      find.text(
        'Lets Instant Mix find similar songs through Last.fm when you choose '
        'it under Instant Mix.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Server lyrics first; LRCLIB adds synced lyrics when the server has none or only plain text.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('master off locks every service and feature with the reason', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      seed: (dao) async {
        await dao.updateListenBrainzScrobblingState(
          enabled: true,
          tokenValid: true,
        );
        await dao.setExternalIntegrationsEnabled(enabled: false);
      },
    );

    final master = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey<String>('integrations-master')),
    );
    expect(master.value, isFalse);
    expect(master.onChanged, isNotNull);
    for (final feature in IntegrationFeature.values) {
      final tile = h.featureTile(feature);
      expect(tile.onChanged, isNull, reason: feature.key);
      // The choice that returns when Online services are back on.
      expect(tile.value, isTrue, reason: feature.key);
      expect(
        (tile.subtitle! as Text).data,
        'Online services are off.',
        reason: feature.key,
      );
    }
    for (final service in IntegrationService.values) {
      expect(h.serviceSwitch(service).onChanged, isNull, reason: service.key);
    }
  });

  testWidgets('master off without a ListenBrainz token reads it as off', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      seed: (dao) => dao.setExternalIntegrationsEnabled(enabled: false),
    );

    expect(h.serviceSwitch(IntegrationService.listenBrainz).value, isFalse);
    for (final feature in IntegrationFeature.forService(
      IntegrationService.listenBrainz,
    )) {
      final tile = h.featureTile(feature);
      expect(tile.value, isFalse, reason: feature.key);
      expect(tile.onChanged, isNull, reason: feature.key);
      // The master lock outranks the missing token in the reason.
      expect((tile.subtitle! as Text).data, 'Online services are off.');
    }
    // Verified services still show the choice that comes back.
    expect(h.featureTile(IntegrationFeature.lrclibLyrics).value, isTrue);
  });

  testWidgets('master off in a keyless build without a key reads Last.fm off', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      lastFmBundled: false,
      lastFmApiKey: '',
      seed: (dao) => dao.setExternalIntegrationsEnabled(enabled: false),
    );

    expect(h.serviceSwitch(IntegrationService.lastFm).value, isFalse);
    for (final feature in IntegrationFeature.forService(
      IntegrationService.lastFm,
    )) {
      final tile = h.featureTile(feature);
      expect(tile.value, isFalse, reason: feature.key);
      expect(tile.onChanged, isNull, reason: feature.key);
      expect((tile.subtitle! as Text).data, 'Online services are off.');
    }
  });

  testWidgets('a switched-off service locks its features', (tester) async {
    final h = await _pump(
      tester,
      seed: (dao) => dao.setIntegrationEnabled('deezer', enabled: false),
    );

    expect(h.serviceSwitch(IntegrationService.deezer).value, isFalse);
    expect(h.serviceSwitch(IntegrationService.deezer).onChanged, isNotNull);
    for (final feature in IntegrationFeature.forService(
      IntegrationService.deezer,
    )) {
      final tile = h.featureTile(feature);
      expect(tile.onChanged, isNull);
      expect((tile.subtitle! as Text).data, 'Deezer is off.');
    }
    expect(h.featureTile(IntegrationFeature.lrclibLyrics).onChanged, isNotNull);
  });

  testWidgets('unverified ListenBrainz rows are locked until the token works', (
    tester,
  ) async {
    final h = await _pump(tester);

    expect(h.serviceSwitch(IntegrationService.listenBrainz).value, isFalse);
    expect(h.serviceSwitch(IntegrationService.listenBrainz).onChanged, isNull);
    for (final feature in IntegrationFeature.forService(
      IntegrationService.listenBrainz,
    )) {
      final tile = h.featureTile(feature);
      expect(tile.value, isFalse, reason: feature.key);
      expect(tile.onChanged, isNull, reason: feature.key);
      expect(
        (tile.subtitle! as Text).data,
        'Needs a verified ListenBrainz token.',
      );
    }
  });

  testWidgets('a locked service announces its localized reason', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, lastFmBundled: false, lastFmApiKey: '');
    final label = tester
        .getSemantics(
          find.byKey(const ValueKey<String>('integrations-service-lastfm')),
        )
        .getSemanticsData()
        .label;
    expect(label, contains('Use Last.fm'));
    expect(label, contains('Needs a verified Last.fm API key.'));
    semantics.dispose();
  });

  testWidgets('a keyless build shows the key field and locks Last.fm', (
    tester,
  ) async {
    final h = await _pump(tester, lastFmBundled: false, lastFmApiKey: '');

    await tester.scrollUntilVisible(
      _textFieldWithLabel('API Key'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(_textFieldWithLabel('API Key'), findsOneWidget);
    expect(find.text('Key included with this build'), findsNothing);
    expect(h.serviceSwitch(IntegrationService.lastFm).onChanged, isNull);
    for (final feature in IntegrationFeature.forService(
      IntegrationService.lastFm,
    )) {
      final tile = h.featureTile(feature);
      expect(tile.value, isFalse, reason: feature.key);
      expect(tile.onChanged, isNull, reason: feature.key);
      expect(
        (tile.subtitle! as Text).data,
        'Needs a verified Last.fm API key.',
      );
    }
  });

  testWidgets('a rejected Last.fm key shows the field error and is not saved', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      lastFmBundled: false,
      lastFmApiKey: '',
      lastFmClientFactory: (_) => _FakeLastFmApiClient(
        const LastFmApiKeyValidationResult(
          valid: false,
          apiErrorCode: 10,
          message: 'Invalid API key',
        ),
      ),
    );

    await tester.scrollUntilVisible(
      _textFieldWithLabel('API Key'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(_textFieldWithLabel('API Key'), 'bad-key');
    await h.tap(find.widgetWithText(FilledButton, 'Save'));

    expect(find.text('Invalid Last.fm API key.'), findsOneWidget);
    expect((await h.row()).lastFmApiKey, isNull);
  });

  testWidgets('a valid Last.fm key is saved', (tester) async {
    final h = await _pump(
      tester,
      lastFmBundled: false,
      lastFmApiKey: '',
      lastFmClientFactory: (_) =>
          _FakeLastFmApiClient(const LastFmApiKeyValidationResult(valid: true)),
    );

    await tester.scrollUntilVisible(
      _textFieldWithLabel('API Key'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(_textFieldWithLabel('API Key'), 'good-key');
    await h.tap(find.widgetWithText(FilledButton, 'Save'));

    expect((await h.row()).lastFmApiKey, 'good-key');
  });

  testWidgets('toggles write at once through the integration writers', (
    tester,
  ) async {
    final h = await _pump(tester);

    await h.tap(h.feature(IntegrationFeature.deezerTopSongs));
    expect(parseDisabledIntegrationKeys((await h.row()).disabledIntegrations), {
      'deezer.topSongs',
    });
    expect(h.featureTile(IntegrationFeature.deezerTopSongs).value, isFalse);

    await h.tap(h.feature(IntegrationFeature.lrclibLyrics));
    expect((await h.row()).useLrclib, isFalse);

    await h.tap(h.service(IntegrationService.serverLinkedArtwork));
    expect(parseDisabledIntegrationKeys((await h.row()).disabledIntegrations), {
      'deezer.topSongs',
      'artwork',
    });

    await h.tap(find.byKey(const ValueKey<String>('integrations-master')));
    expect((await h.row()).externalIntegrationsEnabled, isFalse);
    expect(
      h.featureTile(IntegrationFeature.lastFmRadio).onChanged,
      isNull,
      reason: 'the page follows the stored master switch',
    );
  });

  testWidgets('Same Vibes From Search sits under the source and is on', (
    tester,
  ) async {
    final h = await _pump(tester);
    final toggle = find.byKey(
      const ValueKey<String>('integrations-same-vibes-from-search'),
    );
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(
      tester.getTopLeft(toggle).dy,
      greaterThan(
        tester
            .getTopLeft(
              find.byKey(
                const ValueKey<String>(
                  'integrations-mix-mode-legacyInstantMix',
                ),
              ),
            )
            .dy,
      ),
    );
    expect(
      tester.getTopLeft(toggle).dy,
      lessThan(
        tester
            .getTopLeft(
              find.byKey(
                const ValueKey<String>('integrations-group-discovery'),
              ),
            )
            .dy,
      ),
    );
    await h.tap(toggle);
    expect(
      sameVibesFromSearchEnabled((await h.row()).disabledIntegrations),
      isFalse,
    );
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
  });

  group('Instant Mix source picker', () {
    Finder option(PreferredMixMode mode) =>
        find.byKey(ValueKey<String>('integrations-mix-mode-${mode.name}'));
    RadioListTile<PreferredMixMode> tile(
      WidgetTester tester,
      PreferredMixMode mode,
    ) => tester.widget<RadioListTile<PreferredMixMode>>(option(mode));
    PreferredMixMode? selected(WidgetTester tester) => tester
        .widget<RadioGroup<PreferredMixMode>>(
          find.byType(RadioGroup<PreferredMixMode>),
        )
        .groupValue;

    testWidgets('hides Last.fm without a key and defaults to Deezer', (
      tester,
    ) async {
      await _pump(tester, lastFmBundled: false, lastFmApiKey: '');
      expect(option(PreferredMixMode.sameVibesDeezer), findsOneWidget);
      expect(option(PreferredMixMode.legacyInstantMix), findsOneWidget);
      expect(option(PreferredMixMode.sameVibesLastFm), findsNothing);
      expect(selected(tester), PreferredMixMode.sameVibesDeezer);
    });

    testWidgets('with a key offers all three and persists each choice', (
      tester,
    ) async {
      final h = await _pump(tester);
      expect(option(PreferredMixMode.sameVibesLastFm), findsOneWidget);
      expect(selected(tester), PreferredMixMode.sameVibesDeezer);

      await h.tap(option(PreferredMixMode.sameVibesLastFm));
      var row = await h.row();
      expect(row.legacyInstantMixEnabled, isFalse);
      expect(sameVibesLastFmChosen(row.disabledIntegrations), isTrue);
      expect(selected(tester), PreferredMixMode.sameVibesLastFm);
      expect(
        h.container.read(preferredMixModeProvider),
        PreferredMixMode.sameVibesLastFm,
      );

      await h.tap(option(PreferredMixMode.legacyInstantMix));
      row = await h.row();
      expect(row.legacyInstantMixEnabled, isTrue);
      expect(selected(tester), PreferredMixMode.legacyInstantMix);

      await h.tap(option(PreferredMixMode.sameVibesDeezer));
      row = await h.row();
      expect(row.legacyInstantMixEnabled, isFalse);
      expect(sameVibesLastFmChosen(row.disabledIntegrations), isFalse);
      expect(
        h.container.read(preferredMixModeProvider),
        PreferredMixMode.sameVibesDeezer,
      );
    });

    testWidgets('disables Last.fm while its service is off', (tester) async {
      await _pump(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(disabledJson: '["lastfm"]'),
      );
      expect(tile(tester, PreferredMixMode.sameVibesLastFm).enabled, isFalse);
      expect(tile(tester, PreferredMixMode.sameVibesDeezer).enabled, isTrue);
      expect(selected(tester), PreferredMixMode.sameVibesDeezer);
    });

    testWidgets('falls to Last.fm and locks Deezer while Deezer is off', (
      tester,
    ) async {
      await _pump(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(disabledJson: '["deezer"]'),
      );
      expect(tile(tester, PreferredMixMode.sameVibesDeezer).enabled, isFalse);
      expect(tile(tester, PreferredMixMode.sameVibesLastFm).enabled, isTrue);
      expect(selected(tester), PreferredMixMode.sameVibesLastFm);
    });

    testWidgets('tapping the Last.fm fallback records it as the choice', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(disabledJson: '["deezer"]'),
      );
      expect(selected(tester), PreferredMixMode.sameVibesLastFm);

      await h.tap(option(PreferredMixMode.sameVibesLastFm));

      final row = await h.row();
      expect(sameVibesLastFmChosen(row.disabledIntegrations), isTrue);
    });

    testWidgets('Space on the focused Last.fm fallback records it', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(disabledJson: '["deezer"]'),
      );
      expect(selected(tester), PreferredMixMode.sameVibesLastFm);

      await tester.scrollUntilVisible(
        option(PreferredMixMode.sameVibesLastFm),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // Tab to the tile: the group's key handler acts on the focused radio.
      for (var i = 0; i < 40; i++) {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused != null &&
            find
                .descendant(
                  of: option(PreferredMixMode.sameVibesLastFm),
                  matching: find.byWidgetPredicate(
                    (w) => identical(w, focused.widget),
                  ),
                )
                .evaluate()
                .isNotEmpty) {
          break;
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await h.settle();

      final row = await h.row();
      expect(sameVibesLastFmChosen(row.disabledIntegrations), isTrue);
    });

    testWidgets('tapping the Deezer fallback records it as the choice', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(
          disabledJson: '["lastfm","$sameVibesLastFmSettingsKey"]',
        ),
      );
      expect(selected(tester), PreferredMixMode.sameVibesDeezer);

      await h.tap(option(PreferredMixMode.sameVibesDeezer));

      final row = await h.row();
      expect(sameVibesLastFmChosen(row.disabledIntegrations), isFalse);
    });

    testWidgets('master off selects Server Mix and disables the group', (
      tester,
    ) async {
      await _pump(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(master: false),
      );
      expect(selected(tester), PreferredMixMode.legacyInstantMix);
      for (final mode in PreferredMixMode.values) {
        expect(tile(tester, mode).enabled, isFalse, reason: mode.name);
      }
    });
  });

  testWidgets('validating a ListenBrainz token saves it and unlocks features', (
    tester,
  ) async {
    final store = _MemoryCredentialStore();
    final client = _FakeListenBrainzApiClient(valid: true);
    final h = await _pump(
      tester,
      credentialStore: store,
      listenBrainzClient: client,
    );

    await tester.scrollUntilVisible(
      _textFieldWithLabel('User Token'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(_textFieldWithLabel('User Token'), 'token-1');
    await h.tap(find.widgetWithText(FilledButton, 'Validate and Save'));

    expect(client.userInitiatedCalls, <bool>[true]);
    expect(store.listenBrainzToken, 'token-1');
    final row = await h.row();
    expect(row.listenBrainzTokenValid, isTrue);
    expect(row.listenBrainzScrobblingEnabled, isTrue);
    expect(row.listenBrainzUserName, 'navis-user');
    expect(find.text('Connected as navis-user.'), findsOneWidget);
    expect(
      h.featureTile(IntegrationFeature.listenBrainzFeedback).onChanged,
      isNotNull,
    );
  });

  testWidgets('failed token deletion retains the ListenBrainz connection', (
    tester,
  ) async {
    final notices = AppNoticeController();
    addTearDown(notices.dispose);
    final store = _MemoryCredentialStore('fixture-token')..failDelete = true;
    final h = await _pump(
      tester,
      credentialStore: store,
      notices: notices,
      seed: (dao) => dao.updateListenBrainzScrobblingState(
        enabled: true,
        tokenValid: true,
        userName: 'fixture-user',
      ),
    );
    await h.tap(find.byTooltip('Clear').last);
    expect((await h.row()).listenBrainzTokenValid, isTrue);
    expect((await h.row()).listenBrainzScrobblingEnabled, isTrue);
    expect(store.listenBrainzToken, 'fixture-token');
    expect(
      notices.notice?.message,
      "Couldn't remove the ListenBrainz token. Try again.",
    );
  });

  testWidgets('checking a connected token again keeps scrobbling off', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      seed: (dao) => dao.updateListenBrainzScrobblingState(
        enabled: false,
        tokenValid: true,
        userName: 'navis-user',
      ),
      credentialStore: _MemoryCredentialStore('token-1'),
      listenBrainzClient: _FakeListenBrainzApiClient(valid: true),
    );

    await h.tap(find.widgetWithText(TextButton, 'Update'));

    final row = await h.row();
    expect(row.listenBrainzTokenValid, isTrue);
    expect(row.listenBrainzScrobblingEnabled, isFalse);
  });

  for (final (failure, message) in <(Exception, String)>[
    (
      const ListenBrainzUnavailableException(404),
      "ListenBrainz isn't accepting connections right now (HTTP 404). This is on their side; your token wasn't rejected. Try again later.",
    ),
    (
      ListenBrainzRateLimitedException(DateTime.utc(2026, 10, 11)),
      'ListenBrainz is limiting requests right now. Your token was not rejected. Try again later.',
    ),
  ]) {
    testWidgets('connect distinguishes $failure and keeps stored credentials', (
      tester,
    ) async {
      final store = _MemoryCredentialStore('fixture-token');
      final h = await _pump(
        tester,
        credentialStore: store,
        listenBrainzClient: _FakeListenBrainzApiClient(
          valid: true,
          failure: failure,
        ),
        seed: (dao) => dao.updateListenBrainzScrobblingState(
          enabled: true,
          tokenValid: true,
          userName: 'navis-user',
        ),
      );
      await h.tap(find.widgetWithText(TextButton, 'Update'));
      expect(find.text(message), findsOneWidget);
      expect(store.listenBrainzToken, 'fixture-token');
      expect((await h.row()).listenBrainzTokenValid, isTrue);
    });
  }

  Future<void> seedUnsent(NavisDatabase database) async {
    await database.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 's1', title: 'Song'),
    ]);
    final now = DateTime.now();
    await database.scrobbleDao.enqueue(
      songId: 's1',
      provider: 'listenbrainz',
      submission: true,
      sessionKey: 'k',
      createdAt: now,
      nextAttemptAt: now,
      expiresAt: now,
    );
    await database.listenBrainzFeedbackDao.queueFeedback(
      songId: 's1',
      score: 1,
      title: 'Song',
      artist: 'Artist',
    );
  }

  Future<(int, int)> unsent(_Harness h) async => (await h.tester.runAsync(
    () async => (
      await h.database.scrobbleDao.countEntries(),
      (await h.database.listenBrainzFeedbackDao.getDueFeedback(
        now: DateTime.now().add(const Duration(days: 1)),
      )).length,
    ),
  ))!;

  for (final (account, kept) in <(String?, int)>[
    ('navis-user', 1),
    ('someone-else', 0),
    (null, 0),
  ]) {
    testWidgets(
      'unsent listens and likes of $account after a new token: $kept',
      (tester) async {
        // What a rejected token leaves behind.
        final h = await _pump(
          tester,
          credentialStore: _MemoryCredentialStore('old'),
          listenBrainzClient: _FakeListenBrainzApiClient(valid: true),
          seed: (dao) async {
            await dao.updateListenBrainzScrobblingState(
              enabled: false,
              tokenValid: false,
              userName: account,
            );
            await seedUnsent(dao.attachedDatabase);
          },
        );
        await tester.scrollUntilVisible(
          _textFieldWithLabel('User Token'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.enterText(_textFieldWithLabel('User Token'), 'token-1');
        await h.tap(find.widgetWithText(FilledButton, 'Validate and Save'));

        expect(await unsent(h), (kept, kept));
      },
    );
  }

  testWidgets('a mistyped token keeps the unsent listens and their account', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      listenBrainzClient: _FakeListenBrainzApiClient(valid: false),
      seed: (dao) async {
        await dao.updateListenBrainzScrobblingState(
          tokenValid: false,
          userName: 'navis-user',
        );
        await seedUnsent(dao.attachedDatabase);
      },
    );
    await tester.scrollUntilVisible(
      _textFieldWithLabel('User Token'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(_textFieldWithLabel('User Token'), 'bad');
    await h.tap(find.widgetWithText(FilledButton, 'Validate and Save'));

    expect(await unsent(h), (1, 1));
    expect((await h.row()).listenBrainzUserName, 'navis-user');
  });

  testWidgets('disconnecting ListenBrainz drops the unsent listens and likes', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      credentialStore: _MemoryCredentialStore('token-1'),
      seed: (dao) async {
        await dao.updateListenBrainzScrobblingState(
          enabled: true,
          tokenValid: true,
          userName: 'navis-user',
        );
        await seedUnsent(dao.attachedDatabase);
      },
    );
    await h.tap(find.byTooltip('Clear').last);
    await h.settle();

    expect(await unsent(h), (0, 0));
  });

  testWidgets('a rejected ListenBrainz token shows the error on the field', (
    tester,
  ) async {
    final store = _MemoryCredentialStore();
    final h = await _pump(
      tester,
      credentialStore: store,
      listenBrainzClient: _FakeListenBrainzApiClient(valid: false),
    );

    await tester.scrollUntilVisible(
      _textFieldWithLabel('User Token'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(_textFieldWithLabel('User Token'), 'bad');
    await h.tap(find.widgetWithText(FilledButton, 'Validate and Save'));

    expect(find.text('Invalid ListenBrainz token.'), findsOneWidget);
    expect(store.listenBrainzToken, isNull);
    expect((await h.row()).listenBrainzTokenValid, isFalse);
  });

  testWidgets('hides update checks where Navis cannot update itself', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final h = await _pump(tester);
      expect(h.service(IntegrationService.updates), findsNothing);
      expect(h.feature(IntegrationFeature.updatesAutomatic), findsNothing);
      expect(h.service(IntegrationService.autoEq), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  group('update source', () {
    Finder option(UpdateSource source) => find.byKey(
      ValueKey<String>('integrations-update-source-${source.name}'),
    );
    final note = find.text(
      'Dev builds always update from downloads.porthorion.com.',
    );
    UpdateSource? selected(WidgetTester tester) => tester
        .widget<RadioGroup<UpdateSource>>(find.byType(RadioGroup<UpdateSource>))
        .groupValue;
    final hostLine = find.text('Sends an app version check to github.com.');

    testWidgets('offers both hosts, persists the choice and follows it', (
      tester,
    ) async {
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      final h = await _pump(tester, notices: notices);
      expect(
        find.text('Porthorion Downloads (downloads.porthorion.com)'),
        findsOneWidget,
      );
      expect(find.text('GitHub (github.com)'), findsOneWidget);
      expect(
        find.text(
          'GitHub can lag behind slightly. Updates are verified the same way.',
        ),
        findsOneWidget,
      );
      expect(selected(tester), UpdateSource.porthorion);
      expect(
        find.text('Sends an app version check to downloads.porthorion.com.'),
        findsOneWidget,
      );

      await h.tap(option(UpdateSource.github));

      expect(h.container.read(updateSourceProvider), UpdateSource.github);
      expect(
        (await h.row()).disabledIntegrations,
        contains(UpdateSource.githubSettingsKey),
      );
      expect(selected(tester), UpdateSource.github);
      expect(hostLine, findsOneWidget);
      // Switching raises no notice and leaves the feature switch alone.
      expect(notices.notice, isNull);
      expect(h.featureTile(IntegrationFeature.updatesAutomatic).value, isTrue);
    });

    testWidgets('host line reads the resolved update host provider', (
      tester,
    ) async {
      await _pump(tester, updateHost: 'github.com');
      expect(hostLine, findsOneWidget);
    });

    testWidgets('shows the stored GitHub choice', (tester) async {
      await _pump(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(
          disabledJson: '["${UpdateSource.githubSettingsKey}"]',
        ),
      );
      expect(hostLine, findsOneWidget);
      expect(selected(tester), UpdateSource.github);
    });

    testWidgets('is disabled with a note on dev builds', (tester) async {
      await _pump(
        tester,
        updateAvailability: () async => UpdateSourceAvailability.devChannel,
      );
      expect(note, findsOneWidget);
      expect(
        tester
            .widget<RadioListTile<UpdateSource>>(option(UpdateSource.github))
            .enabled,
        isFalse,
      );
    });

    testWidgets('is disabled while Update checks is off', (tester) async {
      final h = await _pump(tester);
      await h.tap(h.service(IntegrationService.updates));
      expect(
        tester
            .widget<RadioListTile<UpdateSource>>(option(UpdateSource.github))
            .enabled,
        isFalse,
      );
      expect(note, findsNothing);
    });

    for (final hidden in <UpdateSourceAvailability>[
      UpdateSourceAvailability.storeManaged,
      UpdateSourceAvailability.unsupportedPlatform,
    ]) {
      testWidgets('is hidden for $hidden', (tester) async {
        await _pump(tester, updateAvailability: () async => hidden);
        expect(option(UpdateSource.github), findsNothing);
        expect(find.text('GitHub (github.com)'), findsNothing);
        expect(note, findsNothing);
      });
    }

    testWidgets('is hidden while availability loads', (tester) async {
      final never = Completer<UpdateSourceAvailability>();
      await _pump(tester, updateAvailability: () => never.future);
      expect(option(UpdateSource.github), findsNothing);
    });
  });

  group('golden', () {
    Future<void> seedVerified(AppSettingsDao dao) =>
        dao.updateListenBrainzScrobblingState(
          enabled: true,
          tokenValid: true,
          userName: 'navis-user',
        );

    testWidgets('phone', (tester) async {
      await _pump(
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
      await _pump(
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
