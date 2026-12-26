// Reads one file and prints what it cost, so that one hostile file cannot hide
// another one's memory peak.
import 'dart:convert';
import 'dart:io';

import 'package:navis_tags/navis_tags.dart';

/// CPU time of this thread, so that a busy machine does not count. The wall
/// clock stands in where the system does not tell.
int millis(Stopwatch watch) {
  if (!Platform.isLinux) return watch.elapsedMilliseconds;
  final stat = File('/proc/thread-self/stat').readAsStringSync();
  // utime and stime, in hundredths of a second, after the name in brackets.
  final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
  return (int.parse(fields[11]) + int.parse(fields[12])) * 10;
}

void main(List<String> args) {
  stdout.writeln(pid);
  final watch = Stopwatch()..start();
  final before = millis(watch);
  final result = readTags(args[0], fingerprint: true);
  final ms = millis(watch) - before;
  var peakKb = ProcessInfo.maxRss ~/ 1024;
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
