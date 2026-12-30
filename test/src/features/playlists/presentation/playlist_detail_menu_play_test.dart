import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/playlist_detail_pump.dart';
import '../../../../helpers/queue_replace_spy.dart';

class _Actions extends Mock implements PlaylistActions;

const _playlist = PlaylistsTableData(
  isLocal: false,
  id: 'p1',
  name: 'P',
  owner: 'Navis',
);

SongsTableData _song(String id, [String? title]) => SongsTableData(
  id: id,
  title: title ?? id,
  isProvisional: false,
  isExternal: false,
);

final _a = _song('a');
final _b = _song('b');
final _c = _song('c');
final _d = _song('d');
final _new = _song('new');

typedef _Case = ({
  String name,
  List<SongsTableData> before,
  List<SongsTableData> after,
  // Which row titled `c` the menu is opened on.
  int copy,
  Set<String>? downloaded,
  List<String> ids,
  int start,
});

_Case _case(
  String name,
  List<SongsTableData> after,
  List<String> ids,
  int start, {
  List<SongsTableData>? before,
  int copy = 0,
  Set<String>? downloaded,
}) => (
  name: name,
  before: before ?? [_a, _b, _c, _d],
  after: after,
  copy: copy,
  downloaded: downloaded,
  ids: ids,
  start: start,
);

final _cases = <_Case>[
  _case('no change', [_a, _b, _c, _d], ['a', 'b', 'c', 'd'], 2),
  _case(
    'row added above',
    [_new, _a, _b, _c, _d],
    ['new', 'a', 'b', 'c', 'd'],
    3,
  ),
  _case('row removed above', [_b, _c, _d], ['b', 'c', 'd'], 1),
  _case('reordered', [_d, _c, _b, _a], ['d', 'c', 'b', 'a'], 1),
  _case('song removed', [_a, _b, _d], ['c'], 0),
  _case(
    'second copy, row added above',
    [_new, _c, _a, _c, _d],
    ['new', 'c', 'a', 'c', 'd'],
    3,
    before: [_c, _a, _c, _d],
    copy: 1,
  ),
  _case(
    'second copy gone, the last one left plays',
    [_a, _c, _d],
    ['a', 'c', 'd'],
    1,
    before: [_c, _a, _c, _d],
    copy: 1,
  ),
  _case(
    'Downloaded filter, row added above',
    [_new, _a, _b, _c, _d],
    ['new', 'c', 'd'],
    1,
    downloaded: {'new', 'c', 'd'},
  ),
  _case(
    'hidden by the Downloaded filter',
    [_new, _a, _b, _c, _d],
    ['c'],
    0,
    downloaded: {'b', 'c', 'd'},
  ),
];

void main() {
  for (final desktop in [false, true]) {
    for (final c in _cases) {
      testWidgets('menu Play: ${c.name}, desktop=$desktop', (tester) async {
        final rows = StreamController<List<SongsTableData>>();
        addTearDown(rows.close);
        final spy = QueueReplaceSpy();
        rows.add(c.before);
        // Changeable, so the chosen song can lose its download under the menu.
        final downloadedIds = StateProvider<Set<String>>(
          (ref) => c.downloaded ?? const {},
        );
        await pumpPlaylistDetail(
          tester,
          _playlist,
          c.before,
          songStream: rows.stream,
          actions: _Actions(),
          desktop: desktop,
          overrides: [
            queueProvider.overrideWith(() => spy),
            if (c.downloaded != null) ...[
              downloadedOnlyFilterProvider.overrideWithBuild((_, _) => true),
              downloadedSongIdsProvider.overrideWith(
                (ref) => Stream.value(ref.watch(downloadedIds)),
              ),
            ],
          ],
        );

        final row = find.text('c').at(c.copy);
        if (desktop) {
          await tester.tap(row, buttons: kSecondaryButton);
        } else {
          await tester.longPress(row);
        }
        await tester.pumpAndSettle();
        final play = find.text('Play Now');
        expect(play, findsOneWidget, reason: 'the menu is open');

        rows.add(c.after);
        if (c.name.startsWith('hidden')) {
          ProviderScope.containerOf(tester.element(find.byType(MaterialApp)))
              .read(downloadedIds.notifier)
              .state = {
            'd',
          };
        }
        await tester.pumpAndSettle();
        await tester.tap(play);
        await tester.pumpAndSettle();

        expect(spy.lastReplaceIds, c.ids);
        expect(spy.lastStartIndex, c.start);
      });
    }
  }
}
