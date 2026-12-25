import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_screen.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/library_section_navigation_scope.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';
import '../../../../helpers/offline_glyph_harness.dart';

/// Phone Library header: the page picker's chevron must travel with the
/// title while the pager is swiped, never sit over the incoming title and
/// never jump when the page settles (owner report, fp1).

class _IdleSync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncIfStale() async => state;
}

late NavisDatabase _db;

final Finder _button = find.byKey(
  const ValueKey<String>('libraryPagePickerButton'),
);
final Finder _chevron = find.descendant(
  of: _button,
  matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
);
const Size _phone = Size(390, 844);
Size _view = _phone;
bool _rtl = false;
double _scale = 1;
bool _offlineHarness = false;

Future<void> _pump(WidgetTester tester) async {
  setAdaptiveTestViewport(tester, _view);
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(
        _db,
        overrides: [
          showRadioPageProvider.overrideWithValue(true),
          showArtistsPageProvider.overrideWithValue(true),
          showPlaylistsPageProvider.overrideWithValue(true),
          artistViewModeProvider.overrideWithValue('list'),
          if (!_offlineHarness)
            serverConfigStateProvider.overrideWithValue(
              const AsyncData<ServerConfigModel?>(null),
            ),
          subsonicApiProvider.overrideWithValue(null),
          librarySyncControllerProvider.overrideWith(_IdleSync.new),
          artistsProvider.overrideWithValue(
            const AsyncData(<ArtistsTableData>[]),
          ),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
          radioStationsProvider.overrideWith(
            (ref) async => const <InternetRadioStation>[],
          ),
          playlistSyncProvider.overrideWith((ref) async {}),
          playlistLibraryItemsProvider.overrideWithValue(
            const AsyncData<List<PlaylistLibraryItem>>(<PlaylistLibraryItem>[]),
          ),
          if (_offlineHarness) ...offlineGlyphOverrides,
        ],
      ),
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(_scale)),
          child: Directionality(
            textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
            child: OfflineGlyphScopeHost(child: child!),
          ),
        ),
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LibrarySectionNavigationScope(
          sidebarAllowsSections: false,
          sectionsFit: ValueNotifier<bool>(true),
          child: const DesktopNavigationPresentationScope(
            iconsOnly: false,
            child: LibraryScreen(),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// A header title as the user sees it: its rect clipped by every clip between
/// it and the picker button, and its opacity multiplied through.
({String text, Rect rect, double opacity}) _visible(
  WidgetTester tester,
  Element title,
) {
  final box = title.renderObject! as RenderBox;
  var rect = box.localToGlobal(Offset.zero) & box.size;
  var opacity = 1.0;
  title.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is Opacity) opacity *= widget.opacity;
    final ro = ancestor.renderObject;
    if (widget is ClipRect && ro is RenderBox) {
      rect = rect.intersect(ro.localToGlobal(Offset.zero) & ro.size);
    }
    return widget.key != _button.evaluate().single.widget.key;
  });
  return (text: (title.widget as Text).data!, rect: rect, opacity: opacity);
}

/// Checks one frame (no title under the chevron, chevron on screen), adding
/// any violation to [failures]; returns the chevron's left edge.
double _checkFrame(WidgetTester tester, String label, List<String> failures) {
  final chevron = tester.getRect(_chevron);
  final titles = <({String text, Rect rect, double opacity})>[
    for (final e
        in find.descendant(of: _button, matching: find.byType(Text)).evaluate())
      _visible(tester, e),
  ].where((t) => t.opacity > 0.05 && !t.rect.isEmpty).toList();
  expect(titles, isNotEmpty, reason: '$label: no visible title');
  if (chevron.left < -0.5 || chevron.right > _view.width + 0.5) {
    failures.add('OFFSCREEN $label: chevron ${chevron.left}-${chevron.right}');
  }
  for (final t in titles) {
    final overlap = t.rect.intersect(chevron);
    if (overlap.width > 0.5 && overlap.height > 0.5) {
      failures.add(
        'OVERLAP $label: chevron x ${chevron.left.toStringAsFixed(1)}-'
        '${chevron.right.toStringAsFixed(1)} over "${t.text}" x '
        '${t.rect.left.toStringAsFixed(1)}-${t.rect.right.toStringAsFixed(1)} '
        '(opacity ${t.opacity.toStringAsFixed(2)})',
      );
    }
  }
  return chevron.left;
}

Future<void> _swipeToNext(WidgetTester tester, String from, String to) async {
  final failures = <String>[];
  final lefts = <double>[_checkFrame(tester, '$from rest', failures)];
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(TabBarView)),
  );
  for (var i = 1; i <= 12; i++) {
    await gesture.moveBy(Offset((_rtl ? 0.05 : -0.05) * _view.width, 0));
    await tester.pump(const Duration(milliseconds: 16));
    lefts.add(_checkFrame(tester, '$from->$to drag frame $i', failures));
  }
  await gesture.up();
  for (var i = 1; i <= 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    lefts.add(_checkFrame(tester, '$from->$to settle frame $i', failures));
  }
  await tester.pumpAndSettle();
  lefts.add(_checkFrame(tester, '$to rest', failures));
  expect(find.descendant(of: _button, matching: find.text(to)), findsOneWidget);
  // Never a jump: one 16 ms frame moves the chevron a few px at most.
  for (var i = 1; i < lefts.length; i++) {
    if ((lefts[i] - lefts[i - 1]).abs() >= 3) {
      failures.add(
        'JUMP $from->$to sample $i: chevron.left ${lefts[i - 1]} -> '
        '${lefts[i]} in one frame',
      );
    }
  }
  expect(failures, isEmpty, reason: failures.join('\n'));
}

void main() {
  setUpAll(() => _db = createTestDatabase());
  setUp(() {
    _view = _phone;
    _rtl = false;
    _scale = 1;
    _offlineHarness = true;
  });

  for (final (name, size, rtl) in <(String, Size, bool)>[
    ('phone', _phone, false),
    ('phone RTL', _phone, true),
    ('tablet', const Size(820, 1180), false),
  ])
    testWidgets('offline glyph never moves the Library title ($name)', (
      tester,
    ) async {
      _view = size;
      _rtl = rtl;
      await _pump(tester);
      await expectOfflineGlyphMovesNothing(tester, title: _button);
    });

  testWidgets('chevron follows a wider incoming title (Liked -> Artists)', (
    tester,
  ) async {
    await _pump(tester);
    await tester.fling(
      find.byType(TabBarView),
      Offset(_rtl ? 300 : -300, 0),
      1500,
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _button, matching: find.text('Liked')),
      findsOneWidget,
    );
    await _swipeToNext(tester, 'Liked', 'Artists');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('chevron follows a narrower incoming title (Albums -> Liked)', (
    tester,
  ) async {
    await _pump(tester);
    await _swipeToNext(tester, 'Albums', 'Liked');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('RTL mirrors: chevron follows a wider incoming title', (
    tester,
  ) async {
    _rtl = true;
    await _pump(tester);
    await tester.fling(find.byType(TabBarView), const Offset(300, 0), 1500);
    await tester.pumpAndSettle();
    await _swipeToNext(tester, 'Liked', 'Artists');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('text scale 2.0 keeps the chevron beside the title', (
    tester,
  ) async {
    _scale = 2;
    await _pump(tester);
    await _swipeToNext(tester, 'Albums', 'Liked');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a very narrow header ellipsizes and keeps the chevron on screen',
    (tester) async {
      _view = const Size(190, 844); // the old 150 plus the 40 dp glyph reserve
      _scale = 2;
      await _pump(tester);
      await tester.fling(find.byType(TabBarView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      await _swipeToNext(tester, 'Liked', 'Artists');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
