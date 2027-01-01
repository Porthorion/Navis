import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_screen.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/golden_fonts.dart';

// #1846: first sync running (phone Dark, desktop Dark), rebuild failed (phone
// Light).

class _FixedSync extends LibrarySyncController {
  new(this.initial);
  final LibrarySyncState initial;

  @override
  LibrarySyncState build() => initial;
}

class _FixedRebuild extends RequiredLibraryRebuildController {
  new(super._reason, this.initial);
  final RequiredLibraryRebuildState initial;

  @override
  RequiredLibraryRebuildState build() => initial;
}

const _running = LibrarySyncState(
  status: LibrarySyncStatus.running,
  stage: LibrarySyncStage.fetchingSongs,
  metadataReady: true,
  mode: LibrarySyncMode.forceFull,
  processed: 1240,
  total: 2000,
  pendingHydrationCount: 760,
  hydrationThroughputAlbumsPerSecond: 5,
);

void main() {
  setUpAll(loadGoldenFonts);

  Future<void> golden(
    WidgetTester tester, {
    required String name,
    required RequiredLibraryRebuildReason reason,
    required RequiredLibraryRebuildState state,
    required ThemeData theme,
    Size size = const Size(390, 844),
    LibrarySyncState sync = const LibrarySyncState.idle(),
  }) async {
    setAdaptiveTestViewport(tester, size);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWith(
            (ref) => Stream.value(const AppSettingsModel.defaults()),
          ),
          requiredLibraryRebuildControllerProvider(reason)
              .overrideWith(() => _FixedRebuild(reason, state)),
          librarySyncControllerProvider.overrideWith(() => _FixedSync(sync)),
          onboardingVersionProvider.overrideWithValue(
            const AsyncData(currentOnboardingVersion),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RequiredLibraryRebuildScreen(reason: reason),
        ),
      ),
    );
    // The logo loads off the test clock; a running ring never settles.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(seconds: 1));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('first sync, running, phone Dark', (tester) async {
    await golden(
      tester,
      name: 'first_sync_running_dark',
      reason: RequiredLibraryRebuildReason.initialLogin,
      state: const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.syncing,
      ),
      sync: _running,
      theme: buildDarkTheme(Colors.deepPurple),
    );
  });

  testWidgets('rebuild failed, phone Light', (tester) async {
    await golden(
      tester,
      name: 'library_rebuild_failed_light',
      reason: RequiredLibraryRebuildReason.cacheUpgrade,
      state: const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.failed,
        errorMessage: 'Could not reach the server.',
      ),
      theme: buildLightTheme(Colors.deepPurple),
    );
  });

  testWidgets('first sync, running, desktop Dark', (tester) async {
    await golden(
      tester,
      name: 'first_sync_running_desktop_dark',
      reason: RequiredLibraryRebuildReason.initialLogin,
      state: const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.syncing,
      ),
      sync: _running,
      theme: buildDarkTheme(Colors.deepPurple),
      size: const Size(1280, 800),
    );
  });
}
