import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:typed_data';

/// The `StreamTitle` of one ICY metadata block (UTF-8, latin-1 fallback), or
/// null when it has none.
String? parseIcyTitle(List<int> block) {
  var end = block.length;
  while (end > 0 && block[end - 1] == 0) {
    end--;
  }
  final bytes = block.sublist(0, end);
  String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    text = latin1.decode(bytes);
  }
  // Lazy up to the first `';` so quotes inside a title survive.
  return RegExp(
    r"StreamTitle='(.*?)'(?:;|$)",
    dotAll: true,
  ).firstMatch(text)?[1];
}

/// Removes the ICY metadata blocks (one length byte times 16, every
/// [metaint] audio bytes, possibly split across chunks) from [source] and
/// calls [onTitle] for each changed, non-empty `StreamTitle`. A throwing
/// [onTitle] is logged and ignored. A transformer, not an `async*`
/// generator, so a cancel reaches the upstream subscription at once even
/// while it is silent.
Stream<List<int>> stripIcyMetadata(
  Stream<List<int>> source,
  int metaint,
  void Function(String title) onTitle,
) {
  var audioLeft = metaint;
  var metaLeft = -1; // -1: not inside a block
  final meta = BytesBuilder(copy: false);
  String? last;
  return source.transform(
    StreamTransformer<List<int>, List<int>>.fromHandlers(
      handleData: (chunk, sink) {
        final out = BytesBuilder(copy: false);
        var i = 0;
        while (i < chunk.length) {
          if (metaLeft >= 0) {
            final take = metaLeft < chunk.length - i
                ? metaLeft
                : chunk.length - i;
            meta.add(chunk.sublist(i, i + take));
            i += take;
            metaLeft -= take;
            if (metaLeft == 0) {
              final title = parseIcyTitle(meta.takeBytes());
              if (title != null && title.isNotEmpty && title != last) {
                last = title;
                try {
                  onTitle(title);
                } on Object catch (e) {
                  developer.log('ICY title callback failed: $e');
                }
              }
              metaLeft = -1;
              audioLeft = metaint;
            }
          } else if (audioLeft == 0) {
            final len = chunk[i++] * 16;
            if (len == 0) {
              audioLeft = metaint;
            } else {
              metaLeft = len;
            }
          } else {
            final take = audioLeft < chunk.length - i
                ? audioLeft
                : chunk.length - i;
            out.add(chunk.sublist(i, i + take));
            i += take;
            audioLeft -= take;
          }
        }
        if (out.length > 0) sink.add(out.takeBytes());
      },
    ),
  );
}
