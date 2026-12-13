import 'package:navis/src/features/settings/presentation/settings_search.dart';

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
import 'package:navis/src/features/integrations/presentation/integration_service_screen.dart';
import 'package:navis/src/features/integrations/presentation/integrations_settings_screen.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:navis/src/features/settings/data/update_check_store.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class FakeLastFmApiClient extends LastFmApiClient {
  new(this._result) : super(apiKey: 'typed-key');

  final LastFmApiKeyValidationResult _result;

  @override
  Future<LastFmApiKeyValidationResult> validateApiKey() async => _result;
}

class FakeListenBrainzApiClient extends ListenBrainzApiClient {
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

class MemoryCredentialStore implements ExternalScrobbleCredentialStore {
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

class NoopUpdateCheckStore extends UpdateCheckStore {
  @override
  Future<bool> selectSource(String identity) async => false;
}

class Harness {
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

Future<Harness> pumpIntegrations(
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
  SettingsSearchItem? focus,
  // The service detail page to pump; null pumps the list.
  IntegrationsPage? page,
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
          credentialStore ?? MemoryCredentialStore(),
        ),
        if (updateHost != null)
          updateHostProvider.overrideWithValue(updateHost),
        updateCheckStoreProvider.overrideWithValue(NoopUpdateCheckStore()),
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
  final Widget screen = page == null
      ? IntegrationsSettingsScreen(focus: focus)
      : IntegrationServiceScreen(page: page, focus: focus);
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
  final harness = Harness(tester, database, container);
  await harness.settle();
  return harness;
}

Finder textFieldWithLabel(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);
