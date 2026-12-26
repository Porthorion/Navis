import 'package:flutter/foundation.dart';

/// One library on a server; Subsonic calls it a music folder.
@immutable
class MusicLibrary {
  const new({required this.id, required this.name});

  final String id;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is MusicLibrary && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);

  @override
  String toString() => 'MusicLibrary($id, $name)';
}
