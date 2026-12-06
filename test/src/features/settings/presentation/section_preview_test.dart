import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';

void main() {
  // Three sections: A and B show the same surface, C another.
  const headings = <double>[0, 400, 800];
  const surfaces = <Object>['a', 'b', 'b'];

  ({int index, double progress, bool labelOnly}) at(
    double scroll, {
    bool reduced = false,
    List<Object> s = surfaces,
  }) => sectionPreviewAt(
    headings: headings,
    surfaces: s,
    scroll: scroll,
    reduced: reduced,
  );

  test('rest at scroll 0', () {
    final r = at(0);
    expect((r.index, r.progress), (0, 0.0));
  });

  test('heading one row below the band: not started', () {
    final r = at(400 - 56);
    expect((r.index, r.progress), (0, 0.0));
  });

  test('heading half a row below: halfway', () {
    final r = at(400 - 28);
    expect((r.index, r.progress), (0, 0.5));
    expect(r.labelOnly, isFalse);
  });

  test('touching: next section, progress 0', () {
    final r = at(400);
    expect((r.index, r.progress), (1, 0.0));
  });

  test('exact reverse holds 0.5 on the way back', () {
    expect(at(372).progress, 0.5);
    at(500);
    expect(at(372).progress, 0.5);
    expect(at(372).index, 0);
  });

  test('same surface reports labelOnly and still scrubs', () {
    final r = at(800 - 14);
    expect(r.index, 1);
    expect(r.progress, 0.75);
    expect(r.labelOnly, isTrue);
  });

  test('reduced motion: progress 0, swap at d == 0', () {
    expect(at(399.99, reduced: true).index, 0);
    expect(at(399.99, reduced: true).progress, 0.0);
    expect(at(400, reduced: true).index, 1);
  });

  test('overscroll keeps section 0', () {
    final r = at(-40);
    expect((r.index, r.progress), (0, 0.0));
  });

  test('last section has no next: progress 0, not labelOnly', () {
    final r = at(2000);
    expect((r.index, r.progress, r.labelOnly), (2, 0.0, false));
  });
}
