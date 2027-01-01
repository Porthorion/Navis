/// Local cover art cache for the system media controls (Android media
/// session and Android Auto, Linux MPRIS, Windows SMTC).
///
/// Downloads cover art through the shared guarded artwork transport and
/// returns the local file path so `NavisAudioHandler._updateArtCacheFile`
/// can inject it into `MediaItem.extras` under the key `"artCacheFile"`.
///
/// Java's `AudioService.setMetadata` reads `extras["artCacheFile"]` and
/// decodes the bitmap via `BitmapFactory.decodeFile`, populating
/// `METADATA_KEY_ALBUM_ART` + `METADATA_KEY_DISPLAY_ICON` so the AAOS
/// now-playing screen and home-screen widget can display the album art.
///
/// The same file is the system's cover elsewhere: Android publishes it as
/// `content://<package>.artwork/cover/<key>` (`NavisArtworkProvider`, see
/// `AndroidSystemArt`), and the Linux MPRIS and Windows SMTC bridges publish
/// the file, so the token-bearing Subsonic cover URL never leaves the app.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/features/player/data/system_media_art.dart'
    show imageExtensionForBytes;
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/network_usage_meter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class PlaybackArtCache {
  new({
    NetworkUsageReporter? reportNetworkUsage,
    this._readPermanentArtwork,
    Duration bodyIdleTimeout = const Duration(seconds: 30),
    CoverArtHttpFileService? fileService,
  }) : _fileService =
           fileService ??
           CoverArtHttpFileService(
             connectionTimeout: _connectionTimeout,
             responseTimeout: _responseTimeout,
             bodyReadTimeout: bodyIdleTimeout,
             reportNetworkUsage: reportNetworkUsage,
           );

  static List<int>? _keySecret;
  static Future<void>? _keyInitialization;

  /// Loads the per-install key before Android publishes any content URIs.
  static Future<void> initializeKey({Directory? supportDirectory}) {
    return _keyInitialization ??= _loadKey(supportDirectory)
        .catchError((Object error, StackTrace stackTrace) {
          _keyInitialization = null;
          Error.throwWithStackTrace(error, stackTrace);
        });
  }

  static Future<void> _loadKey(Directory? supportDirectory) async {
    final directory =
        supportDirectory ?? await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, 'navis_art_key'));
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.blockingExclusive);
      // Keep every operation on the locked handle: a separate handle can
      // violate Windows locks, and closing it releases POSIX process locks.
      await handle.setPosition(0);
      List<int> secret;
      if (await handle.length() == 32) {
        secret = await handle.read(32);
      } else {
        final random = Random.secure();
        secret = List<int>.generate(32, (_) => random.nextInt(256));
        await handle.truncate(0);
        await handle.setPosition(0);
        await handle.writeFrom(secret);
        await handle.flush();
      }
      _keySecret = List<int>.unmodifiable(secret);
    } finally {
      await handle.close();
    }
  }

  /// An opaque 128-bit HMAC key shared with Android's artwork provider.
  static String fileKey(String coverArtId) {
    final secret = _keySecret;
    if (secret == null) throw StateError('Artwork key is not initialized.');
    return Hmac(
      sha256,
      secret,
    ).convert(utf8.encode(coverArtId)).toString().substring(0, 32);
  }

  @visibleForTesting
  static void resetKeyForTesting() {
    _keySecret = null;
    _keyInitialization = null;
  }

  static const Duration _connectionTimeout = Duration(seconds: 10);
  static const Duration _responseTimeout = Duration(seconds: 15);

  /// The durable cover of a downloaded song, used before any network fetch
  /// so downloaded music shows its cover offline (Bluetooth/AVRCP, Android
  /// Auto, MPRIS, SMTC).
  final Future<File?> Function(String coverArtId)? _readPermanentArtwork;

  /// Shared client, so consecutive track changes reuse a keep-alive
  /// connection instead of paying a TCP and TLS handshake each time.
  final CoverArtHttpFileService _fileService;

  /// Bumped by [clear], for every instance: what an instance remembered or
  /// was fetching before it belongs to nobody.
  static int _generation = 0;
  int _seenGeneration = _generation;

  /// Every file this cache, or an older build of it, has written.
  static final RegExp _ownFile = RegExp(
    r'^navis_art_[A-Za-z0-9_-]+\.jpg(\.\d+)?(\.part)?$',
  );

  /// Deletes the cached covers, which another server may name the same. Never
  /// throws: a file that cannot be deleted stays.
  static Future<void> clear() async {
    // Before the first await, so no running fetch stores after this.
    _generation++;
    try {
      final directory = await getTemporaryDirectory();
      await for (final entry in directory.list(followLinks: false)) {
        if (!_ownFile.hasMatch(p.basename(entry.path))) continue;
        try {
          await entry.delete();
        } on FileSystemException catch (error) {
          AppLogger.warning(
            'PlaybackArtCache: a cover was not deleted: ${error.osError}',
          );
        }
      }
    } on Object catch (error) {
      AppLogger.warning(
        'PlaybackArtCache: clear failed: ${error.runtimeType}.',
      );
    }
  }

  void _forgetCleared() {
    if (_seenGeneration == _generation) return;
    _seenGeneration = _generation;
    _mem.clear();
    _pending.clear();
  }

  /// In-memory map: coverArtId → absolute file path of the cached file.
  ///
  /// Keyed by Subsonic cover-art ID rather than URL so all tracks in the same
  /// album share a single cache entry even if query params differ.
  final Map<String, String> _mem = {};

  /// Completers used to deduplicate concurrent requests for the same cover-art
  /// ID. Using [Completer] (not `Future`) avoids the `unawaited_futures` lint
  /// when removing from the map.
  final Map<String, Completer<String?>> _pending = {};

  /// The local file of [coverArtId]'s cover once this cache has it on disk,
  /// without downloading; `null` otherwise.
  ///
  /// An entry whose file has gone (Android may clear the cache directory) is
  /// dropped, so the next fetch rewrites it and is a fresh update.
  String? cachedPath(String coverArtId) {
    _forgetCleared();
    final path = _mem[coverArtId];
    if (path != null && !File(path).existsSync()) {
      _mem.remove(coverArtId);
      return null;
    }
    return path;
  }

  /// The first 32 bytes of [path], or `null` when it cannot be read.
  static List<int>? _head(String path) {
    RandomAccessFile? file;
    try {
      file = File(path).openSync();
      return file.readSync(32);
    } on FileSystemException {
      return null;
    } finally {
      file?.closeSync();
    }
  }

  /// Whether [path] is a file that starts like an image `BitmapFactory`
  /// decodes (see [imageExtensionForBytes]). Reads only the first 32 bytes;
  /// cheap enough for each publish.
  static bool isImageFile(String path) {
    final head = _head(path);
    return head != null && imageExtensionForBytes(head) != null;
  }

  /// Whether [path] starts like an image the transport accepts
  /// ([looksLikeImagePayload], which also covers AVIF, HEIC and TIFF), so an
  /// error page saved by an older build is never reused. [isImageFile] is
  /// stricter: only its formats are published to the system.
  static bool _isUsableCover(String path) {
    final head = _head(path);
    return head != null && looksLikeImagePayload(head);
  }

  /// Returns the local file path for [coverArtId], downloading from [artUri]
  /// on the first call. Returns `null` if the download fails.
  Future<String?> getOrFetch(String coverArtId, Uri artUri) {
    final cached = cachedPath(coverArtId);
    if (cached != null) return Future.value(cached);

    final existing = _pending[coverArtId];
    if (existing != null) return existing.future;

    final completer = Completer<String?>();
    _pending[coverArtId] = completer;

    final generation = _generation;
    void finish(String? path) {
      // After a clear, the entry under this id may be a newer fetch's.
      if (identical(_pending[coverArtId], completer)) {
        _pending.remove(coverArtId);
      }
      completer.complete(generation == _generation ? path : null);
    }

    unawaited(
      _fetch(
        coverArtId,
        artUri,
        generation,
      ).then(finish, onError: (Object error, StackTrace st) => finish(null)),
    );

    return completer.future;
  }

  Future<String?> _fetch(String coverArtId, Uri artUri, int generation) async {
    // Checked after each wait: a cleared fetch must not touch the final name,
    // which a newer one may own. The renames are synchronous for that reason.
    bool cleared() => generation != _generation;
    try {
      await initializeKey();
      final cacheDir = await getTemporaryDirectory();
      final file = File(
        p.join(cacheDir.path, 'navis_art_v2_${fileKey(coverArtId)}.jpg'),
      );

      // Reuse a previously downloaded file if it is non-empty and already
      // on disk (persists across app sessions so art is immediately available
      // without a network round-trip on subsequent plays).
      // A zero-byte file indicates a prior failed/partial download — delete
      // and re-download it.
      // Keep metadata access asynchronous so storage latency cannot stall UI.
      // ignore: avoid_slow_async_io
      if (await file.exists()) {
        final length = await file.length();
        if (cleared()) return null;
        // A non-image file (a captive-portal page saved by an older build)
        // is replaced, never reused.
        if (length > 0 && _isUsableCover(file.path)) {
          _mem[coverArtId] = file.path;
          AppLogger.debug(
            'PlaybackArtCache: art for $coverArtId → ${file.path} (disk cache)',
          );
          return file.path;
        }
        await file.delete();
      }

      final permanent = await _readPermanentArtwork?.call(coverArtId);
      if (cleared()) return null;
      // One partial file per generation: a cleared fetch may still write its.
      final partial = File('${file.path}.$generation.part');
      if (permanent != null) {
        // Copied beside the final name and renamed, like a download, so the
        // provider never serves a half-copied cover.
        try {
          await permanent.copy(partial.path);
          if (cleared()) {
            await partial.delete();
            return null;
          }
          partial.renameSync(file.path);
          _mem[coverArtId] = file.path;
          AppLogger.debug(
            'PlaybackArtCache: art for $coverArtId → ${file.path} '
            '(download artwork)',
          );
          return file.path;
        } on FileSystemException catch (error) {
          AppLogger.warning(
            'PlaybackArtCache: download artwork copy failed: $error',
          );
          // Keep metadata access asynchronous so storage latency cannot stall UI.
          // ignore: avoid_slow_async_io
          if (await partial.exists()) await partial.delete();
        }
      }

      final response = await _fileService.get(artUri.toString());
      if (cleared() || response.statusCode != HttpStatus.ok) {
        await response.content.drain<void>();
        return null;
      }

      // Write beside the final name and rename once complete: Android's
      // NavisArtworkProvider serves the final name to other apps, and a
      // later launch reuses any non-empty file there as the cover.
      final int written;
      try {
        final sink = partial.openWrite();
        try {
          // The shared transport owns the body timeout and failure recording.
          await response.content.pipe(sink);
        } finally {
          await sink.close().catchError((Object _) {});
        }
        written = await partial.length();
        // The transport rejects non-image bodies before they reach here.
        if (written > 0 && !cleared()) partial.renameSync(file.path);
      } finally {
        // Keep metadata access asynchronous so storage latency cannot stall UI.
        // ignore: avoid_slow_async_io
        if (await partial.exists()) await partial.delete();
      }

      if (cleared()) return null;
      if (written == 0) {
        AppLogger.warning(
          'PlaybackArtCache: zero bytes written for $coverArtId',
        );
        return null;
      }

      _mem[coverArtId] = file.path;
      AppLogger.debug(
        'PlaybackArtCache: art for $coverArtId → ${file.path} ($written bytes)',
      );
      return file.path;
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'PlaybackArtCache: failed to fetch art for $coverArtId: '
        '$error\n$stackTrace',
      );
      return null;
    }
  }

  void dispose() {
    _fileService.close();
  }
}
