import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/api/models/song.dart';

void main() {
  Song song(Object? artists) =>
      Song.fromJson({'id': 's', 'title': 'T', 'artists': ?artists});

  test('no list and an empty list are both null', () {
    expect(Song.fromJson({'id': 's', 'title': 'T'}).artists, isNull);
    expect(song(<Object>[]).artists, isNull);
    expect(
      song([
        {'id': '1', 'name': '  '},
      ]).artists,
      isNull,
    );
    expect(song('Alpha').artists, isNull);
  });

  test('keeps the order, never splits, drops blanks and repeats', () {
    expect(
      song([
        {'id': '2', 'name': 'Tyler, The Creator'},
        {'id': '1', 'name': 'AC/DC &amp; Friends'},
        {'id': '2', 'name': 'Tyler again'},
        {'id': '3', 'name': ''},
        {'name': 'Nameless id'},
        {'id': '', 'name': 'Nameless id'},
        {'id': 7, 'name': 'Numbered'},
      ]).artists,
      const [
        ArtistRef(id: '2', name: 'Tyler, The Creator'),
        ArtistRef(id: '1', name: 'AC/DC & Friends'),
        ArtistRef(id: '', name: 'Nameless id'),
        ArtistRef(id: '7', name: 'Numbered'),
      ],
    );
  });

  test('a serialized song reads back unchanged', () {
    final original = song([
      {'id': '1', 'name': 'Alpha'},
    ]);
    expect(Song.fromJson(original.toJson()).artists, original.artists);
    final encoded = jsonDecode(jsonEncode(original)) as Map<String, dynamic>;
    expect(Song.fromJson(encoded).artists, original.artists);
  });
}
