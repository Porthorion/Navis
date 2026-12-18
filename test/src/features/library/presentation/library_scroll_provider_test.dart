import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';

List<LibrarySection> _visible(
  List<LibrarySection> order, {
  bool showArtists = true,
  bool showGenres = true,
}) => visibleLibrarySections(
  orderedSections: order,
  showAlbums: true,
  showLiked: true,
  showArtists: showArtists,
  showGenres: showGenres,
  showPlaylists: true,
  showRadio: true,
);

void main() {
  group('Genres library page order', () {
    test('defaults to right after Artists', () {
      expect(sanitizeLibraryPageOrder(null), <LibrarySection>[
        LibrarySection.albums,
        LibrarySection.liked,
        LibrarySection.artists,
        LibrarySection.genres,
        LibrarySection.playlists,
        LibrarySection.radio,
        LibrarySection.downloaded,
      ]);
    });

    test('a saved order without genres gets it right after Artists', () {
      final order = sanitizeLibraryPageOrder(<String>[
        'radio',
        'artists',
        'albums',
        'playlists',
        'liked',
      ]);
      expect(order, <LibrarySection>[
        LibrarySection.radio,
        LibrarySection.artists,
        LibrarySection.genres,
        LibrarySection.albums,
        LibrarySection.playlists,
        LibrarySection.liked,
        LibrarySection.downloaded,
      ]);
    });

    test('Genres takes the slot of a hidden Artists page', () {
      final order = sanitizeLibraryPageOrder(<String>[
        'albums',
        'artists',
        'liked',
        'playlists',
        'radio',
      ]);
      expect(_visible(order, showArtists: false), <LibrarySection>[
        LibrarySection.albums,
        LibrarySection.genres,
        LibrarySection.liked,
        LibrarySection.playlists,
        LibrarySection.radio,
        LibrarySection.downloaded,
      ]);
    });

    test('a saved order that already places genres keeps it', () {
      final saved = <String>[
        'genres',
        'albums',
        'liked',
        'artists',
        'playlists',
        'radio',
      ];
      expect(
        sanitizeLibraryPageOrder(saved).map((section) => section.name),
        <String>[...saved, 'downloaded'],
      );
    });

    test('a hidden Genres page leaves the visible sections', () {
      expect(
        _visible(sanitizeLibraryPageOrder(null), showGenres: false),
        isNot(contains(LibrarySection.genres)),
      );
    });
  });

  group('Downloaded library page', () {
    test('is listed last and enabled by default', () {
      final order = sanitizeLibraryPageOrder(null);
      expect(order.last, LibrarySection.downloaded);
      expect(_visible(order).last, LibrarySection.downloaded);
      expect(isDownloadedPageHidden(null), isFalse);
    });

    test('an old saved order gets it appended last, still enabled', () {
      final saved = <String>[
        'radio',
        'artists',
        'genres',
        'albums',
        'playlists',
        'liked',
      ];
      final order = sanitizeLibraryPageOrder(saved);
      expect(order.last, LibrarySection.downloaded);
      expect(order.sublist(0, 6), <LibrarySection>[
        LibrarySection.radio,
        LibrarySection.artists,
        LibrarySection.genres,
        LibrarySection.albums,
        LibrarySection.playlists,
        LibrarySection.liked,
      ]);
      expect(isDownloadedPageHidden(saved), isFalse);
    });

    test('a saved order without genres still puts genres after artists', () {
      final order = sanitizeLibraryPageOrder(<String>[
        'artists',
        'albums',
        'liked',
        'playlists',
        'radio',
      ]);
      expect(order.last, LibrarySection.downloaded);
      expect(
        order.indexOf(LibrarySection.genres),
        order.indexOf(LibrarySection.artists) + 1,
      );
    });

    test('the hidden marker survives encoding and keeps the order', () {
      final order = <LibrarySection>[
        LibrarySection.downloaded,
        ...defaultLibraryPageOrder.where((s) => s != LibrarySection.downloaded),
      ];
      final stored = (jsonDecode(
        encodeLibraryPageOrder(order, downloadedHidden: true),
      ) as List<dynamic>).cast<String>();
      expect(isDownloadedPageHidden(stored), isTrue);
      expect(sanitizeLibraryPageOrder(stored), order);
      final shown = (jsonDecode(
        encodeLibraryPageOrder(order, downloadedHidden: false),
      ) as List<dynamic>).cast<String>();
      expect(isDownloadedPageHidden(shown), isFalse);
    });

    test('showDownloaded false drops it from the visible pages', () {
      final visible = visibleLibrarySections(
        orderedSections: sanitizeLibraryPageOrder(null),
        showAlbums: true,
        showLiked: true,
        showArtists: true,
        showGenres: true,
        showPlaylists: true,
        showRadio: true,
        showDownloaded: false,
      );
      expect(visible, isNot(contains(LibrarySection.downloaded)));
    });
  });
}
