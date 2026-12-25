// Release scripts run on the Linux release host and use its GNU tool paths.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const assets = [
    'navis-v1.5.0.apk',
    'navis-v1.5.0-android-arm64-v8a.apk',
    'navis-v1.5.0-android-armeabi-v7a.apk',
    'navis-v1.5.0-android-x86_64.apk',
    'navis-v1.5.0-linux.tar.gz',
    'navis-v1.5.0-linux-amd64.deb',
    'navis-v1.5.0-linux-x86_64.rpm',
    'navis-v1.5.0-windows-installer.exe',
  ];
  // Stable GitHub publication requires the macOS and iOS artifacts.
  const appleAssets = [
    'navis-v1.5.0-macos.zip',
    'navis-v1.5.0-macos.dmg',
    'navis-v1.5.0-ios-sideload.ipa',
  ];
  const stagedAssets = [...assets, ...appleAssets];
  const sourceCommit = '1111111111111111111111111111111111111111';
  const buildArgs = [
    'v1.5.0',
    '--build-only',
    '--skip-checks',
    '--targets=android,linux,windows',
    '--linux-package=all',
    '--windows-package=exe',
    '--windows-ssh=fixture@builder',
    '--forgejo',
  ];
  late Directory fixture;

  Future<void> write(String path, String contents) async {
    final file = File(p.join(fixture.path, path));
    await file.parent.create(recursive: true);
    await file.writeAsString(contents);
  }

  Future<void> executable(String path, String contents) async {
    await write(path, '#!/bin/bash\nset -euo pipefail\n$contents');
    final result = await Process.run('/bin/chmod', [
      '+x',
      p.join(fixture.path, path),
    ]);
    expect(result.exitCode, 0);
  }

  Future<ProcessResult> run(
    List<String> args, {
    Map<String, String> environment = const {},
    String? command,
  }) => Process.run(
    '/bin/bash',
    command == null
        ? [p.join(fixture.path, 'tool', 'release.sh'), ...args]
        : ['-c', command],
    workingDirectory: fixture.path,
    includeParentEnvironment: false,
    environment: {
      'PATH': '${p.join(fixture.path, 'bin')}:/usr/bin:/bin',
      'HOME': fixture.path,
      'FIXTURE': fixture.path,
      'ANDROID_SDK_ROOT': p.join(fixture.path, 'sdk'),
      'NAVIS_LASTFM_API_KEY': 'fixture-key',
      'SOURCE_COMMIT': sourceCommit,
      ...environment,
    },
  );

  Future<List<String>> log() async {
    final file = File(p.join(fixture.path, 'log'));
    return file.existsSync() ? await file.readAsLines() : [];
  }

  // Build outputs on this Linux fixture cannot include the Apple artifacts, so
  // stage them the way a release bundle built on macOS carries them.
  Future<void> stageAppleAssets() async {
    final dist = p.join(fixture.path, 'dist', 'v1.5.0');
    for (final name in appleAssets) {
      await write('dist/v1.5.0/$name', 'fixture Apple asset\n');
    }
    final listed = File(p.join(dist, 'assets.txt'));
    await listed.writeAsString(
      [
        ...await listed.readAsLines(),
        ...appleAssets,
      ].map((name) => '$name\n').join(),
    );
    // Mirrors release_dist_checksums in tool/lib/release_dist.sh.
    final sums = await Process.run('/bin/bash', [
      '-c',
      'sha256sum -- assets.txt release.json release-notes.md ${stagedAssets.join(' ')} > SHA256SUMS',
    ], workingDirectory: dist);
    expect(sums.exitCode, 0, reason: sums.stderr.toString());
  }

  Future<void> build({
    List<String> extra = const [],
    bool apple = true,
    Map<String, String> environment = const {},
  }) async {
    final result = await run([
      ...buildArgs,
      ...extra,
    ], environment: environment);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    if (apple) await stageAppleAssets();
  }

  void expectNoReleaseActions(List<String> calls) {
    expect(calls.where((line) => line.startsWith('r2:')), isEmpty);
    expect(calls.where((line) => line.startsWith('curl:')), isEmpty);
    expect(
      calls.where(
        (line) => RegExp(
          r'^git:(tag|push|fetch|ls-remote|merge|checkout|commit|add)\b',
        ).hasMatch(line),
      ),
      isEmpty,
    );
  }

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('navis-dist-test-');
    // Copy only public scripts. Never copy release.env, keys or real builders.
    for (final script in [
      'tool/release.sh',
      'tool/release_tag_guard.sh',
      'tool/lib/release_dist.sh',
      'tool/lib/r2_tags.sh',
      'tool/lib/github_release.sh',
      'tool/lib/release_notes.sh',
      // Stable GitHub releases attach the per-user installer from the repo.
      'linux/install.sh',
    ]) {
      await write(script, File(script).readAsStringSync());
    }
    final chmod = await Process.run('/bin/chmod', [
      '+x',
      p.join(fixture.path, 'tool', 'release_tag_guard.sh'),
      p.join(fixture.path, 'tool', 'release.sh'),
    ]);
    expect(chmod.exitCode, 0);
    await write('pubspec.yaml', 'version: 1.5.0+10500\n');
    await write(
      'android/key.properties',
      'storeFile=fixture.jks\nstorePassword=fixture\nkeyAlias=fixture\n',
    );
    await executable('bin/git', r'''
echo "git:$*" >> "$FIXTURE/log"
case "$1" in
  status) [[ "${DIRTY:-false}" != true ]] || echo ' M source.dart' ;;
  branch) echo fixture-branch ;;
  rev-parse)
    if [[ "$2" == HEAD ]]; then echo "$SOURCE_COMMIT"
    elif [[ "$2" == *'^{commit}' ]]; then echo "${TAG_COMMIT:-$SOURCE_COMMIT}"
    else [[ "${LOCAL_TAG:-false}" == true ]]; fi ;;
  ls-remote) [[ "${REMOTE_FAIL:-false}" != true ]] ;;
  remote) [[ "${MISSING_GITHUB_REMOTE:-false}" != true ]] || exit 1; echo git@github.com:Porthorion/Navis.git ;;
  push) [[ "$2" != github || "${GITHUB_PUSH_FAIL:-false}" != true ]] ;;
  diff) exit 0 ;;
  *) [[ "${ALLOW_PUBLISH_FLOW:-false}" == true ]] || exit 90 ;;
esac
''');
    await executable('bin/flutter', r'''
echo "flutter:$*" >> "$FIXTURE/log"
[[ "$*" != *'--obfuscate'* && "$*" == *'--split-debug-info='* && "$*" == *'--dart-define=NAVIS_SELF_UPDATE=true'* ]]
# A Last.fm key in the environment is never bundled.
[[ "$*" != *LASTFM* && "$*" != *dart-define-from-file* && "$*" != *fixture-key* ]]
python3 - "$@" <<'PY'
import os, pathlib, sys, zipfile
root = pathlib.Path(os.environ['FIXTURE']) / 'build/app/outputs/flutter-apk'
root.mkdir(parents=True, exist_ok=True)
names = ['app-sideload-release.apk']
if '--split-per-abi' in sys.argv:
    names = [f'app-{abi}-sideload-release.apk' for abi in ['arm64-v8a', 'armeabi-v7a', 'x86_64']]
for name in names:
    with zipfile.ZipFile(root / name, 'w') as apk:
        apk.writestr('libapp.so', 'fixture library\n')
PY
''');
    await executable('bin/dart', 'echo "Fixture release notes"\n');
    await executable('bin/keytool', "echo 'SHA256: AB:CD:EF'\n");
    await executable('sdk/build-tools/fixture/aapt', r'''
echo "metadata:$(basename "$3")" >> "$FIXTURE/log"
echo "package: name='com.navis.app.navis${NAVIS_APP_ID_SUFFIX:-}' versionCode='10500' versionName='1.5.0'"
''');
    await executable('sdk/build-tools/fixture/apksigner', r'''
echo "signing:$(basename "$3")" >> "$FIXTURE/log"
echo 'Signer #1 certificate SHA-256 digest: abcdef'
''');
    await executable('tool/linux/build_in_container.sh', r'''
echo "linux:$*" >> "$FIXTURE/log"
[[ "$*" == *'--package=all'* && "$*" != *'--obfuscate'* && "$*" == *'--split-debug-info='* ]]
prefix=navis
[[ "$*" != *'--asset-prefix=navis-dev'* ]] || prefix=navis-dev
for suffix in linux.tar.gz linux-amd64.deb linux-x86_64.rpm; do
  echo "$suffix fixture" > "$FIXTURE/$prefix-v1.5.0-$suffix"
done
''');
    await executable('tool/remote_build_windows.sh', r'''
echo "windows:$*" >> "$FIXTURE/log"
[[ "$*" == *'--ssh=fixture@builder'* && "$*" == *'--package=exe'* ]]
prefix=navis
[[ "$*" != *'--asset-prefix=navis-dev'* ]] || prefix=navis-dev
echo 'fixture installer' > "$FIXTURE/$prefix-v1.5.0-windows-installer.exe"
''');
    for (final command in ['ssh', 'scp']) {
      await executable('bin/$command', 'exit 90\n');
    }
    await executable('bin/curl', r'''
echo "curl:$*" >> "$FIXTURE/log"
[[ "${ALLOW_PUBLISH_FLOW:-false}" == true ]] || exit 90
if [[ "$*" == *github.com* ]]; then
  [[ "${GITHUB_FETCH_FAIL:-false}" != true ]] || exit 92
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -o) cp "$FIXTURE/github-manifest.json" "$2"; shift ;;
    esac
    shift
  done
  echo 200
else
  echo '{"id":42}'
fi
''');
    await executable('bin/gh', r'''
echo "gh:$*" >> "$FIXTURE/log"
[[ "${ALLOW_PUBLISH_FLOW:-false}" == true ]] || exit 90
if [[ "$1" == auth ]]; then exit 0; fi
if [[ "$*" == *'--json tagName'* ]]; then
  [[ "${GITHUB_EXISTS:-false}" == true ]] || exit 1
  echo '{"tagName":"v1.5.0"}'
elif [[ "$2" == create || "$2" == upload ]]; then
  [[ "${GITHUB_UPLOAD_FAIL:-false}" != true ]] || exit 93
  python3 - "$@" <<'PYGH'
import json, os, pathlib, shutil, sys
root = pathlib.Path(os.environ['FIXTURE'])
if '--notes-file' in sys.argv:
    shutil.copy(sys.argv[sys.argv.index('--notes-file') + 1], root / 'github-notes.md')
assets = [pathlib.Path(arg) for arg in sys.argv if pathlib.Path(arg).is_file() and pathlib.Path(arg).name != 'release-notes.md']
(root / 'github-assets.json').write_text(json.dumps({'assets': [{'name': p.name, 'size': p.stat().st_size} for p in assets]}))
for asset in assets:
    if asset.name == 'manifest.json':
        shutil.copy(asset, root / 'github-manifest.json')
if os.environ.get('GITHUB_MANIFEST_MISMATCH') == 'true':
    (root / 'github-manifest.json').write_text('different bytes')
PYGH
else
  python3 - <<'PYGH'
import json, os, pathlib
data = json.loads((pathlib.Path(os.environ['FIXTURE']) / 'github-assets.json').read_text())
if os.environ.get('GITHUB_BAD_ASSET') == 'missing':
    data['assets'].pop()
elif os.environ.get('GITHUB_BAD_ASSET') == 'name':
    data['assets'][0]['name'] = 'unexpected.apk'
elif os.environ.get('GITHUB_BAD_ASSET') == 'size':
    data['assets'][0]['size'] += 1
print(json.dumps(data))
PYGH
fi
''');
    await executable('tool/r2_publish.sh', r'''
echo "r2:$*" >> "$FIXTURE/log"
[[ "${ALLOW_PUBLISH_FLOW:-false}" == true ]] || exit 90
if [[ "$1" == publish ]]; then
  [[ "${R2_PUBLISH_FAIL:-false}" != true ]] || exit 91
  for arg in "$@"; do
    case "$arg" in
      --notes-file=*) cp "${arg#*=}" "$FIXTURE/published-notes" ;;
      --manifest-out=*)
        jq -cn --arg payload "$(printf '%s' '{"assets":{}}' | base64 -w0)" '{payload:$payload,signature:"fixture"}' > "${arg#*=}"
        cp "${arg#*=}" "$FIXTURE/r2-manifest.json" ;;
      --checksums-out=*) echo 'fixture checksums' > "${arg#*=}" ;;
      "$FIXTURE"/dist/*) sha256sum "$arg" >> "$FIXTURE/published-sums" ;;
    esac
  done
fi
''');
    // A fixture gate fails closed if a test forgets --skip-checks.
    await executable('tool/check.sh', 'exit 90\n');
  });

  tearDown(() => fixture.delete(recursive: true));

  for (final args in [
    ['--channel=dev', '--github'],
    ['--channel=stable', '--prerelease'],
    ['--channel=stable', '--prerelease', '--github'],
  ]) {
    test(
      'rejects unsafe GitHub channel flags $args before side effects',
      () async {
        final result = await run(['v1.5.0', '--targets=linux', ...args]);
        expect(result.exitCode, 1);
        expect('${result.stdout}${result.stderr}', contains('stable'));
        expect(await log(), isEmpty);
      },
    );
  }

  test(
    'stable prerelease requires explicit no-github even from a bundle',
    () async {
      await build(extra: ['--prerelease', '--no-github']);
      await write('log', '');
      final refused = await run([
        'v1.5.0',
        '--publish-from=dist/v1.5.0',
        '--skip-checks',
      ]);
      expect(refused.exitCode, 1);
      expect('${refused.stdout}${refused.stderr}', contains('--no-github'));
      expectNoReleaseActions(await log());
      final allowed = await run(
        [
          'v1.5.0',
          '--publish-from=dist/v1.5.0',
          '--skip-checks',
          '--no-github',
        ],
        environment: {'ALLOW_PUBLISH_FLOW': 'true'},
      );
      expect(allowed.exitCode, 0, reason: '${allowed.stdout}${allowed.stderr}');
      expect(allowed.stderr, contains('GITHUB-SOURCE USERS WILL NOT SEE'));
    },
  );

  test('dev bundle cannot be published to GitHub', () async {
    await build(extra: ['--channel=dev'], apple: false);
    await write('log', '');
    final result = await run(
      ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks', '--github'],
      environment: {'ALLOW_PUBLISH_FLOW': 'true'},
    );
    expect(result.exitCode, 1);
    expect('${result.stdout}${result.stderr}', contains('stable'));
    expectNoReleaseActions(await log());
  });

  test('stable run fails if GitHub verification is skipped after R2', () async {
    await build();
    final script = File(p.join(fixture.path, 'tool', 'release.sh'));
    final contents = await script.readAsString();
    // Simulate an accidental early successful exit, only in the fixture copy.
    expect(contents, contains('R2_PUBLISHED=true\n'));
    await script.writeAsString(
      contents.replaceFirst(
        'R2_PUBLISHED=true\n',
        'R2_PUBLISHED=true\nexit 0\n',
      ),
    );
    final result = await run(
      ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks'],
      environment: {'ALLOW_PUBLISH_FLOW': 'true'},
    );
    expect(result.exitCode, 1);
    expect(result.stderr, contains('R2 succeeded but GitHub is not verified'));
    expect(result.stderr, contains('Resume: '));
    expect(result.stdout, isNot(contains('==> Done!')));
  });

  for (final failure in [
    'GITHUB_PUSH_FAIL',
    'GITHUB_UPLOAD_FAIL',
    'GITHUB_FETCH_FAIL',
    'GITHUB_MANIFEST_MISMATCH',
  ]) {
    test('R2 success then $failure prints a working resume command', () async {
      await build();
      await Directory(p.join(fixture.path, 'dist', 'v1.5.0'))
          .rename(p.join(fixture.path, 'dist', 'v1.5.0 recovery'));
      final result = await run(
        [
          'v1.5.0',
          '--publish-from=dist/v1.5.0 recovery',
          '--skip-checks',
          '--github',
        ],
        environment: {'ALLOW_PUBLISH_FLOW': 'true', failure: 'true'},
      );
      expect(result.exitCode, isNot(0));
      final output = '${result.stdout}${result.stderr}';
      expect(output, contains('R2 succeeded but GitHub is not verified'));
      final resume = RegExp('Resume: (.+)').firstMatch(output)!.group(1)!;
      expect(resume, contains('--publish-from='));
      expect(resume, contains('--allow-existing-version'));
      expect(resume, contains('--github'));
      await write('log', '');
      final retried = await run(
        [],
        command: resume,
        environment: {
          'ALLOW_PUBLISH_FLOW': 'true',
          'LOCAL_TAG': 'true',
          'GITHUB_EXISTS':
              failure == 'GITHUB_PUSH_FAIL' || failure == 'GITHUB_UPLOAD_FAIL'
              ? 'false'
              : 'true',
        },
      );
      expect(retried.exitCode, 0, reason: '${retried.stdout}${retried.stderr}');
      expect(
        retried.stdout,
        contains('GitHub and verified R2 manifest bytes match.'),
      );
      expect(
        await File(p.join(fixture.path, 'github-manifest.json')).readAsBytes(),
        await File(p.join(fixture.path, 'r2-manifest.json')).readAsBytes(),
      );
      expect(
        (await log()).where((line) => line.startsWith('flutter:')),
        isEmpty,
      );
    });
  }

  test(
    'direct release retains a verified bundle for GitHub recovery',
    () async {
      await build();
      final result = await run(
        buildArgs
            .where((arg) => arg != '--build-only' && arg != '--forgejo')
            .followedBy(['--allow-existing-version', '--allow-missing-apple'])
            .toList(),
        environment: {'ALLOW_PUBLISH_FLOW': 'true', 'GITHUB_PUSH_FAIL': 'true'},
      );
      expect(result.exitCode, isNot(0));
      expect('${result.stdout}${result.stderr}', contains('Resume: '));
      expect(
        File(p.join(fixture.path, 'dist/v1.5.0/release.json')).existsSync(),
        isTrue,
      );
      final resume = RegExp('Resume: (.+)')
          .firstMatch('${result.stdout}${result.stderr}')!
          .group(1)!;
      expect(resume, contains('--allow-missing-apple'));
      final retried = await run(
        [],
        command: resume,
        environment: {'ALLOW_PUBLISH_FLOW': 'true', 'LOCAL_TAG': 'true'},
      );
      expect(retried.exitCode, 0, reason: '${retried.stdout}${retried.stderr}');
      expect(
        retried.stdout,
        contains('GitHub and verified R2 manifest bytes match.'),
      );
    },
  );

  test(
    'build-only stages eight assets and never invokes release actions',
    () async {
      final result = await run(buildArgs);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final dist = p.join(fixture.path, 'dist', 'v1.5.0');
      expect(await File(p.join(dist, 'assets.txt')).readAsLines(), assets);
      final verified = await Process.run('/usr/bin/sha256sum', [
        '-c',
        'SHA256SUMS',
      ], workingDirectory: dist);
      expect(verified.exitCode, 0, reason: verified.stderr.toString());
      expect(
        result.stdout,
        contains('--publish-from=dist/v1.5.0 --skip-checks --forgejo'),
      );
      expect(
        await File(p.join(fixture.path, 'pubspec.yaml')).readAsString(),
        'version: 1.5.0+10500\n',
      );
      final calls = await log();
      expectNoReleaseActions(calls);
      for (final name in assets) {
        if (name.endsWith('.apk')) {
          expect(calls, containsAll(['metadata:$name', 'signing:$name']));
        }
      }
      final builds = calls.where((line) => line.startsWith('flutter:'));
      expect(builds, hasLength(2));
      expect(
        builds.where((line) => line.contains('--split-per-abi')),
        hasLength(1),
      );
      // NAVIS_LASTFM_API_KEY is set in the fixture environment; the flutter
      // stub fails the build if any define carries it.
      expect(builds.any((line) => line.contains('LASTFM')), isFalse);
    },
  );

  test(
    'the Cast receiver app id reaches every builder, empty reaches none',
    () async {
      await build(environment: {'NAVIS_CAST_RECEIVER_APP_ID': 'NAVIS1'});
      var calls = await log();
      for (final prefix in ['flutter', 'linux', 'windows']) {
        final lines = calls.where((line) => line.startsWith('$prefix:'));
        expect(lines, isNotEmpty);
        final define = prefix == 'windows'
            ? '--cast-receiver-app-id=NAVIS1'
            : '--dart-define=NAVIS_CAST_RECEIVER_APP_ID=NAVIS1';
        expect(
          lines.every((line) => line.contains(define)),
          isTrue,
          reason: '$prefix: $lines',
        );
      }
      await write('log', '');
      await Directory(p.join(fixture.path, 'dist')).delete(recursive: true);
      await build();
      calls = await log();
      expect(
        calls.any((line) => line.contains('NAVIS_CAST_RECEIVER_APP_ID')),
        isFalse,
      );
      expect(
        calls.singleWhere((line) => line.startsWith('windows:')),
        contains('--cast-receiver-app-id= '),
      );
    },
  );

  for (final script in ['remote_build_linux', 'remote_build_windows']) {
    test('$script rejects an app id that is not shell-safe', () async {
      final result = await Process.run('/bin/bash', [
        'tool/$script.sh',
        '--ssh=fixture@builder',
        '--version=v1.5.0',
        '--cast-receiver-app-id=a;touch x',
      ]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('letters, digits'));
    });
  }

  test(
    'publish-from uses staged bytes and notes without any builder',
    () async {
      await build();
      await write('log', '');
      // Stale root outputs cannot enter the publication asset list.
      for (final name in assets) {
        await write(name, 'different root artifact');
      }
      await File(p.join(fixture.path, 'android', 'key.properties')).delete();
      final result = await run(
        ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks', '--forgejo'],
        environment: {
          'ALLOW_PUBLISH_FLOW': 'true',
          'FORGEJO_URL': 'https://fixture.invalid',
          'FORGEJO_REPO': 'fixture/Navis',
          'FORGEJO_TOKEN': 'fixture-token',
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final calls = await log();
      expect(
        calls.where(
          (line) => RegExp('^(flutter|linux|windows):').hasMatch(line),
        ),
        isEmpty,
      );
      expect(calls, contains('git:tag -a v1.5.0 -m Release v1.5.0 (stable)'));
      expect(calls, contains('git:push origin v1.5.0'));
      final publish = calls.singleWhere(
        (line) => line.startsWith('r2:publish'),
      );
      final uploads = calls.where((line) => line.startsWith('curl:'));
      // One to create the Forgejo release, one per asset and one more; Forgejo
      // never gets the Linux tarball.
      expect(uploads, hasLength(stagedAssets.length + 1));
      final sums = await File(p.join(fixture.path, 'published-sums'))
          .readAsLines();
      expect(sums, hasLength(stagedAssets.length));
      for (final name in stagedAssets) {
        final path = p.join(fixture.path, 'dist', 'v1.5.0', name);
        expect(publish, contains(path));
        expect(
          uploads.any((line) => line.contains('attachment=@$path')),
          !name.endsWith('-linux.tar.gz'),
        );
        expect(File(path).existsSync(), isTrue);
        final checksum = await Process.run('/usr/bin/sha256sum', [path]);
        expect(sums, contains((checksum.stdout as String).trim()));
      }
      expect(
        await File(p.join(fixture.path, 'published-notes')).readAsString(),
        'Fixture release notes\n',
      );
    },
  );

  for (final (args, message) in [
    (['--build-only', '--publish-from=dist/v1.5.0'], 'cannot be combined'),
    (['--publish-from='], 'requires a directory'),
    (['--publish-from=dist/v1.5.0', '--targets=linux'], 'build options'),
    (['--build-only', '--targets=plan9'], 'Unsupported target'),
    (['--build-only', '--channel=invalid'], '--channel must'),
  ]) {
    test('rejects incompatible or invalid flags: $args', () async {
      final result = await run(['v1.5.0', ...args]);
      expect(result.exitCode, 1);
      expect(result.stdout, contains(message));
      expect(await log(), isEmpty);
    });
  }

  test('GitHub publishes exactly staged stable assets', () async {
    await build();
    await write('log', '');
    await write('dist/v1.5.0/unlisted.txt', 'must not upload');
    const repo = 'Porthorion/Navis';
    final result = await run(
      ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks', '--github'],
      environment: {'ALLOW_PUBLISH_FLOW': 'true'},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final calls = await log();
    expect(calls, contains('git:push github main v1.5.0'));
    final upload = calls.singleWhere(
      (line) => line.startsWith('gh:release create'),
    );
    expect(upload, contains('--repo $repo --title Navis v1.5.0'));
    final notes = await File(p.join(fixture.path, 'github-notes.md'))
        .readAsString();
    expect(notes, startsWith('## Download'));
    expect(
      notes,
      contains(
        'https://downloads.porthorion.com/navis/releases/v1.5.0/${assets.first}',
      ),
    );
    expect(
      notes,
      endsWith(
        await File(p.join(fixture.path, 'dist/v1.5.0/release-notes.md'))
            .readAsString(),
      ),
    );
    expect(upload.contains('--prerelease'), isFalse);
    expect(
      calls,
      contains('gh:release view v1.5.0 --repo $repo --json assets'),
    );
    expect(
      calls.indexOf(upload),
      greaterThan(calls.indexWhere((line) => line.startsWith('r2:publish'))),
    );
    final uploaded = jsonDecode(
      await File(p.join(fixture.path, 'github-assets.json')).readAsString(),
    ) as Map<String, dynamic>;
    final uploadedAssets = uploaded['assets'] as List<dynamic>;
    expect(
      uploadedAssets.map(
        (dynamic asset) => (asset as Map<String, dynamic>)['name'],
      ),
      // install.sh is the per-user installer; it is not a signed manifest asset.
      [...stagedAssets, 'SHA256SUMS', 'install.sh', 'manifest.json'],
    );
    for (final dynamic asset in uploadedAssets.take(stagedAssets.length)) {
      final entry = asset as Map<String, dynamic>;
      expect(
        entry['size'],
        await File(p.join(fixture.path, 'dist/v1.5.0', entry['name'] as String))
            .length(),
      );
    }
  });

  test(
    'stable publish-from requires the Apple assets before any release action',
    () async {
      await build(apple: false);
      await write('log', '');
      final refused = await run(
        ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks', '--github'],
        environment: {'ALLOW_PUBLISH_FLOW': 'true'},
      );
      expect(refused.exitCode, 1);
      expect(refused.stderr, contains('requires the Apple assets'));
      expect(refused.stderr, contains('missing: ${appleAssets.join(' ')}'));
      expectNoReleaseActions(await log());
      final allowed = await run(
        [
          'v1.5.0',
          '--publish-from=dist/v1.5.0',
          '--skip-checks',
          '--github',
          '--allow-missing-apple',
        ],
        environment: {'ALLOW_PUBLISH_FLOW': 'true'},
      );
      expect(
        allowed.exitCode,
        0,
        reason: '${allowed.stdout}\n${allowed.stderr}',
      );
    },
  );

  for (final (environment, message) in [
    ({'GITHUB_EXISTS': 'true'}, 'already exists'),
    ({'MISSING_GITHUB_REMOTE': 'true'}, 'github remote is required'),
  ]) {
    test('GitHub preflight refuses $message', () async {
      await build();
      await write('log', '');
      final result = await run(
        ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks', '--github'],
        environment: {'ALLOW_PUBLISH_FLOW': 'true', ...environment},
      );
      expect(result.exitCode, 1);
      expect('${result.stdout}${result.stderr}', contains(message));
      final calls = await log();
      expectNoReleaseActions(calls);
      expect(
        calls.where((line) => line.startsWith('gh:release create')),
        isEmpty,
      );
    });
  }

  for (final badAsset in ['missing', 'name', 'size']) {
    test('GitHub verification rejects asset $badAsset mismatch', () async {
      await build();
      final result = await run(
        ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks', '--github'],
        environment: {
          'ALLOW_PUBLISH_FLOW': 'true',
          'GITHUB_BAD_ASSET': badAsset,
        },
      );
      expect(result.exitCode, 1);
      expect(result.stderr, contains('Error: GitHub asset'));
      expect(
        File(p.join(fixture.path, 'dist/v1.5.0/SHA256SUMS')).existsSync(),
        isTrue,
      );
    });
  }

  test(
    'failed R2 publication never pushes or creates a GitHub release',
    () async {
      await build();
      await write('log', '');
      final result = await run(
        ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks', '--github'],
        environment: {'ALLOW_PUBLISH_FLOW': 'true', 'R2_PUBLISH_FAIL': 'true'},
      );
      expect(result.exitCode, 91);
      final calls = await log();
      expect(
        calls.where((line) => line.startsWith('git:push github')),
        isEmpty,
      );
      expect(
        calls.where((line) => line.startsWith('gh:release create')),
        isEmpty,
      );
    },
  );

  for (final file in [
    assets.first,
    'release.json',
    'assets.txt',
    'release-notes.md',
  ]) {
    test('checksum mismatch in $file blocks release actions', () async {
      await build();
      final target = File(p.join(fixture.path, 'dist', 'v1.5.0', file));
      await target.writeAsBytes([...await target.readAsBytes(), 10]);
      await write('log', '');
      final result = await run([
        'v1.5.0',
        '--publish-from=dist/v1.5.0',
        '--skip-checks',
      ]);
      expect(result.exitCode, 1);
      expect(result.stdout, contains('Error:'));
      expectNoReleaseActions(await log());
    });
  }

  for (final (environment, message) in [
    (
      {'SOURCE_COMMIT': '2222222222222222222222222222222222222222'},
      'HEAD differs',
    ),
    ({'DIRTY': 'true'}, 'Working tree is not clean'),
  ]) {
    test('$message blocks publication', () async {
      await build();
      await write('log', '');
      final result = await run(
        ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks'],
        environment: {'ALLOW_PUBLISH_FLOW': 'true', ...environment},
      );
      expect(result.exitCode, 1);
      expect(result.stdout, contains(message));
      expectNoReleaseActions(await log());
    });
  }

  test('never overwrites an existing staged bundle', () async {
    await build();
    await write('log', '');
    final result = await run(buildArgs);
    expect(result.exitCode, 1);
    expect(result.stdout, contains('already exists'));
    expect((await log()).where((line) => line.startsWith('flutter:')), isEmpty);
    expectNoReleaseActions(await log());
  });

  test(
    'local-only tag guard refuses existing tags without contacting origin',
    () async {
      final result = await run(buildArgs, environment: {'LOCAL_TAG': 'true'});
      expect(result.exitCode, 1);
      expect(result.stderr, contains('already released'));
      expectNoReleaseActions(await log());
    },
  );

  test('build-only requires the committed release version', () async {
    await write('pubspec.yaml', 'version: 1.4.3+10403\n');
    final result = await run(buildArgs);
    expect(result.exitCode, 1);
    expect(result.stdout, contains('commit that version before building'));
    expectNoReleaseActions(await log());
  });

  test('dev bundle retains channel and prerelease metadata', () async {
    await build(extra: ['--channel=dev'], apple: false);
    final metadata = jsonDecode(
      await File(p.join(fixture.path, 'dist', 'v1.5.0', 'release.json'))
          .readAsString(),
    ) as Map<String, dynamic>;
    expect(metadata['channel'], 'dev');
    expect(metadata['prerelease'], true);
    await write('log', '');
    final mismatch = await run([
      'v1.5.0',
      '--publish-from=dist/v1.5.0',
      '--channel=stable',
      '--skip-checks',
    ]);
    expect(mismatch.exitCode, 1);
    expect(mismatch.stdout, contains('--channel differs'));
    expectNoReleaseActions(await log());
    final result = await run(
      ['v1.5.0', '--publish-from=dist/v1.5.0', '--skip-checks'],
      environment: {'ALLOW_PUBLISH_FLOW': 'true'},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    expect(
      (await log()).singleWhere((line) => line.startsWith('r2:publish')),
      contains('--channel=dev'),
    );
  });

  for (final (contents, message) in [
    ('../outside.apk\n', 'Invalid staged asset name'),
    ('${assets.first}\n${assets.first}\n', 'Duplicate staged asset'),
    ('', 'Empty staged asset list'),
  ]) {
    test('$message fails closed', () async {
      await build();
      await write('dist/v1.5.0/assets.txt', contents);
      await write('log', '');
      final result = await run([
        'v1.5.0',
        '--publish-from=dist/v1.5.0',
        '--skip-checks',
      ]);
      expect(result.exitCode, 1);
      expect(result.stdout, contains(message));
      expectNoReleaseActions(await log());
    });
  }

  test(
    'publish-from accepts the staged iOS sideload IPA, and only that name',
    () async {
      await build(apple: false);
      Future<void> stage(String name) async {
        await write('dist/v1.5.0/$name', 'fixture ipa');
        final listed = File(p.join(fixture.path, 'dist/v1.5.0/assets.txt'));
        await listed.writeAsString('${await listed.readAsString()}$name\n');
        final names = (await listed.readAsLines()).join(' ');
        final sums = await run(
          const [],
          command:
              'cd dist/v1.5.0 && sha256sum -- assets.txt release.json '
              'release-notes.md $names > SHA256SUMS',
        );
        expect(sums.exitCode, 0, reason: '${sums.stderr}');
      }

      await stage('navis-v1.5.0-ios.ipa');
      await write('log', '');
      final refused = await run([
        'v1.5.0',
        '--publish-from=dist/v1.5.0',
        '--skip-checks',
      ]);
      expect(refused.exitCode, 1);
      expect(refused.stdout, contains('Invalid staged asset name'));
      expectNoReleaseActions(await log());

      await run(
        const [],
        command:
            'cd dist/v1.5.0 && grep -v -x navis-v1.5.0-ios.ipa assets.txt > a.tmp && '
            'mv a.tmp assets.txt && rm navis-v1.5.0-ios.ipa',
      );
      await stage('navis-v1.5.0-ios-sideload.ipa');
      await write('log', '');
      final accepted = await run(
        [
          'v1.5.0',
          '--publish-from=dist/v1.5.0',
          '--skip-checks',
          '--no-github',
        ],
        environment: {'ALLOW_PUBLISH_FLOW': 'true'},
      );
      expect(
        accepted.exitCode,
        0,
        reason: '${accepted.stdout}\n${accepted.stderr}',
      );
      expect(
        (await log()).singleWhere((line) => line.startsWith('r2:publish')),
        contains('navis-v1.5.0-ios-sideload.ipa'),
      );
    },
  );

  test('missing asset fails before release actions', () async {
    await build();
    await File(p.join(fixture.path, 'dist', 'v1.5.0', assets.first)).delete();
    await write('log', '');
    final result = await run([
      'v1.5.0',
      '--publish-from=dist/v1.5.0',
      '--skip-checks',
    ]);
    expect(result.exitCode, 1);
    expect(result.stdout, contains('Missing, empty or symlinked staged asset'));
    expectNoReleaseActions(await log());
  });

  test('symlinked asset fails before release actions', () async {
    await build();
    final path = p.join(fixture.path, 'dist', 'v1.5.0', assets.first);
    await File(path).delete();
    await Link(path).create(p.join(fixture.path, assets.first));
    await write('log', '');
    final result = await run([
      'v1.5.0',
      '--publish-from=dist/v1.5.0',
      '--skip-checks',
    ]);
    expect(result.exitCode, 1);
    expect(result.stdout, contains('symlinked staged asset'));
    expectNoReleaseActions(await log());
  });

  test('retry rejects a tag pointing at different source', () async {
    await build();
    await write('log', '');
    final result = await run(
      [
        'v1.5.0',
        '--publish-from=dist/v1.5.0',
        '--skip-checks',
        '--allow-existing-version',
      ],
      environment: {
        'LOCAL_TAG': 'true',
        'ALLOW_PUBLISH_FLOW': 'true',
        'TAG_COMMIT': '2222222222222222222222222222222222222222',
      },
    );
    expect(result.exitCode, 1);
    expect(result.stdout, contains('Existing tag v1.5.0 differs'));
    final calls = await log();
    expect(calls.where((line) => line.startsWith('r2:')), isEmpty);
    expect(calls.where((line) => line.startsWith('git:push')), isEmpty);
  });

  test('retry reuses the correct source tag and preserves dist', () async {
    await build();
    await write('log', '');
    final result = await run(
      [
        'v1.5.0',
        '--publish-from=dist/v1.5.0',
        '--skip-checks',
        '--allow-existing-version',
      ],
      environment: {'LOCAL_TAG': 'true', 'ALLOW_PUBLISH_FLOW': 'true'},
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final calls = await log();
    expect(calls.where((line) => line.startsWith('git:tag ')), isEmpty);
    expect(calls, contains('git:push origin v1.5.0'));
    expect(
      File(p.join(fixture.path, 'dist', 'v1.5.0', assets.first)).existsSync(),
      isTrue,
    );
  });
}
