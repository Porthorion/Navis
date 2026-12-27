import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/status_card.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/drift_cast_device_settings_store.dart'
    show kSonosCompatibilityFlags, kUpnpCompatibilityFlags;
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/casting/presentation/cast_device_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_tokens.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/dock_inset_probe.dart';
import '../../../../helpers/test_theme.dart';

final _tokenCopy =
    'The TV gets a sign-in token that can replay your account access. '
    'It${String.fromCharCode(39)}s not the most secure method; use it only on networks you trust.';

/// Scripts the API key state and the calls made to it.
class _KeyFake extends FakeCastController {
  new();

  CastApiKeyState? seed;
  bool failCalls = false;
  bool canCreate = true;
  final calls = <String>[];

  /// The next [holdWrites] writes wait on a gate each; [gates] lists them.
  int holdWrites = 0;
  final gates = <Completer<void>>[];
  int inFlightWrites = 0;
  int maxInFlightWrites = 0;
  int writeCount = 0;

  /// Paste calls wait on this when set.
  Completer<void>? pasteGate;

  /// Relays the fake's key changes so tests can also inject stream errors.
  final keyChanges = StreamController<CastApiKeyState>.broadcast(sync: true);
  bool _relaying = false;

  @override
  Stream<CastApiKeyState> changesFor(String serverId) {
    if (!_relaying) {
      _relaying = true;
      super.changesFor(serverId).listen(keyChanges.add);
    }
    return keyChanges.stream;
  }

  @override
  CastApiKeyState stateFor(String serverId) => seed ?? super.stateFor(serverId);

  @override
  bool canCreateNavisKey(String serverId) => canCreate;

  Future<void> _call(
    String call,
    Future<void> Function() act, {
    Completer<void>? gate,
  }) async {
    calls.add(call);
    await gate?.future;
    if (failCalls) throw StateError('nope');
    seed = null;
    await act();
  }

  @override
  Future<void> createNavisCastKey(String serverId) =>
      _call('create', () => super.createNavisCastKey(serverId));

  @override
  Future<void> pasteKey(String serverId, String key) =>
      _call('paste:$key', () => super.pasteKey(serverId, key), gate: pasteGate);

  @override
  Future<void> revokeKey(String serverId) =>
      _call('revoke', () => super.revokeKey(serverId));

  @override
  Future<void> write(CastDeviceSettings settings) async {
    if (failCalls) throw StateError('disk');
    writeCount++;
    inFlightWrites++;
    maxInFlightWrites = max(maxInFlightWrites, inFlightWrites);
    try {
      if (holdWrites > 0) {
        holdWrites--;
        final gate = Completer<void>();
        gates.add(gate);
        await gate.future;
      }
      await super.write(settings);
    } finally {
      inFlightWrites--;
    }
  }
}

const _flags = [
  CastCompatibilityFlag(id: 'noSeek', labelKey: 'castFlagNoSeek'),
];

final _config = ServerConfigModel(
  url: 'https://music.example.com',
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
);

List<Override> _overrides(_KeyFake fake) => [
  castingEnabledProvider.overrideWithValue(true),
  castControllerProvider.overrideWithValue(fake),
  castDeviceSettingsStoreProvider.overrideWithValue(fake),
  castApiKeyControllerProvider.overrideWithValue(fake),
  integrationAccountScopeProvider.overrideWithValue('srv-1'),
  serverConfigStateProvider.overrideWithValue(AsyncData(_config)),
];

Widget _app(Widget home, {GoRouter? router}) {
  Widget adaptive(BuildContext context, Widget? child) => AdaptiveContextScope(
    adaptiveContext: resolveAdaptiveContext(
      desktopRuntime: false,
      viewportSize: MediaQuery.sizeOf(context),
      safePadding: EdgeInsets.zero,
    ),
    child: child!,
  );
  return router == null
      ? MaterialApp(
          theme: testTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: adaptive,
          home: home,
        )
      : MaterialApp.router(
          theme: testTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: adaptive,
          routerConfig: router,
        );
}

void main() {
  late _KeyFake fake;

  Future<void> pump(
    WidgetTester tester, {
    CastDeviceSettings? settings,
    CastApiKeyState? keyState,
    bool discovered = false,
    bool remembered = false,
    bool castFixtures = false,
    CastDeviceKind kind = CastDeviceKind.upnp,
    String deviceId = 'tv',
    bool canCreate = true,
    // Tall: the radio rows push the later sections below a phone screen.
    Size size = const Size(390, 1600),
    TextScaler? textScaler,
  }) async {
    fake = _KeyFake()
      ..seed = keyState
      ..canCreate = canCreate;
    final device = CastDevice(
      id: deviceId,
      name: 'Living Room TV',
      kind: kind,
      lastSeen: DateTime(2026),
    );
    if (discovered) fake.addDevice(device);
    if (castFixtures) fake.addCastFixtures();
    if (remembered) await fake.remember(device);
    addTearDown(fake.dispose);
    addTearDown(fake.keyChanges.close);
    if (settings != null) await fake.write(settings);
    final screen = CastDeviceSettingsScreen(deviceId: deviceId);
    Widget home = screen;
    if (textScaler != null) {
      home = Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: screen,
        ),
      );
    }
    setAdaptiveTestViewport(tester, size);
    await tester.pumpWidget(
      ProviderScope(overrides: _overrides(fake), child: _app(home)),
    );
    await tester.pumpAndSettle();
  }

  Future<CastDeviceSettings> stored() => fake.read('tv');

  Finder key(String k) => find.byKey(ValueKey<String>(k));

  /// The stream mode radio group's current value, built or not.
  CastStreamMode? streamMode(WidgetTester tester) => tester
      .widget<RadioGroup<CastStreamMode>>(
        find.byKey(
          const ValueKey<String>('castStreamMode'),
          skipOffstage: false,
        ),
      )
      .groupValue;

  bool modeEnabled(WidgetTester tester, CastStreamMode mode) => tester
      .widget<RadioListTile<CastStreamMode>>(
        find.byKey(
          ValueKey<String>('castStreamMode-${mode.name}'),
          skipOffstage: false,
        ),
      )
      .enabled!;

  group('settings search drift', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    String title(SettingsSearchItem item) => settingsSearchEntries([
      SettingsSearchEntry(
        title: '',
        icon: Icons.circle,
        page: SettingsPage.playback,
      ),
    ], l10n).firstWhere((e) => e.item == item).title;

    testWidgets('proxy-mode rows the registry names are on the screen', (
      tester,
    ) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          availableFlags: _flags,
        ),
        discovered: true,
      );
      for (final item in [
        SettingsSearchItem.castGapless,
        SettingsSearchItem.castVolumeStep,
        SettingsSearchItem.castCompatibility,
        SettingsSearchItem.castAudioProcessing,
      ]) {
        expect(find.text(title(item)), findsWidgets, reason: item.name);
      }
      // Stream Mode is a Semantics label on the radio group, not a Text.
      expect(
        find.bySemanticsLabel(title(SettingsSearchItem.castStreamMode)),
        findsWidgets,
      );
    });

    testWidgets('the API key section the registry names is on the screen', (
      tester,
    ) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          streamMode: CastStreamMode.directApiKey,
        ),
        keyState: CastApiKeyState.pasteRequired,
        discovered: true,
      );
      expect(find.text(title(SettingsSearchItem.castApiKey)), findsWidgets);
    });
  });

  group('settings', () {
    testWidgets('a merged row UPnP id resolves to its alt', (tester) async {
      await pump(
        tester,
        deviceId: FakeCastController.upnpShield,
        castFixtures: true,
      );
      expect(find.text('SHIELD'), findsOneWidget);
    });

    testWidgets('loads from the store and shows the device name', (
      tester,
    ) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          volumeStep: 10,
          streamMode: CastStreamMode.directToken,
          enabledFlagIds: {'noSeek'},
          availableFlags: _flags,
        ),
        discovered: true,
      );
      expect(find.text('Device Settings'), findsOneWidget);
      expect(find.text('Living Room TV'), findsOneWidget);
      expect(
        tester.widget<SegmentedButton<int>>(key('castVolumeStep')).selected,
        {10},
      );
      expect(streamMode(tester), CastStreamMode.directToken);
      expect(
        tester
            .widget<Switch>(
              find.descendant(
                of: key('castFlag-noSeek'),
                matching: find.byType(Switch),
              ),
            )
            .value,
        isTrue,
      );
    });

    testWidgets('flag titles come from the catalog; unknown ids stay raw', (
      tester,
    ) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          availableFlags: [
            CastCompatibilityFlag(id: 'poll_only', labelKey: 'poll_only'),
            CastCompatibilityFlag(id: 'x_future', labelKey: 'x_future'),
          ],
        ),
      );
      expect(find.text('Poll for Status'), findsOneWidget);
      expect(
        find.text("For devices that don't report playback progress."),
        findsOneWidget,
      );
      expect(find.text('x_future'), findsOneWidget);
    });

    testWidgets('every change is written through the store', (tester) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          availableFlags: _flags,
        ),
      );
      await tester.tap(key('castGaplessSwitch'));
      await tester.pumpAndSettle();
      expect((await stored()).gapless, isFalse);

      await tester.tap(key('castFlag-noSeek'));
      await tester.pumpAndSettle();
      expect((await stored()).enabledFlagIds, {'noSeek'});

      await tester.tap(find.text('10%'));
      await tester.pumpAndSettle();
      expect((await stored()).volumeStep, 10);

      await tester.tap(find.text('Direct (Password Token)'));
      await tester.pumpAndSettle();
      final s = await stored();
      expect(s.streamMode, CastStreamMode.directToken);
      // Untouched fields survive the write.
      expect(s.gapless, isFalse);
      expect(s.availableFlags, _flags);
    });

    testWidgets('audio processing shows Auto by default and saves Off', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('Navis audio processing'), findsOneWidget);
      expect(
        tester
            .widget<SegmentedButton<CastAudioProcessing>>(
              key('castAudioProcessing'),
            )
            .selected,
        {CastAudioProcessing.auto},
      );
      await tester.tap(
        find.descendant(
          of: key('castAudioProcessing'),
          matching: find.text('Off'),
        ),
      );
      await tester.pumpAndSettle();
      expect((await stored()).audioProcessing, CastAudioProcessing.off);
      await tester.tap(
        find.descendant(
          of: key('castAudioProcessing'),
          matching: find.text('Auto'),
        ),
      );
      await tester.pumpAndSettle();
      expect((await stored()).audioProcessing, CastAudioProcessing.auto);
    });

    testWidgets('audio processing keeps the other settings when written', (
      tester,
    ) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(deviceId: 'tv', volumeStep: 10),
      );
      await tester.tap(
        find.descendant(
          of: key('castAudioProcessing'),
          matching: find.text('Off'),
        ),
      );
      await tester.pumpAndSettle();
      final s = await stored();
      expect(s.audioProcessing, CastAudioProcessing.off);
      expect(s.volumeStep, 10);
    });

    testWidgets('audio processing is hidden for direct-mode devices', (
      tester,
    ) async {
      for (final mode in [
        CastStreamMode.directApiKey,
        CastStreamMode.directToken,
      ]) {
        await pump(
          tester,
          settings: CastDeviceSettings(deviceId: 'tv', streamMode: mode),
        );
        expect(key('castAudioProcessing'), findsNothing);
        expect(find.text('Navis audio processing'), findsNothing);
      }
    });

    testWidgets('audio processing follows the stream mode segment', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.text('Direct (Password Token)'));
      await tester.pumpAndSettle();
      expect(key('castAudioProcessing'), findsNothing);
      await tester.tap(find.text('Proxy'));
      await tester.pumpAndSettle();
      expect(key('castAudioProcessing'), findsOneWidget);
    });

    testWidgets('audio processing fits a narrow screen at large text', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(320, 640),
        textScaler: const TextScaler.linear(2),
      );
      await tester.scrollUntilVisible(
        key('castAudioProcessing'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(key('castAudioProcessing'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a flag write keeps audioProcessing off', (tester) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          availableFlags: _flags,
          audioProcessing: CastAudioProcessing.off,
        ),
      );
      await tester.tap(key('castFlag-noSeek'));
      await tester.pumpAndSettle();
      final s = await stored();
      expect(s.enabledFlagIds, {'noSeek'});
      expect(s.audioProcessing, CastAudioProcessing.off);
    });

    testWidgets('gapless is disabled when the device cannot set next', (
      tester,
    ) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          supportsSetNext: false,
        ),
      );
      expect(find.text("This device can't do gapless playback."), findsOne);
      final tile = tester.widget<Switch>(
        find.descendant(
          of: key('castGaplessSwitch'),
          matching: find.byType(Switch),
        ),
      );
      expect(tile.onChanged, isNull);
    });

    testWidgets('gapless is enabled while support is unknown', (tester) async {
      await pump(tester);
      expect(find.text("This device can't do gapless playback."), findsNothing);
      await tester.tap(key('castGaplessSwitch'));
      await tester.pumpAndSettle();
      expect((await stored()).gapless, isFalse);
    });

    testWidgets('a failed write puts the old value back and says so', (
      tester,
    ) async {
      await pump(tester);
      fake.failCalls = true;
      await tester.tap(key('castGaplessSwitch'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't save that change."), findsOneWidget);
      expect(
        tester
            .widget<Switch>(
              find.descendant(
                of: key('castGaplessSwitch'),
                matching: find.byType(Switch),
              ),
            )
            .value,
        isTrue,
      );
    });

    testWidgets('an unknown device shows the generic title only', (
      tester,
    ) async {
      await pump(tester, deviceId: 'uuid:2fac1234-31f8-11b4-a222-08002b34c003');
      expect(find.text('Device Settings'), findsOneWidget);
      expect(key('castDeviceSettingsDeviceName'), findsNothing);
      expect(find.textContaining('uuid:'), findsNothing);
    });

    testWidgets('a long device name stays on one line', (tester) async {
      fake = _KeyFake();
      addTearDown(fake.dispose);
      addTearDown(fake.keyChanges.close);
      fake.addDevice(
        CastDevice(
          id: 'tv',
          name: 'A Very Long Living Room Television Name ' * 6,
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2026),
        ),
      );
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(fake),
          child: _app(const CastDeviceSettingsScreen(deviceId: 'tv')),
        ),
      );
      await tester.pumpAndSettle();
      final name = tester.widget<Text>(key('castDeviceSettingsDeviceName'));
      expect(name.maxLines, 1);
      expect(name.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed write has a live-region error', (tester) async {
      await pump(tester);
      fake.failCalls = true;
      await tester.tap(key('castGaplessSwitch'));
      await tester.pumpAndSettle();
      expect(
        find.ancestor(
          of: key('castDeviceSettingsSaveError'),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('overlapping writes: a failure shows what the store holds', (
      tester,
    ) async {
      await pump(tester);
      fake.holdWrites = 1;
      // A: gapless off, held in the store.
      await tester.tap(key('castGaplessSwitch'));
      await tester.pump();
      // B: volume 10 on top of A's local state.
      await tester.tap(find.text('10%'));
      await tester.pump();
      expect(fake.gates, hasLength(1));
      expect(fake.writeCount, 1, reason: 'B waits for A');
      fake.gates.single.completeError(StateError('disk'));
      await tester.pumpAndSettle();

      final saved = await stored();
      final gapless = tester
          .widget<Switch>(
            find.descendant(
              of: key('castGaplessSwitch'),
              matching: find.byType(Switch),
            ),
          )
          .value;
      final volume = tester
          .widget<SegmentedButton<int>>(key('castVolumeStep'))
          .selected;
      expect(gapless, saved.gapless);
      expect(volume, {saved.volumeStep});
      expect(find.text("Couldn't save that change."), findsOneWidget);
      expect(fake.maxInFlightWrites, 1);
    });

    testWidgets('rapid toggles write in order and end on the last state', (
      tester,
    ) async {
      await pump(tester);
      fake.holdWrites = 1;
      await tester.tap(key('castGaplessSwitch'));
      await tester.pump();
      await tester.tap(key('castGaplessSwitch'));
      await tester.pump();
      await tester.tap(key('castGaplessSwitch'));
      await tester.pump();
      fake.gates.single.complete();
      await tester.pumpAndSettle();
      expect(fake.maxInFlightWrites, 1);
      expect((await stored()).gapless, isFalse);
      expect(
        tester
            .widget<Switch>(
              find.descendant(
                of: key('castGaplessSwitch'),
                matching: find.byType(Switch),
              ),
            )
            .value,
        isFalse,
      );
      expect(find.text("Couldn't save that change."), findsNothing);
    });

    testWidgets('changing the device id reloads the form', (tester) async {
      final id = ValueNotifier<String>('tv');
      addTearDown(id.dispose);
      fake = _KeyFake();
      addTearDown(fake.dispose);
      addTearDown(fake.keyChanges.close);
      await fake.write(
        const CastDeviceSettings(deviceId: 'tv', volumeStep: 10),
      );
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(fake),
          child: _app(
            ValueListenableBuilder<String>(
              valueListenable: id,
              builder: (_, v, _) => CastDeviceSettingsScreen(deviceId: v),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Set<int> volume() =>
          tester.widget<SegmentedButton<int>>(key('castVolumeStep')).selected;
      expect(volume(), {10});
      id.value = 'other';
      await tester.pumpAndSettle();
      expect(volume(), {5});
      await tester.tap(find.text('2%'));
      await tester.pumpAndSettle();
      expect((await fake.read('other')).volumeStep, 2);
      expect((await fake.read('tv')).volumeStep, 10);
    });

    testWidgets('token mode shows the calm copy', (tester) async {
      await pump(tester);
      expect(find.text(_tokenCopy), findsNothing);
      await tester.tap(find.text('Direct (Password Token)'));
      await tester.pumpAndSettle();
      expect(find.text(_tokenCopy), findsOneWidget);
      final style = tester.widget<Text>(find.text(_tokenCopy)).style!;
      final scheme = Theme.of(tester.element(find.text(_tokenCopy)))
          .colorScheme;
      expect(style.color, scheme.onSurfaceVariant);
    });

    testWidgets('the settings list clears the floating dock', (tester) async {
      fake = _KeyFake();
      addTearDown(fake.dispose);
      addTearDown(fake.keyChanges.close);
      Widget docked(BuildContext context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(padding: const EdgeInsets.only(bottom: 120)),
        child: const CastDeviceSettingsScreen(deviceId: 'tv'),
      );
      EdgeInsets listPadding() =>
          tester.widget<ListView>(find.byType(ListView).first).padding!
              as EdgeInsets;

      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(fake),
          child: _app(Builder(builder: docked)),
        ),
      );
      await tester.pumpAndSettle();
      expect(listPadding().bottom, NavisSpace.md + 120);

      // Without a dock the trailing padding is just the base spacing.
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(fake),
          child: _app(const CastDeviceSettingsScreen(deviceId: 'tv')),
        ),
      );
      await tester.pumpAndSettle();
      expect(listPadding().bottom, NavisSpace.md);
    });

    for (final size in dockProbeSizes) {
      testWidgets(
        'settings scroll under the floating dock @${size.width.toInt()}',
        (tester) async {
          await expectPageScrollsUnderDock(
            tester,
            () => pump(
              tester,
              settings: const CastDeviceSettings(
                deviceId: 'tv',
                availableFlags: kUpnpCompatibilityFlags,
              ),
              discovered: true,
              size: size,
              // Fixture-only: a full UPnP form still fits the 834x1194
              // viewport, so the scaler makes it overflow without touching
              // app code.
              textScaler: TextScaler.linear(1.6),
            ),
            size: size,
          );
        },
      );
    }
  });

  group('API key', () {
    const directKey = CastDeviceSettings(
      deviceId: 'tv',
      streamMode: CastStreamMode.directApiKey,
    );

    testWidgets('unsupported disables the segment and explains', (
      tester,
    ) async {
      await pump(tester, settings: directKey);
      expect(find.text("This server doesn't support API keys."), findsOne);
      expect(key('castApiKeyRemove'), findsNothing);
      await tester.tap(find.text('Direct (API Key)'));
      await tester.pumpAndSettle();
      expect(fake.calls, isEmpty);
      expect((await stored()).streamMode, CastStreamMode.directApiKey);
      await tester.tap(find.text('Proxy'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Direct (API Key)'));
      await tester.pumpAndSettle();
      expect((await stored()).streamMode, CastStreamMode.proxy);
    });

    testWidgets('a disabled stored mode keeps the rows keyboard-reachable', (
      tester,
    ) async {
      await pump(tester, settings: directKey);
      expect(find.text("This server doesn't support API keys."), findsOne);
      // Tab until a stream-mode row has focus (bounded).
      bool inModeGroup() {
        final focus = FocusManager.instance.primaryFocus?.context;
        return focus != null &&
            find
                .descendant(
                  of: key('castStreamMode'),
                  matching: find.byWidget(focus.widget),
                )
                .evaluate()
                .isNotEmpty;
      }

      for (var i = 0; i < 40 && !inModeGroup(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(inModeGroup(), isTrue, reason: 'no stream-mode row got focus');
      // Proxy is the first enabled row, so it takes the focus.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect((await stored()).streamMode, CastStreamMode.proxy);
    });

    testWidgets('hidden unless the mode is Direct (API Key)', (tester) async {
      await pump(tester, keyState: CastApiKeyState.navisManaged);
      expect(find.textContaining('cast key'), findsNothing);
      await tester.tap(find.text('Direct (API Key)'));
      await tester.pumpAndSettle();
      expect(
        find.text('Navis manages a cast key on music.example.com.'),
        findsOneWidget,
      );
    });

    testWidgets('navisManaged removes after confirming', (tester) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.navisManaged,
      );
      await tester.tap(key('castApiKeyRemove'));
      await tester.pumpAndSettle();
      // Cancelling does nothing.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(fake.calls, isEmpty);

      await tester.tap(key('castApiKeyRemove'));
      await tester.pumpAndSettle();
      await tester.tap(key('castApiKeyRemoveConfirm'));
      await tester.pumpAndSettle();
      expect(fake.calls, ['revoke']);
      // The controller moved to pasteRequired and the UI follows.
      expect(key('castApiKeyCreate'), findsOneWidget);
    });

    testWidgets('pasteRequired creates a key', (tester) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.pasteRequired,
      );
      expect(
        find.text('Direct casting needs an API key for music.example.com.'),
        findsOneWidget,
      );
      await tester.tap(key('castApiKeyCreate'));
      await tester.pumpAndSettle();
      expect(fake.calls, ['create']);
      expect(key('castApiKeyRemove'), findsOneWidget);
    });

    testWidgets('Create Key is hidden when the server cannot create one', (
      tester,
    ) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.pasteRequired,
        canCreate: false,
      );
      expect(key('castApiKeyCreate'), findsNothing);
      expect(key('castApiKeyField'), findsOneWidget);
    });

    testWidgets('paste trims, obscures and rejects empty input', (
      tester,
    ) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.pasteRequired,
      );
      final field = tester.widget<TextField>(key('castApiKeyField'));
      expect(field.obscureText, isTrue);
      expect(find.text('Paste an API Key'), findsOneWidget);

      await tester.enterText(key('castApiKeyField'), '   ');
      await tester.tap(key('castApiKeySave'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a key to save.'), findsOneWidget);
      expect(fake.calls, isEmpty);

      await tester.enterText(key('castApiKeyField'), '  abc123 ');
      await tester.tap(key('castApiKeySave'));
      await tester.pumpAndSettle();
      expect(fake.calls, ['paste:abc123']);
      expect(key('castApiKeyRemove'), findsOneWidget);
    });

    testWidgets('rejected says so and offers the same actions', (tester) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.rejected,
      );
      expect(find.text('The server no longer accepts this key.'), findsOne);
      expect(key('castApiKeyCreate'), findsOneWidget);
      expect(key('castApiKeyField'), findsOneWidget);
      expect(key('castApiKeySave'), findsOneWidget);
    });

    testWidgets('controller errors show inline', (tester) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.pasteRequired,
      );
      fake.failCalls = true;
      await tester.tap(key('castApiKeyCreate'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't update the key. Try again."), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a second submit while saving is ignored and keeps the text', (
      tester,
    ) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.pasteRequired,
      );
      fake.pasteGate = Completer<void>();
      fake.failCalls = true;
      await tester.enterText(key('castApiKeyField'), 'abc123');
      await tester.tap(key('castApiKeySave'));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(fake.calls, ['paste:abc123']);
      fake.pasteGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text("Couldn't update the key. Try again."), findsOneWidget);
      expect(
        tester.widget<TextField>(key('castApiKeyField')).controller!.text,
        'abc123',
      );
    });

    testWidgets('a successful save clears the field', (tester) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.rejected,
      );
      await tester.enterText(key('castApiKeyField'), 'abc123');
      await tester.tap(key('castApiKeySave'));
      await tester.pumpAndSettle();
      expect(fake.calls, ['paste:abc123']);
      expect(key('castApiKeyField'), findsNothing);
    });

    testWidgets('the key field opts out of IME learning and autofill', (
      tester,
    ) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.pasteRequired,
      );
      final field = tester.widget<TextField>(key('castApiKeyField'));
      expect(field.obscureText, isTrue);
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(field.autofillHints, isEmpty);
    });

    testWidgets('a stream error shows inline and in a live region', (
      tester,
    ) async {
      await pump(
        tester,
        settings: directKey,
        keyState: CastApiKeyState.pasteRequired,
      );
      fake.keyChanges.addError(StateError('stream'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text("Couldn't update the key. Try again."), findsOneWidget);
      expect(
        find.ancestor(
          of: key('castApiKeyError'),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
    });
  });

  group('picker entry', () {
    // A real UPnP UDN: its colon and dashes must survive route encoding.
    const deviceId = 'uuid:2fac1234-31f8-11b4-a222-08002b34c003';
    Future<GoRouter> pumpPicker(
      WidgetTester tester, {
      required bool casting,
    }) async {
      final controller = FakeCastController();
      addTearDown(controller.dispose);
      final tv = CastDevice(
        id: deviceId,
        name: 'Living Room TV',
        kind: CastDeviceKind.upnp,
        lastSeen: DateTime(2026),
      );
      controller.addDevice(tv);
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(
              body: Align(
                alignment: Alignment.topRight,
                child: CastButton(key: ValueKey('cast')),
              ),
            ),
          ),
          GoRoute(
            path:
                '${AppRoutes.settings}/${AppRoutes.castDeviceSettingsSegment}',
            builder: (_, state) =>
                Text('Settings ${state.pathParameters['deviceId']}'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(controller),
          ],
          child: _app(const SizedBox(), router: router),
        ),
      );
      await tester.pump();
      if (casting) {
        await controller.connect(deviceId);
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('cast')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      return router;
    }

    testWidgets('Device Settings closes the panel and opens the page', (
      tester,
    ) async {
      final router = await pumpPicker(tester, casting: true);
      await tester.tap(key('castDeviceSettingsAction'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(router.state.uri.path, AppRoutes.castDeviceSettings(deviceId));
      expect(find.text('Settings $deviceId'), findsOneWidget);
      expect(find.byKey(const ValueKey('castDevicePicker')), findsNothing);
    });

    testWidgets('not shown while idle', (tester) async {
      await pumpPicker(tester, casting: false);
      expect(key('castDeviceSettingsAction'), findsNothing);
    });
  });

  group('Sonos device settings', () {
    const betaNote =
        'Google Cast and Sonos are in beta and may not work with every device. '
        "If something doesn't work, please tell us.";
    const tokenNote =
        "Sonos plays through Navis, so password token mode isn't available.";
    Finder flagSwitches() =>
        find.byWidgetPredicate((w) => w.key.toString().contains('castFlag-'));
    bool tokenEnabled(WidgetTester tester) =>
        modeEnabled(tester, CastStreamMode.directToken);

    testWidgets('a Sonos room has two flags, the beta note and no token mode', (
      tester,
    ) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          availableFlags: kSonosCompatibilityFlags,
        ),
        discovered: true,
        kind: CastDeviceKind.sonos,
      );
      expect(flagSwitches(), findsNWidgets(2));
      expect(find.text(betaNote), findsOneWidget);
      expect(find.text(tokenNote, skipOffstage: false), findsOneWidget);
      expect(tokenEnabled(tester), isFalse);
    });

    testWidgets(
      'a discovered Sonos room with no stored row shows the Sonos flags',
      (tester) async {
        await pump(tester, discovered: true, kind: CastDeviceKind.sonos);
        expect(flagSwitches(), findsNWidgets(2));
        expect(key('castFlag-always_transcode_mp3'), findsOneWidget);
        expect(key('castFlag-no_volume'), findsOneWidget);
        expect(key('castFlag-poll_only'), findsNothing);
      },
    );

    testWidgets(
      'a stale token mode on Sonos shows the proxy it falls back to',
      (tester) async {
        await pump(
          tester,
          settings: const CastDeviceSettings(
            deviceId: 'tv',
            availableFlags: kSonosCompatibilityFlags,
            streamMode: CastStreamMode.directToken,
          ),
          discovered: true,
          kind: CastDeviceKind.sonos,
        );
        expect(streamMode(tester), CastStreamMode.proxy);
      },
    );

    testWidgets('a remembered Sonos room is recognised without discovery', (
      tester,
    ) async {
      await pump(tester, remembered: true, kind: CastDeviceKind.sonos);
      expect(find.text(betaNote), findsOneWidget);
      expect(tokenEnabled(tester), isFalse);
    });

    testWidgets('a UPnP device keeps five flags and the token mode', (
      tester,
    ) async {
      await pump(
        tester,
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          availableFlags: kUpnpCompatibilityFlags,
        ),
        discovered: true,
      );
      expect(flagSwitches(), findsNWidgets(5));
      expect(find.text(betaNote), findsNothing);
      expect(find.text(tokenNote), findsNothing);
      expect(tokenEnabled(tester), isTrue);
    });
  });

  group('board layout', () {
    double top(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

    testWidgets('sections run Playback, Streaming, Compatibility, processing', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(390, 1600),
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          availableFlags: _flags,
        ),
      );
      final titles = [
        'Playback',
        'Streaming',
        'Compatibility',
        'Navis audio processing',
      ];
      for (final t in titles) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      final ys = [for (final t in titles) top(tester, find.text(t))];
      expect(ys, [...ys]..sort());
      // Gapless and Volume Step belong to Playback; the rest follow.
      expect(top(tester, key('castGaplessSwitch')), greaterThan(ys[0]));
      expect(top(tester, key('castVolumeStep')), lessThan(ys[1]));
      // Section headings use the large title style, not a compact one.
      final style = tester.widget<Text>(find.text('Streaming')).style;
      expect(
        style?.fontSize,
        Theme.of(tester.element(find.text('Streaming')))
            .textTheme
            .titleLarge
            ?.fontSize,
      );
    });

    testWidgets('stream mode is three 48 dp radio rows', (tester) async {
      await pump(tester, size: const Size(390, 1600));
      expect(find.byType(SegmentedButton<CastStreamMode>), findsNothing);
      for (final mode in CastStreamMode.values) {
        final row = key('castStreamMode-${mode.name}');
        expect(row, findsOneWidget);
        expect(
          tester.getSize(row).height,
          greaterThanOrEqualTo(kMinInteractiveDimension),
        );
      }
      expect(streamMode(tester), CastStreamMode.proxy);
      await tester.tap(find.text('Direct (API Key)'));
      await tester.pumpAndSettle();
      expect(streamMode(tester), CastStreamMode.proxy);
    });

    for (final kind in CastDeviceKind.values) {
      final beta = kind != CastDeviceKind.upnp;
      testWidgets('${kind.name}: ${beta ? 'a' : 'no'} beta note at the top', (
        tester,
      ) async {
        await pump(tester, discovered: true, kind: kind);
        final card = find.ancestor(
          of: find.textContaining('are in beta'),
          matching: find.byType(StatusCard),
        );
        expect(card, beta ? findsOneWidget : findsNothing);
        expect(key('castBetaNote'), beta ? findsOneWidget : findsNothing);
        if (beta) {
          expect(
            top(tester, card),
            lessThan(top(tester, find.text('Playback'))),
          );
        }
      });
    }

    testWidgets('no key yet: Create Key spans the width above field and Save', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(390, 1600),
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          streamMode: CastStreamMode.directApiKey,
        ),
        keyState: CastApiKeyState.pasteRequired,
      );
      final create = tester.getSize(key('castApiKeyCreate'));
      final field = tester.getSize(key('castApiKeyField'));
      final save = tester.getSize(key('castApiKeySave'));
      // Create Key fills the row (field + gap + Save).
      expect(create.width, closeTo(field.width + 8 + save.width, 1.0));
      expect(create.height, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(save.height, greaterThanOrEqualTo(kMinInteractiveDimension));
    });

    testWidgets('a failed key call puts the error under the field', (
      tester,
    ) async {
      await pump(
        tester,
        size: const Size(390, 1600),
        settings: const CastDeviceSettings(
          deviceId: 'tv',
          streamMode: CastStreamMode.directApiKey,
        ),
        keyState: CastApiKeyState.pasteRequired,
      );
      fake.failCalls = true;
      await tester.enterText(key('castApiKeyField'), 'abc');
      await tester.tap(key('castApiKeySave'));
      await tester.pumpAndSettle();
      expect(key('castApiKeyError'), findsOneWidget);
      expect(
        top(tester, key('castApiKeyError')),
        greaterThan(top(tester, key('castApiKeyField'))),
      );
      expect(tester.takeException(), isNull);
    });

    for (final size in const [Size(320, 640), Size(390, 844)]) {
      testWidgets('fits ${size.width.toInt()} wide at text scale 2.0', (
        tester,
      ) async {
        await pump(
          tester,
          size: size,
          textScaler: const TextScaler.linear(2),
          kind: CastDeviceKind.sonos,
          discovered: true,
          settings: const CastDeviceSettings(
            deviceId: 'tv',
            streamMode: CastStreamMode.directApiKey,
            availableFlags: kSonosCompatibilityFlags,
          ),
          keyState: CastApiKeyState.rejected,
        );
        final scroll = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          key('castApiKeySave'),
          300,
          scrollable: scroll,
        );
        expect(key('castApiKeySave'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
