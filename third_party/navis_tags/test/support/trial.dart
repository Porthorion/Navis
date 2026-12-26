// Throwaway: what the kill test sees on Windows.
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final watch = Stopwatch()..start();
  void log(Object? o) => print('${watch.elapsedMilliseconds} $o');
  final temp = Directory.systemTemp.createTempSync('trial');
  final journal = File('${temp.path}/j');
  final fixture = '${Directory.current.path}/test/fixtures/full.mp3';
  final slow = '${temp.path}/killed.mp3';
  File(fixture).copySync(slow);
  log('exe ${Platform.resolvedExecutable}');
  final child = await Process.start(Platform.resolvedExecutable, [
    'run',
    'test/support/endless_batch.dart',
    journal.path,
    fixture,
    fixture,
    slow,
  ]);
  child.stderr.transform(utf8.decoder).listen((l) => log('err $l'));
  int? inner;
  child.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((
    l,
  ) {
    log('out $l');
    if (l.contains('reading ')) inner = int.parse(l.split('reading ').last);
  });
  child.exitCode.then((c) => log('exit $c'));
  final seen = <String, int>{};
  final end = watch.elapsedMilliseconds + 40000;
  while (watch.elapsedMilliseconds < end &&
      (inner == null ||
          seen.length < 3 ||
          watch.elapsedMilliseconds < end - 25000)) {
    String s;
    try {
      s = journal.readAsStringSync().replaceAll('\u0000', '|');
    } on FileSystemException catch (e) {
      s = 'ERR ${e.osError?.errorCode} ${e.osError?.message}';
    }
    seen[s] = (seen[s] ?? 0) + 1;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  log(seen);
  log('want $slow|1, child ${child.pid}, inner $inner');
  if (inner != null)
    log('kill ${Process.killPid(inner!, ProcessSignal.sigkill)}');
  await Future<void>.delayed(const Duration(seconds: 10));
  log(
    'after the kill: ${Process.runSync('tasklist', []).stdout.toString().split('\n').where((l) => l.contains('dart')).join('\n')}',
  );
  Process.runSync('taskkill', ['/F', '/T', '/PID', '${child.pid}']);
  exit(0);
}
