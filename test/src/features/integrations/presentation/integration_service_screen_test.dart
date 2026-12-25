import 'dart:async';

import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/lastfm_api_client.dart';
import 'package:navis/src/api/listenbrainz_api_client.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/integrations/domain/update_source.dart';
import 'package:navis/src/features/integrations/presentation/integration_service_screen.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/providers/app_providers.dart';

import 'integrations_test_harness.dart';

void main() {
  testWidgets('every service page lists its description and feature switches', (
    tester,
  ) async {
    for (final page in IntegrationsPage.values) {
      final service = integrationServiceOf(page);
      final h = await pumpIntegrations(tester, page: page);
      expect(h.service(service), findsOneWidget, reason: service.key);
      for (final feature in IntegrationFeature.forService(service)) {
        expect(h.feature(feature), findsOneWidget, reason: feature.key);
      }
      expect(tester.takeException(), isNull, reason: service.key);
    }
  });

  testWidgets('a service page says what it sends and where', (tester) async {
    const lines = <IntegrationsPage, String>{
      IntegrationsPage.deezer: "Sends artist, album and track names, and what you type in Search, to api.deezer.com and loads images from Deezer's image servers.",
      IntegrationsPage.lastFm: 'Sends track and artist names to ws.audioscrobbler.com, using your own API key.',
      IntegrationsPage.listenBrainz:
          'Sends your listens and likes to api.listenbrainz.org.',
      IntegrationsPage.lrclib:
          'Sends track title, artist, album and duration to lrclib.net.',
      IntegrationsPage.updates:
          'Sends an app version check to downloads.porthorion.com.',
      IntegrationsPage.autoEq: 'Downloads headphone profiles from raw.githubusercontent.com and api.github.com, only when you ask.',
      IntegrationsPage.radio:
          "Reads now-playing info from the station's server.",
      IntegrationsPage.linkedArtwork: 'Loads images your server links from other sites, such as artist photos.',
    };
    for (final entry in lines.entries) {
      await pumpIntegrations(tester, page: entry.key);
      expect(find.text(entry.value), findsOneWidget, reason: entry.key.name);
    }
    // A bundled key needs no field.
    await pumpIntegrations(tester, page: IntegrationsPage.lastFm);
    expect(find.text('Key included with this build'), findsOneWidget);
    expect(textFieldWithLabel('API Key'), findsNothing);
  });

  testWidgets('the title is the service name and the back arrow stays', (
    tester,
  ) async {
    await pumpIntegrations(
      tester,
      page: IntegrationsPage.lastFm,
      desktop: true,
      size: const Size(1280, 800),
    );
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Last.fm')),
      findsOneWidget,
    );
    expect(find.byTooltip('Back'), findsOneWidget);
  });

  testWidgets('every switch is on by default once credentials are verified', (
    tester,
  ) async {
    for (final page in IntegrationsPage.values) {
      final service = integrationServiceOf(page);
      final h = await pumpIntegrations(
        tester,
        page: page,
        seed: (dao) => dao.updateListenBrainzScrobblingState(
          enabled: true,
          tokenValid: true,
        ),
      );
      for (final feature in IntegrationFeature.forService(service)) {
        final tile = h.featureTile(feature);
        expect(tile.value, isTrue, reason: feature.key);
        expect(tile.onChanged, isNotNull, reason: feature.key);
      }
      expect(h.serviceSwitch(service).value, isTrue, reason: service.key);
      expect(h.serviceSwitch(service).onChanged, isNotNull);
    }
  });

  testWidgets('Same Vibes says plainly what on and off mean', (tester) async {
    final h = await pumpIntegrations(tester, page: IntegrationsPage.lastFm);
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
    await pumpIntegrations(tester, page: IntegrationsPage.lrclib);
    expect(
      find.text(
        'Server lyrics first; LRCLIB adds synced lyrics when the server has none or only plain text.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('master off locks every feature with the reason', (tester) async {
    for (final page in IntegrationsPage.values) {
      final service = integrationServiceOf(page);
      final h = await pumpIntegrations(
        tester,
        page: page,
        seed: (dao) async {
          await dao.updateListenBrainzScrobblingState(
            enabled: true,
            tokenValid: true,
          );
          await dao.setExternalIntegrationsEnabled(enabled: false);
        },
      );
      for (final feature in IntegrationFeature.forService(service)) {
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
      expect(h.serviceSwitch(service).onChanged, isNull, reason: service.key);
    }
  });

  testWidgets('master off without a ListenBrainz token reads it as off', (
    tester,
  ) async {
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.listenBrainz,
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
  });
  testWidgets('master off in a keyless build without a key reads Last.fm off', (
    tester,
  ) async {
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.lastFm,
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
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.deezer,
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
  });
  testWidgets('unverified ListenBrainz rows are locked until the token works', (
    tester,
  ) async {
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.listenBrainz,
    );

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
        feature == IntegrationFeature.listenBrainzSmartYouMightLike
            ? 'Needs a ListenBrainz account with weekly playlists'
            : 'Needs a verified ListenBrainz token.',
      );
    }
  });

  testWidgets(
    'Smart You Might Like is off and locked without weekly playlists',
    (tester) async {
      final h = await pumpIntegrations(
        tester,
        page: IntegrationsPage.listenBrainz,
        seed: (dao) async {
          await dao.updateListenBrainzScrobblingState(
            enabled: true,
            tokenValid: true,
          );
          await dao.setIntegrationEnabled(
            IntegrationFeature.listenBrainzWeeklyPlaylists.key,
            enabled: false,
          );
        },
      );
      final tile = h.featureTile(
        IntegrationFeature.listenBrainzSmartYouMightLike,
      );
      expect(tile.value, isFalse);
      expect(tile.onChanged, isNull);
      expect(
        (tile.subtitle! as Text).data,
        'Needs a ListenBrainz account with weekly playlists',
      );
    },
  );
  testWidgets('a locked service announces its localized reason', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpIntegrations(
      tester,
      page: IntegrationsPage.lastFm,
      lastFmBundled: false,
      lastFmApiKey: '',
    );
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
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.lastFm,
      lastFmBundled: false,
      lastFmApiKey: '',
    );

    await tester.scrollUntilVisible(
      textFieldWithLabel('API Key'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(textFieldWithLabel('API Key'), findsOneWidget);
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
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.lastFm,
      lastFmBundled: false,
      lastFmApiKey: '',
      lastFmClientFactory: (_) => FakeLastFmApiClient(
        const LastFmApiKeyValidationResult(
          valid: false,
          apiErrorCode: 10,
          message: 'Invalid API key',
        ),
      ),
    );

    await tester.scrollUntilVisible(
      textFieldWithLabel('API Key'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(textFieldWithLabel('API Key'), 'bad-key');
    await h.tap(find.widgetWithText(FilledButton, 'Save'));

    expect(find.text('Invalid Last.fm API key.'), findsOneWidget);
    expect((await h.row()).lastFmApiKey, isNull);
  });

  testWidgets('a valid Last.fm key is saved', (tester) async {
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.lastFm,
      lastFmBundled: false,
      lastFmApiKey: '',
      lastFmClientFactory: (_) =>
          FakeLastFmApiClient(const LastFmApiKeyValidationResult(valid: true)),
    );

    await tester.scrollUntilVisible(
      textFieldWithLabel('API Key'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(textFieldWithLabel('API Key'), 'good-key');
    await h.tap(find.widgetWithText(FilledButton, 'Save'));

    expect((await h.row()).lastFmApiKey, 'good-key');
  });
  testWidgets('toggles write at once through the integration writers', (
    tester,
  ) async {
    var h = await pumpIntegrations(tester, page: IntegrationsPage.deezer);
    await h.tap(h.feature(IntegrationFeature.deezerTopSongs));
    expect(parseDisabledIntegrationKeys((await h.row()).disabledIntegrations), {
      'deezer.topSongs',
    });
    expect(h.featureTile(IntegrationFeature.deezerTopSongs).value, isFalse);

    h = await pumpIntegrations(tester, page: IntegrationsPage.lrclib);
    await h.tap(h.feature(IntegrationFeature.lrclibLyrics));
    expect((await h.row()).useLrclib, isFalse);

    h = await pumpIntegrations(tester, page: IntegrationsPage.linkedArtwork);
    await h.tap(h.service(IntegrationService.serverLinkedArtwork));
    expect(parseDisabledIntegrationKeys((await h.row()).disabledIntegrations), {
      'artwork',
    });
  });

  testWidgets('a switched-off service on the page locks its own features', (
    tester,
  ) async {
    final h = await pumpIntegrations(tester, page: IntegrationsPage.lrclib);
    await h.tap(h.service(IntegrationService.lrclib));
    expect(h.featureTile(IntegrationFeature.lrclibLyrics).onChanged, isNull);
  });

  testWidgets('leaving the page keeps an unsaved Last.fm key out of storage', (
    tester,
  ) async {
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.lastFm,
      lastFmBundled: false,
      lastFmApiKey: '',
    );
    await tester.enterText(textFieldWithLabel('API Key'), 'half-typed');
    await tester.pumpWidget(const SizedBox());
    expect((await h.row()).lastFmApiKey, isNull);
  });

  testWidgets('validating a ListenBrainz token saves it and unlocks features', (
    tester,
  ) async {
    final store = MemoryCredentialStore();
    final client = FakeListenBrainzApiClient(valid: true);
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.listenBrainz,
      credentialStore: store,
      listenBrainzClient: client,
    );

    await tester.scrollUntilVisible(
      textFieldWithLabel('User Token'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(textFieldWithLabel('User Token'), 'token-1');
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
    final store = MemoryCredentialStore('fixture-token')..failDelete = true;
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.listenBrainz,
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
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.listenBrainz,
      seed: (dao) => dao.updateListenBrainzScrobblingState(
        enabled: false,
        tokenValid: true,
        userName: 'navis-user',
      ),
      credentialStore: MemoryCredentialStore('token-1'),
      listenBrainzClient: FakeListenBrainzApiClient(valid: true),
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
      final store = MemoryCredentialStore('fixture-token');
      final h = await pumpIntegrations(
        tester,
        page: IntegrationsPage.listenBrainz,
        credentialStore: store,
        listenBrainzClient: FakeListenBrainzApiClient(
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

  Future<(int, int)> unsent(Harness h) async => (await h.tester.runAsync(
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
        final h = await pumpIntegrations(
          tester,
          page: IntegrationsPage.listenBrainz,
          credentialStore: MemoryCredentialStore('old'),
          listenBrainzClient: FakeListenBrainzApiClient(valid: true),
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
          textFieldWithLabel('User Token'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.enterText(textFieldWithLabel('User Token'), 'token-1');
        await h.tap(find.widgetWithText(FilledButton, 'Validate and Save'));

        expect(await unsent(h), (kept, kept));
      },
    );
  }

  testWidgets('a mistyped token keeps the unsent listens and their account', (
    tester,
  ) async {
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.listenBrainz,
      listenBrainzClient: FakeListenBrainzApiClient(valid: false),
      seed: (dao) async {
        await dao.updateListenBrainzScrobblingState(
          tokenValid: false,
          userName: 'navis-user',
        );
        await seedUnsent(dao.attachedDatabase);
      },
    );
    await tester.scrollUntilVisible(
      textFieldWithLabel('User Token'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(textFieldWithLabel('User Token'), 'bad');
    await h.tap(find.widgetWithText(FilledButton, 'Validate and Save'));

    expect(await unsent(h), (1, 1));
    expect((await h.row()).listenBrainzUserName, 'navis-user');
  });

  testWidgets('disconnecting ListenBrainz drops the unsent listens and likes', (
    tester,
  ) async {
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.listenBrainz,
      credentialStore: MemoryCredentialStore('token-1'),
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
    final store = MemoryCredentialStore();
    final h = await pumpIntegrations(
      tester,
      page: IntegrationsPage.listenBrainz,
      credentialStore: store,
      listenBrainzClient: FakeListenBrainzApiClient(valid: false),
    );

    await tester.scrollUntilVisible(
      textFieldWithLabel('User Token'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(textFieldWithLabel('User Token'), 'bad');
    await h.tap(find.widgetWithText(FilledButton, 'Validate and Save'));

    expect(find.text('Invalid ListenBrainz token.'), findsOneWidget);
    expect(store.listenBrainzToken, isNull);
    expect((await h.row()).listenBrainzTokenValid, isFalse);
  });

  group('update source', () {
    final note = find.text(
      'Dev builds always update from downloads.porthorion.com.',
    );
    final row = find.byKey(
      const ValueKey<String>('integrations-update-source'),
    );
    final hostLine = find.text('Sends an app version check to github.com.');
    Finder option(UpdateSource source) =>
        find.byKey(ValueKey<String>('integrations-update-source-$source'));
    Future<Harness> pump(
      WidgetTester tester, {
      Future<UpdateSourceAvailability> Function()? availability,
      AppNoticeController? notices,
      String? updateHost,
      Future<void> Function(AppSettingsDao dao)? seed,
    }) => pumpIntegrations(
      tester,
      page: IntegrationsPage.updates,
      notices: notices,
      updateAvailability: availability,
      updateHost: updateHost,
      seed: seed,
    );
    RadioListTile<UpdateSource> tile(WidgetTester tester, UpdateSource s) =>
        tester.widget<RadioListTile<UpdateSource>>(option(s));

    testWidgets('offers both hosts, persists the choice and follows it', (
      tester,
    ) async {
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      final h = await pump(tester, notices: notices);
      expect(
        find.text('Porthorion Downloads (downloads.porthorion.com)'),
        findsOneWidget,
      );
      expect(
        find.text(
          'GitHub can lag behind slightly. Updates are verified the same way.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Sends an app version check to downloads.porthorion.com.'),
        findsOneWidget,
      );

      await h.tap(row);
      await h.tap(option(UpdateSource.github));

      expect(h.container.read(updateSourceProvider), UpdateSource.github);
      expect(
        (await h.row()).disabledIntegrations,
        contains(UpdateSource.githubSettingsKey),
      );
      expect(find.text('GitHub (github.com)'), findsOneWidget);
      expect(hostLine, findsOneWidget);
      // Switching raises no notice and leaves the feature switch alone.
      expect(notices.notice, isNull);
      expect(h.featureTile(IntegrationFeature.updatesAutomatic).value, isTrue);
    });

    testWidgets('host line reads the resolved update host provider', (
      tester,
    ) async {
      await pump(tester, updateHost: 'github.com');
      expect(hostLine, findsOneWidget);
    });

    testWidgets('shows the stored GitHub choice', (tester) async {
      await pump(
        tester,
        seed: (dao) => dao.updateIntegrationPolicy(
          disabledJson: '["${UpdateSource.githubSettingsKey}"]',
        ),
      );
      expect(hostLine, findsOneWidget);
      expect(find.text('GitHub (github.com)'), findsOneWidget);
    });

    testWidgets('is disabled with a note on dev builds', (tester) async {
      final h = await pump(
        tester,
        availability: () async => UpdateSourceAvailability.devChannel,
      );
      expect(note, findsOneWidget);
      await h.tap(row);
      expect(tile(tester, UpdateSource.github).enabled, isFalse);
    });

    testWidgets('is disabled while Update checks is off', (tester) async {
      final h = await pump(tester);
      await h.tap(h.service(IntegrationService.updates));
      await h.tap(row);
      expect(tile(tester, UpdateSource.github).enabled, isFalse);
      expect(note, findsNothing);
    });

    for (final hidden in <UpdateSourceAvailability>[
      UpdateSourceAvailability.storeManaged,
      UpdateSourceAvailability.unsupportedPlatform,
    ]) {
      testWidgets('is hidden for $hidden', (tester) async {
        await pump(tester, availability: () async => hidden);
        expect(row, findsNothing);
        expect(find.text('GitHub (github.com)'), findsNothing);
        expect(note, findsNothing);
      });
    }

    testWidgets('is hidden while availability loads', (tester) async {
      final never = Completer<UpdateSourceAvailability>();
      await pump(tester, availability: () => never.future);
      expect(row, findsNothing);
    });
  });
}
