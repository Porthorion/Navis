import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_provider.dart';
import 'package:navis/src/features/player/presentation/playback_recovery_sheet.dart';

class _FakeRecoveryService implements PlaybackRecoveryService {
  int retryCalls = 0;
  int restartCalls = 0;
  int copyCalls = 0;

  @override
  Future<void> restartNavis() async => restartCalls++;

  bool copyFails = false;

  @override
  Future<void> copyDetails() async {
    copyCalls++;
    if (copyFails) throw StateError('clipboard unavailable');
  }

  int resetCalls = 0;

  @override
  void retryPlayback() => retryCalls += 1;

  @override
  Future<void> resetLibraryCacheAndRetry() async => resetCalls += 1;

  @override
  Future<void> signOut({required bool wipeLocalData}) async {}
}

Future<AppNoticeController> _openSheet(
  WidgetTester tester,
  _FakeRecoveryService recovery, {
  TargetPlatform platform = TargetPlatform.android,
}) async {
  final notices = AppNoticeController();
  addTearDown(notices.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [playbackRecoveryServiceProvider.overrideWithValue(recovery)],
      child: MaterialApp(
        theme: ThemeData(platform: platform),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) =>
            AppNoticeScope(notifier: notices, child: child!),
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
  return notices;
}

void main() {
  testWidgets('Restart Navis restarts on Android', (tester) async {
    final recovery = _FakeRecoveryService();
    await _openSheet(tester, recovery);

    await tester.tap(find.text('Restart Navis'));
    await tester.pumpAndSettle();

    expect(recovery.restartCalls, 1);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.linux]) {
    testWidgets('Restart Navis is hidden on $platform', (tester) async {
      await _openSheet(tester, _FakeRecoveryService(), platform: platform);

      expect(find.text('Playback Unavailable'), findsOneWidget);
      expect(find.text('Copy Details'), findsOneWidget);
      expect(find.text('Restart Navis'), findsNothing);
    });
  }

  testWidgets('a short surface scrolls instead of overflowing', (tester) async {
    tester.view
      ..physicalSize = const Size(411 * 2, 400 * 2)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await _openSheet(tester, _FakeRecoveryService());

    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Sign Out and Clear Local Data'),
      100,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('Restart Navis'), findsOneWidget);
    expect(find.text('Copy Details'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Copy Details copies, tells the user and keeps the sheet open', (
    tester,
  ) async {
    final recovery = _FakeRecoveryService();
    final notices = await _openSheet(tester, recovery);

    await tester.tap(find.text('Copy Details'));
    await tester.pumpAndSettle();

    expect(recovery.copyCalls, 1);
    expect(notices.notice?.message, 'Startup details copied');
    expect(find.text('Playback Unavailable'), findsOneWidget);
    notices.dismiss();
  });

  testWidgets('a failed copy shows the action-failed notice', (tester) async {
    final recovery = _FakeRecoveryService()..copyFails = true;
    final notices = await _openSheet(tester, recovery);

    await tester.tap(find.text('Copy Details'));
    await tester.pumpAndSettle();

    expect(notices.notice?.level, AppNoticeLevel.error);
    expect(find.text('Playback Unavailable'), findsOneWidget);
    notices.dismiss();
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
