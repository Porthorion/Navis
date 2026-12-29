import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_provider.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_sheet.dart';

import '../../../../helpers/phone_sheet.dart';

class _FakeRecoveryService implements PlaybackRecoveryService {
  int retryCalls = 0;
  int restartCalls = 0;
  int copyCalls = 0;

  @override
  Future<void> restartNavis() async => restartCalls++;

  @override
  Future<void> copyDetails() async => copyCalls++;
  int resetCalls = 0;
  int keepDataSignOuts = 0;

  @override
  void retryPlayback() => retryCalls += 1;

  @override
  Future<void> resetLibraryCacheAndRetry() async => resetCalls += 1;

  @override
  Future<void> signOut({required bool wipeLocalData}) async {
    if (!wipeLocalData) keepDataSignOuts += 1;
  }
}

Future<void> _openSheet(
  WidgetTester tester,
  _FakeRecoveryService recovery,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [playbackRecoveryServiceProvider.overrideWithValue(recovery)],
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showPlaybackRecoverySheet(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  for (final (size, scale) in [
    for (final size in tightPhones) (size, 1.0),
    (const Size(411, 731), 2.0),
  ]) {
    testWidgets('every recovery action can be reached at $size x$scale', (
      tester,
    ) async {
      usePhone(tester, size, textScale: scale);
      final recovery = _FakeRecoveryService();
      await _openSheet(tester, recovery);

      Future<void> tapAction(String label) async {
        if (find.byType(BottomSheet).evaluate().isEmpty) {
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
        }
        await tapReachable(tester, find.text(label));
      }

      await tapAction('Retry Playback');
      expect(recovery.retryCalls, 1);
      await tapAction('Sign Out (Keep Local Data)');
      expect(recovery.keepDataSignOuts, 1);
      await tapAction('Reset Library Cache and Retry');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tapAction('Sign Out and Clear Local Data');
      expect(find.text('Cancel'), findsOneWidget);
    });
  }

  testWidgets('an upright phone shows the recovery sheet as before', (
    tester,
  ) async {
    usePhone(tester, const Size(412, 915));
    await _openSheet(tester, _FakeRecoveryService());
    expect(tester.getSize(find.byType(BottomSheet)).height, 500);
    await tester.drag(find.text('Retry Playback'), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets(
    'offers playback recovery actions and retries without replaying',
    (tester) async {
      final recovery = _FakeRecoveryService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackRecoveryServiceProvider.overrideWithValue(recovery),
          ],
          child: MaterialApp(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () => showPlaybackRecoverySheet(context),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Playback Unavailable'), findsOneWidget);
      expect(find.text('Reset Library Cache and Retry'), findsOneWidget);
      expect(find.text('Sign Out (Keep Local Data)'), findsOneWidget);

      await tester.tap(find.text('Retry Playback'));
      await tester.pumpAndSettle();
      expect(recovery.retryCalls, 1);
      expect(find.text('Playback Unavailable'), findsNothing);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset Library Cache and Retry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset Cache'));
      await tester.pumpAndSettle();
      expect(recovery.resetCalls, 1);
    },
  );

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    void expectFilesNote() {
      expect(
        find.textContaining('Music you added to the Navis folder yourself'),
        platform == TargetPlatform.iOS ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('Files in a folder you chose'),
        platform == TargetPlatform.iOS ? findsNothing : findsOneWidget,
      );
    }

    testWidgets('the sheet says what stays on ${platform.name}', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackRecoveryServiceProvider.overrideWithValue(
              _FakeRecoveryService(),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () => showPlaybackRecoverySheet(context),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final wipe = find.text('Sign Out and Clear Local Data');
      await tester.ensureVisible(wipe);
      await tester.tap(wipe);
      await tester.pumpAndSettle();
      expectFilesNote();
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
