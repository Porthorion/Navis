import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

/// The single Advanced band used by the precision tests.
final eqPrecisionFixture = EqConfiguration(
  mode: EqMode.advanced,
  filters: const [
    EqFilter(frequencyHz: 1234.56789, gainDb: 3.12735, q: 1.4142135623730951),
  ],
);

/// An Imported Fixed Bands curve: the layout that still shows the band strip
/// with Frequency and Q fixed (Simple and 10 Bands edit with faders).
EqConfiguration eqFixedFixture({int bands = 5}) => EqConfiguration(
  mode: EqMode.importedFixed,
  filters: EqConfiguration.flat(
    mode: bands == 5 ? EqMode.simple : EqMode.tenBand,
  ).filters,
);

/// Mounts the production Equalizer editor (or [home]) over an isolated test database.
Future<ProviderContainer> mount(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  bool desktop = false,
  double scale = 1,
  bool keyboard = false,
  bool dark = false,
  DeviceGestureSettings? gestureSettings,
  EqConfiguration? configuration,
  ThemeData? theme,
  Widget? home,
  Widget Function(Widget child)? wrap,
  Future<void> Function(ProviderContainer container)? setup,
}) async {
  setAdaptiveTestViewport(tester, size);
  final db = createTestDatabase();
  final container = ProviderContainer(
    overrides: withTestDatabase(
      db,
      overrides: [
        audioHandlerProvider.overrideWithValue(null),
        eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
      ],
    ),
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await container.read(equalizerProvider.future);
  await container
      .read(equalizerProvider.notifier)
      .setConfiguration(configuration ?? eqPrecisionFixture);
  await setup?.call(container);
  Widget scope(Widget child) => wrap == null ? child : wrap(child);
  await tester.pumpWidget(
    scope(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme ?? (dark ? ThemeData.dark() : testTheme()),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              gestureSettings: gestureSettings,
              viewInsets: EdgeInsets.only(bottom: keyboard ? 300 : 0),
            ),
            child: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: desktop,
                viewportSize: size,
                safePadding: EdgeInsets.zero,
              ),
              child: child!,
            ),
          ),
          home: home ?? const EqNoticeFrame(child: EqEditorScreen()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

/// Mounts the Equalizer page (the view) instead of the editor.
Future<ProviderContainer> mountView(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  bool desktop = false,
  double scale = 1,
  DeviceGestureSettings? gestureSettings,
  EqConfiguration? configuration,
  ThemeData? theme,
  Widget Function(Widget child)? wrap,
}) => mount(
  gestureSettings: gestureSettings,
  tester,
  wrap: wrap,
  theme: theme,
  size: size,
  desktop: desktop,
  scale: scale,
  configuration: configuration,
  home: const EqNoticeFrame(child: EqualizerScreen()),
);

/// Expands the docked band panel of the portrait phone editor.
Future<void> expandPanel(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('eq-band-panel-toggle')));
  await tester.pumpAndSettle();
}
