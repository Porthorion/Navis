import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_next_track_hint.dart';

import '../../../../helpers/test_theme.dart';

/// Holds Apply now open until [release], like a real seconds-long restart.
class _SlowFake extends FakeCastController {
  final _gate = Completer<void>();
  void release() => _gate.complete();

  @override
  Future<void> applyProcessingNow() async {
    await super.applyProcessingNow();
    await _gate.future;
  }
}

void main() {
  late FakeCastController fake;
  late ProviderContainer container;

  Future<void> connect({
    required bool rendered,
    required bool applyNow,
    bool renderable = false,
    bool casting = true,
    FakeCastController? controller,
  }) async {
    fake = (controller ?? FakeCastController())
      ..connectCapabilities = CastCapabilities(
        seek: true,
        volume: true,
        rendered: rendered,
        renderable: renderable,
        applyNow: applyNow,
      )
      ..addDevice(
        CastDevice(
          id: 'tv',
          name: 'TV',
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2026),
        ),
      );
    addTearDown(fake.dispose);
    container = ProviderContainer(
      overrides: [
        castingEnabledProvider.overrideWithValue(true),
        castControllerProvider.overrideWithValue(fake),
      ],
    );
    addTearDown(container.dispose);
    container.listen(castSessionProvider, (_, _) {});
    if (casting) await fake.connect('tv');
  }

  Future<void> mount(WidgetTester tester, {double width = 390}) =>
      tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: SizedBox(width: width, child: const CastNextTrackHint()),
              ),
            ),
          ),
        ),
      );

  test('providers are false when not casting or not rendered', () async {
    await connect(rendered: true, applyNow: true, casting: false);
    expect(container.read(castRenderedProvider), isFalse);
    expect(container.read(castApplyNowProvider), isFalse);
    await fake.connect('tv');
    expect(container.read(castRenderedProvider), isTrue);
    expect(container.read(castApplyNowProvider), isTrue);
    await fake.disconnect();
    expect(container.read(castRenderedProvider), isFalse);
    expect(container.read(castApplyNowProvider), isFalse);
  });

  testWidgets('hidden while casting without rendering', (tester) async {
    await connect(rendered: false, applyNow: false);
    await mount(tester);
    expect(find.text('Applies from the next track'), findsNothing);
    expect(find.text('Apply now'), findsNothing);
  });

  testWidgets('hidden when not casting', (tester) async {
    await connect(rendered: true, applyNow: true, casting: false);
    await mount(tester);
    expect(find.text('Applies from the next track'), findsNothing);
  });

  testWidgets('rendered without applyNow shows the hint only', (tester) async {
    await connect(rendered: true, applyNow: false);
    await mount(tester);
    expect(find.text('Applies from the next track'), findsOneWidget);
    expect(find.text('Apply now'), findsNothing);
  });

  testWidgets('Apply now calls the controller once per tap', (tester) async {
    await connect(rendered: true, applyNow: true);
    await mount(tester);
    expect(find.text('Applies from the next track'), findsOneWidget);
    await tester.tap(find.text('Apply now'));
    await tester.pump();
    expect(fake.applyProcessingNowCalls, 1);
    expect(
      find.byTooltip('Restarts this track with the new settings'),
      findsOne,
    );
    expect(find.bySemanticsLabel(RegExp('Apply now')), findsOneWidget);
  });

  testWidgets('a double tap on Apply now restarts once', (tester) async {
    final slow = _SlowFake();
    await connect(rendered: true, applyNow: true, controller: slow);
    await mount(tester);
    await tester.tap(find.text('Apply now'));
    await tester.pump();
    await tester.tap(find.text('Apply now'));
    await tester.pump();
    expect(fake.applyProcessingNowCalls, 1);
    slow.release();
    await tester.pump();
    await tester.tap(find.text('Apply now'));
    expect(fake.applyProcessingNowCalls, 2);
  });

  testWidgets('a renderable passthrough track shows the hint, no Apply now', (
    tester,
  ) async {
    // Cast-like: nothing rendered yet, processing would apply next track.
    await connect(rendered: false, renderable: true, applyNow: false);
    await mount(tester);
    expect(find.text('Applies from the next track'), findsOneWidget);
    expect(find.text('Apply now'), findsNothing);
  });

  testWidgets('follows a capability change without remounting', (tester) async {
    await connect(rendered: false, applyNow: false);
    await mount(tester);
    expect(find.text('Applies from the next track'), findsNothing);
    fake.connectCapabilities = const CastCapabilities(
      seek: true,
      volume: true,
      rendered: true,
    );
    await fake.connect('tv');
    await tester.pump();
    expect(find.text('Applies from the next track'), findsOneWidget);
  });

  testWidgets('wraps at narrow width and large text without overflow', (
    tester,
  ) async {
    await connect(rendered: true, applyNow: true);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(tester, width: 200);
    expect(tester.takeException(), isNull);
    expect(find.text('Apply now'), findsOneWidget);
  });
}
