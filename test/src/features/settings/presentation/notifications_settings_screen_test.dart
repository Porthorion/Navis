import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/settings/presentation/notifications_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

void main() {
  testWidgets('one switch per category, all on except Download Complete, and '
      'a toggle writes through', (tester) async {
    tester.view.physicalSize = const Size(600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final database = createTestDatabase();
    await tester.runAsync(database.appSettingsDao.getSettings);
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[castingEnabledProvider.overrideWithValue(true)],
      ),
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const NotificationsSettingsScreen(),
        ),
      ),
    );
    Future<void> settle() async {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    await settle();
    SwitchListTile tile(AppNoticeCategory c) => tester.widget<SwitchListTile>(
      find.byKey(ValueKey<String>('notifications-${c.name}')),
    );
    for (final c in AppNoticeCategory.values) {
      expect(
        tile(c).value,
        c != AppNoticeCategory.downloadComplete,
        reason: c.name,
      );
    }
    for (final title in [
      'Back Online',
      'Added To Queue',
      'Casting Tips',
      'Download Queued',
      'Download Complete',
      'Download Failed',
      'Playlist Created',
      'Look Applied',
      'Update Available',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }

    await tester.tap(
      find.byKey(const ValueKey<String>('notifications-backOnline')),
    );
    await settle();
    await tester.tap(
      find.byKey(const ValueKey<String>('notifications-downloadComplete')),
    );
    await settle();
    final row = (await tester.runAsync(database.appSettingsDao.getSettings))!;
    final muted = row.mutedNotices.split(',');
    expect(muted, contains('backOnline'));
    expect(muted, isNot(contains('downloadComplete')));
    expect(tile(AppNoticeCategory.backOnline).value, isFalse);
    expect(tile(AppNoticeCategory.downloadComplete).value, isTrue);
  });

  group('rows that do nothing here are hidden', () {
    Future<void> pump(
      WidgetTester tester, {
      required bool casting,
      TargetPlatform platform = TargetPlatform.android,
    }) async {
      debugDefaultTargetPlatformOverride = platform;
      tester.view.physicalSize = const Size(600, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final database = createTestDatabase();
      await tester.runAsync(database.appSettingsDao.getSettings);
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: <Override>[
            castingEnabledProvider.overrideWithValue(casting),
          ],
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const NotificationsSettingsScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    Finder row(AppNoticeCategory c) =>
        find.byKey(ValueKey<String>('notifications-${c.name}'));

    testWidgets('Casting Tips needs casting on', (tester) async {
      await pump(tester, casting: false);
      expect(row(AppNoticeCategory.castingTips), findsNothing);
      expect(row(AppNoticeCategory.updateAvailable), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Update Available needs the update UI', (tester) async {
      await pump(tester, casting: true, platform: TargetPlatform.iOS);
      expect(row(AppNoticeCategory.updateAvailable), findsNothing);
      expect(row(AppNoticeCategory.castingTips), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
