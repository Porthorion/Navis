import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/app.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/features/database_repair/database_repair_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../helpers/damaged_database_fakes.dart';

const _message =
    'This library was used by a newer Navis. Update Navis to open it.';

void main() {
  for (final brightness in Brightness.values) {
    for (final size in const [Size(390, 844), Size(1280, 800)]) {
      testWidgets('NavisApp shows only the update page for a newer library '
          '(${brightness.name}, ${size.width.toInt()} px)', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final database = DamagedDatabaseFake(damaged: false);
        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              navisDatabaseProvider.overrideWithValue(database),
            ],
            child: const NavisApp(),
          ),
        );
        expect(find.text(_message), findsNothing);

        database.newer.value = true;
        await tester.pumpAndSettle();

        expect(find.byType(DatabaseNewerScreen), findsOneWidget);
        expect(find.text(_message), findsOneWidget);
        expect(find.byType(NavisIcon), findsOneWidget);
        // Nothing that could change the file is offered.
        expect(find.byType(DatabaseRepairScreen), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
        expect(find.byType(TextButton), findsNothing);
        expect(
          Theme.of(tester.element(find.text(_message))).brightness,
          brightness,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
