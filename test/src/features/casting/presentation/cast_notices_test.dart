import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_notices.dart';

import '../../../../helpers/test_theme.dart';

void main() {
  late AppNoticeController notices;

  /// Shows [events] in order, in one tap, through [showCastNotice].
  Future<void> show(WidgetTester tester, List<CastNotice> events) async {
    notices = AppNoticeController();
    addTearDown(notices.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () {
                for (final e in events) {
                  showCastNotice(
                    context: context,
                    ref: ref,
                    notices: notices,
                    notice: e,
                  );
                }
              },
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
  }

  testWidgets('DirectTokenRefused names the device, no action', (tester) async {
    await show(tester, const [
      DirectTokenRefused('Living Room TV', CastDeviceKind.cast),
    ]);
    final n = notices.notice!;
    expect(
      n.message,
      "Living Room TV can't use your sign-in token, so it plays through this "
      'device instead.',
    );
    expect(n.duration, const Duration(seconds: 6));
    expect(n.actionLabel, isNull);
    notices.dismiss();
  });

  testWidgets('CastKeepAppOpen says to keep Navis open', (tester) async {
    await show(tester, const [CastKeepAppOpen('Home group')]);
    final n = notices.notice!;
    expect(
      n.message,
      'Keep Navis open while casting to Home group. Playback stops if Navis '
      'closes.',
    );
    expect(n.duration, const Duration(seconds: 8));
    expect(n.actionLabel, isNull);
    notices.dismiss();
  });

  testWidgets('FirstCastKeyDirect explains the key and offers Settings', (
    tester,
  ) async {
    await show(tester, const [FirstCastKeyDirect('Living Room TV')]);
    final n = notices.notice!;
    expect(
      n.message,
      'Living Room TV plays with a cast key. Devices on your network can read '
      'the stream link while it plays, and the key is revoked when casting '
      'stops.',
    );
    expect(n.duration, const Duration(seconds: 10));
    expect(n.actionLabel, 'Settings');
    expect(n.onAction, isNotNull);
    notices.dismiss();
  });

  testWidgets('CastKeepAppOpen right after DirectTokenRefused is dropped, not '
      'queued, and the first stays', (tester) async {
    await show(tester, const [
      DirectTokenRefused('Living Room TV', CastDeviceKind.cast),
      CastKeepAppOpen('Living Room TV'),
    ]);
    expect(notices.notice!.message, contains("can't use your sign-in token"));
    notices.dismiss();
    expect(notices.notice, isNull);
  });
}
