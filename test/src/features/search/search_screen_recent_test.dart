import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../helpers/reachability_fakes.dart';
import '../../../helpers/test_database.dart';

Future<ProviderContainer> _pump(
  WidgetTester tester,
  NavisDatabase database, {
  Size size = const Size(390, 844),
  double textScale = 1,
  List<String> recents = const <String>[],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPadding();
    tester.view.resetViewPadding();
    tester.view.resetViewInsets();
  });
  await tester.runAsync(() async {
    for (final query in recents) {
      await database.historyDao.saveSearchQuery(query);
    }
  });
  final container = ProviderContainer(
    overrides: withTestDatabase(
      database,
      overrides: <Override>[
        serverReachabilityControllerProvider.overrideWith(
          () => StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
      ],
    ),
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const SearchScreen(),
      ),
    ),
  );
  await _settle(tester);
  return container;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<List<String>> _stored(WidgetTester tester, NavisDatabase db) async =>
    (await tester.runAsync(() => db.historyDao.watchRecentSearches().first))!
        .map((row) => row.query)
        .toList();

void main() {
  group('SearchScreen recent searches', () {
    late NavisDatabase database;

    setUp(() => database = createTestDatabase());
    tearDown(() => database.close());

    testWidgets('Clear removes the recent searches only', (tester) async {
      if (!sqliteAvailable) return;
      await tester.runAsync(
        () => database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(id: 's1', title: 'S1'),
        ]),
      );
      await tester.runAsync(
        () => database
            .into(database.playHistoryTable)
            .insert(
              PlayHistoryTableCompanion.insert(
                songId: 's1',
                playedAt: DateTime.now(),
              ),
            ),
      );
      await _pump(tester, database, recents: <String>['low tide', 'ferry']);
      expect(find.text('low tide'), findsOneWidget);

      await tester.tap(find.text('Clear'));
      await _settle(tester);

      expect(await _stored(tester, database), isEmpty);
      final plays = await tester.runAsync(
        () => database.select(database.playHistoryTable).get(),
      );
      expect(plays, hasLength(1));
      expect(find.text('low tide'), findsNothing);
    });

    testWidgets('the remove button deletes one row', (tester) async {
      if (!sqliteAvailable) return;
      await _pump(tester, database, recents: <String>['low tide', 'ferry']);

      await tester.tap(find.byTooltip('Remove low tide'));
      await _settle(tester);

      expect(await _stored(tester, database), <String>['ferry']);
      expect(find.text('low tide'), findsNothing);
      expect(find.text('ferry'), findsOneWidget);
    });

    testWidgets('tapping a recent search bumps it to the top', (tester) async {
      if (!sqliteAvailable) return;
      await _pump(tester, database, recents: <String>['older', 'newer']);

      await tester.tap(find.text('older'));
      await _settle(tester);

      expect(await _stored(tester, database), <String>['older', 'newer']);
      await tester.pump(const Duration(milliseconds: 400)); // search debounce
    });

    for (final width in <double>[320, 390]) {
      testWidgets('a very long query ellipsizes at $width and text scale 2', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        final long = List.filled(40, 'harbour').join(' ');
        await _pump(
          tester,
          database,
          size: Size(width, 640),
          textScale: 2,
          recents: <String>[long],
        );

        final text = tester.widget<Text>(find.text(long));
        expect(text.maxLines, 1);
        expect(text.overflow, TextOverflow.ellipsis);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('SearchScreen phone layout', () {
    late NavisDatabase database;

    setUp(() => database = createTestDatabase());
    tearDown(() => database.close());

    for (final size in <Size>[const Size(390, 844), const Size(320, 568)]) {
      testWidgets('the field sits below the list @${size.width.toInt()}', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await _pump(
          tester,
          database,
          size: size,
          recents: <String>['one', 'two', 'three'],
        );

        final field = tester.getRect(find.byType(TextField));
        final newest = tester.getRect(find.text('three'));
        final oldest = tester.getRect(find.text('one'));
        expect(field.bottom, greaterThan(size.height - 120));
        expect(newest.bottom, lessThan(field.top), reason: 'above the field');
        expect(
          newest.top,
          greaterThan(oldest.top),
          reason: 'list anchored to the bottom lists newest nearest the field',
        );
        expect(tester.getTopLeft(find.text('Search').first).dx, lessThan(40));
      });
    }

    testWidgets('the field sits in the dock card, not under the slot padding', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await _pump(tester, database, recents: <String>['one']);
      const padding = FakeViewPadding(bottom: 76);
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final card = tester.getRect(find.byKey(const ValueKey('dockFieldCard')));
      expect(card.bottom, 844 - 8);
      expect(
        tester.getRect(find.byType(TextField)).bottom,
        lessThanOrEqualTo(card.bottom),
      );
    });

    testWidgets('the field rides on the keyboard', (tester) async {
      if (!sqliteAvailable) return;
      await _pump(tester, database, recents: <String>['one']);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final bottom = tester.getRect(find.byType(TextField)).bottom;
      expect(bottom, lessThanOrEqualTo(844 - 300));
      expect(bottom, greaterThan(844 - 300 - 80));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the field sits above both the keyboard and a dock slot', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await _pump(tester, database, recents: <String>['one']);
      const padding = FakeViewPadding(bottom: 76);
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        tester.getRect(find.byType(TextField)).bottom,
        lessThanOrEqualTo(844 - 300),
      );
    });

    testWidgets('320x568 with the keyboard up at text scale 2 fits', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await _pump(
        tester,
        database,
        size: const Size(320, 568),
        textScale: 2,
        recents: <String>['one', 'two'],
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byType(TextField)).bottom,
        lessThanOrEqualTo(568 - 300),
      );
    });
  });
}
