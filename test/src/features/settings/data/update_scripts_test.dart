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

    Future<void> bundle(String dir, String version, List<String> files) async {
      for (final file in ['lib/libapp.so', 'data/icudtl.dat', ...files]) {
        await write(p.join(dir, file), version);
      }
      final exe = p.join(dir, 'navis');
      await write(exe, '#!/bin/sh\necho $version >> "${launches.path}"\n');
      await Process.run('chmod', ['755', exe]);
    }

    Future<void> list(String dir, List<String> files) => write(
      p.join(dir, 'data/.navis-files'),
      ['navis', ...files].map((file) => '$file\u0000').join(),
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
      for (var i = 0; i < 100 && !launches.existsSync(); i++) {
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

    // Renames 1-6 swap the three entries, 7 commits.
    for (var step = 1; step <= 7; step++) {
      for (final (label, action) in [
        ('failing', 'exit 1'),
        ('interrupted', r'kill -TERM $PPID'),
      ]) {
        test('rename $step $label puts the old app back', () async {
          await addUserFiles();
          final count = p.join(workDir.path, 'count');
          await stub(
            'mv',
            'n=\$((\$(cat "$count" 2>/dev/null || echo 0) + 1)); '
                'echo \$n > "$count"\n[ \$n != $step ] || $action',
          );
          if (step == 7 && label == 'interrupted') {
            // The commit itself succeeded, so the new app stays.
            final result = await update();
            expect(tree()['lib/libapp.so'], 'new', reason: '$result');
            expectFiles(const {'navis.sqlite.sqlite': 'library'});
            expect(launches.readAsLinesSync(), ['new']);
            return;
          }
          await expectUntouched(tree());
        });
      }
    }

    test("refuses to overwrite the user's file with a new asset", () async {
      await list(target.path, ['lib/libapp.so', 'data/icudtl.dat']);
      await write(at('data/flutter_assets/added'), 'mine');
      await expectUntouched(tree());
    });

    test('an emptied file list does not block updates', () async {
      final mine = await addUserFiles();
      await list(target.path, []);
      await File(at('data/.navis-files')).writeAsString('');
      expect((await update()).exitCode, 0);
      expectFiles(mine);
      expect(tree()['lib/libapp.so'], 'new');
    });

    test('refuses a linked lib folder', () async {
      final elsewhere = p.join(workDir.path, 'elsewhere');
      await Directory(at('lib')).rename(elsewhere);
      await Link(at('lib')).create(elsewhere);
      await expectUntouched(tree());
      expect(File(p.join(elsewhere, 'libapp.so')).readAsStringSync(), 'old');
    });

    test('finishes undoing a killed update before the next one', () async {
      final mine = await addUserFiles();
      // Killed after lib was swapped and data was moved out.
      for (final (from, to) in [
        ('lib', '.navis-update/old/lib'),
        ('data', '.navis-update/old/data'),
      ]) {
        await Directory(p.dirname(at(to))).create(recursive: true);
        await Directory(at(from)).rename(at(to));
      }
      await write(at('lib/libapp.so'), 'half');
      await write(at('.navis-update/new/data/icudtl.dat'), 'half');
      await write(at('.navis-update/new/navis'), 'half');
      expect((await update()).exitCode, 0);
      expectFiles(mine);
      expect(tree()['lib/libapp.so'], 'new');
      expect(Directory(at('.navis-update')).existsSync(), isFalse);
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
