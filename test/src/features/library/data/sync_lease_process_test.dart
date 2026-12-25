import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/library/data/sync_lease_process.dart';

/// Another Navis: locks its byte, reports, and runs until it is killed.
const _otherApp = '''
import 'dart:io';

Future<void> main(List<String> args) async {
  final id = int.parse(args[1]);
  final file = await File(args[0]).open(mode: FileMode.append);
  await file.lock(FileLock.exclusive, id, id + 1);
  print('locked');
  await stdin.drain<void>();
}
''';

void main() {
  late Directory directory;
  late String database;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navis-lease-process');
    database = '${directory.path}/navis.sqlite';
  });
  tearDown(() async {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Windows keeps the locked file until this process ends.
    }
  });

  SyncLeaseProcess desktop() =>
      SyncLeaseProcess(() async => database, singleProcess: false);

  test('another process counts as gone only once it has ended', () async {
    final script = File('${directory.path}/other.dart');
    await script.writeAsString(_otherApp);
    final other = await Process.start(
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/dart-sdk/bin/dart',
      [script.path, '$database.sync-lock', '77'],
    );
    addTearDown(other.kill);
    final lines = other.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    expect(await lines.first, 'locked');

    final process = desktop();
    expect(await process.mark('t'), '${SyncLeaseProcess.id}:t');
    expect(await process.isGone('77:t'), isFalse);
    other.kill(ProcessSignal.sigkill);
    await other.exitCode;
    expect(await process.isGone('77:t'), isTrue);
  });

  test('this process and a sign-out never count as gone', () async {
    for (final process in [
      desktop(),
      SyncLeaseProcess(() async => database, singleProcess: true),
    ]) {
      expect(await process.isGone(await process.mark('t')), isFalse);
      expect(await process.isGone('signout:12'), isFalse);
    }
  });

  test('on phones another process is always gone', () async {
    final process = SyncLeaseProcess(
      () async => fail('no lock file on phones'),
      singleProcess: true,
    );
    expect(await process.mark('t'), '${SyncLeaseProcess.id}:t');
    expect(await process.isGone('1:t'), isTrue);
  });

  test('a lease of an older version is gone on phones only', () async {
    final phone = SyncLeaseProcess(() async => database, singleProcess: true);
    expect(await phone.isGone('token-of-an-older-version'), isTrue);
    expect(await desktop().isGone('token-of-an-older-version'), isFalse);
  });

  test('without a lock file leases expire as before', () async {
    final process = SyncLeaseProcess(
      () async => '${directory.path}/missing/navis.sqlite',
      singleProcess: false,
    );
    expect(await process.mark('t'), 't');
    expect(await process.isGone('77:t'), isFalse);
  });
}
