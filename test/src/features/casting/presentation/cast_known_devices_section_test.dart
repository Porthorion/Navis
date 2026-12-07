import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_known_devices_section.dart';
import 'package:navis/src/routing/app_routes.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_theme.dart';

CastDevice _device(
  String id,
  String name, {
  bool manual = false,
  int day = 1,
  CastDeviceKind kind = CastDeviceKind.upnp,
}) => CastDevice(
  id: id,
  name: name,
  kind: kind,
  manual: manual,
  lastSeen: DateTime(2026, 1, day),
);

void main() {
  late FakeCastController fake;
  late GoRouter router;

  Future<void> pump(
    WidgetTester tester, {
    bool enabled = true,
    List<CastDevice> devices = const [],
  }) async {
    fake = FakeCastController();
    addTearDown(fake.dispose);
    for (final d in devices) {
      await fake.remember(d);
    }
    setAdaptiveTestViewport(tester, const Size(390, 844));
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: CastKnownDevicesSection()),
        ),
        GoRoute(
          path: '${AppRoutes.settings}/${AppRoutes.castDeviceSettingsSegment}',
          builder: (_, state) =>
              Text('Settings ${state.pathParameters['deviceId']}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          castingEnabledProvider.overrideWithValue(enabled),
          castDeviceSettingsStoreProvider.overrideWithValue(fake),
        ],
        child: MaterialApp.router(
          theme: testTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final tv = _device('tv', 'Living Room TV', day: 2);
  final bar = _device('bar', 'Soundbar', manual: true);

  testWidgets('casting disabled shows nothing', (tester) async {
    await pump(tester, enabled: false, devices: [tv]);
    expect(find.text('Cast Devices'), findsNothing);
    expect(find.text('Living Room TV'), findsNothing);
  });

  testWidgets('no known devices shows no header', (tester) async {
    await pump(tester);
    expect(find.text('Cast Devices'), findsNothing);
  });

  testWidgets('lists devices in store order, manual ones say so', (
    tester,
  ) async {
    await pump(tester, devices: [bar, tv]);
    expect(find.text('Cast Devices'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Living Room TV')).dy,
      lessThan(tester.getTopLeft(find.text('Soundbar')).dy),
    );
    expect(find.text('Added manually'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('castKnownDevice-bar')),
        matching: find.text('Added manually'),
      ),
      findsOneWidget,
    );
  });

  testWidgets("tapping a row opens that device's settings", (tester) async {
    await pump(tester, devices: [tv]);
    await tester.tap(find.text('Living Room TV'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, AppRoutes.castDeviceSettings('tv'));
    expect(find.text('Settings tv'), findsOneWidget);
  });

  testWidgets('forget asks first; cancel keeps the device', (tester) async {
    await pump(tester, devices: [tv]);
    await tester.tap(find.byTooltip('Forget Living Room TV'));
    await tester.pumpAndSettle();
    expect(find.text('Forget Device?'), findsOneWidget);
    expect(
      find.text(
        'Navis will forget Living Room TV and its settings. It shows up '
        "again when it's found on your network.",
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Living Room TV'), findsOneWidget);
  });

  testWidgets('confirming forgets the device and its settings', (tester) async {
    await pump(tester, devices: [tv, bar]);
    await fake.write(const CastDeviceSettings(deviceId: 'tv', volumeStep: 10));
    await tester.tap(find.byTooltip('Forget Living Room TV'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Forget'));
    await tester.pumpAndSettle();
    expect(find.text('Living Room TV'), findsNothing);
    expect(find.text('Soundbar'), findsOneWidget);
    expect((await fake.read('tv')).volumeStep, equals(5));
  });

  testWidgets('forgetting the last device hides the section', (tester) async {
    await pump(tester, devices: [tv]);
    await tester.tap(find.byTooltip('Forget Living Room TV'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Forget'));
    await tester.pumpAndSettle();
    expect(find.text('Cast Devices'), findsNothing);
  });

  testWidgets('a confirmed forget runs even if the list changed meanwhile', (
    tester,
  ) async {
    await pump(tester, devices: [tv, bar]);
    await tester.tap(find.byTooltip('Forget Soundbar'));
    await tester.pumpAndSettle();
    await fake.forget('tv');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Forget'));
    await tester.pumpAndSettle();
    expect(find.text('Soundbar'), findsNothing);
    expect(find.text('Cast Devices'), findsNothing);
  });

  testWidgets('a device gone while the dialog is open is harmless', (
    tester,
  ) async {
    await pump(tester, devices: [tv, bar]);
    await tester.tap(find.byTooltip('Forget Living Room TV'));
    await tester.pumpAndSettle();
    await fake.forget('tv');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Forget'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Soundbar'), findsOneWidget);
  });

  testWidgets('a Sonos device shows the speaker icon', (tester) async {
    await pump(
      tester,
      devices: [_device('rincon', 'Kitchen', kind: CastDeviceKind.sonos)],
    );
    expect(find.byIcon(Icons.speaker), findsOneWidget);
    expect(find.byIcon(Icons.tv), findsNothing);
  });
}
