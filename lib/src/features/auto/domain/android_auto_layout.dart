import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:navis/src/features/auto/data/auto_media_id.dart';

/// Which Android Auto tabs and rows show, and the tab order. The default
/// ([AndroidAutoLayout.standard]) is stored as null.
class AndroidAutoLayout {
  const new _(this.tabs, this.hidden);

  const new standard() : this._(defaultTabs, const <String>{});

  /// Reads the stored JSON. Unknown ids are skipped, missing tabs are appended
  /// in default order, a group with everything hidden counts as not hidden,
  /// and anything unreadable is the default.
  factory decode(String? json) {
    Object? raw;
    try {
      raw = json == null ? null : jsonDecode(json);
    } on FormatException {
      raw = null;
    }
    if (raw is! Map) return const AndroidAutoLayout.standard();
    final storedTabs = raw['tabs'];
    final storedHidden = raw['hidden'];
    final tabs = <String>{
      if (storedTabs is List)
        for (final id in storedTabs)
          if (id is String && defaultTabs.contains(id)) id,
      ...defaultTabs,
    };
    final hidden = <String>{
      if (storedHidden is List) ...storedHidden.whereType<String>(),
    };
    return AndroidAutoLayout._(List.unmodifiable(tabs), {
      for (final group in <List<String>>[defaultTabs, ...rows.values])
        if (!group.every(hidden.contains)) ...group.where(hidden.contains),
    });
  }

  /// Layout-only id: the recently played songs have no media id of their own.
  static const recentlyPlayed = 'recently_played';

  static const defaultTabs = <String>[
    AutoMediaRoot.liked,
    AutoMediaRoot.recent,
    AutoMediaRoot.playlists,
    AutoMediaRoot.library,
  ];

  /// The fixed rows of each tab that has them, in their fixed order.
  static const rows = <String, List<String>>{
    AutoMediaRoot.liked: [
      AutoMediaRoot.shuffleLiked,
      AutoMediaRoot.instantMix,
      AutoMediaRoot.instantRadio,
      AutoMediaRoot.likedSongs,
      AutoMediaRoot.likedAlbums,
    ],
    AutoMediaRoot.recent: [AutoMediaRoot.resumeQueue, recentlyPlayed],
    AutoMediaRoot.library: [
      AutoMediaRoot.downloads,
      AutoMediaRoot.albums,
      AutoMediaRoot.artists,
    ],
  };

  final List<String> tabs;

  /// Hidden tab and row ids.
  final Set<String> hidden;

  List<String> get visibleTabs => [
    for (final id in tabs)
      if (shows(id)) id,
  ];

  bool shows(String id) => !hidden.contains(id);

  /// Whether [id] is the only shown tab, or the only shown row of its tab.
  bool isLocked(String id) {
    final group = defaultTabs.contains(id)
        ? defaultTabs
        : rows.values.firstWhere((group) => group.contains(id));
    return shows(id) && group.where(shows).length == 1;
  }

  AndroidAutoLayout withShown(String id, {required bool shown}) {
    if (!shown && isLocked(id)) return this;
    return AndroidAutoLayout._(
      tabs,
      shown ? hidden.difference({id}) : {...hidden, id},
    );
  }

  AndroidAutoLayout withTabs(List<String> order) =>
      AndroidAutoLayout._(List.unmodifiable(order), hidden);

  String? encode() => hidden.isEmpty && listEquals(tabs, defaultTabs)
      ? null
      : jsonEncode({'tabs': tabs, 'hidden': hidden.toList()});
}
