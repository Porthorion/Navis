import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

import 'tags.dart';

// See src/navis_tags.h for the contract.
@Native<Pointer<Uint8> Function(Pointer<Utf8>, Int64, Int, Pointer<Size>)>(
  symbol: 'navis_tags_read_path',
)
external Pointer<Uint8> _readPath(
  Pointer<Utf8> path,
  int maxCover,
  int fingerprint,
  Pointer<Size> length,
);

@Native<Pointer<Uint8> Function(Int, Pointer<Utf8>, Int64, Int, Pointer<Size>)>(
  symbol: 'navis_tags_read_fd',
)
external Pointer<Uint8> _readFd(
  int fd,
  Pointer<Utf8> name,
  int maxCover,
  int fingerprint,
  Pointer<Size> length,
);

@Native<Void Function(Pointer<Uint8>)>(symbol: 'navis_tags_free')
external void _free(Pointer<Uint8> buffer);

/// Reads one file, on the calling isolate. Never throws for a bad file.
///
/// The cover is read only when [maxCoverBytes] is above zero and returned only
/// if it is no larger.
TagResult readTags(
  String path, {
  int maxCoverBytes = 0,
  bool fingerprint = false,
}) {
  if (path.contains('\u0000')) return TagFailure(path, TagError.cannotOpen);
  return _read(
    path,
    (native, length) =>
        _readPath(native, maxCoverBytes, fingerprint ? 1 : 0, length),
  );
}

/// [readTags] for an open descriptor, such as a detached Android one. The
/// caller keeps ownership of [fd] and closes it, whatever the result; its file
/// offset is not used or moved. Only regular files are read. [name] is only a
/// hint for the format and the result's path. Not on Windows.
TagResult readTagsFd(
  int fd, {
  String name = '',
  int maxCoverBytes = 0,
  bool fingerprint = false,
}) => _read(
  name,
  (native, length) =>
      _readFd(fd, native, maxCoverBytes, fingerprint ? 1 : 0, length),
);

TagResult _read(
  String path,
  Pointer<Uint8> Function(Pointer<Utf8>, Pointer<Size>) call,
) {
  try {
    final native = path.toNativeUtf8();
    final length = calloc<Size>();
    var buffer = nullptr.cast<Uint8>();
    try {
      buffer = call(native, length);
      if (buffer == nullptr) {
        return TagFailure(path, TagError.internal, 'out of memory');
      }
      return _decode(path, buffer.asTypedList(length.value));
    } finally {
      _free(buffer);
      malloc.free(native);
      calloc.free(length);
    }
  } on Object catch (error) {
    return TagFailure(path, TagError.internal, '$error');
  }
}

const _errors = {
  'open': TagError.cannotOpen,
  'type': TagError.notAFile,
  'unreadable': TagError.unreadable,
  'oversized': TagError.tooLarge,
};

// Control, escape and bidirectional override characters: a tag must not be
// able to reorder or rewrite what is shown around it.
final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]');

// Outside lyrics these part words, so they become a space, not nothing.
final _breaks = RegExp(r'\r\n|[\t\n\r]');

bool _isBreak(int unit) => unit == 0x09 || unit == 0x0a || unit == 0x0d;

// By index: a RegExp anchored at the end is quadratic on a long run of breaks
// that is not there.
String _partWords(String value) {
  var start = 0;
  var end = value.length;
  while (start < end && _isBreak(value.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isBreak(value.codeUnitAt(end - 1))) {
    end--;
  }
  return value.substring(start, end).replaceAll(_breaks, ' ');
}

// The same, but lyrics keep their tabs and line breaks.
final _lyricControls = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
);

/// [records] is native memory: everything kept from it is copied.
TagResult _decode(String path, Uint8List records) {
  final view = ByteData.sublistView(records);
  final properties = <String, List<String>>{};
  final audio = <String, int>{};
  TagCover? cover;
  var coverTooLarge = false;
  String? fingerprint;
  var at = 0;
  Uint8List next() {
    final length = view.getUint32(at, Endian.little);
    final start = at + 4;
    at = start + length;
    return Uint8List.sublistView(records, start, at);
  }

  String text(Uint8List bytes) =>
      utf8.decode(bytes, allowMalformed: true).replaceAll(_controls, '');

  while (at < records.length) {
    final kind = String.fromCharCode(records[at++]);
    final key = text(next());
    final lyrics = key.startsWith('LYRICS') || key == 'UNSYNCEDLYRICS';
    final value = next();
    switch (kind) {
      case 'E':
        final error = _errors[key];
        return error == null
            ? TagFailure(path, TagError.internal, 'the native reader failed')
            : TagFailure(path, error);
      case 'P':
        var string = utf8.decode(value, allowMalformed: true);
        if (!lyrics) string = _partWords(string);
        string = string.replaceAll(lyrics ? _lyricControls : _controls, '');
        if (string.isNotEmpty) (properties[key] ??= []).add(string);
      case 'N':
        audio[key] = int.parse(text(value));
      case 'C':
        cover = TagCover(key, Uint8List.fromList(value).asUnmodifiableView());
      case 'X':
        coverTooLarge = true;
      case 'F':
        // The 1 is the version of what the native side samples.
        fingerprint = '1:$key:${sha256.convert(value)}';
    }
  }
  return TrackTags(
    path,
    properties: properties,
    audio: audio,
    cover: cover,
    coverTooLarge: coverTooLarge,
    fingerprint: fingerprint,
  );
}

/// The path to skip, if any: the one that was being read when batches with
/// this journal died with the process twice in a row. One death proves
/// nothing, as the app may have been swiped away or updated. Read it before
/// the next batch with the same journal.
///
/// The caller must keep its own list of the files to skip: a batch that skips
/// the file goes on to delete the journal that named it. A full disk can leave
/// the journal empty, which names nothing.
String? readTagJournal(String journalPath) {
  final last = _readJournal(File(journalPath));
  return last != null && last.deaths >= 2 ? last.path : null;
}

/// The journal holds the path being read, a NUL, and how many batches in a row
/// have started on it without finishing.
({String path, int deaths})? _readJournal(File journal) {
  if (!journal.existsSync()) return null;
  // The process may have died in the middle of a character.
  final parts = utf8
      .decode(journal.readAsBytesSync(), allowMalformed: true)
      .split('\u0000');
  if (parts.first.isEmpty) return null;
  final deaths = parts.length > 1 ? int.tryParse(parts[1]) : null;
  return (path: parts.first, deaths: deaths ?? 1);
}

/// [readTags] for each of [paths], in order, on a worker isolate.
///
/// Each path is written to [journalPath] before it is read: a native crash
/// takes the whole process and leaves that file behind, see [readTagJournal],
/// which names a file only after it did so twice.
/// The journal is removed when the batch ends or is cancelled. Batches running
/// at the same time need their own journals. A journal that cannot be written
/// does not stop the batch: [onJournalError] hears of it once, and what the
/// journal holds from then on may be an older path.
///
/// Cancelling waits for the file being read, which native code cannot leave
/// half way: usually milliseconds, seconds for a crafted file.
// ponytail: no backpressure; with covers, pass paths in chunks.
Stream<TagResult> readTagsBatch(
  List<String> paths, {
  required String journalPath,
  void Function(FileSystemException error)? onJournalError,
  int maxCoverBytes = 0,
  bool fingerprint = false,
}) async* {
  final messages = ReceivePort();
  final exit = ReceivePort();
  final isolate = await Isolate.spawn(
    _worker,
    (messages.sendPort, paths, journalPath, maxCoverBytes, fingerprint),
    paused: true,
    onError: messages.sendPort,
    onExit: messages.sendPort,
  );
  isolate
    ..addOnExitListener(exit.sendPort)
    ..resume(isolate.pauseCapability!);
  var over = false;
  var reported = false;
  try {
    await for (final message in messages) {
      if (message is TagResult) {
        yield message;
      } else if (message is FileSystemException) {
        reported = true;
        onJournalError?.call(message);
      } else {
        over = true;
        if (message == true) break;
        // The journal stays: it names the file the worker stopped on.
        throw StateError('tag worker stopped: $message');
      }
    }
  } finally {
    if (!over) {
      isolate.kill();
      await exit.first;
      try {
        _delete(File(journalPath));
      } on FileSystemException catch (error) {
        if (!reported) onJournalError?.call(error);
      }
    }
    messages.close();
    exit.close();
  }
}

Future<void> _worker((SendPort, List<String>, String, int, bool) job) async {
  final (port, paths, journalPath, maxCoverBytes, fingerprint) = job;
  // A missing library fails the batch here, not once per file.
  _free(nullptr);
  final journal = File(journalPath);
  var reported = false;
  void journaled(void Function() write) {
    try {
      write();
    } on FileSystemException catch (error) {
      if (!reported) port.send(error);
      reported = true;
    }
  }

  // What an earlier batch died on, until that path has been read once.
  ({String path, int deaths})? died;
  journaled(() => died = _readJournal(journal));

  for (final path in paths) {
    // A turn of the event loop between files is where a cancel stops the batch.
    await Future<void>(() {});
    var deaths = 1;
    if (died?.path == path) {
      deaths += died!.deaths;
      died = null;
    }
    journaled(() => journal.writeAsStringSync('$path\u0000$deaths'));
    port.send(
      readTags(path, maxCoverBytes: maxCoverBytes, fingerprint: fingerprint),
    );
  }
  journaled(() => _delete(journal));
  port.send(true);
}

void _delete(File file) {
  if (file.existsSync()) file.deleteSync();
}
