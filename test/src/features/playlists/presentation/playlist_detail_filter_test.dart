import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_detail_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/playlist_detail_pump.dart';
import '../../../../helpers/queue_replace_spy.dart';

class _MockPlaylistActions extends Mock implements PlaylistActions;

const _playlist = PlaylistsTableData(
  isLocal: false,
  id: 'playlist-filter-test',
  name: 'Filter playlist',
  owner: 'Navis',
);

/// Five songs; Song 1 and Song 2 are liked, Song 2 and Song 3 downloaded.
final _songs = <SongsTableData>[
  for (var i = 1; i <= 5; i++)
    SongsTableData(
      id: 'song-$i',
      title: 'Song $i',
      starred: i <= 2 ? DateTime(2026) : null,
      isProvisional: false,
      isExternal: false,
    ),
];

const _downloaded = <String>{'song-2', 'song-3'};

final _button = find.byKey(const ValueKey<String>('playlist-filter-button'));
final _pillLiked = find.byKey(
  const ValueKey<String>('playlist-filter-pill-liked'),
);
final _pillDownloaded = find.byKey(
  const ValueKey<String>('playlist-filter-pill-downloaded'),
);

Future<void> _pump(
  WidgetTester tester, {
  List<SongsTableData>? songs,
  bool desktop = false,
  double textScale = 1,
  bool globalDownloaded = false,
  Set<String> downloaded = _downloaded,
  bool missing = false,
  List<Override> overrides = const <Override>[],
}) => pumpPlaylistDetail(
  tester,
  _playlist,
  songs ?? _songs,
  viewer: 'Navis',
  actions: _MockPlaylistActions(),
  desktop: desktop,
  textScale: textScale,
  playlistMissing: missing,
  overrides: [
    downloadedSongIdsProvider.overrideWithValue(AsyncData(downloaded)),
    downloadedOnlyFilterProvider.overrideWithBuild(
      (ref, _) => globalDownloaded,
    ),
    ...overrides,
  ],
);

/// Ticks [item] in the filter menu, then closes the menu.
Future<void> _toggle(WidgetTester tester, String item) async {
  await tester.tap(_button);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey<String>('playlist-filter-$item')).first);
  await tester.pumpAndSettle();
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

Future<void> _removePill(WidgetTester tester, Finder pill) async {
  await tester.tap(
    find.descendant(
      of: pill,
      matching: find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('Remove '),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Liked / Downloaded filter button', () {
    testWidgets('sits in the AppBar and filters to liked rows with a pill', (
      tester,
    ) async {
      await _pump(tester);
      expect(
        find.descendant(of: find.byType(AppBar), matching: _button),
        findsOneWidget,
      );
      expect(find.byType(InputChip), findsNothing);
      expect(find.text('Navis · 5 songs'), findsOneWidget);

      await _toggle(tester, 'liked');
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.text('Song 2'), findsOneWidget);
      expect(find.text('Song 3'), findsNothing);
      expect(_pillLiked, findsOneWidget);
      expect(
        find.descendant(of: _pillLiked, matching: find.text('Liked')),
        findsOneWidget,
      );
      expect(find.text('Navis · 2 of 5 songs'), findsOneWidget);
    });

    testWidgets('both filters intersect; a pill removes its own filter', (
      tester,
    ) async {
      await _pump(tester);
      await _toggle(tester, 'liked');
      await _toggle(tester, 'downloaded');
      expect(_pillLiked, findsOneWidget);
      expect(_pillDownloaded, findsOneWidget);
      expect(find.text('Song 2'), findsOneWidget);
      expect(find.text('Song 1'), findsNothing);
      expect(find.text('Navis · 1 of 5 songs'), findsOneWidget);
      // Screen readers hear which filter a pill's delete button removes.
      expect(find.byTooltip('Remove Liked Filter'), findsOneWidget);
      expect(find.byTooltip('Remove Downloaded Filter'), findsOneWidget);

      await _removePill(tester, _pillLiked);
      expect(_pillLiked, findsNothing);
      expect(_pillDownloaded, findsOneWidget);
      expect(find.text('Song 3'), findsOneWidget);
      expect(find.text('Song 1'), findsNothing);
      expect(find.text('Navis · 2 of 5 songs'), findsOneWidget);

      await _removePill(tester, _pillDownloaded);
      expect(find.byType(InputChip), findsNothing);
      expect(find.text('Navis · 5 songs'), findsOneWidget);
      expect(find.text('Song 5'), findsOneWidget);
    });

    testWidgets('the active filter shows in the accent colour', (tester) async {
      await _pump(tester);
      Color? iconColor() => IconTheme.of(
        tester.element(
          find.descendant(of: _button, matching: find.byType(Icon)),
        ),
      ).color;
      final primary = Theme.of(tester.element(_button)).colorScheme.primary;
      expect(find.byIcon(Icons.filter_alt_outlined), findsOneWidget);
      expect(iconColor(), isNot(primary));
      await _toggle(tester, 'liked');
      expect(find.byIcon(Icons.filter_alt), findsOneWidget);
      expect(iconColor(), primary);
    });

    testWidgets(
      'the global Downloaded switch seeds the page, not the reverse',
      (tester) async {
        await _pump(tester, globalDownloaded: true);
        expect(_pillDownloaded, findsOneWidget);
        expect(find.text('Song 2'), findsOneWidget);
        expect(find.text('Song 1'), findsNothing);

        await _removePill(tester, _pillDownloaded);
        expect(_pillDownloaded, findsNothing);
        expect(find.text('Song 1'), findsOneWidget);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(PlaylistDetailScreen)),
        );
        expect(container.read(downloadedOnlyFilterProvider), isTrue);
      },
    );
  });

  group('empty and no-result states', () {
    testWidgets(
      'filters with zero matches explain themselves; action restores',
      (tester) async {
        // Liked (1, 2) and downloaded (3) share no song.
        await _pump(tester, downloaded: const {'song-3'});
        await _toggle(tester, 'liked');
        await _toggle(tester, 'downloaded');
        expect(find.text('No Tracks Match the Filters'), findsOneWidget);
        expect(find.text('Song 1'), findsNothing);
        expect(find.text('Navis · 0 of 5 songs'), findsOneWidget);

        await tester.tap(find.text('Show All Tracks'));
        await tester.pumpAndSettle();
        expect(find.byType(InputChip), findsNothing);
        expect(find.text('Song 1'), findsOneWidget);
        expect(find.text('Song 5'), findsOneWidget);
      },
    );

    testWidgets('a text query with no match keeps the no-results view', (
      tester,
    ) async {
      await _pump(tester);
      await tester.enterText(find.byType(TextField), 'zzzz');
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.byType(FilterNoResults), findsOneWidget);
      expect(find.text('Show All Tracks'), findsNothing);
    });

    testWidgets('an empty playlist says No Tracks and shows no pills', (
      tester,
    ) async {
      await _pump(tester, songs: const <SongsTableData>[]);
      expect(find.text('No Tracks'), findsOneWidget);
      expect(find.byType(InputChip), findsNothing);
      expect(_button, findsOneWidget);
    });
  });

  group('plain list while filtering', () {
    testWidgets('reorder handles disappear while any filter is on', (
      tester,
    ) async {
      await _pump(tester);
      expect(find.byIcon(Icons.drag_handle), findsNWidgets(5));
      await _toggle(tester, 'liked');
      expect(find.byIcon(Icons.drag_handle), findsNothing);
      await _removePill(tester, _pillLiked);
      expect(find.byIcon(Icons.drag_handle), findsNWidgets(5));
    });

    for (final (item, expected, startIndex)
        in const <(String, List<String>, int)>[
          ('liked', ['song-1', 'song-2'], 1),
          ('downloaded', ['song-2', 'song-3'], 0),
        ]) {
      testWidgets('Play Now from the menu plays the $item list', (
        tester,
      ) async {
        await _pump(
          tester,
          overrides: [queueProvider.overrideWith(QueueReplaceSpy.new)],
        );
        await _toggle(tester, item);
        await tester.longPress(find.text('Song 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Play Now'));
        await tester.pumpAndSettle();
        final queue = ProviderScope.containerOf(
          tester.element(find.byType(PlaylistDetailScreen)),
        ).read(queueProvider.notifier) as QueueReplaceSpy;
        expect(queue.lastReplaceIds, expected);
        expect(queue.lastStartIndex, startIndex);
      });
    }
  });

  group('layout', () {
    testWidgets('desktop: button, pills and meta fit without overflow', (
      tester,
    ) async {
      await _pump(tester, desktop: true);
      expect(_button, findsOneWidget);
      await _toggle(tester, 'liked');
      await _toggle(tester, 'downloaded');
      expect(_pillLiked, findsOneWidget);
      expect(find.text('Navis · 1 of 5 songs'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone at text scale 2.0: no overflow with both pills', (
      tester,
    ) async {
      await _pump(tester, textScale: 2);
      await _toggle(tester, 'liked');
      await _toggle(tester, 'downloaded');
      expect(_pillDownloaded, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the button is labelled Filters and each pill is deletable', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);
      expect(find.byTooltip('Filters'), findsOneWidget);
      await _toggle(tester, 'liked');
      expect(
        find.descendant(
          of: _pillLiked,
          matching: find.byTooltip('Remove Liked Filter'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('no filter button when the playlist does not exist', (
      tester,
    ) async {
      await _pump(tester, missing: true);
      expect(find.text('Playlist Not Found'), findsOneWidget);
      expect(_button, findsNothing);
    });
  });
}
