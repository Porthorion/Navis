import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

import '../../../../helpers/haptics_spy.dart';

void main() {
  test('player overlay controller preserves LIFO dismissal order', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final controller = container.read(playerOverlayStackProvider.notifier);

    expect(container.read(playerOverlayStackProvider), isEmpty);
    expect(container.read(playerSheetExpandedProvider), isFalse);
    expect(container.read(queueOverlayVisibleProvider), isFalse);

    controller.showQueue();

    expect(
      container.read(playerOverlayStackProvider),
      orderedEquals(<PlayerOverlayRoute>[
        PlayerOverlayRoute.nowPlaying,
        PlayerOverlayRoute.queue,
      ]),
    );
    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    expect(controller.dismissTop(), isTrue);
    expect(
      container.read(playerOverlayStackProvider),
      orderedEquals(<PlayerOverlayRoute>[PlayerOverlayRoute.nowPlaying]),
    );
    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(container.read(queueOverlayVisibleProvider), isFalse);

    controller.showQueue();
    controller.collapse();

    expect(container.read(playerOverlayStackProvider), isEmpty);
    expect(container.read(playerSheetExpandedProvider), isFalse);
    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  group('queue haptics (S2b)', () {
    // The test binding's default platform is Android.
    Future<(PlayerOverlayController, HapticsSpy)> pump(
      WidgetTester tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final spy = HapticsSpy.install(tester);
      return (container.read(playerOverlayStackProvider.notifier), spy);
    }

    testWidgets('opening the queue plays one dragEnd, a repeat none', (
      tester,
    ) async {
      final (controller, spy) = await pump(tester);
      controller.showQueue();
      expect(await spy.take(tester), ['dragEnd']);
      controller.showQueue();
      controller.showQueueOnly();
      expect(await spy.take(tester), isEmpty);
    });

    testWidgets('showQueueOnly opens with one dragEnd', (tester) async {
      final (controller, spy) = await pump(tester);
      controller.showQueueOnly();
      expect(await spy.take(tester), ['dragEnd']);
    });

    testWidgets('showQueueOnly(haptic: false) opens silently', (tester) async {
      final (controller, spy) = await pump(tester);
      controller.showQueueOnly(haptic: false);
      expect(await spy.take(tester), isEmpty);
      expect(controller.dismissTop(), isTrue);
      controller.showQueueOnly();
      expect(await spy.take(tester), ['dragEnd'], reason: 'default plays');
    });

    testWidgets('expanding Now Playing alone is silent', (tester) async {
      final (controller, spy) = await pump(tester);
      controller.expand();
      expect(await spy.take(tester), isEmpty);
    });

    testWidgets('dismissTop is silent: the overlay plays the close haptic', (
      tester,
    ) async {
      final (controller, spy) = await pump(tester);
      controller.showQueue();
      await spy.take(tester);
      expect(controller.dismissTop(), isTrue);
      expect(controller.dismissTop(), isTrue);
      expect(await spy.take(tester), isEmpty);
    });

    testWidgets('hideQueue, clear and collapse stay silent', (tester) async {
      final (controller, spy) = await pump(tester);
      controller.showQueue();
      await spy.take(tester);
      controller.hideQueue();
      controller.showQueue();
      await spy.take(tester);
      controller.collapse();
      controller.showQueue();
      await spy.take(tester);
      controller.clear();
      expect(await spy.take(tester), isEmpty);
    });

    testWidgets('desktop is silent', (tester) async {
      final (controller, spy) = await pump(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      controller.showQueue();
      controller.dismissTop();
      expect(await spy.take(tester), isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the master switch silences both', (tester) async {
      final (controller, spy) = await pump(tester);
      NavisHaptics.prefs = HapticsPrefs.fromColumns(false, 0);
      controller.showQueue();
      controller.dismissTop();
      expect(await spy.take(tester), isEmpty);
    });
  });
}
