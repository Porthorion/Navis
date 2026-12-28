import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_known_devices_section.dart';
import 'package:navis/src/providers/app_providers.dart'
    show integrationAccountScopeProvider;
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

/// A fake whose revoke is scripted: it throws, or waits on [gate].
class _RevokeFake extends FakeCastController {
  new({this.fail = false});

  final bool fail;
  final gate = Completer<void>();
  bool gated = false;

  @override
  Future<int> revokeCastKeys(String serverId) async {
    if (gated) await gate.future;
    if (fail) throw StateError('revoke failed');
    return await super.revokeCastKeys(serverId);
  }
}

void main() {
  late FakeCastController fake;
  late GoRouter router;

  Future<void> pump(
    WidgetTester tester, {
    bool enabled = true,
    List<CastDevice> devices = const [],
    FakeCastController? withFake,
  }) async {
    fake = withFake ?? FakeCastController();
    final notices = AppNoticeController();
    addTearDown(notices.dispose);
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
          castApiKeyControllerProvider.overrideWithValue(fake),
          integrationAccountScopeProvider.overrideWithValue('server-1'),
          serverConfigStateProvider.overrideWithValue(
            const AsyncData(
              ServerConfigModel(
                name: 'Home',
                url: 'https://example.com',
                username: 'alice',
                password: 'secret',
                apiVersion: '1.16.1',
              ),
            ),
          ),
        ],
        child: MaterialApp.router(
          theme: testTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => AppNoticeScope(
            notifier: notices,
            child: Stack(
              children: <Widget>[
                child!,
                // The error toast's Dismiss tooltip needs an Overlay, as in the shell.
                Overlay(
                  initialEntries: [
                    OverlayEntry(
                      builder: (_) => AppNoticeHost(controller: notices),
                    ),
                  ],
                ),
              ],
            ),
          ),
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

  testWidgets('no known devices still shows the header and Revoke Cast Keys', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Cast Devices'), findsOneWidget);
    expect(find.byKey(const ValueKey('castRevokeKeys')), findsOneWidget);
    expect(find.byIcon(Icons.key_off_outlined), findsOneWidget);
    expect(find.text('Revoke Cast Keys'), findsOneWidget);
    expect(
      find.text('Removes the keys Navis created for casting on Home.'),
      findsOneWidget,
    );
  });

  testWidgets('casting disabled hides Revoke Cast Keys', (tester) async {
    await pump(tester, enabled: false);
    expect(find.byKey(const ValueKey('castRevokeKeys')), findsNothing);
    expect(find.text('Cast Devices'), findsNothing);
  });

  Future<void> revoke(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('castRevokeKeys')));
    await tester.pumpAndSettle();
  }

  Future<void> confirmRevoke(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Revoke'));
    await tester.pumpAndSettle();
  }

  testWidgets('revoke asks first; cancel does not call', (tester) async {
    await pump(tester, devices: [tv]);
    await revoke(tester);
    expect(find.text('Revoke Cast Keys?'), findsOneWidget);
    expect(
      find.text(
        'Navis will remove every cast key it created on Home. A cast that '
        'uses one may stop.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fake.revokeCastKeysCalls, isEmpty);
  });

  for (final (count, text) in [
    (2, 'Revoked 2 cast keys'),
    (1, 'Revoked 1 cast key'),
    (0, 'No cast keys to revoke'),
  ]) {
    testWidgets('confirming revokes once for the server: $text', (
      tester,
    ) async {
      await pump(tester);
      fake.revokedCastKeyCount = count;
      await revoke(tester);
      await confirmRevoke(tester);
      expect(fake.revokeCastKeysCalls, ['server-1']);
      expect(find.text(text), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });
  }

  testWidgets('the tile is disabled while the revoke runs', (tester) async {
    final gated = _RevokeFake()..gated = true;
    await pump(tester, withFake: gated);
    await revoke(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Revoke'));
    await tester.pump();
    await tester.pump();
    ListTile tile() =>
        tester.widget(find.byKey(const ValueKey('castRevokeKeys')));
    expect(tile().enabled, isFalse);
    gated.gate.complete();
    await tester.pumpAndSettle();
    expect(tile().enabled, isTrue);
    expect(find.text('No cast keys to revoke'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('a failing revoke shows an error and re-enables the tile', (
    tester,
  ) async {
    await pump(tester, withFake: _RevokeFake(fail: true));
    await revoke(tester);
    await confirmRevoke(tester);
    expect(find.text("Couldn't revoke cast keys. Try again."), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('castRevokeKeys')))
          .enabled,
      isTrue,
    );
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
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('castKnownDevice-bar')),
        matching: find.text('UPnP · Added manually'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('each row names its protocol, manual adds "Added manually"', (
    tester,
  ) async {
    await pump(
      tester,
      devices: [
        _device('c', 'Shield', kind: CastDeviceKind.cast),
        _device('u', 'SHIELD'),
        _device('s', 'Kitchen', kind: CastDeviceKind.sonos),
        _device('m', 'Soundbar', manual: true),
      ],
    );
    for (final (id, text) in [
      ('c', 'Google Cast (Beta)'),
      ('u', 'UPnP'),
      ('s', 'Sonos (Beta)'),
      ('m', 'UPnP · Added manually'),
    ]) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('castKnownDevice-$id')),
          matching: find.text(text),
        ),
        findsOneWidget,
        reason: id,
      );
    }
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

  testWidgets('forgetting the last device keeps the Revoke tile', (
    tester,
  ) async {
    await pump(tester, devices: [tv]);
    await tester.tap(find.byTooltip('Forget Living Room TV'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Forget'));
    await tester.pumpAndSettle();
    expect(find.text('Living Room TV'), findsNothing);
    expect(find.byKey(const ValueKey('castRevokeKeys')), findsOneWidget);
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
    expect(find.byKey(const ValueKey('castRevokeKeys')), findsOneWidget);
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
