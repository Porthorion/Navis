import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';

import '../../../../helpers/playlist_detail_pump.dart';

class _MockPlaylistActions extends Mock implements PlaylistActions;

const _playlist = PlaylistsTableData(
  isLocal: false,
  id: 'playlist-quiet-test',
  name: 'Quiet playlist',
  owner: 'Navis',
);

const _songs = <SongsTableData>[
  SongsTableData(
    id: 'song-1',
    title: 'Song 1',
    isProvisional: false,
    isExternal: false,
  ),
];

Future<void> _pump(
  WidgetTester tester, {
  bool desktop = false,
  double phoneWidth = 390,
}) => pumpPlaylistDetail(
  tester,
  _playlist,
  _songs,
  viewer: 'Navis',
  actions: _MockPlaylistActions(),
  desktop: desktop,
  phoneWidth: phoneWidth,
);

void main() {
  testWidgets('phone: Shuffle and Download are quiet text buttons', (
    tester,
  ) async {
    await _pump(tester);
    expect(find.widgetWithText(FilledButton, 'Play'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Shuffle'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Download'), findsOneWidget);
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.byType(FilledButton), findsOneWidget);
  });

  testWidgets('1280 boxed header keeps the tonal Shuffle, outlined Download', (
    tester,
  ) async {
    await _pump(tester, desktop: true);
    expect(
      find.byKey(const ValueKey<String>('playlist-detail-desktop-header')),
      findsOneWidget,
    );
    expect(find.widgetWithText(OutlinedButton, 'Download'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Download'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Shuffle'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Shuffle'), findsOneWidget);
  });

  // Under the test font (Ahem, much wider than the app font) Download wraps
  // to a second run at 358: the bar's Wrap (entity_action_bar.dart, quiet
  // branch) lets it, by design. The contract here is no overflow, single-line
  // labels and everything inside the width.
  testWidgets('358 wide: no overflow, labels on one line, all inside', (
    tester,
  ) async {
    await _pump(tester, phoneWidth: 358);
    expect(tester.takeException(), isNull);
    for (final label in ['Play', 'Shuffle', 'Download']) {
      final box = tester.renderObject<RenderParagraph>(find.text(label));
      expect(box.size.height, lessThan(box.text.style!.fontSize! * 1.6));
      expect(tester.getRect(find.text(label)).right, lessThanOrEqualTo(358));
    }
  });
}
