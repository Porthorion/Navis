@Tags(<String>['n5b-p2'])
library;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/presentation/now_playing_wide_layout.dart';

// N5b T1/T2: the desktop stage form resolver and the two new geometries.
// Red until phase 2 adds `DesktopStageForm`, `desktopStageForm`,
// `desktopStageThreeGeometry`, `desktopStageStackGeometry` and
// `desktopStageUpNextWidth` (a separate file so now_playing_wide_layout_test
// keeps compiling and stays green meanwhile).

const _widths = <double>[680, 859, 860, 952, 1040, 1200, 1399, 1400, 1680];
const _b = DesktopStageForm.backdrop;
const _s = DesktopStageForm.sideBySide;
const _su = DesktopStageForm.sideBySideUpNext;
const _t = DesktopStageForm.threeColumns;

void main() {
  group('desktopStageForm', () {
    // One expected form per entry of _widths.
    const rows = <(String, String, bool, bool, List<DesktopStageForm>)>[
      (
        'classic',
        'classic',
        false,
        false,
        [_b, _b, _s, _s, _s, _s, _s, _s, _s],
      ),
      (
        'coverFirst',
        'coverFirst',
        false,
        false,
        [_b, _b, _b, _b, _b, _b, _b, _b, _b],
      ),
      (
        'upNext',
        'upNext',
        false,
        false,
        [_b, _b, _su, _su, _su, _su, _su, _t, _t],
      ),
      (
        'upNext + radio',
        'upNext',
        true,
        false,
        [_b, _b, _s, _s, _s, _s, _s, _s, _s],
      ),
      (
        'upNext + hidden',
        'upNext',
        false,
        true,
        [_b, _b, _s, _s, _s, _s, _s, _s, _s],
      ),
    ];
    for (final (name, layout, radio, hidden, forms) in rows) {
      test(name, () {
        expect(forms.length, _widths.length);
        for (var i = 0; i < _widths.length; i++) {
          expect(
            desktopStageForm(
              layout: layout,
              width: _widths[i],
              isRadio: radio,
              upNextHidden: hidden,
            ),
            forms[i],
            reason: '$name @ ${_widths[i]}',
          );
        }
      });
    }

    test('an unknown stored layout is Side by side', () {
      expect(
        desktopStageForm(
          layout: 'garbage',
          width: 1200,
          isRadio: false,
          upNextHidden: false,
        ),
        _s,
      );
    });
  });

  group('desktopStageThreeGeometry', () {
    const rows = <(String, Size, double)>[
      ('1400x744', Size(1400, 744), 352),
      ('1680x1024', Size(1680, 1024), 632),
      ('2320x1024 (cap)', Size(2320, 1024), 640),
      ('1680x400 (height bound)', Size(1680, 400), 344),
    ];
    for (final (name, body, cover) in rows) {
      test(name, () {
        final g = desktopStageThreeGeometry(body);
        expect(g.side, isTrue);
        expect(g.cover, closeTo(cover, 0.01));
        expect(g.column, 440);
        expect(g.gap, 56);
      });
    }

    test('the list column is 400', () {
      expect(desktopStageUpNextWidth, 400);
    });

    test('cover + 2 gaps + column + list fit, w 1400..2600', () {
      var checked = 0;
      for (final h in const <double>[544, 744, 1024]) {
        for (var w = 1400.0; w <= 2600; w += 20) {
          final g = desktopStageThreeGeometry(Size(w, h));
          expect(g.cover, greaterThanOrEqualTo(0), reason: '$w x $h');
          expect(
            g.cover + 2 * g.gap + g.column + desktopStageUpNextWidth,
            lessThanOrEqualTo(w + 0.001),
            reason: '$w x $h',
          );
          checked++;
        }
      }
      expect(checked, 3 * 61);
    });
  });

  group('desktopStageStackGeometry', () {
    // Each row: width, minimal, column, cover cap.
    const rows = <(double, bool, double, double)>[
      (952, false, 480, 640),
      (1040, false, 520, 640),
      (1040, true, 560, 760),
      (600, false, 480, 640),
      (600, true, 504, 760),
    ];
    for (final (w, minimal, column, cap) in rows) {
      test('w $w ${minimal ? 'minimal' : 'stack'}', () {
        final g = desktopStageStackGeometry(Size(w, 744), minimal: minimal);
        expect(g.side, isFalse);
        expect(g.column, closeTo(column, 0.01));
        expect(g.cover, closeTo(cap, 0.01));
        expect(g.gap, 20);
      });
    }
  });
}
