import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_sidebar_row.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../helpers/adaptive_test_harness.dart';
import '../../helpers/golden_fonts.dart';

// NT1 PR2 B: the desktop sync popover (Dark), opened from the sidebar row.

class _HydratingSync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState(
    status: LibrarySyncStatus.running,
    stage: LibrarySyncStage.fetchingSongs,
    metadataReady: true,
    mode: LibrarySyncMode.forceFull,
    processed: 1240,
    total: 2000,
    pendingHydrationCount: 760,
    hydrationThroughputAlbumsPerSecond: 5,
  );
}

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets('desktop sync popover, Dark', (tester) async {
    const size = Size(1280, 800);
    setAdaptiveTestViewport(tester, size);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          librarySyncControllerProvider.overrideWith(_HydratingSync.new),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildDarkTheme(Colors.deepPurple),
          localizationsDelegates: navisLocalizationsDelegates,
          builder: (context, child) => AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: true,
              viewportSize: size,
              safePadding: EdgeInsets.zero,
            ),
            child: child!,
          ),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.bottomLeft,
              child: SizedBox(width: 240, child: LibrarySyncSidebarRow()),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(LibrarySyncSidebarRow.rowKey));
    // The song details spinner never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/library_sync_popover_desktop_dark.png'),
    );
  });
}
