import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/settings/data/update_scripts.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory workDir;

  setUp(() async {
    workDir = await Directory.systemTemp.createTemp('navis_script_test_');
    if (!Platform.isWindows) {
      final result = await Process.run('chmod', ['700', workDir.path]);
      expect(result.exitCode, 0);
    }
  });

  tearDown(() async {
    await workDir.delete(recursive: true);
  });

  test(
    'Windows copy failure restores backup and exits before relaunch',
    () async {
      final target = p.join(workDir.path, 'Navis');
      final staging = p.join(workDir.path, 'staging');
      final scriptPath = await UpdateScripts.writeWindowsPortableScript(
        workDir: workDir.path,
        targetDir: target,
        stagingDir: staging,
        appExeName: 'navis.exe',
      );
      final script = await File(scriptPath).readAsString();
      expect(p.dirname(scriptPath), workDir.path);
      final backupRename = script.indexOf('ren "$target" "Navis.backup"');
      final copy = script.indexOf('robocopy ');
      final failure = script.indexOf('if errorlevel 8 (');
      final failureEnd = script.indexOf('\n)', failure);
      final branch = script.substring(failure, failureEnd);
      expect(backupRename, greaterThan(-1));
      expect(copy, greaterThan(backupRename));
      expect(
        script.substring(backupRename, copy),
        contains('if errorlevel 1 ('),
      );
      expect(failure, greaterThan(copy));
      expect(branch, contains('rd /s /q "$target" 2>nul'));
      expect(branch, contains('ren "$target.backup" "Navis"'));
      expect(branch, contains('rd /s /q "$staging" 2>nul'));
      expect(branch, contains('del "%~f0"'));
      expect(branch, contains('exit /b 1'));
      expect(branch, isNot(contains('start ')));
      expect(branch, isNot(contains('rd /s /q "$target.backup"')));
      final backupDeletion = script.indexOf(
        'rd /s /q "$target.backup"',
        backupRename,
      );
      expect(backupDeletion, greaterThan(failureEnd));
      expect(script.indexOf('start ""'), greaterThan(failureEnd));
    },
  );

  test(
    'Windows paths escape percent expansion including rename basenames',
    () async {
      final target = p.join(workDir.path, 'Navis%PATH%');
      final staging = p.join(workDir.path, 'staging%TEMP%');
      final scriptPath = await UpdateScripts.writeWindowsPortableScript(
        workDir: workDir.path,
        targetDir: target,
        stagingDir: staging,
        appExeName: 'navis%NAME%.exe',
      );
      final script = await File(scriptPath).readAsString();
      expect(script, contains('Navis%%PATH%%'));
      expect(script, contains('staging%%TEMP%%'));
      expect(script, contains('navis%%NAME%%.exe'));
      expect(script, contains('"Navis%%PATH%%.backup"'));
      expect(script, contains('"Navis%%PATH%%"'));
      expect(script, isNot(contains('Navis%PATH%')));
      expect(script, isNot(contains('staging%TEMP%')));
      expect(script, isNot(contains('navis%NAME%.exe')));
      // cmd's own parameter expansion must remain intact for self-deletion.
      expect(script, contains('del "%~f0"'));
    },
  );

  test('macOS script and staging paths stay in the private work dir', () async {
    final staging = p.join(workDir.path, 'staging');
    final scriptPath = await UpdateScripts.writeUnixScript(
      workDir: workDir.path,
      targetPath: '/opt/Navis',
      stagingPath: staging,
      isMacos: true,
      relaunchCommand: '/opt/Navis/navis',
    );
    final script = File(scriptPath);
    expect(p.dirname(scriptPath), workDir.path);
    expect(await script.readAsString(), contains("mv '$staging' '/opt/Navis'"));
    expect(script.statSync().mode & 0x1ff, 0x1c0);
  }, skip: Platform.isWindows);

  group('Linux bundle swap', () {
    late Directory target;
    late Directory staging;
    late Directory stubs;
    late File launches;

    String at(String path) => p.join(target.path, path);

    Future<void> write(String path, String content) async {
      await File(path).create(recursive: true);
      await File(path).writeAsString(content);
    }

    /// The file Navis reads its version from.
    const versionJson = 'data/flutter_assets/version.json';

    Future<void> bundle(String dir, String version, List<String> files) async {
      for (final file in [
        'lib/libapp.so',
        'data/icudtl.dat',
        versionJson,
        ...files,
      ]) {
        await write(p.join(dir, file), version);
      }
      final exe = p.join(dir, 'navis');
      await write(exe, '#!/bin/sh\necho $version >> "${launches.path}"\n');
      await Process.run('chmod', ['755', exe]);
    }

    Future<void> list(String dir, List<String> files) => write(
      p.join(dir, 'data/.navis-files'),
      ['navis', versionJson, ...files].map((file) => '$file\u0000').join(),
    );

    /// Puts a shell stub before the real [command] on the script's PATH.
    Future<void> stub(String command, String body) async {
      final real = (await Process.run('which', [command])).stdout as String;
      final file = File(p.join(stubs.path, command));
      await file.writeAsString('#!/bin/sh\n$body\nexec ${real.trim()} "\$@"\n');
      await Process.run('chmod', ['755', file.path]);
    }

    /// Every file and link in the folder with its content.
    Map<String, String> tree() => {
      for (final entity in target.listSync(recursive: true, followLinks: false))
        if (entity is! Directory)
          p.relative(entity.path, from: target.path): entity is Link
              ? entity.targetSync()
              : File(entity.path).readAsStringSync(),
    };

    Future<ProcessResult> update() async {
      final script = await UpdateScripts.writeUnixScript(
        workDir: workDir.path,
        targetPath: target.path,
        stagingPath: staging.path,
        isMacos: false,
        relaunchCommand: at('navis'),
      );
      expect(p.dirname(script), workDir.path);
      expect(File(script).statSync().mode & 0x1ff, 0x1c0);
      final path = '${stubs.path}:${Platform.environment['PATH']}';
      final result = await Process.run(
        'bash',
        [script],
        environment: {'PATH': path},
      );
      printOnFailure('exit ${result.exitCode}: ${result.stderr}');
      // The relaunched app is detached; wait for its marker.
      for (
        var i = 0;
        result.exitCode >= 0 && i < 100 && !launches.existsSync();
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return result;
    }

    setUp(() async {
      // A quote and a space, as in a real folder name.
      target = await Directory(p.join(workDir.path, "My App's"))
          .create(recursive: true);
      staging = Directory(p.join(workDir.path, 'staging'));
      stubs = await Directory(p.join(workDir.path, 'stubs')).create();
      launches = File(p.join(workDir.path, 'launches'));
      await stub('sleep', 'exit 0');
      await bundle(target.path, 'old', ['data/flutter_assets/dropped']);
      await bundle(staging.path, 'new', ['data/flutter_assets/added']);
    });

    /// The library inside the app folder and the files of a shared folder.
    Future<Map<String, String>> addUserFiles() async {
      const files = {
        'navis.sqlite.sqlite': 'library',
        'audio/permanent/song.flac': 'song',
        'tax-2026.pdf': 'tax',
        'photos.backup/a.jpg': 'photo',
        '.hidden': 'hidden',
        'lib/mine/notes.txt': 'notes',
        'data/survey.csv': 'survey',
      };
      for (final MapEntry(:key, :value) in files.entries) {
        await write(at(key), value);
      }
      return files;
    }

    void expectFiles(Map<String, String> files) {
      final now = tree();
      for (final MapEntry(:key, :value) in files.entries) {
        expect(now[key], value, reason: key);
      }
    }

    test('replaces the program and keeps every other file', () async {
      final mine = await addUserFiles();
      expect((await update()).exitCode, 0);
      expectFiles(mine);
      expect(File(at('lib/libapp.so')).readAsStringSync(), 'new');
      expect(File(at('data/icudtl.dat')).readAsStringSync(), 'new');
      expect(File(at('data/flutter_assets/added')).existsSync(), isTrue);
      expect(launches.readAsLinesSync(), ['new']);
      expect(Directory(at('.navis-update')).existsSync(), isFalse);
      expect(staging.existsSync(), isFalse);
    });

    test('drops files only the old bundle listed as its own', () async {
      final mine = await addUserFiles();
      await list(target.path, [
        'lib/libapp.so',
        'data/icudtl.dat',
        'data/flutter_assets/dropped',
        'data/.navis-files',
        '../outside',
      ]);
      await write(p.join(workDir.path, 'outside'), 'outside');
      expect((await update()).exitCode, 0);
      expectFiles(mine);
      expect(File(at('data/flutter_assets/dropped')).existsSync(), isFalse);
      expect(File(p.join(workDir.path, 'outside')).existsSync(), isTrue);
      // The next update can tell the new bundle's files from the user's.
      final own = File(at('data/.navis-files'))
          .readAsStringSync()
          .split('\x00');
      expect(own, containsAll(['navis', 'lib/libapp.so', 'data/icudtl.dat']));
      expect(own, isNot(contains('data/survey.csv')));
    });

    test('works in a folder whose parent is read-only', () async {
      final parent = await Directory(p.join(workDir.path, 'opt')).create();
      target = await target.rename(p.join(parent.path, 'navis-1.5'));
      await Process.run('chmod', ['555', parent.path]);
      addTearDown(() => Process.run('chmod', ['755', parent.path]));
      expect((await update()).exitCode, 0);
      expect(launches.readAsLinesSync(), ['new']);
    });

    Future<void> expectUntouched(Map<String, String> before) async {
      expect((await update()).exitCode, 1);
      expect(tree(), before);
      expect(launches.readAsLinesSync(), ['old'], reason: 'app not reopened');
      expect(Directory(at('.navis-update')).existsSync(), isFalse);
    }

    test(
      'a read-only folder of the user does not block later updates',
      () async {
        await write(at('data/mine/notes.txt'), 'notes');
        final mine = at('data/mine');
        await Process.run('chmod', ['555', mine]);
        addTearDown(() => Process.run('chmod', ['-R', 'u+w', workDir.path]));

        expect((await update()).exitCode, 0);

        expect(Directory(at('.navis-update')).existsSync(), isFalse);
        expect(File(p.join(mine, 'notes.txt')).readAsStringSync(), 'notes');
        expect(Directory(mine).statSync().mode & 0x1ff, 0x16d);
      },
    );

    test('without a list, a file of the user stops the update', () async {
      await write(at('data/flutter_assets/added'), 'mine');
      expect(File(at('data/.navis-files')).existsSync(), isFalse);
      await expectUntouched(tree());
    });

    test('failed staging leaves the old app running', () async {
      await addUserFiles();
      await stub('cp', 'exit 1');
      await expectUntouched(tree());
    });

    test('an incomplete download leaves the old app running', () async {
      await addUserFiles();
      await Directory(p.join(staging.path, 'lib')).delete(recursive: true);
      await expectUntouched(tree());
    });

    /// Makes the [step]th `mv` of the script run [action] instead. The returned
    /// file tells how many there were.
    Future<File> failMove(int step, String action) async {
      final count = File(p.join(workDir.path, 'count'));
      if (count.existsSync()) await count.delete();
      await stub(
        'mv',
        'n=\$((\$(cat "${count.path}" 2>/dev/null || echo 0) + 1)); '
            'echo \$n > "${count.path}"\n[ \$n != $step ] || $action',
      );
      return count;
    }

    int moves(File count) => int.parse(count.readAsStringSync().trim());

    /// A new target and download, for a test that updates more than once.
    Future<void> reset() async {
      for (final dir in [target, staging]) {
        if (dir.existsSync()) await dir.delete(recursive: true);
      }
      if (launches.existsSync()) await launches.delete();
      await bundle(target.path, 'old', ['data/flutter_assets/dropped']);
      await bundle(staging.path, 'new', ['data/flutter_assets/added']);
    }

    /// Runs [body] once for every rename of the updater, with [action] in it.
    Future<void> atEveryMove(
      String action,
      Future<void> Function(int step, {required bool last}) body, {
      Future<void> Function()? arrange,
    }) async {
      Future<void> prepare() async {
        await reset();
        await addUserFiles();
        await arrange?.call();
      }

      var last = false;
      for (var step = 1; !last; step++) {
        await prepare();
        // One undisturbed run tells the number of renames.
        final total = await failMove(0, 'true');
        await update();
        final count = moves(total);
        expect(count, greaterThanOrEqualTo(5));
        last = step == count;
        await prepare();
        await failMove(step, action);
        await body(step, last: last);
      }
    }

    test('a failed rename puts the old app back', () async {
      await atEveryMove(
        'exit 1',
        (_, {required last}) => expectUntouched(tree()),
      );
    });

    test('a terminated update puts the old app back', () async {
      await atEveryMove(r'kill -TERM $PPID', (_, {required last}) async {
        if (!last) return await expectUntouched(tree());
        // The last rename commits, and it did happen, so the new app stays.
        final result = await update();
        expect(tree()['lib/libapp.so'], 'new', reason: '$result');
        expect(tree()['navis.sqlite.sqlite'], 'library');
        expect(launches.readAsLinesSync(), ['new']);
      });
    });

    /// Every program file is there and from [version].
    void expectVersion(String version, {String? reason}) {
      for (final file in ['lib/libapp.so', 'data/icudtl.dat']) {
        expect(tree()[file], version, reason: '$file $reason');
      }
      expect(tree()['navis'], contains('echo $version '), reason: reason);
    }

    test('a half-updated app still reports the old version', () async {
      final seen = <String?>[];
      await atEveryMove(r'kill -KILL $PPID', (step, {required last}) async {
        expect((await update()).exitCode, -9);
        seen.add(tree()[versionJson]);
      });
      // The last two renames are version.json and the file list.
      expect(seen, [...List.filled(seen.length - 2, 'old'), 'new', 'new']);
    });

    // The old bundle lists version.json, and the new one has no flutter_assets,
    // or the old one has no version.json at all.
    for (final (name, arrange) in <(String, Future<void> Function())>[
      (
        'the old version',
        () => File(p.join(target.path, versionJson)).delete(),
      ),
      (
        'the new version',
        () async {
          await list(target.path, [
            'lib/libapp.so',
            'data/icudtl.dat',
            'data/flutter_assets/dropped',
          ]);
          await Directory(p.join(staging.path, 'data/flutter_assets'))
              .delete(recursive: true);
        },
      ),
    ]) {
      test('works without version.json in $name', () async {
        await atEveryMove(
          'exit 1',
          (_, {required last}) => expectUntouched(tree()),
          arrange: arrange,
        );
        await reset();
        await arrange();
        final expected = File(p.join(staging.path, versionJson)).existsSync()
            ? 'new'
            : null;
        await failMove(0, 'true');
        expect((await update()).exitCode, 0);
        expectVersion('new');
        expect(tree()[versionJson], expected);
      });
    }

    /// What the listener did after an update was killed.
    Future<Map<String, String>> changeUserFiles() async {
      const changed = {
        'data/survey.csv': 'survey 2',
        'data/mine/later.txt': 'later',
        'lib/mine/later.txt': 'later',
      };
      for (final MapEntry(:key, :value) in changed.entries) {
        await write(at(key), value);
      }
      return changed;
    }

    test('files changed after a killed update survive the next one', () async {
      await atEveryMove(r'kill -KILL $PPID', (step, {required last}) async {
        expect((await update()).exitCode, -9);
        final mine = {...tree(), ...await changeUserFiles()}
          ..removeWhere((path, _) => !path.contains(RegExp('mine|survey')));
        await failMove(0, 'true');
        expect((await update()).exitCode, 0, reason: 'after step $step');
        expectVersion('new', reason: 'after step $step');
        expectFiles(mine);
        expect(tree()['navis.sqlite.sqlite'], 'library');
        expect(Directory(at('.navis-update')).existsSync(), isFalse);
      });
    });

    test('a tarball unpacked over a killed update is kept whole', () async {
      await atEveryMove(r'kill -KILL $PPID', (step, {required last}) async {
        expect((await update()).exitCode, -9);
        final mine = await changeUserFiles();
        final tarball = p.join(workDir.path, 'tarball');
        await bundle(tarball, 'third', []);
        await list(tarball, [
          'lib/libapp.so',
          'data/icudtl.dat',
          'data/.navis-files',
        ]);
        final unpacked = await Process.run('bash', [
          '-c',
          r'tar -cC "$1" . | tar -xC "$2"',
          '-',
          tarball,
          target.path,
        ]);
        expect(unpacked.exitCode, 0, reason: '${unpacked.stderr}');

        // An update that fails must reopen that version, not a mix.
        await launches.delete().catchError((_) => launches);
        await failMove(2, 'exit 1');
        expect((await update()).exitCode, 1);
        expectVersion('third', reason: 'after step $step');
        expect(launches.readAsLinesSync(), ['third']);
        expectFiles(mine);

        await bundle(staging.path, 'new', ['data/flutter_assets/added']);
        await failMove(0, 'true');
        expect((await update()).exitCode, 0, reason: 'after step $step');
        expectVersion('new', reason: 'after step $step');
        expectFiles(mine);
      });
    });

    test('keeps files that appear or change while it runs', () async {
      await addUserFiles();
      final mine = Directory(at('data/mine'))..createSync();
      final latest = File(p.join(workDir.path, 'latest'));
      for (final command in ['cp', 'sync', 'mv', 'rm']) {
        await stub(command, '''
d='${mine.path.replaceAll("'", r"'\''")}'
if [ -d "\$d" ]; then
  echo \$\$ > "\$d/late-\$\$"; echo "\$d/late-\$\$" >> "${latest.path}"
  echo \$\$ > "\$d/.tmp"; /bin/mv -f "\$d/.tmp" "\$d/saved"
fi''');
      }
      expect((await update()).exitCode, 0);
      final late = latest.readAsLinesSync();
      expect(late.length, greaterThan(3));
      for (final path in late) {
        expect(File(path).existsSync(), isTrue, reason: path);
      }
      final saved = File(p.join(mine.path, 'saved')).readAsStringSync().trim();
      expect(late, contains(endsWith('-$saved')));
    });

    test('the new app can be terminated', () async {
      final exe = p.join(staging.path, 'navis');
      await write(
        exe,
        '#!/bin/sh\ns=\$(grep SigIgn "/proc/\$\$/status")\n'
        'echo "\$s" >> "${launches.path}"\n',
      );
      expect((await update()).exitCode, 0);
      final mask = launches.readAsStringSync().trim().split(RegExp(r'\s'));
      expect(int.parse(mask.last, radix: 16) & (1 << 14), 0, reason: '$mask');
    });

    test('works with a download folder mounted noexec', () async {
      final script = await UpdateScripts.writeUnixScript(
        workDir: workDir.path,
        targetPath: target.path,
        stagingPath: staging.path,
        isMacos: false,
        relaunchCommand: at('navis'),
      );
      const noexecMount =
          r'cp -a "$1" "$1.x" && mount -t tmpfs -o noexec tmpfs "$1" && '
          r'cp -a "$1.x/." "$1/"';
      Future<ProcessResult> mounted(String command) => Process.run(
        'unshare',
        [
          '-rm',
          'sh',
          '-c',
          '$noexecMount && $command',
          '-',
          staging.path,
          script,
        ],
        environment: {'PATH': '${stubs.path}:${Platform.environment['PATH']}'},
      );
      if ((await mounted('true').catchError((_) => ProcessResult(0, 1, '', '')))
              .exitCode !=
          0) {
        markTestSkipped('no user namespaces here');
        return;
      }
      await Directory('${staging.path}.x').delete(recursive: true);
      final result = await mounted(r'[ ! -x "$1/navis" ] && bash "$2"');
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expectVersion('new');
    });

    test(
      'recovers when the work folder of a killed update was deleted',
      () async {
        await failMove(3, r'kill -KILL $PPID');
        expect((await update()).exitCode, -9);
        await Directory(at('.navis-update')).delete(recursive: true);
        await bundle(staging.path, 'new', ['data/flutter_assets/added']);
        await failMove(0, 'true');
        final before = tree();
        await stub('cp', 'exit 1');
        expect((await update()).exitCode, 1);
        expect(tree(), before);
        await File(p.join(stubs.path, 'cp')).delete();
        await bundle(staging.path, 'new', ['data/flutter_assets/added']);
        expect((await update()).exitCode, 0);
        expectVersion('new');
      },
    );

    test('leaves the work folder of an update that just started', () async {
      // The other updater creates it between our check and our mkdir.
      await stub(
        'mkdir',
        r'if [ ! -e "$0.done" ]; then touch "$0.done"; '
            r'/bin/mkdir -p "$2" && echo theirs > "$2/pid"; fi',
      );
      expect((await update()).exitCode, 1);
      expect(tree()['.navis-update/pid'], 'theirs\n');
      expectVersion('old');
      expect(launches.readAsLinesSync(), ['old']);
    });

    test('shares its swap with the install script', () {
      String swap(String path) => RegExp(
        '^# >>> swap.*^# <<< swap',
        multiLine: true,
        dotAll: true,
      ).firstMatch(File(path).readAsStringSync())![0]!;
      expect(
        swap('lib/src/features/settings/data/update_scripts.dart'),
        swap('linux/install.sh'),
      );
    });

    test("refuses to overwrite the user's file with a new asset", () async {
      await list(target.path, ['lib/libapp.so', 'data/icudtl.dat']);
      await write(at('data/flutter_assets/added'), 'mine');
      await expectUntouched(tree());
    });

    test('an emptied file list does not block updates', () async {
      final mine = await addUserFiles();
      await list(target.path, []);
      await File(at('data/.navis-files')).writeAsString('');
      // Newer than the names the script knows for bundles without a list.
      await write(at('data/flutter_assets/added'), 'old');
      expect((await update()).exitCode, 0);
      expectFiles(mine);
      expect(tree()['data/flutter_assets/added'], 'new');
      expect(tree()['lib/libapp.so'], 'new');
    });

    test(
      'a file with the content of the new asset is not in the way',
      () async {
        // Left by a newer version that an older tarball was unpacked over.
        await list(target.path, ['lib/libapp.so', 'data/icudtl.dat']);
        await write(at('data/flutter_assets/added'), 'new');
        expect((await update()).exitCode, 0);
        expect(tree()['lib/libapp.so'], 'new');
      },
    );

    test('refuses a linked folder below data', () async {
      final elsewhere = p.join(workDir.path, 'elsewhere');
      await Directory(at('data/flutter_assets')).rename(elsewhere);
      await Link(at('data/flutter_assets')).create(elsewhere);
      await expectUntouched(tree());
      expect(File(p.join(elsewhere, 'dropped')).existsSync(), isTrue);
    });

    test('refuses a linked lib folder', () async {
      final elsewhere = p.join(workDir.path, 'elsewhere');
      await Directory(at('lib')).rename(elsewhere);
      await Link(at('lib')).create(elsewhere);
      await expectUntouched(tree());
      expect(File(p.join(elsewhere, 'libapp.so')).readAsStringSync(), 'old');
    });

    test('leaves a running update alone', () async {
      await write(at('.navis-update/pid'), '$pid');
      await write(at('.navis-update/new/navis'), 'staged');
      final before = tree();
      expect((await update()).exitCode, 1);
      expect(tree(), before);
    });
  }, skip: !Platform.isLinux);

  group('Linux package installer', () {
    late Directory bin;
    late Directory rootTemp;
    late File artifact;
    late File arguments;
    late String hash;

    setUp(() async {
      bin = await Directory(p.join(workDir.path, 'bin')).create();
      rootTemp = await Directory(p.join(workDir.path, 'root temp')).create();
      arguments = File(p.join(workDir.path, 'installer args'));
      artifact = File(p.join(workDir.path, r'package $(touch INJECTED).deb'));
      await artifact.writeAsString('verified package');
      hash = crypto.sha256.convert(await artifact.readAsBytes()).toString();
      for (final command in [
        'mktemp',
        'cp',
        'chmod',
        'sha256sum',
        'mv',
        'rm',
      ]) {
        await Link(p.join(bin.path, command)).create('/usr/bin/$command');
      }
    });

    Future<void> installer(String command) async {
      final stub = File(p.join(bin.path, command));
      await stub.writeAsString(
        r'''
#!/bin/sh
printf '%s\n' "$@" >> "$NAVIS_TEST_INSTALL_ARGS"
exit "${NAVIS_TEST_INSTALL_EXIT:-0}"
'''
            .trimLeft(),
      );
      expect((await Process.run('chmod', ['700', stub.path])).exitCode, 0);
    }

    Future<ProcessResult> run({
      String kind = 'deb',
      String? expectedHash,
      int installerExit = 0,
    }) => Process.run(
      '/bin/sh',
      [
        '-c',
        linuxPackageInstallScript,
        'navis-update',
        artifact.path,
        expectedHash ?? hash,
        kind,
      ],
      environment: {
        'PATH': bin.path,
        'NAVIS_UPDATE_TMP': rootTemp.path,
        'TMPDIR': '/does-not-exist',
        'NAVIS_TEST_INSTALL_ARGS': arguments.path,
        'NAVIS_TEST_INSTALL_EXIT': '$installerExit',
      },
    );

    for (final kind in ['deb', 'rpm']) {
      test(
        '$kind installs a literal path from a fresh copy and cleans up',
        () async {
          await installer(kind == 'deb' ? 'apt-get' : 'dnf');
          final result = await run(kind: kind);
          expect(result.exitCode, 0, reason: '${result.stderr}');
          final args = await arguments.readAsLines();
          expect(args, [
            if (kind == 'deb') ...[
              '-o',
              'DPkg::Lock::Timeout=120',
              'install',
              '-y',
              '--no-install-recommends',
            ] else ...[
              'install',
              '-y',
            ],
            args.last,
          ]);
          expect(args.last, isNot(artifact.path));
          expect(p.isWithin(rootTemp.path, args.last), isTrue);
          expect(p.basename(args.last), 'pkg.$kind');
          expect(Directory(p.dirname(args.last)).existsSync(), isFalse);
          expect(rootTemp.listSync(), isEmpty);
          expect(await artifact.readAsString(), 'verified package');
          expect(File(p.join(workDir.path, 'INJECTED')).existsSync(), isFalse);
        },
      );
    }

    test('wrong hash refuses the installer and cleans up', () async {
      await installer('apt-get');
      expect((await run(expectedHash: '0' * 64)).exitCode, 10);
      expect(arguments.existsSync(), isFalse);
      expect(rootTemp.listSync(), isEmpty);
    });

    test('artifact changed after caller verification is refused', () async {
      await installer('apt-get');
      await artifact.writeAsString('swapped package');
      expect((await run()).exitCode, 10);
      expect(arguments.existsSync(), isFalse);
      expect(rootTemp.listSync(), isEmpty);
    });

    for (final kind in ['deb', 'rpm', 'unsupported']) {
      test('missing or unsupported installer $kind returns 11', () async {
        expect((await run(kind: kind)).exitCode, 11);
        expect(arguments.existsSync(), isFalse);
        expect(rootTemp.listSync(), isEmpty);
      });
    }

    test('installer failure preserves its exit code and cleans up', () async {
      await installer('apt-get');
      expect((await run(installerExit: 23)).exitCode, 23);
      expect(rootTemp.listSync(), isEmpty);
    });
  }, skip: !Platform.isLinux);
}
