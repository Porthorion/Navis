import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/utils/network_usage_meter.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/daos/network_usage_dao.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/update_delivery.dart';
import 'package:navis/src/features/settings/domain/update_info.dart';
import 'package:navis/src/features/settings/presentation/about_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_url_launcher.dart';
import '../../../../helpers/reachability_fakes.dart';

class _MockSettingsRepository extends Mock implements SettingsRepository;

class _ClearingMeter extends Fake implements NetworkUsageMeter {
  int clears = 0;

  @override
  Future<void> clearAll() async => clears++;
}

class _CopyRecovery extends Fake implements PlaybackRecoveryService {
  int copies = 0;
  @override
  Future<void> copyDetails() async => copies++;
}

class _TraceHandler extends Fake implements NavisPlaybackHandler {
  @override
  Map<String, Object?> collectPlaybackDiagnostics() => <String, Object?>{
    'transportTrace': <Object?>[
      <String, Object?>{
        'kind': 'loadFailure',
        'message': 'Failed https://alice:pw@nas.example.com:4533/rest/stream.view?u=alice&t=tok123&s=salt99&id=song-42',
      },
    ],
  };
}

/// Stands in for the platform save dialog, recording the file it is asked to
/// write. A null [result] behaves like a cancelled dialog.
class _SaveFilePicker extends FilePickerPlatform {
  new({this.result, this.onSave});

  final Uri? result;
  final void Function(String fileName, Uint8List bytes)? onSave;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    void Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    onSave?.call(fileName, bytes);
    return result;
  }
}

final _pane = settingsPaneLayout(body: 1920 - 240, desktopShell: true);

void main() {
  setUpAll(() {
    registerFallbackValue(const AppSettingsModel.defaults());
  });

  group('AboutScreen update controls', () {
    late _MockSettingsRepository repository;

    const settings = AppSettingsModel(
      wifiMaxBitRate: null,
      wifiFormat: null,
      cellularMaxBitRate: 192,
      cellularFormat: 'mp3',
      scrobbleEnabled: true,
      gaplessEnabled: true,
      skipSilenceEnabled: false,
      showAlbumsPage: true,
      showRadioPage: true,
      showPlaylistsPage: true,
      showArtistsPage: true,
      showLikedPage: true,

      wifiOnlyDownloads: false,
      autoDownloadStarredOnWifi: false,
      customDownloadFolderEnabled: false,
      customDownloadFolderPath: null,
      themeMode: 'dark',
      colorStyle: 'neutral',
      oledForAuto: false,
      nightScheduleEnabled: false,
      nightScheduleStartMinutes: 1320,
      nightScheduleEndMinutes: 420,
      flatSurfaces: false,
      colorSchemeSeed: null,
      appLocale: null,
      crossfadeEnabled: false,
      crossfadeDurationSeconds: 5,
      crossfadeType: 'normal',
      dynamicAlbumColorEnabled: false,
      updateCheckEnabled: true,
      updateChannel: 'stable',
      syncIntervalMinutes: 60,
      useLrclib: true,
      legacyInstantMixEnabled: false,
      replayGainMode: 'off',
      replayGainPreamp: 0,
      playbackSpeed: 1,
      albumGridDensity: null,
      coverArtShape: 'rounded',
      nowPlayingArtShape: 'rounded',
      miniPlayerArtShape: 'rounded',
      artistCardShape: 'circle',
      artistViewMode: 'grid',
      homeSectionOrder: null,
      homeSectionsHidden: null,
      libraryPageOrder: null,
    );

    setUp(() {
      repository = _MockSettingsRepository();
      when(() => repository.saveSettings(any())).thenAnswer((_) async {});
    });

    Future<void> pumpAbout(
      WidgetTester tester, {
      required UpdateInfo? updateInfo,
      bool desktopMode = false,
      bool pane = false,
      TextScaler? textScaler,
      AppSettingsModel? storedSettings,
      PlaybackRecoveryService? recovery,
      AppNoticeController? notices,
      bool updateFails = false,
      Future<UpdateInfo?>? updateFuture,
      Future<UpdateInfo?> Function()? updateBuilder,
      Size? size,
      List<Override> extraOverrides = const <Override>[],
    }) async {
      await tester.binding.setSurfaceSize(
        size ??
            (pane
                ? const Size(1920, 1080)
                : desktopMode
                ? const Size(1280, 800)
                : const Size(900, 1800)),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...extraOverrides,
            if (recovery != null)
              playbackRecoveryServiceProvider.overrideWithValue(recovery),
            settingsRepositoryProvider.overrideWithValue(repository),
            appSettingsProvider.overrideWith(
              (ref) => Stream.value(storedSettings ?? settings),
            ),
            packageInfoProvider.overrideWith(
              (ref) async => PackageInfo(
                appName: 'Navis',
                packageName: 'com.navis.app.navis',
                version: '1.0.0',
                buildNumber: '1',
              ),
            ),
            updateProvider.overrideWith((ref) async {
              if (updateFuture != null) return updateFuture;
              if (updateBuilder != null) return updateBuilder();
              if (updateFails) throw Exception('offline');
              return updateInfo;
            }),
            networkUsageTotalProvider(1).overrideWith(
              (ref) => Stream.value(
                const NetworkUsageTotal(bytes: 0, requestCount: 0),
              ),
            ),
            networkUsageTotalProvider(7).overrideWith(
              (ref) => Stream.value(
                const NetworkUsageTotal(bytes: 0, requestCount: 0),
              ),
            ),
            networkUsageTotalProvider(30).overrideWith(
              (ref) => Stream.value(
                const NetworkUsageTotal(bytes: 0, requestCount: 0),
              ),
            ),
            networkUsageCategoryTotalsProvider(7).overrideWith(
              (ref) => Stream.value(const <NetworkUsageCategoryTotal>[]),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: textScaler == null
                ? null
                : (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: textScaler),
                    child: child!,
                  ),
            home: desktopMode
                ? AdaptiveContextScope(
                    adaptiveContext: resolveAdaptiveContext(
                      desktopRuntime: true,
                      viewportSize: pane
                          ? const Size(1920, 1080)
                          : const Size(1280, 800),
                      safePadding: EdgeInsets.zero,
                    ),
                    child: pane
                        ? Align(
                            alignment: Alignment.topLeft,
                            child: SizedBox(
                              width: _pane.pageColumn,
                              height: 1080,
                              child: SettingsPaneScope(
                                pageColumn: _pane.pageColumn,
                                previewColumn: _pane.previewColumn,
                                child: const AboutScreen(),
                              ),
                            ),
                          )
                        : const AboutScreen(),
                  )
                : notices == null
                ? const AboutScreen()
                : AppNoticeScope(notifier: notices, child: const AboutScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    List<Override> traceOverrides({bool dev = true}) => <Override>[
      devChannelBuildProvider.overrideWithValue(dev),
      audioHandlerProvider.overrideWithValue(_TraceHandler()),
      playerStateProvider.overrideWithValue(const PlaybackSnapshot.idle()),
      // The recommendation session listens to the API client, whose network
      // usage meter opens a real database. The trace reads no API state.
      subsonicApiProvider.overrideWithValue(null),
      serverReachabilityControllerProvider.overrideWith(OnlineReachability.new),
      serverConfigStateProvider.overrideWithValue(
        const AsyncValue.data(
          ServerConfigModel(
            url: 'https://nas.example.com:4533',
            username: 'alice',
            password: 'pw',
            apiVersion: '1.16.1',
          ),
        ),
      ),
    ];

    for (final (dev, expected) in [(true, '1.0.0-dev.1'), (false, '1.0.0')]) {
      testWidgets('version label is $expected and tap copies it', (
        tester,
      ) async {
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await pumpAbout(
          tester,
          updateInfo: null,
          extraOverrides: [devChannelBuildProvider.overrideWithValue(dev)],
        );
        await tester.pumpAndSettle();
        expect(find.text('Version $expected'), findsOneWidget);
        await tester.tap(find.text('Version $expected'));
        await tester.pump();
        expect(copied, expected);
        await tester.pumpAndSettle(const Duration(seconds: 5));
      });
    }

    testWidgets(
      'hidden version long-press copies startup details and shows an app notice',
      (tester) async {
        final recovery = _CopyRecovery();
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        await pumpAbout(
          tester,
          updateInfo: null,
          recovery: recovery,
          notices: notices,
        );
        await tester.longPress(
          find.byKey(const ValueKey<String>('about-startup-details')),
        );
        await tester.pump();
        expect(recovery.copies, 1);
        expect(notices.notice?.message, 'Startup details copied');
        notices.dismiss();
      },
    );

    testWidgets('stable builds hide Copy Playback Trace', (tester) async {
      await pumpAbout(tester, updateInfo: null);
      expect(
        find.byKey(const ValueKey<String>('about-copy-playback-trace')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('about-save-playback-trace')),
        findsNothing,
      );
    });

    testWidgets('dev builds copy a redacted playback trace', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      await pumpAbout(
        tester,
        updateInfo: null,
        notices: notices,
        extraOverrides: traceOverrides(),
      );
      final tile = find.byKey(
        const ValueKey<String>('about-copy-playback-trace'),
      );
      await tester.scrollUntilVisible(tile, 200);
      await tester.tap(tile);
      await tester.pump();
      final text = copied!;
      final decoded = jsonDecode(text) as Map<String, Object?>;
      final playback = decoded['playback']! as Map<String, Object?>;
      expect(playback['transportTrace'], isNotEmpty);
      final mix = decoded['mix']! as Map<String, Object?>;
      expect(mix, contains('selectedSongMix'));
      expect(mix, containsPair('active', false));
      expect(mix, contains('lastRefill'));
      for (final secret in <String>[
        'alice',
        'pw@',
        'tok123',
        'salt99',
        'nas.example.com',
        ':4533',
      ]) {
        expect(text, isNot(contains(secret)), reason: secret);
      }
      expect(text, contains('song-42'));
      expect(notices.notice?.message, 'Playback trace copied');
      notices.dismiss();
    });

    testWidgets('dev builds save a redacted playback trace to a file', (
      tester,
    ) async {
      String? savedName;
      Uint8List? savedBytes;
      final previous = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _SaveFilePicker(
        result: Uri.file('/tmp/trace.json'),
        onSave: (name, bytes) {
          savedName = name;
          savedBytes = bytes;
        },
      );
      addTearDown(() => FilePickerPlatform.instance = previous);
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      await pumpAbout(
        tester,
        updateInfo: null,
        notices: notices,
        extraOverrides: traceOverrides(),
      );

      final tile = find.byKey(
        const ValueKey<String>('about-save-playback-trace'),
      );
      await tester.scrollUntilVisible(tile, 200);
      await tester.tap(tile);
      await tester.pump();

      expect(
        savedName,
        matches(RegExp(r'^navis-playback-trace-\d{8}-\d{6}\.json$')),
      );
      final text = utf8.decode(savedBytes!);
      final decoded = jsonDecode(text) as Map<String, Object?>;
      expect(decoded['appVersion'], '1.0.0');
      final playback = decoded['playback']! as Map<String, Object?>;
      expect(playback['transportTrace'], isNotEmpty);
      expect(text, contains('song-42'));
      for (final secret in <String>[
        'alice',
        'pw@',
        'tok123',
        'salt99',
        'nas.example.com',
        ':4533',
      ]) {
        expect(text, isNot(contains(secret)), reason: secret);
      }
      expect(notices.notice?.message, 'Playback trace saved');
      notices.dismiss();
    });

    testWidgets('a cancelled save shows no notice', (tester) async {
      final previous = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _SaveFilePicker();
      addTearDown(() => FilePickerPlatform.instance = previous);
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      await pumpAbout(
        tester,
        updateInfo: null,
        notices: notices,
        extraOverrides: traceOverrides(),
      );

      final tile = find.byKey(
        const ValueKey<String>('about-save-playback-trace'),
      );
      await tester.scrollUntilVisible(tile, 200);
      await tester.tap(tile);
      await tester.pump();

      expect(notices.notice, isNull);
      expect(tester.takeException(), isNull);
    });

    for (final (name, warn, expectText) in [
      (
        'saves redacted recent logs on every channel',
        true,
        'Recent logs saved',
      ),
      ('an empty ring writes the empty line', false, 'Recent logs saved'),
    ]) {
      testWidgets(name, (tester) async {
        AppLogger.debugResetRecentLogs();
        addTearDown(AppLogger.debugResetRecentLogs);
        if (warn) {
          AppLogger.warning(
            'GET https://alice:pw@nas.example.com:4533/rest/stream.view?id=song-42'
            '&u=alice&t=tok123&s=salt99 Authorization: Bearer abc.def apiKey=K123',
          );
        }
        String? savedName;
        Uint8List? savedBytes;
        final previous = FilePickerPlatform.instance;
        FilePickerPlatform.instance = _SaveFilePicker(
          result: Uri.file('/tmp/logs.txt'),
          onSave: (n, b) {
            savedName = n;
            savedBytes = b;
          },
        );
        addTearDown(() => FilePickerPlatform.instance = previous);
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        await pumpAbout(
          tester,
          updateInfo: null,
          notices: notices,
          extraOverrides: traceOverrides(dev: false),
        );
        final tile = find.byKey(
          const ValueKey<String>('about-save-recent-logs'),
        );
        await tester.scrollUntilVisible(tile, 200);
        await tester.tap(tile);
        await tester.pump();

        expect(
          savedName,
          matches(RegExp(r'^navis-recent-logs-\d{8}-\d{6}\.txt$')),
        );
        final text = utf8.decode(savedBytes!);
        if (warn) {
          expect(text, contains('song-42'));
          for (final secret in <String>[
            'alice',
            'pw@',
            'tok123',
            'salt99',
            'abc.def',
            'K123',
            'nas.example.com',
            ':4533',
          ]) {
            expect(text, isNot(contains(secret)), reason: secret);
          }
        } else {
          expect(text, contains('No log entries recorded since launch.'));
        }
        expect(notices.notice?.message, expectText);
        notices.dismiss();
      });
    }

    testWidgets('a cancelled recent logs save shows no notice', (tester) async {
      final previous = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _SaveFilePicker();
      addTearDown(() => FilePickerPlatform.instance = previous);
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      await pumpAbout(
        tester,
        updateInfo: null,
        notices: notices,
        extraOverrides: traceOverrides(dev: false),
      );
      final tile = find.byKey(const ValueKey<String>('about-save-recent-logs'));
      await tester.scrollUntilVisible(tile, 200);
      await tester.tap(tile);
      await tester.pump();
      expect(notices.notice, isNull);
    });

    testWidgets(
      'a failed Check now shows an error notice and the failed pill',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        try {
          await pumpAbout(
            tester,
            updateInfo: null,
            notices: notices,
            updateFails: true,
          );
          final l10n = lookupAppLocalizations(const Locale('en'));
          expect(find.text(l10n.updatePillFailed), findsOneWidget);
          expect(notices.notice, isNull);

          await tester.tap(
            find.byKey(const ValueKey<String>('about-check-updates')),
          );
          // The provider retries a failed check on timers, not frames.
          await tester.pump(const Duration(seconds: 60));
          await tester.pumpAndSettle();

          expect(notices.notice?.message, l10n.updateCheckFailed);
          expect(notices.notice?.level, AppNoticeLevel.error);
          expect(find.text(l10n.updatePillFailed), findsOneWidget);
          notices.dismiss();
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets('an up-to-date Check now raises no notice', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      try {
        await pumpAbout(tester, updateInfo: null, notices: notices);
        final l10n = lookupAppLocalizations(const Locale('en'));
        await tester.tap(
          find.byKey(const ValueKey<String>('about-check-updates')),
        );
        await tester.pump(const Duration(seconds: 8));
        // The result is the row's own subtitle, not a notice.
        expect(notices.notice, isNull);
        expect(find.text(l10n.updatePillUpToDate), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('resetting usage stats raises no notice', (tester) async {
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      final meter = _ClearingMeter();
      await pumpAbout(
        tester,
        updateInfo: null,
        notices: notices,
        extraOverrides: [networkUsageMeterProvider.overrideWithValue(meter)],
      );
      final l10n = lookupAppLocalizations(const Locale('en'));
      final reset = find.text(l10n.aboutDataUsageReset);
      await tester.scrollUntilVisible(reset, 200);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.aboutDataUsageResetConfirmAction));
      await tester.pump(const Duration(seconds: 8));
      expect(meter.clears, 1);
      expect(notices.notice, isNull);
    });

    testWidgets('an automatic update check failure shows no notice', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final notices = AppNoticeController();
      addTearDown(notices.dispose);
      try {
        await pumpAbout(
          tester,
          updateInfo: null,
          notices: notices,
          updateFails: true,
        );
        final l10n = lookupAppLocalizations(const Locale('en'));
        expect(find.text(l10n.updatePillFailed), findsOneWidget);
        expect(notices.notice, isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('the Navis section holds Changelog, Privacy and Licenses, '
        'and the external policy and licence rows moved out', (tester) async {
      await pumpAbout(tester, updateInfo: null);
      final l10n = lookupAppLocalizations(const Locale('en'));
      for (final title in <String>[
        l10n.aboutChangelog,
        l10n.privacyTitle,
        l10n.aboutLicenses,
      ]) {
        expect(
          find.widgetWithText(ListTile, title),
          findsOneWidget,
          reason: title,
        );
      }
      expect(find.text('Navis'), findsWidgets);
      expect(find.text('Privacy Policy'), findsNothing);
      expect(find.text('License'), findsNothing);
      expect(find.text('GNU GPL v3.0 or later'), findsNothing);
    });

    testWidgets('links to the website, source, issues and support', (
      tester,
    ) async {
      final launcher = FakeUrlLauncher.install();
      await pumpAbout(tester, updateInfo: null);

      for (final title in <String>[
        'Website',
        'Source Code',
        'Report a Bug',
        'Contact Support',
      ]) {
        final tile = find.widgetWithText(ListTile, title);
        await tester.scrollUntilVisible(tile, 200);
        await tester.pumpAndSettle();
        await tester.tap(tile);
        await tester.pumpAndSettle();
      }

      expect(launcher.launched, <String>[
        'https://navis.porthorion.com',
        'https://github.com/Porthorion/Navis',
        'https://github.com/Porthorion/Navis/issues',
        'mailto:support@porthorion.com',
      ]);
    });

    testWidgets('shows update section on Android', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await pumpAbout(tester, updateInfo: null);

        final l10n = lookupAppLocalizations(const Locale('en'));
        expect(find.text(l10n.updatePillUpToDate), findsOneWidget);
        expect(find.text(l10n.updateCheckTitle), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('the automatic check moved to Integrations, which About '
        'no longer links (Settings lists it)', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await pumpAbout(tester, updateInfo: null);

        expect(find.byType(SwitchListTile), findsNothing);
        expect(find.widgetWithText(ListTile, 'Integrations'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    for (final entry in <String, ({AppSettingsModel stored, bool allowed})>{
      'only automatic checks are off': (
        stored: settings.copyWith(updateCheckEnabled: false),
        allowed: true,
      ),
      'update checks are off': (
        stored: settings.copyWith(disabledIntegrations: '["updates"]'),
        allowed: false,
      ),
      'Online services are off': (
        stored: settings.copyWith(externalIntegrationsEnabled: false),
        allowed: false,
      ),
    }.entries) {
      testWidgets('Check now follows the updates service when '
          '${entry.key}', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          await pumpAbout(
            tester,
            updateInfo: null,
            storedSettings: entry.value.stored,
          );

          final checkNow = tester.widget<FilledButton>(
            find.byKey(const ValueKey<String>('about-check-updates')),
          );
          expect(checkNow.onPressed != null, entry.value.allowed);
          expect(
            find.text('Update checks are off in Integrations.'),
            entry.value.allowed ? findsNothing : findsOneWidget,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets('desktop About keeps a Settings return path', (tester) async {
      setAdaptiveTestViewport(tester, const Size(1280, 800));
      await pumpAbout(tester, updateInfo: null, desktopMode: true);

      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.text('Navis'), findsWidgets);
    });

    testWidgets('wide desktop About uses the available canvas in columns', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(1280, 800));
      await pumpAbout(tester, updateInfo: null, desktopMode: true, pane: true);

      final l10n = lookupAppLocalizations(const Locale('en'));
      final network = find.text(l10n.aboutDataUsageTitle);
      final navis = find.text(l10n.aboutLicenses);

      // Hero and the Navis rows lead the first column, usage and links the
      // second.
      expect(
        tester.getTopLeft(network).dx,
        greaterThan(tester.getTopLeft(navis).dx + 500),
      );
      expect(find.text('Network Usage'), findsOneWidget);
    });

    testWidgets('wide desktop About remains usable at 200 percent text', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(1280, 800));
      await pumpAbout(
        tester,
        updateInfo: null,
        desktopMode: true,
        pane: true,
        textScaler: const TextScaler.linear(2),
      );

      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(find.text(l10n.aboutDataUsageTitle), findsOneWidget);
      expect(find.text(l10n.updatePillUpToDate), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows Play Store action for store redirect updates', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await pumpAbout(
          tester,
          updateInfo: const UpdateInfo(
            sha256: null,
            size: null,
            tagName: 'v2.0.0',
            htmlUrl: 'https://example.com/release',
            delivery: UpdateDelivery.storeRedirect,
          ),
        );

        final l10n = lookupAppLocalizations(const Locale('en'));
        expect(find.text(l10n.updateOpenPlayStore), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('shows a Download action for release-page updates', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await pumpAbout(
          tester,
          updateInfo: const UpdateInfo(
            sha256: null,
            size: null,
            tagName: 'v2.0.0',
            htmlUrl: 'https://example.com/release',
            delivery: UpdateDelivery.releasePage,
          ),
        );

        final l10n = lookupAppLocalizations(const Locale('en'));
        expect(find.text(l10n.updatePillDownload('2.0.0')), findsOneWidget);
        expect(find.text(l10n.updatePillInstall('2.0.0')), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    group('one update pill (OF2 AB2)', () {
      const install = UpdateInfo(
        sha256: null,
        size: null,
        tagName: 'v2.0.0',
        htmlUrl: 'https://example.com/release',
        delivery: UpdateDelivery.selfUpdate,
      );
      final pill = find.byKey(const ValueKey<String>('about-check-updates'));
      final l10n = lookupAppLocalizations(const Locale('en'));

      Future<void> android(
        WidgetTester tester,
        Future<void> Function() body,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          await body();
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      }

      testWidgets('up to date: one pill that checks again, no second chip', (
        tester,
      ) async {
        await android(tester, () async {
          await pumpAbout(tester, updateInfo: null);
          expect(find.text(l10n.updatePillUpToDate), findsOneWidget);
          expect(find.text(l10n.updateCheckTitle), findsNothing);
          expect(find.byType(Chip), findsNothing);
          expect(tester.widget<FilledButton>(pill).onPressed, isNotNull);
        });
      });

      testWidgets('checking: disabled "Checking…" pill', (tester) async {
        await android(tester, () async {
          await pumpAbout(
            tester,
            updateInfo: null,
            updateFuture: Completer<UpdateInfo?>().future,
          );
          expect(find.text(l10n.updateChecking), findsOneWidget);
          expect(tester.widget<FilledButton>(pill).onPressed, isNull);
        });
      });

      testWidgets('update available: accent pill plus a quiet Check again', (
        tester,
      ) async {
        await android(tester, () async {
          await pumpAbout(tester, updateInfo: install);
          expect(find.text(l10n.updatePillInstall('2.0.0')), findsOneWidget);
          expect(find.text(l10n.updateCheckAgain), findsOneWidget);
          expect(find.byType(Chip), findsNothing);
          expect(
            tester.widget<TextButton>(pill).onPressed,
            isNotNull,
            reason: 'Check again stays reachable',
          );
        });
      });

      testWidgets('error: tinted "Check failed · Try again" that retries', (
        tester,
      ) async {
        await android(tester, () async {
          await pumpAbout(tester, updateInfo: null, updateFails: true);
          expect(find.text(l10n.updatePillFailed), findsOneWidget);
          expect(tester.widget<FilledButton>(pill).onPressed, isNotNull);
        });
      });

      testWidgets(
        'retrying after a failure shows Checking…, not the old error',
        (tester) async {
          await android(tester, () async {
            var calls = 0;
            final pending = Completer<UpdateInfo?>();
            await pumpAbout(
              tester,
              updateInfo: null,
              updateBuilder: () {
                if (++calls == 1) throw Exception('offline');
                return pending.future;
              },
            );
            expect(find.text(l10n.updatePillFailed), findsOneWidget);
            await tester.tap(pill);
            await tester.pump();
            await tester.pump();
            expect(find.text(l10n.updateChecking), findsOneWidget);
            expect(find.text(l10n.updatePillFailed), findsNothing);
            expect(tester.widget<FilledButton>(pill).onPressed, isNull);
            pending.complete(null);
            await tester.pumpAndSettle();
          });
        },
      );

      testWidgets('checks off: dimmed Check for Updates and the note', (
        tester,
      ) async {
        await android(tester, () async {
          await pumpAbout(
            tester,
            updateInfo: null,
            storedSettings: settings.copyWith(
              disabledIntegrations: '["updates"]',
            ),
          );
          expect(find.text(l10n.updateCheckTitle), findsOneWidget);
          expect(tester.widget<FilledButton>(pill).onPressed, isNull);
          expect(find.text(l10n.updateCheckOffInIntegrations), findsOneWidget);
        });
      });

      testWidgets('iOS: no update UI at all', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        try {
          await pumpAbout(tester, updateInfo: install);
          expect(pill, findsNothing);
          expect(find.text(l10n.updatePillInstall('2.0.0')), findsNothing);
          expect(find.text(l10n.updatePillUpToDate), findsNothing);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

      for (final (width, scale) in <(double, double)>[
        (320, 1.0),
        (390, 2.0),
        (320, 2.0),
      ]) {
        testWidgets('pill fits at ${width.toInt()} wide, text ${scale}x', (
          tester,
        ) async {
          await android(tester, () async {
            await pumpAbout(
              tester,
              updateInfo: install,
              size: Size(width, 900),
              textScaler: TextScaler.linear(scale),
            );
            expect(tester.takeException(), isNull);
            final box = tester.getRect(
              find.byKey(const ValueKey<String>('about-update-pill')),
            );
            expect(box.left, greaterThanOrEqualTo(0));
            expect(box.right, lessThanOrEqualTo(width));
            expect(box.height, greaterThanOrEqualTo(48));
          });
        });
      }
    });
  });
}
