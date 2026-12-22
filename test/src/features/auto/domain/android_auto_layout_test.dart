import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/features/auto/domain/android_auto_layout.dart';

const _defaultTabs = [
  AutoMediaRoot.liked,
  AutoMediaRoot.recent,
  AutoMediaRoot.playlists,
  AutoMediaRoot.library,
];

AndroidAutoLayout _decode(Object value) =>
    AndroidAutoLayout.decode(jsonEncode(value));

void main() {
  test('no value and broken or wrongly shaped JSON are the default', () {
    for (final json in [
      null,
      '',
      '{',
      '[]',
      '3',
      '{"tabs":5,"hidden":"x"}',
      '{"tabs":[1,null],"hidden":[{}]}',
    ]) {
      final layout = AndroidAutoLayout.decode(json);
      expect(layout.tabs, _defaultTabs, reason: '$json');
      expect(layout.hidden, isEmpty, reason: '$json');
    }
  });

  test('unknown and repeated ids are skipped, missing tabs appended', () {
    final layout = _decode({
      'tabs': [AutoMediaRoot.library, 'gone', AutoMediaRoot.library],
      'hidden': ['gone', AutoMediaRoot.albums],
    });
    expect(layout.tabs, [
      AutoMediaRoot.library,
      AutoMediaRoot.liked,
      AutoMediaRoot.recent,
      AutoMediaRoot.playlists,
    ]);
    expect(layout.hidden, {AutoMediaRoot.albums});
  });

  test('a fully hidden group is treated as not hidden, on its own', () {
    final layout = _decode({
      'hidden': [
        ..._defaultTabs,
        AutoMediaRoot.resumeQueue,
        AndroidAutoLayout.recentlyPlayed,
        AutoMediaRoot.downloads,
      ],
    });
    expect(layout.visibleTabs, _defaultTabs);
    expect(layout.hidden, {AutoMediaRoot.downloads});
  });

  test('the last tab and the last row of a tab cannot be hidden', () {
    var layout = const AndroidAutoLayout.standard();
    for (final id in [..._defaultTabs.skip(1), AutoMediaRoot.resumeQueue]) {
      layout = layout.withShown(id, shown: false);
    }
    for (final id in [AutoMediaRoot.liked, AndroidAutoLayout.recentlyPlayed]) {
      expect(layout.isLocked(id), isTrue);
      expect(layout.withShown(id, shown: false).shows(id), isTrue);
    }
    expect(layout.isLocked(AutoMediaRoot.recent), isFalse);
    expect(layout.isLocked(AutoMediaRoot.likedSongs), isFalse);
  });

  test('encode round-trips and the default is null', () {
    const standard = AndroidAutoLayout.standard();
    expect(standard.encode(), isNull);
    final changed = standard
        .withTabs(_defaultTabs.reversed.toList())
        .withShown(AutoMediaRoot.artists, shown: false);
    final restored = AndroidAutoLayout.decode(changed.encode());
    expect(restored.tabs, _defaultTabs.reversed);
    expect(restored.visibleTabs, _defaultTabs.reversed);
    expect(restored.hidden, {AutoMediaRoot.artists});
    expect(
      changed
          .withTabs(_defaultTabs)
          .withShown(AutoMediaRoot.artists, shown: true)
          .encode(),
      isNull,
    );
  });
}
