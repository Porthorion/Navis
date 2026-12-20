import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/settings/presentation/notifications_settings_screen.dart';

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
    final container = ProviderContainer(overrides: withTestDatabase(database));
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
}
