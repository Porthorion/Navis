import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/settings/data/battery_optimization_service.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_url_launcher.dart';
import '../../../../helpers/test_theme.dart';

CastDevice _device(
  String id,
  String name, {
  CastDeviceKind kind = CastDeviceKind.upnp,
  bool manual = false,
}) => CastDevice(
  id: id,
  name: name,
  kind: kind,
  manual: manual,
  lastSeen: DateTime(2026),
);

CastSessionState _session(
  CastStatus status, {
  CastDevice? device,
  CastCapabilities capabilities = const CastCapabilities(volume: true),
}) => CastSessionState(
  status: status,
  device: device,
  capabilities: capabilities,
  volume: 0.5,
  volumeStep: 5,
  streamMode: CastStreamMode.proxy,
  queueOnReceiver: false,
);

/// Fake whose connect and manual probe can throw or wait on a completer.
class _ScriptedFake extends FakeCastController {
  new();

  bool throwOnConnect = false;
  bool throwOnManual = false;
  Completer<ManualDeviceResult>? manualGate;
  int connectCalls = 0;

  @override
  Future<void> connect(String deviceId) {
    connectCalls++;
    if (throwOnConnect) return Future.error(StateError('gone'));
    return super.connect(deviceId);
  }

  @override
  Future<ManualDeviceResult> addManualDevice(String address) {
    if (throwOnManual) return Future.error(StateError('probe'));
    final gate = manualGate;
    return gate == null ? super.addManualDevice(address) : gate.future;
  }
}

/// Answers [setVolume] after a delay, like a receiver confirming over the
/// network, and counts the calls.
class _SlowVolumeFake extends FakeCastController {
  new();

  final sent = <double>[];

  @override
  Future<void> setVolume(double volume) async {
    sent.add(volume);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await super.setVolume(volume);
  }
}

/// Records every volume call, group-wide and per room.
class _VolumeLogFake extends FakeCastController {
  new();

  final groupSent = <double>[];
  final memberSent = <String, double>{};

  @override
  Future<void> setVolume(double volume) {
    groupSent.add(volume);
    return super.setVolume(volume);
  }

  @override
  Future<void> setMemberVolume(String deviceId, double volume) {
    memberSent[deviceId] = volume;
    return super.setMemberVolume(deviceId, volume);
  }
}

/// A topology that has not caught up: join and leave do nothing until
/// [holding] is turned off.
class _StuckGroupFake extends _VolumeLogFake {
  new();

  bool holding = true;
  final joins = <String>[];
  final leaves = <String>[];

  @override
  Future<void> joinGroup(String deviceId) {
    joins.add(deviceId);
    return holding ? Future.value() : super.joinGroup(deviceId);
  }

  @override
  Future<void> setMemberVolume(String deviceId, double volume) {
    memberSent[deviceId] = volume;
    return holding ? Future.value() : super.setMemberVolume(deviceId, volume);
  }

  @override
  Future<void> leaveGroup(String deviceId) {
    leaves.add(deviceId);
    return holding ? Future.value() : super.leaveGroup(deviceId);
  }
}

/// A group whose volume writes never reach the receiver, so the slider's hold
/// is the only thing keeping the thumb where the user left it.
class _DeafGroupVolumeFake extends _VolumeLogFake {
  new();

  @override
  Future<void> setVolume(double volume) async => groupSent.add(volume);
}

/// Join and leave complete without changing anything.
class _NoopGroupFake extends _VolumeLogFake {
  new();

  @override
  Future<void> joinGroup(String deviceId) async {}

  @override
  Future<void> leaveGroup(String deviceId) async {}
}

/// The receiver refuses every join and leave.
class _RefusedGroupFake extends _VolumeLogFake {
  new();

  @override
  Future<void> joinGroup(String deviceId) =>
      Future<void>.error(StateError('refused'));

  @override
  Future<void> leaveGroup(String deviceId) =>
      Future<void>.error(StateError('refused'));
}

/// The merged Shield row's key: the fixture's merge host, not either id.
const _shieldRowKey = 'castDevice-192.168.1.50';

/// The scanning bar and spinners animate forever, so never `pumpAndSettle`.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  late FakeCastController fake;

  Future<void> pump(
    WidgetTester tester, {
    bool enabled = true,
    bool desktop = false,
    FakeCastController? controller,
  }) async {
    fake = controller ?? FakeCastController();
    addTearDown(fake.dispose);
    setAdaptiveTestViewport(
      tester,
      desktop ? const Size(1280, 800) : const Size(390, 844),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          castingEnabledProvider.overrideWithValue(enabled),
          castControllerProvider.overrideWithValue(fake),
        ],
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: desktop,
              viewportSize: MediaQuery.sizeOf(context),
              safePadding: EdgeInsets.zero,
            ),
            child: child!,
          ),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: CastButton(key: ValueKey('cast')),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> openPicker(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('cast')));
    await settle(tester);
  }

  final picker = find.byKey(const ValueKey('castDevicePicker'));
  final living = _device('tv', 'Living Room TV');

  group('CastButton', () {
    testWidgets('renders nothing when casting is disabled', (tester) async {
      await pump(tester, enabled: false);
      expect(find.byType(IconButton), findsNothing);
      expect(tester.getSize(find.byKey(const ValueKey('cast'))), Size.zero);
    });

    testWidgets('idle shows the cast icon', (tester) async {
      await pump(tester);
      expect(find.byIcon(Icons.cast), findsOneWidget);
      expect(find.byTooltip('Cast to Device'), findsOneWidget);
    });

    for (final status in [
      CastStatus.connecting,
      CastStatus.reconnecting,
      CastStatus.handingBack,
    ]) {
      testWidgets('$status shows a labelled spinner', (tester) async {
        await pump(tester);
        fake.forceSession(_session(status, device: living));
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.byTooltip('Connecting to Living Room TV'), findsOneWidget);
        expect(find.byIcon(Icons.cast), findsNothing);
      });
    }

    testWidgets('casting shows a tinted connected icon', (tester) async {
      await pump(tester);
      fake.forceSession(_session(CastStatus.casting, device: living));
      await tester.pump();
      final icon = tester.widget<Icon>(find.byIcon(Icons.cast_connected));
      expect(
        icon.color,
        Theme.of(tester.element(find.byIcon(Icons.cast_connected)))
            .colorScheme
            .primary,
      );
      expect(find.byTooltip('Casting to Living Room TV'), findsOneWidget);
    });

    testWidgets('announces only when casting starts or ends', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester);
      bool live() => tester
          .getSemantics(find.byType(CastButton))
          .getSemanticsData()
          .flagsCollection
          .isLiveRegion;
      // Idle never announces, and neither does a failed connect.
      expect(live(), isFalse);
      expect(
        tester.getSemantics(find.byType(CastButton)).label,
        'Cast to Device',
      );
      fake.forceSession(_session(CastStatus.connecting, device: living));
      await tester.pump();
      expect(live(), isFalse);
      fake.forceSession(const CastSessionState.idle());
      await tester.pump();
      expect(live(), isFalse);
      fake.forceSession(_session(CastStatus.connecting, device: living));
      await tester.pump();
      fake.forceSession(_session(CastStatus.casting, device: living));
      await tester.pump();
      expect(live(), isTrue);
      // A reconnect in between stays quiet; the end is announced.
      fake.forceSession(_session(CastStatus.reconnecting, device: living));
      await tester.pump();
      expect(live(), isFalse);
      fake.forceSession(_session(CastStatus.casting, device: living));
      await tester.pump();
      fake.forceSession(_session(CastStatus.handingBack, device: living));
      await tester.pump();
      expect(live(), isFalse);
      fake.forceSession(const CastSessionState.idle());
      await tester.pump();
      expect(live(), isTrue);
      expect(
        tester.getSemantics(find.byType(CastButton)).label,
        'Cast to Device',
      );
      // The next attempt starts quiet again.
      fake.forceSession(_session(CastStatus.connecting, device: living));
      await tester.pump();
      expect(live(), isFalse);
      // Without a device name it never reads "Connecting to ".
      fake.forceSession(_session(CastStatus.connecting));
      await tester.pump();
      expect(
        tester.getSemantics(find.byType(CastButton)).label,
        'Connecting...',
      );
      handle.dispose();
    });

    testWidgets('announces the end of casting it was mounted into', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final c = FakeCastController()
        ..forceSession(_session(CastStatus.casting, device: living));
      await pump(tester, controller: c);
      bool live() => tester
          .getSemantics(find.byType(CastButton))
          .getSemanticsData()
          .flagsCollection
          .isLiveRegion;
      expect(live(), isTrue);
      fake.forceSession(const CastSessionState.idle());
      await tester.pump();
      expect(live(), isTrue);
      handle.dispose();
    });

    testWidgets('is a 48 dp target', (tester) async {
      await pump(tester);
      expect(
        tester.getSize(find.byType(IconButton)),
        greaterThanOrEqualTo(const Size(48, 48)),
      );
    });

    testWidgets('reduce motion swaps the spinner for a still icon', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pump(tester);
      fake.forceSession(_session(CastStatus.connecting, device: living));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byTooltip('Connecting to Living Room TV'), findsOneWidget);
      expect(
        tester.getSemantics(find.byType(CastButton)).label,
        'Connecting to Living Room TV',
      );
      handle.dispose();
    });
  });

  group('picker', () {
    testWidgets('starts discovery on open and stops on close', (tester) async {
      await pump(tester);
      expect(fake.discovery.scanning, isFalse);
      await openPicker(tester);
      expect(picker, findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktopAnchoredPopover')),
        findsNothing,
      );
      expect(find.text('Cast to'), findsOneWidget);
      expect(fake.discovery.scanning, isTrue);
      await tester.tap(find.byKey(const ValueKey('quickPanelClose')));
      await settle(tester);
      expect(picker, findsNothing);
      expect(fake.discovery.scanning, isFalse);
    });

    testWidgets('works as a popover on desktop', (tester) async {
      await pump(tester, desktop: true);
      await openPicker(tester);
      expect(picker, findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktopAnchoredPopover')),
        findsOneWidget,
      );
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Looking for devices on your network…'), findsOneWidget);
    });

    testWidgets('scanning without devices explains the wait', (tester) async {
      await pump(tester);
      await openPicker(tester);
      expect(find.text('Looking for devices on your network…'), findsOneWidget);
      expect(find.text('No devices found'), findsNothing);
    });

    testWidgets('scanning with devices lists them with a title spinner', (
      tester,
    ) async {
      await pump(tester);
      await openPicker(tester);
      fake.addDevice(living);
      fake.addDevice(
        _device('c', 'Kitchen Speaker', kind: CastDeviceKind.cast),
      );
      fake.addDevice(_device('m', '192.168.1.20', manual: true));
      await tester.pump();
      expect(find.text('Living Room TV'), findsOneWidget);
      expect(find.text('Kitchen Speaker'), findsOneWidget);
      expect(find.byIcon(Icons.tv), findsNWidgets(2));
      expect(find.byIcon(Icons.cast), findsWidgets);
      expect(find.text('UPnP · Added manually'), findsOneWidget);
      // A 16 dp spinner beside the title, no linear bar under the header.
      final spinner = find.byKey(const ValueKey('castScanningIndicator'));
      expect(spinner, findsOneWidget);
      expect(tester.getSize(spinner), const Size.square(16));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester.getCenter(spinner).dy,
        closeTo(
          tester.getCenter(find.byKey(const ValueKey('quickPanelTitle'))).dy,
          2,
        ),
      );
      expect(find.text('Looking for devices on your network…'), findsNothing);
    });

    testWidgets('no devices found offers Search Again', (tester) async {
      await pump(tester);
      await openPicker(tester);
      await fake.stopDiscovery();
      await tester.pump();
      expect(find.text('No devices found'), findsOneWidget);
      expect(
        find.text('Make sure the TV or speaker is on and on the same Wi-Fi.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('castScanningIndicator')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('castSearchAgain')));
      await tester.pump();
      expect(fake.discovery.scanning, isTrue);
      expect(find.text('No devices found'), findsNothing);
    });

    for (final (block, text) in [
      (CastDiscoveryBlock.noWifi, 'Connect to Wi-Fi to find devices.'),
      (
        CastDiscoveryBlock.localNetworkDenied,
        'Allow local network access for Navis in Settings to find devices.',
      ),
      (
        CastDiscoveryBlock.multicastUnavailable,
        'This network hides devices. Add one by address instead.',
      ),
    ]) {
      testWidgets('$block replaces the list and keeps manual entry', (
        tester,
      ) async {
        await pump(tester);
        await openPicker(tester);
        fake.addDevice(living);
        fake.setBlock(block);
        await tester.pump();
        expect(find.text(text), findsOneWidget);
        expect(find.text('Living Room TV'), findsNothing);
        expect(find.byKey(const ValueKey('castAddByAddress')), findsOneWidget);
      });
    }

    group('block cards at 320x640 and text scale 2', () {
      for (final casting in [false, true]) {
        for (final (block, platform) in [
          (CastDiscoveryBlock.noWifi, TargetPlatform.android),
          (CastDiscoveryBlock.localNetworkDenied, TargetPlatform.iOS),
          (CastDiscoveryBlock.multicastUnavailable, TargetPlatform.android),
        ]) {
          testWidgets('$block, ${casting ? 'casting' : 'idle'}: no overflow, '
              'the action works', (tester) async {
            debugDefaultTargetPlatformOverride = platform;
            try {
              tester.platformDispatcher.textScaleFactorTestValue = 2;
              addTearDown(
                tester.platformDispatcher.clearTextScaleFactorTestValue,
              );
              final wifi = <String>[];
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                  .setMockMethodCallHandler(powerChannel, (call) async {
                    wifi.add(call.method);
                    return true;
                  });
              addTearDown(
                () => TestDefaultBinaryMessengerBinding
                    .instance
                    .defaultBinaryMessenger
                    .setMockMethodCallHandler(powerChannel, null),
              );
              final launcher = FakeUrlLauncher.install();
              await pump(tester);
              setAdaptiveTestViewport(tester, const Size(320, 640));
              if (casting) {
                fake.forceSession(_session(CastStatus.casting, device: living));
              }
              await openPicker(tester);
              fake.setBlock(block);
              await tester.pump();
              expect(tester.takeException(), isNull);
              await tester.ensureVisible(
                find.byKey(const ValueKey('castBlockAction')),
              );
              await tester.tap(find.byKey(const ValueKey('castBlockAction')));
              await settle(tester);
              expect(tester.takeException(), isNull);
              switch (block) {
                case CastDiscoveryBlock.noWifi:
                  expect(wifi, ['openWifiSettings']);
                case CastDiscoveryBlock.localNetworkDenied:
                  expect(launcher.launched, ['app-settings:']);
                case CastDiscoveryBlock.multicastUnavailable:
                  expect(
                    find.byKey(const ValueKey('castAddressField')),
                    findsOneWidget,
                  );
                case CastDiscoveryBlock.none:
              }
            } finally {
              debugDefaultTargetPlatformOverride = null;
              tester.platformDispatcher.clearTextScaleFactorTestValue();
            }
          });
        }
      }
    });

    group('block actions', () {
      final settings = find.widgetWithText(TextButton, 'Settings');

      testWidgets('no Wi-Fi offers Wi-Fi settings on Android', (tester) async {
        final calls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(powerChannel, (call) async {
              calls.add(call.method);
              return true;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(powerChannel, null),
        );
        await pump(tester);
        await openPicker(tester);
        fake.setBlock(CastDiscoveryBlock.noWifi);
        await tester.pump();
        await tester.tap(settings);
        await tester.pump();
        expect(calls, ['openWifiSettings']);
      });

      testWidgets('no Wi-Fi has no action on iOS', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        try {
          await pump(tester);
          await openPicker(tester);
          fake.setBlock(CastDiscoveryBlock.noWifi);
          await tester.pump();
          expect(settings, findsNothing);
          expect(find.byKey(const ValueKey('castAddByAddress')), findsNothing);
          expect(
            find.byKey(const ValueKey('castAddressField')),
            findsOneWidget,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

      testWidgets('local network denied opens the app settings on iOS', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        try {
          final launcher = FakeUrlLauncher.install();
          await pump(tester);
          await openPicker(tester);
          fake.setBlock(CastDiscoveryBlock.localNetworkDenied);
          await tester.pump();
          await tester.tap(settings);
          await tester.pump();
          expect(launcher.launched, ['app-settings:']);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

      testWidgets('local network denied has no action on Android', (
        tester,
      ) async {
        await pump(tester);
        await openPicker(tester);
        fake.setBlock(CastDiscoveryBlock.localNetworkDenied);
        await tester.pump();
        expect(settings, findsNothing);
        expect(find.byKey(const ValueKey('castBlockAction')), findsNothing);
        expect(find.byKey(const ValueKey('castAddByAddress')), findsOneWidget);
      });

      testWidgets('multicast hidden offers Add, which opens the field', (
        tester,
      ) async {
        await pump(tester);
        await openPicker(tester);
        fake.setBlock(CastDiscoveryBlock.multicastUnavailable);
        await tester.pump();
        expect(settings, findsNothing);
        expect(find.byKey(const ValueKey('castAddressField')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('castBlockAction')));
        await settle(tester);
        final field = find.byKey(const ValueKey('castAddressField'));
        expect(field, findsOneWidget);
        expect(
          tester
              .widget<EditableText>(
                find.descendant(of: field, matching: find.byType(EditableText)),
              )
              .focusNode
              .hasFocus,
          isTrue,
        );
      });
    });

    for (final (result, text) in [
      (
        ManualDeviceResult.invalidAddress,
        'Enter an address like 192.168.1.20.',
      ),
      (ManualDeviceResult.unreachable, 'No device answered at that address.'),
      (
        ManualDeviceResult.notARenderer,
        "That device can't play music from Navis.",
      ),
      (ManualDeviceResult.notLocal, "This device isn't on your local network."),
    ]) {
      testWidgets('manual add shows the $result message', (tester) async {
        await pump(tester);
        await openPicker(tester);
        fake.manualResult = result;
        await tester.tap(find.byKey(const ValueKey('castAddByAddress')));
        await settle(tester);
        await tester.enterText(
          find.byKey(const ValueKey('castAddressField')),
          '10.0.0.9',
        );
        await tester.tap(find.byKey(const ValueKey('castAddAddress')));
        await settle(tester);
        expect(find.text(text), findsOneWidget);
        expect(fake.discovery.devices, isEmpty);
      });
    }

    testWidgets('manual add success lists the device', (tester) async {
      await pump(tester);
      await openPicker(tester);
      await tester.tap(find.byKey(const ValueKey('castAddByAddress')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('castAddressField')),
        '192.168.1.20',
      );
      await tester.tap(find.byKey(const ValueKey('castAddAddress')));
      await settle(tester);
      expect(find.text('192.168.1.20'), findsOneWidget);
      expect(find.text('UPnP · Added manually'), findsOneWidget);
      expect(find.byKey(const ValueKey('castAddressField')), findsNothing);
    });

    testWidgets('manual field is collapsed by default off iOS', (tester) async {
      await pump(tester);
      await openPicker(tester);
      expect(find.byKey(const ValueKey('castAddressField')), findsNothing);
    });

    testWidgets('manual field starts expanded on iOS with an empty list', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await pump(tester);
        await openPicker(tester);
        expect(find.byKey(const ValueKey('castAddressField')), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('tapping a device connects and closes on casting', (
      tester,
    ) async {
      await pump(tester);
      await openPicker(tester);
      fake.addDevice(living);
      await tester.pump();
      await tester.tap(find.text('Living Room TV'));
      await settle(tester);
      expect(fake.session.status, CastStatus.casting);
      expect(picker, findsNothing);
      expect(find.byIcon(Icons.cast_connected), findsOneWidget);
    });

    testWidgets('the connecting row shows a spinner and blocks other taps', (
      tester,
    ) async {
      await pump(tester);
      await openPicker(tester);
      fake.addDevice(living);
      fake.addDevice(_device('o', 'Office Speaker'));
      fake.forceSession(_session(CastStatus.connecting, device: living));
      await tester.pump();
      final row = find.byKey(const ValueKey('castDevice-tv'));
      expect(
        find.descendant(
          of: row,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('castDevice-o')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(picker, findsOneWidget);
    });

    testWidgets('device rows are 48 dp targets and announce their state', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester);
      await openPicker(tester);
      fake.addDevice(living);
      await tester.pump();
      final row = find.byKey(const ValueKey('castDevice-tv'));
      expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      expect(tester.getSemantics(row).label, 'Living Room TV, UPnP');
      fake.forceSession(_session(CastStatus.connecting, device: living));
      await tester.pump();
      expect(
        tester.getSemantics(row).label,
        'Living Room TV, UPnP, connecting',
      );
      handle.dispose();
    });

    testWidgets('reduce motion keeps the connecting row still', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pump(tester);
      await openPicker(tester);
      fake.addDevice(living);
      fake.forceSession(_session(CastStatus.connecting, device: living));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('castDevice-tv')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
    });

    testWidgets('the Add spinner is labelled', (tester) async {
      final gate = Completer<ManualDeviceResult>();
      final scripted = _ScriptedFake()..manualGate = gate;
      await pump(tester, controller: scripted);
      await openPicker(tester);
      await tester.tap(find.byKey(const ValueKey('castAddByAddress')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('castAddressField')),
        '10.0.0.9',
      );
      await tester.tap(find.byKey(const ValueKey('castAddAddress')));
      await tester.pump();
      final spinner = tester.widget<CircularProgressIndicator>(
        find.descendant(
          of: find.byKey(const ValueKey('castAddAddress')),
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(spinner.semanticsLabel, 'Add');
      gate.complete(ManualDeviceResult.ok);
      await settle(tester);
    });

    testWidgets('a failed connect leaves the picker open and idle', (
      tester,
    ) async {
      await pump(tester);
      await openPicker(tester);
      fake.failConnect = true;
      fake.addDevice(living);
      await tester.pump();
      await tester.tap(find.text('Living Room TV'));
      await settle(tester);
      expect(fake.session.status, CastStatus.idle);
      expect(picker, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(ValueKey('castDevice-${living.rowKey}')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
    });

    testWidgets('recovering from reconnecting does not close the picker', (
      tester,
    ) async {
      await pump(tester);
      fake.forceSession(_session(CastStatus.casting, device: living));
      await tester.pump();
      await openPicker(tester);
      fake.forceSession(_session(CastStatus.reconnecting, device: living));
      await tester.pump();
      fake.forceSession(_session(CastStatus.casting, device: living));
      await settle(tester);
      expect(picker, findsOneWidget);
    });

    testWidgets('handingBack does not show a connecting row', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester);
      await openPicker(tester);
      fake.addDevice(living);
      fake.forceSession(_session(CastStatus.handingBack, device: living));
      await tester.pump();
      final row = find.byKey(const ValueKey('castDevice-tv'));
      expect(
        find.descendant(
          of: row,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(tester.getSemantics(row).label, 'Living Room TV, UPnP');
      handle.dispose();
    });

    testWidgets('reconnecting shows the connecting row', (tester) async {
      await pump(tester);
      await openPicker(tester);
      fake.addDevice(living);
      fake.forceSession(_session(CastStatus.reconnecting, device: living));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('castDevice-tv')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a connect that throws leaves the row tappable', (
      tester,
    ) async {
      final scripted = _ScriptedFake()..throwOnConnect = true;
      await pump(tester, controller: scripted);
      await openPicker(tester);
      scripted.addDevice(living);
      await tester.pump();
      await tester.tap(find.text('Living Room TV'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(picker, findsOneWidget);
      await tester.tap(find.text('Living Room TV'));
      await settle(tester);
      expect(scripted.connectCalls, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a probe that throws shows the unreachable message', (
      tester,
    ) async {
      final scripted = _ScriptedFake()..throwOnManual = true;
      await pump(tester, controller: scripted);
      await openPicker(tester);
      await tester.tap(find.byKey(const ValueKey('castAddByAddress')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('castAddressField')),
        '10.0.0.9',
      );
      await tester.tap(find.byKey(const ValueKey('castAddAddress')));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('No device answered at that address.'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('castAddAddress')))
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('Add shows a spinner while the probe runs', (tester) async {
      final gate = Completer<ManualDeviceResult>();
      final scripted = _ScriptedFake()..manualGate = gate;
      await pump(tester, controller: scripted);
      await openPicker(tester);
      await tester.tap(find.byKey(const ValueKey('castAddByAddress')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('castAddressField')),
        '10.0.0.9',
      );
      final add = find.byKey(const ValueKey('castAddAddress'));
      final spinner = find.descendant(
        of: add,
        matching: find.byType(CircularProgressIndicator),
      );
      expect(spinner, findsNothing);
      await tester.tap(add);
      await tester.pump();
      expect(spinner, findsOneWidget);
      expect(tester.widget<FilledButton>(add).onPressed, isNull);
      gate.complete(ManualDeviceResult.unreachable);
      await settle(tester);
      expect(spinner, findsNothing);
      expect(tester.widget<FilledButton>(add).onPressed, isNotNull);
    });

    testWidgets('editing the address clears the manual-entry error', (
      tester,
    ) async {
      await pump(tester);
      await openPicker(tester);
      fake.manualResult = ManualDeviceResult.unreachable;
      await tester.tap(find.byKey(const ValueKey('castAddByAddress')));
      await settle(tester);
      final field = find.byKey(const ValueKey('castAddressField'));
      await tester.enterText(field, '10.0.0.9');
      await tester.tap(find.byKey(const ValueKey('castAddAddress')));
      await settle(tester);
      expect(find.text('No device answered at that address.'), findsOneWidget);
      await tester.enterText(field, '10.0.0.91');
      await tester.pump();
      expect(find.text('No device answered at that address.'), findsNothing);
    });

    testWidgets('device rows announce name, kind and connecting state', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester);
      await openPicker(tester);
      fake.addDevice(living);
      await tester.pump();
      final row = find.byKey(const ValueKey('castDevice-tv'));
      expect(
        tester.getSemantics(row),
        matchesSemantics(
          label: 'Living Room TV, UPnP',
          isButton: true,
          isEnabled: true,
          hasEnabledState: true,
          hasTapAction: true,
        ),
      );
      fake.forceSession(_session(CastStatus.connecting, device: living));
      await tester.pump();
      expect(
        tester.getSemantics(row).label,
        'Living Room TV, UPnP, connecting',
      );
      handle.dispose();
    });

    testWidgets('while casting a flat current-device section replaces the '
        'card and the Stop Casting button', (tester) async {
      await pump(tester);
      fake.forceSession(_session(CastStatus.casting, device: living));
      await tester.pump();
      await openPicker(tester);
      final current = find.byKey(const ValueKey('castCurrentDevice'));
      expect(
        find.descendant(of: current, matching: find.text('Living Room TV')),
        findsOneWidget,
      );
      expect(find.text('Playing · UPnP'), findsOneWidget);
      expect(find.byType(MiniDockCard), findsNothing);
      expect(find.byKey(const ValueKey('castVolumeSlider')), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(find.byKey(const ValueKey('castStopCasting')), findsNothing);
      expect(find.text('Stop Casting'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      // The 48 dp gear opens Device Settings.
      final gear = find.byKey(const ValueKey('castDeviceSettingsAction'));
      expect(gear, findsOneWidget);
      expect(tester.getSize(gear), const Size.square(48));
      expect(find.descendant(of: current, matching: gear), findsOneWidget);
      // The volume row sits right under it, before the section label.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('castGroupVolumeRow'))).dy,
        greaterThan(tester.getBottomLeft(current).dy - 1),
      );
      expect(
        tester.getTopLeft(find.text('Other devices')).dy,
        greaterThan(
          tester
                  .getBottomLeft(
                    find.byKey(const ValueKey('castGroupVolumeRow')),
                  )
                  .dy -
              1,
        ),
      );
      // Opening while casting never auto-closes.
      expect(picker, findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('castVolumeSlider')),
        const Offset(40, 0),
      );
      await tester.pump();
      expect(fake.session.volume, greaterThan(0.5));
    });

    testWidgets('Other devices lists This phone first, then the devices', (
      tester,
    ) async {
      await pump(tester);
      fake.addDevice(_device('k', 'Kitchen Speaker'));
      fake.forceSession(_session(CastStatus.casting, device: living));
      await tester.pump();
      await openPicker(tester);
      final label = tester.getTopLeft(find.text('Other devices')).dy;
      final phone = tester
          .getTopLeft(find.byKey(const ValueKey('castThisPhone')))
          .dy;
      final kitchen = tester
          .getTopLeft(find.byKey(const ValueKey('castDevice-k')))
          .dy;
      expect(label, lessThan(phone));
      expect(phone, lessThan(kitchen));
    });

    testWidgets('Add by Address is the last row and scrolls with the list', (
      tester,
    ) async {
      await pump(tester);
      for (var i = 0; i < 12; i++) {
        fake.addDevice(_device('d$i', 'Speaker $i'));
      }
      await openPicker(tester);
      expect(find.byKey(const ValueKey('quickPanelFooter')), findsNothing);
      final add = find.byKey(
        const ValueKey('castAddByAddress'),
        skipOffstage: false,
      );
      expect(add, findsOneWidget);
      // Below every device row and inside the scrolling body.
      expect(
        tester.getTopLeft(add).dy,
        greaterThan(
          tester
              .getTopLeft(
                find.byKey(
                  const ValueKey('castDevice-d11'),
                  skipOffstage: false,
                ),
              )
              .dy,
        ),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('quickPanelBody')),
          matching: add,
        ),
        findsOneWidget,
      );
    });

    testWidgets('no section label while not casting', (tester) async {
      await pump(tester);
      fake.addDevice(living);
      await openPicker(tester);
      expect(find.text('Other devices'), findsNothing);
    });

    testWidgets(
      'a This phone row leads the list while casting and hands back',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pump(tester);
        fake.addDevice(_device('k', 'Kitchen Speaker'));
        await openPicker(tester);
        expect(find.byKey(const ValueKey('castThisPhone')), findsNothing);
        fake.forceSession(_session(CastStatus.casting, device: living));
        await tester.pump();
        final phone = find.byKey(const ValueKey('castThisPhone'));
        expect(phone, findsOneWidget);
        expect(find.text('This phone'), findsOneWidget);
        expect(find.text('Stop casting and play here'), findsOneWidget);
        expect(find.byIcon(Icons.smartphone), findsOneWidget);
        expect(
          tester.getTopLeft(phone).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('castDevice-k'))).dy,
          ),
        );
        expect(tester.getSize(phone).height, greaterThanOrEqualTo(48));
        expect(
          tester.getSemantics(phone).label,
          'This phone\nStop casting and play here',
        );
        await tester.tap(phone);
        await settle(tester);
        expect(fake.session.status, CastStatus.idle);
        expect(picker, findsNothing);
        handle.dispose();
      },
    );

    testWidgets('the casting header fits 320 x 640 at text scale 2', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester);
      setAdaptiveTestViewport(tester, const Size(320, 640));
      fake.forceSession(_session(CastStatus.casting, device: living));
      await tester.pump();
      await openPicker(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Playing · UPnP'), findsOneWidget);
      expect(find.byKey(const ValueKey('castThisPhone')), findsOneWidget);
    });

    testWidgets('a dragged volume holds until the receiver answers and is sent '
        'once on release', (tester) async {
      final slow = _SlowVolumeFake();
      await pump(tester, controller: slow);
      slow.forceSession(_session(CastStatus.casting, device: living));
      await tester.pump();
      await openPicker(tester);
      final slider = find.byKey(const ValueKey('castVolumeSlider'));
      double thumb() => tester.widget<Slider>(slider).value;
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      final dragged = thumb();
      expect(dragged, greaterThan(0.5));
      // Mid-drag nothing is sent yet, and the thumb follows the finger.
      expect(slow.sent, isEmpty);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 50));
      // Released before the receiver answered: the thumb stays put.
      expect(slow.sent, hasLength(1));
      expect(thumb(), dragged);
      await tester.pump(const Duration(milliseconds: 400));
      expect(slow.session.volume, closeTo(dragged, 0.001));
      expect(thumb(), closeTo(dragged, 0.001));
    });

    testWidgets('a receiver with no volume shows a disabled row saying why', (
      tester,
    ) async {
      await pump(tester);
      fake.forceSession(
        _session(
          CastStatus.casting,
          device: living,
          capabilities: const CastCapabilities.none(),
        ),
      );
      await tester.pump();
      await openPicker(tester);
      // One dimmed row with the reason, no slider.
      expect(find.byKey(const ValueKey('castVolumeSlider')), findsNothing);
      expect(find.text('Volume is set on Living Room TV'), findsOneWidget);
      expect(find.byKey(const ValueKey('castThisPhone')), findsOneWidget);
    });
  });

  group('Cast rows', () {
    testWidgets('a Cast TV and group show with the cast icon', (tester) async {
      await pump(tester);
      fake.addCastFixtures();
      await openPicker(tester);
      for (final (id, name) in [
        (FakeCastController.castTv, 'Living Room TV'),
        (FakeCastController.castGroup, 'Home group'),
      ]) {
        final row = find.byKey(ValueKey('castDevice-$id'));
        expect(row, findsOneWidget);
        expect(
          find.descendant(of: row, matching: find.text(name)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row, matching: find.byIcon(Icons.cast)),
          findsOneWidget,
        );
      }
    });
  });

  group('Dual-protocol rows', () {
    for (final (label, activeId) in [
      ('Cast', FakeCastController.castShield),
      ('UPnP fallback', FakeCastController.upnpShield),
    ]) {
      testWidgets('casting via $label hides the merged row', (tester) async {
        await pump(tester);
        fake.addCastFixtures();
        fake.forceSession(
          _session(
            CastStatus.casting,
            device: CastDevice(
              id: activeId,
              name: 'Living Room Shield',
              kind: CastDeviceKind.upnp,
              lastSeen: DateTime(2026),
            ),
          ),
        );
        await openPicker(tester);
        expect(find.byKey(const ValueKey(_shieldRowKey)), findsNothing);
        expect(
          find.byKey(ValueKey('castDevice-${FakeCastController.castTv}')),
          findsOneWidget,
        );
      });
    }
  });

  group('Dual-protocol row label', () {
    testWidgets('one row, keyed by its rowKey, says both protocols', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester);
      fake.addCastFixtures();
      await openPicker(tester);
      final row = find.byKey(const ValueKey(_shieldRowKey));
      expect(row, findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('castDevice-${FakeCastController.castShield}'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.text('Google Cast (Beta) · UPnP'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(row).label,
        contains('Living Room Shield, Google Cast (Beta) · UPnP'),
      );
      handle.dispose();
    });

    testWidgets('a single-protocol row names its protocol', (tester) async {
      await pump(tester);
      fake.addCastFixtures();
      await openPicker(tester);
      final row = find.byKey(
        ValueKey('castDevice-${FakeCastController.castTv}'),
      );
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('Google Cast (Beta)')),
        findsOneWidget,
      );
    });

    testWidgets('the current device names both protocols', (tester) async {
      await pump(tester);
      fake.addCastFixtures();
      fake.forceSession(
        _session(
          CastStatus.casting,
          device: fake.discovery.devices.firstWhere(
            (d) => d.id == FakeCastController.castShield,
          ),
        ),
      );
      await openPicker(tester);
      expect(find.text('Playing · Google Cast (Beta) · UPnP'), findsOneWidget);
    });

    testWidgets('320 dp at text scale 2 does not overflow', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester);
      setAdaptiveTestViewport(tester, const Size(320, 640));
      fake.addCastFixtures();
      await openPicker(tester);
      expect(find.byKey(const ValueKey(_shieldRowKey)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('connecting via the UPnP id spins on the merged row', (
    tester,
  ) async {
    await pump(tester);
    fake.addCastFixtures();
    fake.forceSession(
      _session(
        CastStatus.connecting,
        device: CastDevice(
          id: FakeCastController.upnpShield,
          name: 'Living Room Shield',
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2026),
        ),
      ),
    );
    await openPicker(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey(_shieldRowKey)),
        matching: find.byType(CastBusyIndicator),
      ),
      findsOneWidget,
    );
  });

  group('Sonos rows', () {
    final livingRow = find.byKey(
      ValueKey('castDevice-${FakeCastController.sonosLiving}'),
    );
    final kitchenRow = find.byKey(
      ValueKey('castDevice-${FakeCastController.sonosKitchen}'),
    );
    final bedroomRow = find.byKey(
      ValueKey('castDevice-${FakeCastController.sonosBedroom}'),
    );
    final officeRow = find.byKey(
      ValueKey('castDevice-${FakeCastController.sonosOffice}'),
    );

    Future<void> openSonos(WidgetTester tester) async {
      await pump(tester);
      fake.addSonosFixtures();
      await openPicker(tester);
    }

    testWidgets('a grouped room shows the group icon, its roommates, no Beta', (
      tester,
    ) async {
      await openSonos(tester);
      expect(
        find.descendant(
          of: livingRow,
          matching: find.byIcon(Icons.speaker_group),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: livingRow,
          matching: find.text('Sonos (Beta) · With Kitchen'),
        ),
        findsOneWidget,
      );
      expect(find.text('Beta'), findsNothing);
      expect(
        find.descendant(
          of: kitchenRow,
          matching: find.text('Sonos (Beta) · With Living Room'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a lone room has the speaker icon and just the kind', (
      tester,
    ) async {
      await openSonos(tester);
      expect(
        find.descendant(of: bedroomRow, matching: find.byIcon(Icons.speaker)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bedroomRow, matching: find.textContaining('With')),
        findsNothing,
      );
      expect(
        find.descendant(of: bedroomRow, matching: find.text('Sonos (Beta)')),
        findsOneWidget,
      );
    });

    testWidgets('a bigger group names one room and counts the rest', (
      tester,
    ) async {
      await openSonos(tester);
      fake.addDevice(
        CastDevice(
          id: FakeCastController.sonosLiving,
          name: 'Living Room',
          kind: CastDeviceKind.sonos,
          lastSeen: DateTime(2026),
          group: const CastGroupInfo(
            id: 'g',
            coordinatorId: FakeCastController.sonosLiving,
            memberIds: [
              FakeCastController.sonosLiving,
              FakeCastController.sonosKitchen,
              FakeCastController.sonosBedroom,
              'uuid:gone',
            ],
          ),
        ),
      );
      await tester.pump();
      // The unknown member is skipped, not counted.
      expect(
        find.descendant(
          of: livingRow,
          matching: find.text('Sonos (Beta) · With Kitchen + 1'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a room with UPnP off is disabled and says why', (
      tester,
    ) async {
      await openSonos(tester);
      expect(
        find.descendant(
          of: officeRow,
          matching: find.text(
            'Sonos (Beta) · Turn on UPnP in the Sonos app to cast here.',
          ),
        ),
        findsOneWidget,
      );
      expect(tester.widget<ListTile>(officeRow).enabled, isFalse);
      await tester.tap(officeRow);
      await tester.pump();
      expect(fake.session.status, CastStatus.idle);
    });

    testWidgets('the row label says Sonos and the UPnP reason', (tester) async {
      final handle = tester.ensureSemantics();
      await openSonos(tester);
      expect(
        tester.getSemantics(livingRow).label,
        'Living Room, Sonos (Beta), With Kitchen',
      );
      expect(
        tester.getSemantics(officeRow).label,
        'Office, Sonos (Beta), Turn on UPnP in the Sonos app to cast here.',
      );
      handle.dispose();
    });

    testWidgets('the casting header names the group', (tester) async {
      await pump(tester);
      fake.addSonosFixtures();
      await fake.connect(FakeCastController.sonosLiving);
      await tester.pump();
      await openPicker(tester);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('castCurrentDevice')),
          matching: find.text('Living Room + 1'),
        ),
        findsOneWidget,
      );
      expect(find.text('Playing · Sonos (Beta)'), findsOneWidget);
    });

    testWidgets('manual add of a UPnP-off Sonos explains how to fix it', (
      tester,
    ) async {
      await openSonos(tester);
      fake.manualResult = ManualDeviceResult.upnpDisabled;
      await tester.tap(find.byKey(const ValueKey('castAddByAddress')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('castAddressField')),
        '10.0.0.9',
      );
      await tester.tap(find.byKey(const ValueKey('castAddAddress')));
      await settle(tester);
      expect(
        find.text(
          'This Sonos has UPnP turned off. Turn it on in the Sonos app, then '
          'try again.',
        ),
        findsOneWidget,
      );
    });
  });

  group('Sonos group controls', () {
    const living = FakeCastController.sonosLiving;
    const kitchen = FakeCastController.sonosKitchen;
    const bedroom = FakeCastController.sonosBedroom;
    final memberRow = find.byKey(const ValueKey('castMember-$kitchen'));
    final livingMember = find.byKey(const ValueKey('castMember-$living'));
    final groupLabel = find.text('Group Volume');
    final addBedroom = find.byTooltip('Add Bedroom to Group');
    final removeKitchen = find.byTooltip('Remove Kitchen from Group');

    Future<_VolumeLogFake> openGroup(
      WidgetTester tester, {
      void Function(_VolumeLogFake)? script,
      String room = living,
      _VolumeLogFake? controller,
    }) async {
      final log = controller ?? _VolumeLogFake();
      await pump(tester, controller: log);
      log.addSonosFixtures();
      script?.call(log);
      await log.connect(room);
      await tester.pump();
      await openPicker(tester);
      return log;
    }

    testWidgets('shows Group Volume, a row per room and hides members', (
      tester,
    ) async {
      await openGroup(tester);
      expect(groupLabel, findsOneWidget);
      expect(livingMember, findsOneWidget);
      expect(memberRow, findsOneWidget);
      expect(find.byKey(const ValueKey('castDevice-$kitchen')), findsNothing);
      expect(find.byKey(const ValueKey('castDevice-$living')), findsNothing);
      expect(addBedroom, findsOneWidget);
      expect(find.byTooltip('Add Office to Group'), findsNothing);
      expect(find.byTooltip('Add Kitchen to Group'), findsNothing);
    });

    testWidgets('the group section fits 320 x 640 at text scale 2', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester);
      setAdaptiveTestViewport(tester, const Size(320, 640));
      await openGroup(tester, controller: _VolumeLogFake());
      expect(tester.takeException(), isNull);
      expect(groupLabel, findsOneWidget);
      expect(memberRow, findsOneWidget);
    });

    testWidgets('Add Bedroom makes a member row and drops the list row', (
      tester,
    ) async {
      final log = await openGroup(tester);
      await tester.tap(addBedroom);
      await tester.pump();
      expect(log.session.members.map((m) => m.deviceId), contains(bedroom));
      expect(find.byKey(const ValueKey('castMember-$bedroom')), findsOneWidget);
      expect(find.byKey(const ValueKey('castDevice-$bedroom')), findsNothing);
    });

    testWidgets('a tapped Add stays disabled until the members change', (
      tester,
    ) async {
      final stuck = _StuckGroupFake();
      await openGroup(tester, controller: stuck);
      final button = find.ancestor(
        of: addBedroom,
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      await tester.tap(addBedroom);
      await tester.pump();
      expect(stuck.joins, [bedroom]);
      expect(tester.widget<IconButton>(button).onPressed, isNull);
      // The topology catches up: members change, the button is spent.
      stuck.holding = false;
      await stuck.joinGroup(bedroom);
      await tester.pump();
      expect(find.byKey(const ValueKey('castMember-$bedroom')), findsOneWidget);
    });

    testWidgets('Remove Kitchen drops the rows and the group label', (
      tester,
    ) async {
      await openGroup(tester);
      await tester.tap(removeKitchen);
      await tester.pump();
      expect(memberRow, findsNothing);
      expect(livingMember, findsNothing);
      expect(groupLabel, findsNothing);
      expect(find.byKey(const ValueKey('castVolumeSlider')), findsOneWidget);
      // Kitchen is back in the list with an Add button.
      expect(find.byKey(const ValueKey('castDevice-$kitchen')), findsOneWidget);
    });

    testWidgets('a tapped Remove stays disabled until the members change', (
      tester,
    ) async {
      final stuck = _StuckGroupFake();
      await openGroup(tester, controller: stuck);
      final button = find.ancestor(
        of: removeKitchen,
        matching: find.byType(IconButton),
      );
      await tester.tap(removeKitchen);
      await tester.pump();
      expect(stuck.leaves, [kitchen]);
      expect(tester.widget<IconButton>(button).onPressed, isNull);
      stuck.holding = false;
      await stuck.leaveGroup(kitchen);
      await tester.pump();
      expect(removeKitchen, findsNothing);
    });

    testWidgets('a group volume hold survives a room leaving', (tester) async {
      final log = await openGroup(tester, controller: _DeafGroupVolumeFake());
      final slider = find.byKey(const ValueKey('castVolumeSlider'));
      await tester.drag(slider, const Offset(60, 0));
      await tester.pump();
      final held = tester.widget<Slider>(slider).value;
      expect(log.groupSent, isNotEmpty);
      expect(held, isNot(0.5));
      await log.leaveGroup(kitchen);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<Slider>(slider).value, held);
    });

    testWidgets('a group volume drag survives a room joining', (tester) async {
      final log = await openGroup(tester, room: bedroom);
      final slider = find.byKey(const ValueKey('castVolumeSlider'));
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      await log.joinGroup(kitchen);
      await tester.pump();
      expect(groupLabel, findsOneWidget);
      await gesture.up();
      await tester.pump();
      expect(log.groupSent, isNotEmpty);
    });

    testWidgets('a landed leave re-enables only its own room', (tester) async {
      final stuck = _StuckGroupFake();
      await openGroup(tester, controller: stuck);
      await tester.tap(removeKitchen);
      await tester.pump();
      await tester.tap(addBedroom);
      await tester.pump();
      final add = find.ancestor(
        of: addBedroom,
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(add).onPressed, isNull);
      stuck.holding = false;
      await stuck.leaveGroup(kitchen); // only Kitchen's leave lands
      stuck.holding = true;
      await tester.pump();
      expect(tester.widget<IconButton>(add).onPressed, isNull);
      // Kitchen's own button is spent: it is back in the list, tappable.
      final addKitchen = find.ancestor(
        of: find.byTooltip('Add Kitchen to Group'),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(addKitchen).onPressed, isNotNull);
    });

    testWidgets('an unrelated member change keeps another room pending', (
      tester,
    ) async {
      final stuck = _StuckGroupFake();
      await openGroup(tester, controller: stuck);
      await tester.tap(removeKitchen);
      await tester.pump();
      final button = find.ancestor(
        of: removeKitchen,
        matching: find.byType(IconButton),
      );
      stuck.holding = false;
      await stuck.joinGroup(bedroom); // another room joins; Kitchen stays
      await tester.pump();
      expect(tester.widget<IconButton>(button).onPressed, isNull);
    });

    testWidgets('a join that changes nothing re-enables after 10 s', (
      tester,
    ) async {
      await openGroup(tester, controller: _NoopGroupFake());
      final button = find.ancestor(
        of: addBedroom,
        matching: find.byType(IconButton),
      );
      await tester.tap(addBedroom);
      await tester.pump();
      expect(tester.widget<IconButton>(button).onPressed, isNull);
      await tester.pump(const Duration(seconds: 9));
      expect(tester.widget<IconButton>(button).onPressed, isNull);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      // A fresh pending timer must not outlive the picker.
      await tester.tap(addBedroom);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a refused join says so and re-enables Add', (tester) async {
      final handle = tester.ensureSemantics();
      await openGroup(tester, controller: _RefusedGroupFake());
      final button = find.ancestor(
        of: addBedroom,
        matching: find.byType(IconButton),
      );
      await tester.tap(addBedroom);
      await tester.pump();
      expect(find.text("Couldn't add Bedroom to the group"), findsOneWidget);
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      expect(
        tester
            .getSemantics(find.byKey(const ValueKey('castGroupError')))
            .getSemanticsData()
            .flagsCollection
            .isLiveRegion,
        isTrue,
      );
      handle.dispose();
    });

    testWidgets('a refused leave says so', (tester) async {
      await openGroup(tester, controller: _RefusedGroupFake());
      await tester.tap(removeKitchen);
      await tester.pump();
      expect(
        find.text("Couldn't remove Kitchen from the group"),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('castGroupError')), findsOneWidget);
    });

    testWidgets('the refusal message clears after 6 s', (tester) async {
      await openGroup(tester, controller: _RefusedGroupFake());
      await tester.tap(addBedroom);
      await tester.pump();
      expect(find.byKey(const ValueKey('castGroupError')), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(find.byKey(const ValueKey('castGroupError')), findsNothing);
      // A fresh error timer must not outlive the picker.
      await tester.tap(addBedroom);
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a successful join shows no refusal message', (tester) async {
      await openGroup(tester);
      await tester.tap(addBedroom);
      await tester.pump();
      expect(find.byKey(const ValueKey('castGroupError')), findsNothing);
    });

    testWidgets('dragging Kitchen sets only its volume', (tester) async {
      final log = await openGroup(tester);
      final groupBefore = log.session.volume;
      final slider = find.descendant(
        of: memberRow,
        matching: find.byType(Slider),
      );
      await tester.drag(slider, const Offset(40, 0));
      await tester.pump();
      expect(log.memberSent.keys, [kitchen]);
      expect(log.memberSent[kitchen], greaterThan(0.5));
      expect(log.groupSent, isEmpty);
      expect(log.session.volume, groupBefore);
    });

    testWidgets('an unanswered member volume holds for 6 s, not 2', (
      tester,
    ) async {
      await openGroup(tester, controller: _StuckGroupFake());
      final slider = find.descendant(
        of: memberRow,
        matching: find.byType(Slider),
      );
      await tester.drag(slider, const Offset(40, 0));
      await tester.pump();
      final held = tester.widget<Slider>(slider).value;
      expect(held, greaterThan(0.5));
      await tester.pump(const Duration(seconds: 5));
      expect(tester.widget<Slider>(slider).value, held);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.widget<Slider>(slider).value, 0.5);
    });

    testWidgets('a fixed-volume room is disabled and says why', (tester) async {
      await openGroup(tester, script: (l) => l.fixedVolumeRooms.add(kitchen));
      final slider = find.descendant(
        of: memberRow,
        matching: find.byType(Slider),
      );
      expect(tester.widget<Slider>(slider).onChanged, isNull);
      expect(find.byTooltip('Volume is set on Kitchen'), findsOneWidget);
      expect(
        tester
            .widget<Slider>(
              find.descendant(of: livingMember, matching: find.byType(Slider)),
            )
            .onChanged,
        isNotNull,
      );
    });

    testWidgets(
      'without member volume the rows have no slider but leave works',
      (tester) async {
        final log = await openGroup(
          tester,
          script: (l) => l.sonosCapabilities = const CastCapabilities(
            volume: true,
            groups: true,
          ),
        );
        expect(memberRow, findsOneWidget);
        expect(
          find.descendant(of: memberRow, matching: find.byType(Slider)),
          findsNothing,
        );
        await tester.tap(removeKitchen);
        await tester.pump();
        expect(log.session.members, hasLength(1));
        expect(memberRow, findsNothing);
      },
    );

    testWidgets('per-room volume works before join and leave ship', (
      tester,
    ) async {
      // S5a: the receiver reports rooms and per-room volume, but join/leave
      // (groups) has not landed yet.
      final log = await openGroup(
        tester,
        script: (l) => l.sonosCapabilities = const CastCapabilities(
          seek: true,
          gapless: true,
          volume: true,
          memberVolume: true,
        ),
      );
      expect(groupLabel, findsOneWidget);
      expect(livingMember, findsOneWidget);
      expect(memberRow, findsOneWidget);
      expect(
        find.descendant(of: memberRow, matching: find.byType(Slider)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: livingMember, matching: find.byType(Slider)),
        findsOneWidget,
      );
      // No join/leave: no Remove buttons and no Add buttons on other rooms.
      expect(find.byIcon(Icons.remove_circle_outline), findsNothing);
      expect(find.byIcon(Icons.add_circle_outline), findsNothing);
      // Members stay hidden from the device list.
      expect(find.byKey(const ValueKey('castDevice-$kitchen')), findsNothing);
      expect(find.byKey(const ValueKey('castDevice-$living')), findsNothing);
      // Per-room volume still works: dragging Kitchen sets only its volume.
      final groupBefore = log.session.volume;
      await tester.drag(
        find.descendant(of: memberRow, matching: find.byType(Slider)),
        const Offset(40, 0),
      );
      await tester.pump();
      expect(log.memberSent.keys, [kitchen]);
      expect(log.memberSent[kitchen], greaterThan(0.5));
      expect(log.groupSent, isEmpty);
      expect(log.session.volume, groupBefore);
    });

    testWidgets('a handover reorder keeps each row and its held value', (
      tester,
    ) async {
      final log = await openGroup(tester);
      final slider = find.descendant(
        of: memberRow,
        matching: find.byType(Slider),
      );
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      final held = tester.widget<Slider>(slider).value;
      expect(held, greaterThan(0.5));
      // New coordinator: same rooms, other order.
      final s = log.session;
      log.forceSession(
        CastSessionState(
          status: s.status,
          device: s.device,
          capabilities: s.capabilities,
          volume: s.volume,
          volumeStep: s.volumeStep,
          streamMode: s.streamMode,
          queueOnReceiver: s.queueOnReceiver,
          members: s.members.reversed.toList(),
        ),
      );
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, held);
      await gesture.up();
      await tester.pump();
      expect(log.memberSent.keys, [kitchen]);
    });

    testWidgets('a member leaving mid-drag throws nothing and sends nothing', (
      tester,
    ) async {
      final log = await openGroup(tester);
      final slider = find.descendant(
        of: memberRow,
        matching: find.byType(Slider),
      );
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      await log.leaveGroup(kitchen);
      await tester.pump();
      expect(memberRow, findsNothing);
      await gesture.up();
      await tester.pump(const Duration(seconds: 7));
      expect(tester.takeException(), isNull);
      expect(log.memberSent, isEmpty);
    });

    testWidgets('a group of one shows plain Volume and no rows', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await openGroup(tester, room: bedroom);
      expect(groupLabel, findsNothing);
      expect(find.byTooltip('Remove Bedroom from Group'), findsNothing);
      expect(find.byKey(const ValueKey('castMember-$bedroom')), findsNothing);
      expect(find.bySemanticsLabel('Volume'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a UPnP session shows no group controls', (tester) async {
      await pump(tester);
      fake.addDevice(_device('tv', 'Living Room TV'));
      fake.forceSession(
        _session(CastStatus.casting, device: _device('tv', 'Living Room TV')),
      );
      await tester.pump();
      await openPicker(tester);
      expect(groupLabel, findsNothing);
      expect(find.byIcon(Icons.remove_circle_outline), findsNothing);
      expect(find.byIcon(Icons.add_circle_outline), findsNothing);
    });

    testWidgets('flag off never opens the picker', (tester) async {
      await pump(tester, enabled: false);
      expect(find.byKey(const ValueKey('cast')), findsOneWidget);
      expect(picker, findsNothing);
      expect(groupLabel, findsNothing);
    });
  });
}
