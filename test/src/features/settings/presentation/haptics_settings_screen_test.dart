import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/features/settings/presentation/haptics_settings_screen.dart';

import '../../../../helpers/haptics_spy.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class _Harness {
  const _Harness(this.tester, this.database);

  final WidgetTester tester;
  final NavisDatabase database;

  Future<AppSettingsTableData> row() async =>
      (await tester.runAsync(database.appSettingsDao.getSettings))!;

  SwitchListTile tile(String key) =>
      tester.widget<SwitchListTile>(find.byKey(ValueKey<String>(key)));

  Future<void> tap(String key) async {
    await tester.tap(find.byKey(ValueKey<String>(key)));
    await settle();
  }

  Future<void> settle() async {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

Future<_Harness> _pump(
  WidgetTester tester, {
  Future<void> Function(AppSettingsDao dao)? seed,
}) async {
  tester.view.physicalSize = const Size(600, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final database = createTestDatabase();
  await tester.runAsync(() async {
    await database.appSettingsDao.getSettings();
    await seed?.call(database.appSettingsDao);
  });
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
        home: const HapticsSettingsScreen(),
      ),
    ),
  );
  final harness = _Harness(tester, database);
  await harness.settle();
  return harness;
}

void main() {
  testWidgets('shows the master and the seven categories', (tester) async {
    final h = await _pump(tester);
    for (final title in [
      'Haptics',
      'Player Gestures',
      'Playback Buttons',
      'Sliders & Rulers',
      'Switches & Steppers',
      'Lists & Menus',
      'Likes & Alerts',
      'Notifications',
    ]) {
      expect(find.text(title), findsWidgets, reason: title);
    }
    expect(h.tile('haptics-master').value, isTrue);
    for (final category in HapticCategory.values) {
      expect(h.tile('haptics-${category.name}').value, isTrue);
      expect(h.tile('haptics-${category.name}').onChanged, isNotNull);
    }
  });

  testWidgets('the master card names its state and every row has an icon', (
    tester,
  ) async {
    final h = await _pump(tester);
    expect(find.text('Haptics On'), findsOneWidget);
    expect(find.text('Haptics Off'), findsNothing);
    expect(
      find.text(
        "Vibrate on taps, gestures and alerts. Your phone's touch feedback "
        'setting also applies.',
      ),
      findsOneWidget,
    );
    expect(h.tile('haptics-master').secondary, isNotNull);
    for (final category in HapticCategory.values) {
      expect(
        h.tile('haptics-${category.name}').secondary,
        isNotNull,
        reason: category.name,
      );
    }
    await h.tap('haptics-master');
    expect(find.text('Haptics Off'), findsOneWidget);
    expect(find.text('Haptics On'), findsNothing);
  });

  testWidgets('rows sit under Feedback For and Alerts, in that order', (
    tester,
  ) async {
    await _pump(tester);
    double top(Finder f) => tester.getTopLeft(f).dy;
    final feedback = find.text('Feedback For');
    final alerts = find.text('Alerts');
    expect(feedback, findsOneWidget);
    expect(alerts, findsOneWidget);
    final first = find.byKey(const ValueKey<String>('haptics-playerGestures'));
    final last = find.byKey(const ValueKey<String>('haptics-likesAndAlerts'));
    final note = find.byKey(const ValueKey<String>('haptics-notifications'));
    expect(top(feedback), lessThan(top(first)));
    expect(top(last), lessThan(top(alerts)));
    expect(top(alerts), lessThan(top(note)));
  });

  testWidgets('iOS has no Alerts heading either', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await _pump(tester);
      expect(find.text('Alerts'), findsNothing);
      expect(find.text('Feedback For'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('iOS hides the Notifications category', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await _pump(tester);
      expect(
        find.byKey(const ValueKey<String>('haptics-notifications')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('haptics-likesAndAlerts')),
        findsOneWidget,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('master off disables every category and keeps their values', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      seed: (dao) async {
        await dao.setHapticCategoryEnabled(
          HapticCategory.listsAndMenus,
          enabled: false,
        );
        await dao.setHapticsEnabled(enabled: false);
      },
    );
    expect(h.tile('haptics-master').value, isFalse);
    for (final category in HapticCategory.values) {
      final tile = h.tile('haptics-${category.name}');
      expect(tile.onChanged, isNull, reason: category.name);
      expect(
        tile.value,
        category != HapticCategory.listsAndMenus,
        reason: category.name,
      );
    }
  });

  testWidgets('tapping a category and the master writes through', (
    tester,
  ) async {
    final h = await _pump(tester);
    await h.tap('haptics-playbackButtons');
    var row = await h.row();
    expect(row.hapticsDisabled, HapticCategory.playbackButtons.bit);
    expect(row.hapticsEnabled, isTrue);
    expect(h.tile('haptics-playbackButtons').value, isFalse);

    await h.tap('haptics-master');
    row = await h.row();
    expect(row.hapticsEnabled, isFalse);
    expect(row.hapticsDisabled, HapticCategory.playbackButtons.bit);
    expect(h.tile('haptics-playbackButtons').onChanged, isNull);

    await h.tap('haptics-master');
    expect((await h.row()).hapticsEnabled, isTrue);
    expect(h.tile('haptics-playbackButtons').value, isFalse);
  });

  testWidgets('the master clicks in both directions, even when prefs are off', (
    tester,
  ) async {
    final spy = HapticsSpy.install(tester);
    final h = await _pump(tester);
    await h.tap('haptics-master');
    expect(await spy.take(tester), ['toggleOff']);

    NavisHaptics.prefs = const HapticsPrefs(enabled: false);
    await h.tap('haptics-master');
    expect(await spy.take(tester), ['toggleOn']);
  });

  testWidgets('a category tile gives no click when its category is off', (
    tester,
  ) async {
    final spy = HapticsSpy.install(tester);
    final h = await _pump(tester);
    await h.tap('haptics-likesAndAlerts');
    expect(await spy.take(tester), ['toggleOff']);

    NavisHaptics.prefs = HapticsPrefs.fromColumns(
      true,
      HapticCategory.switchesAndSteppers.bit,
    );
    await h.tap('haptics-likesAndAlerts');
    expect(await spy.take(tester), isEmpty);
  });

  testWidgets('a locked category tile is silent', (tester) async {
    final spy = HapticsSpy.install(tester);
    final h = await _pump(
      tester,
      seed: (dao) => dao.setHapticsEnabled(enabled: false),
    );
    NavisHaptics.prefs = const HapticsPrefs(enabled: false);
    await h.tap('haptics-playerGestures');
    expect(await spy.take(tester), isEmpty);
    expect((await h.row()).hapticsDisabled, 0);
  });
}
