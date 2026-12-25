part of 'navis_audio_handler.dart';

/// Sizes of the released queue window.
///
/// Long queues keep only the part around the current song in the native
/// player ("materialised"); later songs wait in a Dart-only deferred tail and
/// are released in pages as playback approaches them. See "Released queue
/// window" in docs/architecture.md.
@immutable
class NavisQueueWindow {
  const new({
    this.deferThreshold = 256,
    this.ahead = 32,
    this.lowWater = 12,
    this.page = 32,
    this.nearJump = 64,
    this.behind = 32,
    this.trimSlack = 16,
  });

  /// Replacement queues longer than this defer the songs after [ahead].
  final int deferThreshold;

  /// Songs materialised after the start song when a queue is replaced.
  final int ahead;

  /// A release starts once fewer materialised songs than this remain after
  /// the current one.
  final int lowWater;

  /// Songs released per background refill.
  final int page;

  /// A jump this far or less into the tail releases through the target;
  /// farther jumps rebuild the player around it.
  final int nearJump;

  /// Played songs kept in the player before the current one; older ones
  /// move to the deferred head. A replacement starting deep in a queue
  /// materialises this many before the start song.
  final int behind;

  /// Played songs beyond [behind] allowed to pile up before a trim, so trims
  /// run in batches rather than after every song.
  final int trimSlack;
}

/// The queue as it was before a far jump replaced it.
class _QueueRestorePoint {
  const new({
    required this.head,
    required this.items,
    required this.tail,
    required this.capture,
    required this.missing,
    this.restored,
    this.restoredAt,
  });

  final List<_DeferredQueueEntry> head;
  final List<MediaItem> items;
  final List<_DeferredQueueEntry> tail;
  final ({int? index, Duration position, bool playing}) capture;

  /// Its place, if the queue was restored and never played.
  final ({int index, Duration position})? restored;

  /// Songs the jump could not prepare, reported once it succeeds.
  final List<String> missing;

  /// The saved place of a restored queue captured while it was loading.
  final Duration? restoredAt;
}

/// A logical row and the position in its song.
typedef _QueuePlace = ({int? row, Duration position});

typedef _QueueModes = ({
  bool shuffled,
  List<String>? originalOrder,
  LoopMode repeat,
});

/// A selection that has not listed its queue yet. The lists, modes and
/// restored place stay those of the listed queue until `_listQueue`.
@immutable
class _IncomingQueue {
  const new({required this.over, this.modes, this.pressedRepeat});

  /// The listed queue's place when this selection took over what is shown,
  /// for a player that does not hold the listed queue.
  final _QueuePlace over;

  /// The modes it lists with; null keeps the listed ones.
  final _QueueModes? modes;

  /// Repeat pressed while its tapped song was being saved, for its modes too.
  final LoopMode? pressedRepeat;
}

/// A queued song that has not been handed to the native player yet.
@immutable
class _DeferredQueueEntry {
  const new(this.id, [this.song]);

  final String id;

  /// The caller's row for remote songs. A remote row can be identity-matched
  /// to a local song, so it must not be re-read by id when released. Local
  /// songs keep only the id and are read fresh at release.
  final SongsTableData? song;
}

/// A list that counts its changes, so derived views such as the logical queue
/// ids can be cached per revision instead of rebuilt on every playback event.
class _RevisionedList<E> extends ListBase<E> {
  final List<E> _items = <E>[];

  /// Increases on every change; never decreases.
  int get revision => _revision;
  int _revision = 0;

  /// Increases on every change except [replaceAt]: an element refreshed in
  /// place (art, liked state, a canonical id) keeps the queue's structure,
  /// so work that snapshotted the structure stays valid.
  int get structureRevision => _structureRevision;
  int _structureRevision = 0;

  void _changed() {
    _revision++;
    _structureRevision++;
  }

  /// Replaces the element at [index] with an updated copy of the same queue
  /// entry, without changing [structureRevision].
  void replaceAt(int index, E value) {
    _items[index] = value;
    _revision++;
  }

  @override
  int get length => _items.length;

  @override
  set length(int value) {
    _items.length = value;
    _changed();
  }

  @override
  E operator [](int index) => _items[index];

  @override
  void operator []=(int index, E value) {
    _items[index] = value;
    _changed();
  }

  @override
  void add(E element) {
    _items.add(element);
    _changed();
  }

  @override
  void addAll(Iterable<E> iterable) {
    _items.addAll(iterable);
    _changed();
  }

  @override
  void insert(int index, E element) {
    _items.insert(index, element);
    _changed();
  }

  @override
  void insertAll(int index, Iterable<E> iterable) {
    _items.insertAll(index, iterable);
    _changed();
  }

  @override
  E removeAt(int index) {
    _changed();
    return _items.removeAt(index);
  }

  @override
  E removeLast() {
    _changed();
    return _items.removeLast();
  }

  @override
  void removeRange(int start, int end) {
    _items.removeRange(start, end);
    _changed();
  }

  @override
  bool remove(Object? element) {
    final removed = _items.remove(element);
    if (removed) _changed();
    return removed;
  }

  @override
  void removeWhere(bool Function(E element) test) {
    _items.removeWhere(test);
    _changed();
  }

  @override
  void clear() {
    _items.clear();
    _changed();
  }
}
