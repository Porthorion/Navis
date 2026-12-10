import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_screen.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/adaptive_test_harness.dart';

const _panel = ValueKey<String>('onboarding-panel');

Future<void> _pump(
  WidgetTester tester,
  Size size, {
  double textScale = 1,
  bool reduceMotion = false,
  Brightness brightness = Brightness.light,
}) async {
  setAdaptiveTestViewport(tester, size);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  if (reduceMotion) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
  }
  addTearDown(() {
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        externalScrobbleCredentialStoreProvider.overrideWithValue(
          CloneDiagnosticsExternalScrobbleCredentialStore(),
        ),
        onboardingRequiredProvider.overrideWithValue(true),
        appSettingsProvider.overrideWithValue(
          const AsyncData(AppSettingsModel.defaults()),
        ),
        customColorPresetsProvider.overrideWithValue(const AsyncData(<int>[])),
      ],
      child: const MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: OnboardingScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _next(WidgetTester tester) async {
  await tester.tap(find.text('Continue'));
  await tester.pumpAndSettle();
}

void main() {
  for (final size in const [Size(1280, 800), Size(1194, 834)]) {
    testWidgets('framed panel, at most 560 wide, at ${size.width.toInt()}', (
      tester,
    ) async {
      await _pump(tester, size);
      final panel = tester.getRect(find.byKey(_panel));
      expect(panel.width, lessThanOrEqualTo(560));
      expect(panel.center.dx, closeTo(size.width / 2, 1));
      // Header, progress, step and actions all sit inside the panel.
      for (final finder in [
        find.text('Make Navis Yours'),
        find.text('Step 1 of 4'),
        find.byType(LinearProgressIndicator),
        find.text('Skip Setup'),
        find.text('Continue'),
      ]) {
        expect(panel.contains(tester.getCenter(finder.first)), isTrue);
      }
      // Skip on the left, Continue on the right.
      expect(
        tester.getCenter(find.text('Skip Setup')).dx,
        lessThan(tester.getCenter(find.text('Continue')).dx),
      );
      expect(find.text('Navis'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [Size(390, 844), Size(320, 640)]) {
    testWidgets('full page, left-aligned header, at ${size.width.toInt()}', (
      tester,
    ) async {
      await _pump(tester, size);
      expect(find.byKey(_panel), findsNothing);
      expect(
        find.byWidgetPredicate((w) => w is NavisIcon && w.size >= 56),
        findsNothing,
      );
      final title = tester.getRect(find.text('Make Navis Yours'));
      expect(title.left, 24);
      expect(find.text('Step 1 of 4'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no overflow at text scale 2 on ${size.width.toInt()}, every '
        'step', (tester) async {
      await _pump(tester, size, textScale: 2);
      for (var step = 1; step <= 4; step++) {
        expect(find.text('Step $step of 4'), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (step < 4) await _next(tester);
      }
    });
  }

  testWidgets('every step fits the framed panel at text scale 2', (
    tester,
  ) async {
    await _pump(tester, const Size(1280, 800), textScale: 2);
    for (var step = 1; step <= 4; step++) {
      expect(tester.takeException(), isNull);
      if (step < 4) await _next(tester);
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('builds in ${brightness.name}', (tester) async {
      await _pump(tester, const Size(1280, 800), brightness: brightness);
      expect(tester.takeException(), isNull);
      expect(find.byKey(_panel), findsOneWidget);
    });
  }

  testWidgets('reduced motion swaps steps instantly', (tester) async {
    Duration switcher() =>
        tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher)).duration;
    await _pump(tester, const Size(1280, 800));
    expect(switcher(), isNot(Duration.zero));
    await _pump(tester, const Size(1280, 800), reduceMotion: true);
    expect(switcher(), Duration.zero);
    expect(find.text('Choose Your Look'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(find.text('Step 2 of 4'), findsOneWidget);
    expect(find.text('Choose Your Look'), findsNothing);
  });

  testWidgets('the corner brand shows only when the panel leaves room', (
    tester,
  ) async {
    final brand = find.text('Navis');
    await _pump(tester, const Size(700, 800));
    expect(find.byKey(_panel), findsOneWidget);
    expect(brand, findsNothing);
    await _pump(tester, const Size(1280, 800));
    expect(brand, findsOneWidget);
    expect(
      tester.getRect(brand).right,
      lessThan(tester.getRect(find.byKey(_panel)).left),
    );
  });

  testWidgets('reading order: header, progress, step, actions', (tester) async {
    await _pump(tester, const Size(1280, 800));
    double top(Finder f) => tester.getRect(f.first).top;
    final order = [
      top(find.byKey(const ValueKey<String>('onboarding-header'))),
      top(find.byType(LinearProgressIndicator)),
      top(find.byKey(const ValueKey<String>('onboarding-step'))),
      top(find.text('Continue')),
    ];
    expect(order, orderedEquals([...order]..sort()));
  });
}
