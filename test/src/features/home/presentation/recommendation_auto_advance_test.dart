import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/home/presentation/recommendation_auto_advance.dart';

void main() {
  testWidgets('one-shot deadlines require eligibility and cancel immediately', (
    tester,
  ) async {
    var advances = 0;
    final controller = RecommendationAutoAdvance(
      onAdvance: () => advances++,
      now: tester.binding.clock.now,
    );
    addTearDown(controller.dispose);
    await tester.pump(const Duration(seconds: 20));
    expect(advances, 0);
    controller.setEligible(eligible: true);
    await tester.pump(const Duration(seconds: 7));
    expect(advances, 0);
    // Repeated layout/status checks retain the original deadline.
    controller.setEligible(eligible: true);
    await tester.pump(const Duration(seconds: 1));
    expect(advances, 1);
    controller.setEligible(eligible: false);
    await tester.pump(const Duration(seconds: 30));
    expect(advances, 1);
    controller.setEligible(eligible: true);
    await tester.pump(const Duration(seconds: 7));
    expect(advances, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(advances, 2);
    controller.dispose();
  });

  testWidgets(
    'last interaction gets ten seconds even across a visibility interruption',
    (tester) async {
      var advances = 0;
      final controller = RecommendationAutoAdvance(
        onAdvance: () => advances++,
        now: tester.binding.clock.now,
      );
      addTearDown(controller.dispose);
      controller.setEligible(eligible: true);
      await tester.pump(const Duration(seconds: 6));
      controller.recordInteraction();
      await tester.pump(const Duration(seconds: 1));
      controller.recordInteraction();
      controller.setEligible(eligible: false);
      await tester.pump(const Duration(seconds: 1));
      controller.setEligible(eligible: true);
      await tester.pump(const Duration(seconds: 8));
      expect(advances, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(advances, 1);
      controller.dispose();
      await tester.pump(const Duration(seconds: 30));
      expect(advances, 1);
    },
  );

  testWidgets('a shorter interval advances at that interval', (tester) async {
    var advances = 0;
    final controller = RecommendationAutoAdvance(
      onAdvance: () => advances++,
      interval: const Duration(seconds: 5),
      now: tester.binding.clock.now,
    );
    addTearDown(controller.dispose);
    controller.setEligible(eligible: true);
    await tester.pump(const Duration(milliseconds: 4900));
    expect(advances, 0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(advances, 1);
    controller.dispose();
  });

  testWidgets('a touch waits the longer of ten seconds and the interval', (
    tester,
  ) async {
    var long = 0;
    var short = 0;
    final twelve = RecommendationAutoAdvance(
      onAdvance: () => long++,
      interval: const Duration(seconds: 12),
      now: tester.binding.clock.now,
    );
    final three = RecommendationAutoAdvance(
      onAdvance: () => short++,
      interval: const Duration(seconds: 3),
      now: tester.binding.clock.now,
    );
    addTearDown(twelve.dispose);
    addTearDown(three.dispose);
    twelve.setEligible(eligible: true);
    three.setEligible(eligible: true);
    await tester.pump(const Duration(seconds: 2));
    twelve.recordInteraction();
    three.recordInteraction();
    await tester.pump(const Duration(milliseconds: 9900));
    expect((long, short), (0, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect((long, short), (0, 1));
    await tester.pump(const Duration(milliseconds: 1900));
    expect(long, 0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(long, 1);
    twelve.dispose();
    three.dispose();
  });

  testWidgets('changing the interval restarts the pending timer once', (
    tester,
  ) async {
    var advances = 0;
    final controller = RecommendationAutoAdvance(
      onAdvance: () => advances++,
      now: tester.binding.clock.now,
    );
    addTearDown(controller.dispose);
    controller.setEligible(eligible: true);
    await tester.pump(const Duration(seconds: 3));
    controller.interval = const Duration(seconds: 12);
    // The old 8 s deadline no longer fires; the new timer runs from t=3 s.
    await tester.pump(const Duration(seconds: 6));
    expect(advances, 0);
    await tester.pump(const Duration(milliseconds: 5900));
    expect(advances, 0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(advances, 1);
    // The same value again does not restart the timer.
    await tester.pump(const Duration(seconds: 4));
    controller.interval = const Duration(seconds: 12);
    await tester.pump(const Duration(seconds: 8));
    expect(advances, 2);
    controller.dispose();
  });

  testWidgets('setting the interval while not eligible schedules nothing', (
    tester,
  ) async {
    var advances = 0;
    final controller = RecommendationAutoAdvance(
      onAdvance: () => advances++,
      now: tester.binding.clock.now,
    );
    addTearDown(controller.dispose);
    controller.interval = const Duration(seconds: 3);
    await tester.pump(const Duration(seconds: 30));
    expect(advances, 0);
    controller.setEligible(eligible: true);
    await tester.pump(const Duration(seconds: 3));
    expect(advances, 1);
    controller.dispose();
  });
}
