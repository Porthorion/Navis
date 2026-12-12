import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';

import '../../../../helpers/playlist_detail_pump.dart';

class _MockPlaylistActions extends Mock implements PlaylistActions;

PlaylistsTableData _playlist({required bool owned}) => PlaylistsTableData(
  isLocal: false,
  id: 'playlist-header-test',
  name: 'Header playlist',
  owner: owned ? 'Navis' : 'Someone else',
);

final _songs = <SongsTableData>[
  for (var i = 1; i <= 3; i++)
    SongsTableData(
      id: 'song-$i',
      title: 'Title $i',
      artistName: 'Artist $i',
      albumName: 'Album $i',
      duration: 125,
      isProvisional: false,
      isExternal: false,
    ),
];

/// RF1-a: the desktop column header lines up with the rows' columns whether
/// or not the rows end in a reorder handle.
void main() {
  for (final owned in <bool>[true, false]) {
    for (final width in <double>[900, 1280, 1920]) {
      testWidgets(
        'header columns match the rows @$width, ${owned ? 'editable' : 'read only'}',
        (tester) async {
          await pumpPlaylistDetail(
            tester,
            _playlist(owned: owned),
            _songs,
            viewer: 'Navis',
            actions: _MockPlaylistActions(),
            desktop: true,
            desktopWidth: width,
          );
          double left(String text) =>
              tester.getTopLeft(find.text(text).first).dx;
          double right(String text) =>
              tester.getTopRight(find.text(text).first).dx;
          expect(
            left('Artist'),
            moreOrLessEquals(left('Artist 1'), epsilon: 0.5),
          );
          // Medium mode drops the Album column.
          if (find.text('Album').evaluate().isNotEmpty) {
            expect(
              left('Album'),
              moreOrLessEquals(left('Album 1'), epsilon: 0.5),
            );
          }
          expect(right('Time'), moreOrLessEquals(right('2:05'), epsilon: 0.5));
        },
      );
    }
  }
}
