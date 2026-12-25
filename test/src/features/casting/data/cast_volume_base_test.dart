import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/cast_volume_base.dart';

void main() {
  test('the level a press counts from', () {
    double base(
      double heard, {
      double? before,
      double? written,
      double since = 0,
    }) => castVolumeBase(
      heard: heard,
      before: before,
      written: written,
      since: Duration(milliseconds: (since * 1000).round()),
    );
    expect(base(0.6), 0.6, reason: 'nothing written');
    // Written up from 0.4 to 0.8.
    double up(double heard, double since) =>
        base(heard, before: 0.4, written: 0.8, since: since);
    expect(up(0.4, 1.9), 0.8, reason: 'lags');
    expect(up(0.6, 1.9), 0.8, reason: 'ramps');
    expect(up(0.6, 2), 0.6, reason: 'never the louder one for long');
    expect(up(0.3, 1.9), 0.8, reason: 'lags behind a turn back');
    expect(up(0.3, 2), 0.3, reason: 'its remote turned it down');
    // Written down from 0.8 to 0.3.
    double down(double heard, double since) =>
        base(heard, before: 0.8, written: 0.3, since: since);
    expect(down(0.8, 4.9), 0.3, reason: 'lags');
    expect(down(0.5, 4.9), 0.3, reason: 'ramps');
    expect(down(0.5, 5), 0.5, reason: 'its remote turned it up');
    expect(down(0.2, 1.9), 0.3);
    expect(down(0.2, 2), 0.2, reason: 'its remote turned it down');
    // A coarse renderer rounds a small step back to where it was.
    expect(base(0.5, before: 0.5, written: 0.55, since: 99), 0.55);
    expect(base(0.5, before: 0.5, written: 0.45, since: 99), 0.45);
    expect(base(0.5, before: 0.45, written: 0.55, since: 99), 0.5);
    expect(base(0.5, before: 0.5, written: 0.65, since: 99), 0.5);
  });
}
