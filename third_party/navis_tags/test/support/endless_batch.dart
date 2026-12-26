// Run by the test that kills this process while it is reading: one short batch,
// then, as a caller that passes chunks does, a long one with the other files.
import 'dart:io';

import 'package:navis_tags/navis_tags.dart';

Future<void> main(List<String> args) async {
  final [journal, first, ...paths] = args;
  await readTagsBatch([first], journalPath: journal).drain<void>();
  final many = [for (var i = 0; i < 100000; i++) ...paths];
  var seen = 0;
  await for (final _ in readTagsBatch(many, journalPath: journal)) {
    if (++seen == 1) stdout.writeln('reading $pid');
  }
}
