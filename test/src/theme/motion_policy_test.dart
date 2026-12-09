import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/theme/motion_policy.dart';

void main() {
  testWidgets('uses standard semantic timings by default', (tester) async {
    late MotionPolicy policy;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) {
            policy = MotionPolicy.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(policy.reduceMotion, isFalse);
    expect(policy.navigationForward, const Duration(milliseconds: 280));
    expect(policy.navigationReverse, const Duration(milliseconds: 220));
    expect(policy.feedback, const Duration(milliseconds: 120));
    expect(policy.surface, const Duration(milliseconds: 180));
    expect(policy.track, const Duration(milliseconds: 240));
  });

  testWidgets('removes nonessential motion when the platform requests it', (
    tester,
  ) async {
    late MotionPolicy policy;

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) {
              policy = MotionPolicy.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(policy.reduceMotion, isTrue);
    expect(policy.navigationForward, Duration.zero);
    expect(policy.navigationReverse, Duration.zero);
    expect(policy.feedback, Duration.zero);
    expect(policy.surface, Duration.zero);
    // The one token whose reduced value is a crossfade, not zero.
    expect(policy.track, const Duration(milliseconds: 120));
  });

  // N3 (n3-p2). `dynamic`: the getters land in phase 2 and this file has to
  // compile until then. Red today: NoSuchMethodError, the tokens do not exist.
  for (final reduce in <bool>[false, true]) {
    testWidgets(
      'surfaceOpen is 300 and surfaceClose 240 (0 when reduced): $reduce',
      tags: 'n3-p2',
      (tester) async {
        late dynamic policy;
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Builder(
                builder: (context) {
                  policy = MotionPolicy.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        expect(
          policy.surfaceOpen,
          reduce ? Duration.zero : const Duration(milliseconds: 300),
        );
        expect(
          policy.surfaceClose,
          reduce ? Duration.zero : const Duration(milliseconds: 240),
        );
        // Pins: the finger-driven settle, tint and track keep their values.
        expect(
          policy.surface,
          reduce ? Duration.zero : const Duration(milliseconds: 180),
        );
        expect(policy.track, Duration(milliseconds: reduce ? 120 : 240));
      },
    );
  }
  // N3 phase 4: the synced-lyrics ink fade.
  for (final reduce in <bool>[false, true]) {
    testWidgets('lyricLine is 220 (120 when reduced): $reduce', (tester) async {
      late MotionPolicy policy;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(disableAnimations: reduce),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (context) {
                policy = MotionPolicy.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(policy.lyricLine, Duration(milliseconds: reduce ? 120 : 220));
    });
  }
}
