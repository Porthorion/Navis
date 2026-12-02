import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/playlists/domain/playlist_ownership.dart';

void main() {
  const base = PlaylistsTableData(isLocal: false, id: 'p', name: 'Playlist');
  for (final (label, playlist, me, editable, own)
      in <(String, PlaylistsTableData, String?, bool, bool)>[
        (
          'local overrides readonly and owner',
          base.copyWith(
            isLocal: true,
            readOnly: const Value(true),
            owner: const Value('bob'),
          ),
          'alice',
          true,
          true,
        ),
        (
          'readonly blocks own smart playlist',
          base.copyWith(
            readOnly: const Value(true),
            owner: const Value('alice'),
          ),
          'alice',
          false,
          false,
        ),
        (
          'readonly blocks unknown username',
          base.copyWith(readOnly: const Value(true)),
          null,
          false,
          false,
        ),
        (
          'other owner',
          base.copyWith(owner: const Value('BOB')),
          'alice',
          false,
          false,
        ),
        (
          'owner matches ignoring case',
          base.copyWith(owner: const Value('ALICE')),
          'Alice',
          true,
          true,
        ),
        ('missing owner', base, 'alice', true, true),
        (
          'missing username with a known owner is not editable',
          base.copyWith(owner: const Value('bob')),
          null,
          false,
          false,
        ),
        ('both missing', base, null, true, true),
        (
          'explicitly editable own playlist',
          base.copyWith(
            owner: const Value('alice'),
            readOnly: const Value(false),
          ),
          'alice',
          true,
          true,
        ),
        (
          'import comment excludes ownership',
          base.copyWith(comment: const Value("Auto-imported from 'mix.m3u'")),
          'alice',
          true,
          false,
        ),
        (
          'import marker must be the prefix',
          base.copyWith(
            comment: const Value("Notes: Auto-imported from 'mix.m3u'"),
          ),
          'alice',
          true,
          true,
        ),
      ]) {
    test(label, () {
      expect(canEditPlaylist(playlist, me), editable);
      expect(isOwnPlaylist(playlist, me), own);
    });
  }

  test('splitPlaylistsByOwnership puts own first, each sorted by name', () {
    PlaylistsTableData p(String id, String name, {String? owner, String? c}) =>
        base.copyWith(
          id: id,
          name: name,
          owner: Value(owner),
          comment: Value(c),
        );
    final split = splitPlaylistsByOwnership([
      p('1', 'zeta', owner: 'bob'),
      p('2', 'Beta', owner: 'ALICE'),
      p('3', 'alpha', owner: 'alice'),
      p('4', 'Gamma', owner: 'carol'),
      p('5', 'imported', c: "Auto-imported from 'a.m3u'"),
      base.copyWith(id: '6', name: 'Device', isLocal: true),
    ], 'alice');
    expect(split.yours.map((e) => e.id), ['3', '2', '6']);
    expect(split.others.map((e) => e.id), ['4', '5', '1']);

    // Unknown viewer: only owner-less and local playlists are "yours".
    final noMe = splitPlaylistsByOwnership([
      p('1', 'b', owner: 'bob'),
      p('2', 'a'),
    ], null);
    expect(noMe.yours.map((e) => e.id), ['2']);
    expect(noMe.others.map((e) => e.id), ['1']);
  });
}
