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

  String text(Uint8List bytes) => utf8.decode(bytes, allowMalformed: true);

  while (at < records.length) {
    final kind = String.fromCharCode(records[at++]);
    final key = text(next());
    final value = next();
    switch (kind) {
      case 'E':
        return TagFailure(path, _errors[key] ?? TagError.internal);
      case 'P':
        (properties[key] ??= []).add(text(value));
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

/// The path that was being read when a batch died with the process, if any.
/// Read it before the next batch with the same journal overwrites it.
String? readTagJournal(String journalPath) {
  final journal = File(journalPath);
  if (!journal.existsSync()) return null;
  // The process may have died in the middle of a character.
  final path = utf8.decode(journal.readAsBytesSync(), allowMalformed: true);
  return path.isEmpty ? null : path;
}

/// [readTags] for each of [paths], in order, on a worker isolate.
///
/// Each path is written to [journalPath] before it is read: a native crash
/// takes the whole process and leaves that file behind, see [readTagJournal].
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

  for (final path in paths) {
    // A turn of the event loop between files is where a cancel stops the batch.
    await Future<void>(() {});
    journaled(() => journal.writeAsStringSync(path));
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
