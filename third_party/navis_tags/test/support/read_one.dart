// Reads one file and prints what it cost, so that one hostile file cannot hide
// another one's memory peak.
import 'dart:convert';
import 'dart:io';

import 'package:navis_tags/navis_tags.dart';

void main(List<String> args) {
  stdout.writeln(pid);
  final watch = Stopwatch()..start();
  final result = readTags(args[0], fingerprint: true);
  final ms = watch.elapsedMilliseconds;
  var peakKb = 0;
  if (Platform.isLinux) {
    final line = File('/proc/self/status')
        .readAsLinesSync()
        .firstWhere((line) => line.startsWith('VmHWM:'));
    peakKb = int.parse(line.split(RegExp(r'\s+'))[1]);
  }
  stdout.writeln(
    jsonEncode({
      'error': result is TagFailure ? result.error.name : null,
      'fingerprint': result is TrackTags ? result.fingerprint : null,
      'ms': ms,
      'peakKb': peakKb,
    }),
  );
}
