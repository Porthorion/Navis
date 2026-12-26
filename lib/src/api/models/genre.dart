import 'package:flutter/foundation.dart';

/// One genre as the server spells it; [name] is what a genre query takes.
@immutable
class Genre {
  const new({required this.name, this.songCount, this.albumCount});

  final String name;
  final int? songCount;
  final int? albumCount;

  @override
  bool operator ==(Object other) =>
      other is Genre &&
      other.name == name &&
      other.songCount == songCount &&
      other.albumCount == albumCount;

  @override
  int get hashCode => Object.hash(name, songCount, albumCount);

  @override
  String toString() => 'Genre($name, $songCount, $albumCount)';
}
