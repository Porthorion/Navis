import 'dart:io';

/// Renames [file] to [path] with up to three attempts for brief filesystem holds.
///
/// Windows refuses the replace while another process (typically an
/// antivirus scan of the new file) holds it open; that clears quickly.
///
/// [isTaken] is asked before each attempt; once it is true nothing is renamed
/// and the result is false.
Future<bool> renameWithRetry(
  File file,
  String path, {
  Future<bool> Function()? isTaken,
}) async {
  for (var attempt = 1; ; attempt++) {
    if (isTaken != null && await isTaken()) return false;
    try {
      await file.rename(path);
      return true;
    } on FileSystemException {
      if (attempt == 3) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 200 * attempt));
    }
  }
}
