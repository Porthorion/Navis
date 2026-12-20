import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/player/presentation/waveform_track_shape.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../helpers/test_theme.dart';
import 'app_shell_navigation_harness.dart';

/// The desktop bottom bar keeps the line unless "waveformDesktopBar" is on
/// and the waveform gate allows it; the row's height never changes.
void main() {
  final slider = find.byKey(const ValueKey('desktopPlayerSeekSlider'));

  Future<(SliderTrackShape?, double)> pump(
    WidgetTester tester, {
    required bool desktopBar,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 700);
    addTearDown(tester.view.reset);
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(
        desktopRuntime: true,
        plainSeekLine: false,
      ),
    );
    final dao = container.read(navisDatabaseProvider).appSettingsDao;
    await dao.updateWaveformSeekBar('always');
    await dao.updateWaveformDesktopBar(enabled: desktopBar);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    return (
      SliderTheme.of(tester.element(slider)).trackShape,
      tester.getSize(slider).height,
    );
  }

  testWidgets('off by default: the line', (tester) async {
    final (shape, _) = await pump(tester, desktopBar: false);
    expect(shape, isNot(isA<WaveformTrackShape>()));
  });

  testWidgets('on: the waveform shape in the same row height', (tester) async {
    final (_, lineHeight) = await pump(tester, desktopBar: false);
    await tester.pumpWidget(const SizedBox());
    final (shape, height) = await pump(tester, desktopBar: true);
    expect(shape, isA<WaveformTrackShape>());
    expect(height, lineHeight);
  });
}
