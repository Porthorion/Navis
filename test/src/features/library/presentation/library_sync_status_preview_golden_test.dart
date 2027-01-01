import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_status.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/golden_fonts.dart';

// NT1 PR2: phone sync details sheet (Dark running, OLED failed) and the
// failed-sync card (Light).

class _FixedSync extends LibrarySyncController {
  _FixedSync(this.initial);
  final LibrarySyncState initial;

  @override
  LibrarySyncState build() => initial;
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

const _failed = LibrarySyncState(
  status: LibrarySyncStatus.failed,
  stage: LibrarySyncStage.completed,
  runAttemptId: 1,
  errorMessage: 'Could not reach the server.',
);

void main() {
  setUpAll(loadGoldenFonts);

  Future<void> pump(
    WidgetTester tester,
    LibrarySyncState state,
    ThemeData theme,
    Widget home,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          librarySyncControllerProvider.overrideWith(() => _FixedSync(state)),
        ],
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byKey(LibrarySyncRing.buttonKey));
    // A running sync spins for ever, so it never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  const ring = Scaffold(
    body: Align(alignment: Alignment.topRight, child: LibrarySyncRing()),
  );

  testWidgets('phone sync sheet, running, Dark', (tester) async {
    await pump(tester, _running, buildDarkTheme(Colors.deepPurple), ring);
    await openSheet(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/library_sync_sheet_running_dark.png'),
    );
  });

  testWidgets('phone sync sheet, failed, OLED', (tester) async {
    await pump(tester, _failed, buildOledTheme(Colors.deepPurple), ring);
    await openSheet(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/library_sync_sheet_failed_oled.png'),
    );
  });

  testWidgets('phone sync sheet, failed, Light', (tester) async {
    await pump(tester, _failed, buildLightTheme(Colors.deepPurple), ring);
    await openSheet(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/library_sync_sheet_failed_light.png'),
    );
  });

  testWidgets('sync failed card, Light', (tester) async {
    await pump(
      tester,
      _failed,
      buildLightTheme(Colors.deepPurple),
      const Scaffold(body: Column(children: [LibrarySyncFailedCard()])),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/library_sync_failed_card_light.png'),
    );
  });
}
