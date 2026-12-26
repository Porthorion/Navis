/// Which albums to list, and in which order. [libraryId] narrows any of them to
/// one library. No server promises an order within years: callers sort.
sealed class AlbumQuery {
  const new({this.libraryId});

  final String? libraryId;
}

class AlbumsByName extends AlbumQuery {
  const new({super.libraryId});
}

class AlbumsByArtist extends AlbumQuery {
  const new({super.libraryId});
}

class NewestAlbums extends AlbumQuery {
  const new({super.libraryId});
}

/// Airsonic leaves out albums without a year.
class AlbumsByYearDescending extends AlbumQuery {
  const new({super.libraryId});
}

class FrequentAlbums extends AlbumQuery {
  const new({super.libraryId});
}

class RandomAlbums extends AlbumQuery {
  const new({super.libraryId});
}

class AlbumsByGenre extends AlbumQuery {
  const new(this.genre, {super.libraryId});

  final String genre;
}

class AlbumsByYears extends AlbumQuery {
  const new(this.from, this.to, {super.libraryId});

  final int from;
  final int to;
}
