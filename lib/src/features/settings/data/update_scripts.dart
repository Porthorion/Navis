import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:navis/src/utils/app_logger.dart';

/// Generates lightweight platform-specific updater scripts that are written
/// inside a private update work directory, launched detached, and self-delete
/// after finishing.
///
/// All path arguments are shell-escaped to prevent command injection.
class UpdateScripts {
  /// Creates a Windows batch script that:
  /// 1. Waits 2 s for the app to exit
  /// 2. Renames the old install dir to `.backup`
  /// 3. Copies staging into place, restoring `.backup` if copying fails
  /// 4. Relaunches the app
  /// 5. Removes `.backup`, staging dir, and the script itself
  ///
  /// Returns the absolute path to the written `.bat` file.
  static Future<String> writeWindowsPortableScript({
    required String workDir,
    required String targetDir,
    required String stagingDir,
    required String appExeName,
  }) async {
    final scriptPath = p.join(workDir, 'navis_update.bat');

    final backupDir = '$targetDir.backup';
    final tdEsc = _winEsc(targetDir);
    final sdEsc = _winEsc(stagingDir);
    final bdEsc = _winEsc(backupDir);
    final relaunchEsc = _winEsc(p.join(targetDir, appExeName));
    final backupNameEsc = _winEsc(p.basename(backupDir));
    final targetNameEsc = _winEsc(p.basename(targetDir));

    // robocopy exit codes 0–7 indicate various degrees of success; 8+ are
    // errors. Keep the backup until copying succeeds, and never relaunch a
    // partially copied installation.
    final script =
        '''
@echo off
timeout /t 2 /nobreak >nul
if exist $bdEsc rd /s /q $bdEsc
ren $tdEsc $backupNameEsc
if errorlevel 1 (
  rd /s /q $sdEsc 2>nul
  del "%~f0"
  exit /b 1
)
robocopy $sdEsc $tdEsc /E /NFL /NDL /NJH /NJS >nul
if errorlevel 8 (
  rd /s /q $tdEsc 2>nul
  ren $bdEsc $targetNameEsc
  rd /s /q $sdEsc 2>nul
  del "%~f0"
  exit /b 1
)
rd /s /q $sdEsc 2>nul
start "" $relaunchEsc
rd /s /q $bdEsc 2>nul
del "%~f0"
''';

    await File(scriptPath).writeAsString(script);
    return scriptPath;
  }

  /// Creates the updater shell script and returns its absolute path.
  ///
  /// On Linux [targetPath] is a folder that can hold the listener's own files,
  /// the library included, so only Navis's own entries in it are replaced; see
  /// [_linuxScript]. On macOS it is the `.app`, which is swapped as a whole:
  /// 1. Waits 2 s for the app to exit
  /// 2. Renames the old bundle to `.backup`
  /// 3. Moves the new one into place
  /// 4. Relaunches the app with `open`
  /// 5. Removes `.backup`, staging dir, and the script itself
  static Future<String> writeUnixScript({
    required String workDir,
    required String targetPath,
    required String stagingPath,
    required bool isMacos,
    required String relaunchCommand,
  }) async {
    final scriptPath = p.join(workDir, 'navis_update.sh');

    final backupPath = '$targetPath.backup';
    final tEsc = _shEsc(targetPath);
    final sEsc = _shEsc(stagingPath);
    final bEsc = _shEsc(backupPath);
    final rEsc = _shEsc(relaunchCommand);

    // The script backs up the current installation before touching anything.
    // If moving the new version into place fails, it rolls back automatically
    // so the app remains functional.
    final script = !isMacos
        ? _linuxScript(target: tEsc, staging: sEsc, relaunch: rEsc)
        : '''
#!/usr/bin/env bash
sleep 2
# Remove stale backup from a previous aborted update.
rm -rf $bEsc 2>/dev/null || true
# Rename (back up) the current installation.
if ! mv $tEsc $bEsc; then
  echo "navis-updater: backup failed, aborting" >&2
  exit 1
fi
# Move new version into place; restore backup on failure.
if ! mv $sEsc $tEsc; then
  echo "navis-updater: install failed, restoring backup" >&2
  mv $bEsc $tEsc || true
  rm -rf $sEsc || true
  exit 1
fi
# Launch the updated app.
open $rEsc
# Cleanup.
rm -rf $bEsc 2>/dev/null || true
rm -- "\$0" 2>/dev/null || true
''';

    final file = File(scriptPath);
    // The enclosing work directory is already private (0700 on POSIX),
    // protecting the script while it is written and before chmod.
    await file.writeAsString(script);
    // Make executable. We still invoke the script as `bash scriptPath` so
    // this is defensive; log a warning if it somehow fails.
    final chmodResult = await Process.run('chmod', ['700', scriptPath]);
    if (chmodResult.exitCode != 0) {
      AppLogger.warning(
        'chmod 700 on updater script failed (exit ${chmodResult.exitCode}); '
        'continuing since script is invoked via bash.',
      );
    }
    return scriptPath;
  }

  /// The Linux updater. The app folder is not disposable: a tarball may have been
  /// unpacked into a shared folder, and without `~/.local/share/<app id>` Navis
  /// keeps its database and downloads in the app folder of `linux/install.sh`.
  ///
  /// 1. Stages the new `navis`, `lib` and `data` in `<target>/.navis-update/new`,
  ///    inside the target so that every later step is a rename on one filesystem
  ///    and the parent folder need not be writable
  /// 2. Adds the listener's own files in the old `lib` and `data` as hard links;
  ///    a file is Navis's when the old bundle's `data/.navis-files` lists it
  /// 3. Moves each old entry to `.navis-update/old` and the new one into place;
  ///    renaming `old` to `done` commits
  /// 4. Relaunches and removes the work folder
  ///
  /// Any failure or signal before the commit puts the old entries back and
  /// reopens the old app. `linux/install.sh` uses the same work folder and can
  /// undo a swap that was killed half-way.
  static String _linuxScript({
    required String target,
    required String staging,
    required String relaunch,
  }) =>
      '''
#!/usr/bin/env bash
T=$target
S=$staging
R=$relaunch
'''
      r'''
W="$T/.navis-update"
here() { [ -e "$1" ] || [ -L "$1" ]; }
sorted() { LC_ALL=C sort -z -- "$1"; }
# cd to the app folder first so the app runs with the correct working
# directory, then detach it fully from this script's session.
relaunch() { (cd -- "$(dirname -- "$R")" && nohup "$R" </dev/null >/dev/null 2>&1 &); }
finish() {
  rm -rf -- "$S"
  rm -- "$0" 2>/dev/null
  exit "$1"
}
drop_work() {
  # Folders only: files of the user in there are hard links to the ones in place.
  find "$W" -type d ! -perm -u+w -exec chmod u+w {} + 2>/dev/null
  rm -rf --one-file-system -- "$W"
}
# Put the old entries back; does nothing unless a swap was under way.
undo() {
  local e
  here "$W/old" || return 0
  for e in navis data lib; do
    if here "$T/$e" && ! here "$W/new/$e"; then mv -T -- "$T/$e" "$W/new/$e" || return 1; fi
    if here "$W/old/$e"; then mv -T -- "$W/old/$e" "$T/$e" || return 1; fi
  done
  rmdir -- "$W/old"
}
fail() {
  trap '' HUP INT TERM
  echo "navis-updater: $1; keeping the installed version" >&2
  # If undoing fails, the work folder holds the only copy of the old files.
  if undo; then drop_work; fi
  relaunch
  finish 1
}
sleep 2
if here "$W"; then
  owner="$(cat "$W/pid" 2>/dev/null)"
  if [ -n "$owner" ] && [ -d "/proc/$owner" ] && [ -z "$(find "$W" -maxdepth 0 -mmin +60)" ]; then
    echo "navis-updater: another update is running" >&2
    relaunch
    finish 1
  fi
  undo && drop_work || fail "could not clear an interrupted update"
fi
trap 'fail interrupted' HUP INT TERM
[ -f "$S/navis" ] && [ -x "$S/navis" ] && [ -d "$S/lib" ] && [ -d "$S/data" ] || fail "incomplete download"
mkdir -- "$W" "$W/new" && echo "$$" > "$W/pid" || fail "cannot write to the app folder"
[ -s "$S/data/.navis-files" ] || (cd -- "$S" && find navis lib data ! -type d -print0 > data/.navis-files) || fail "cannot list the new files"
if [ -s "$T/data/.navis-files" ]; then
  while IFS= read -r -d '' f; do
    if here "$T/$f"; then fail "$f is not part of Navis but is in the way"; fi
  done < <(LC_ALL=C comm -z -13 <(sorted "$T/data/.navis-files") <(sorted "$S/data/.navis-files"))
fi
cp -a -- "$S/navis" "$W/new/navis" || fail "cannot stage navis"
for e in lib data; do
  [ -d "$T/$e" ] && [ ! -L "$T/$e" ] || fail "$e is not a plain folder"
  if ! cp -al -- "$T/$e" "$W/new/$e" 2>/dev/null; then
    rm -rf -- "$W/new/$e"
    cp -a -- "$T/$e" "$W/new/$e" || fail "cannot stage $e"
  fi
  # Unlinks first, so the old file behind a hard link is never written to.
  cp -a --remove-destination -- "$S/$e/." "$W/new/$e/" || fail "cannot stage $e"
done
if [ -s "$T/data/.navis-files" ]; then
  # Drop what only the old bundle shipped.
  LC_ALL=C comm -z -23 <(sorted "$T/data/.navis-files") <(sorted "$S/data/.navis-files") |
    LC_ALL=C grep -azE '^(lib|data)/' | LC_ALL=C grep -azvE '(^|/)\.\.(/|$)' |
    (cd -- "$W/new" && xargs -0 -r rm -f --)
fi
# A power cut after the swap must not find empty files.
sync -f "$W" 2>/dev/null
mkdir -- "$W/old" || fail "cannot start the swap"
for e in lib data navis; do
  mv -T -- "$T/$e" "$W/old/$e" && mv -T -- "$W/new/$e" "$T/$e" || fail "cannot replace $e"
done
mv -T -- "$W/old" "$W/done" || fail "cannot commit"
trap '' HUP INT TERM
relaunch
drop_work
finish 0
''';

  /// Creates the macOS updater script. Unlike [writeUnixScript] it never leaves
  /// the user without a working app:
  /// 1. Waits (up to [exitWaitSeconds]) for process [pid] to exit; on timeout
  ///    it reopens the untouched app
  /// 2. Moves the app to `.backup`, then the staged app into place
  /// 3. Writes `pending` to [handshakePath], opens the app, and waits up to
  ///    [launchTimeoutSeconds] for the new app to rewrite it as `started`
  ///    once it has rendered its first frame (see `MacosUpdate`)
  /// 4. Marker seen: deletes the backup. Marker missing and a process still
  ///    runs from the new bundle: the new app is alive, so nothing is touched
  ///    and the backup is left for the next launch to clean up. Otherwise (or
  ///    if `open` or any move fails): moves the new app aside, restores the
  ///    backup and opens it
  ///
  /// Every step is appended to [logPath]. Returns the path to the `.sh` file.
  static Future<String> writeMacosScript({
    required String workDir,
    required String targetPath,
    required String stagingPath,
    required int pid,
    required String handshakePath,
    required String logPath,
    int exitWaitSeconds = 20,
    int launchTimeoutSeconds = 30,
  }) async {
    final scriptPath = p.join(workDir, 'navis_update.sh');
    final t = _shEsc(targetPath);
    final s = _shEsc(stagingPath);
    final b = _shEsc('$targetPath.backup');
    final f = _shEsc('$targetPath.failed');
    final h = _shEsc(handshakePath);
    final l = _shEsc(logPath);

    final script =
        '''
#!/usr/bin/env bash
LOG=$l
mkdir -p -- "\$(dirname -- "\$LOG")" 2>/dev/null
# Keep the log small: drop all but the tail once it passes ~100 KB.
if [ -f "\$LOG" ] && [ "\$(wc -c < "\$LOG")" -gt 100000 ]; then
  tail -n 200 "\$LOG" > "\$LOG.tmp" 2>/dev/null && mv -f "\$LOG.tmp" "\$LOG"
fi
log() { printf '%s %s\\n' "\$(date '+%Y-%m-%dT%H:%M:%S')" "\$*" >> "\$LOG" 2>/dev/null || true; }
finish() { rm -- "\$0" 2>/dev/null; exit "\$1"; }
# True while any process runs from the (new) bundle's executable directory.
running() {
  /bin/ps -axo comm= 2>/dev/null | P=$t/Contents/MacOS/ awk 'index(\$0, ENVIRON["P"]) == 1 { f = 1 } END { exit !f }'
}
# Put the old app back (whatever state the moves reached) and open it. The
# handshake says rollback first so a late-starting new app cannot confirm.
restore() {
  printf rollback > $h 2>/dev/null
  if [ -e $b ]; then
    rm -rf -- $f
    if [ -e $t ]; then
      if [ -e $f ] || ! mv $t $f; then rm -rf -- $t; fi
    fi
    # The handshake stays "rollback" while the backup is the only good copy,
    # so the app's startup cleanup keeps it.
    if [ -e $t ]; then
      log "could not clear the new app; backup kept"
    elif mv $b $t; then
      log "restored previous app"
      rm -rf -- $f
      rm -f -- $h
    else
      log "restore FAILED; backup and failed app kept"
    fi
  else
    rm -f -- $h
  fi
  open $t || log "open of restored app failed"
}
log "update started; waiting for pid $pid"
i=0
while kill -0 $pid 2>/dev/null; do
  if [ \$i -ge ${exitWaitSeconds * 5} ]; then
    log "old app still running after ${exitWaitSeconds}s; aborting without changes"
    open $t || log "open failed"
    finish 1
  fi
  sleep 0.2; i=\$((i + 1))
done
rm -rf -- $b
if [ -e $b ]; then
  log "could not clear the previous backup; keeping the old app"
  open $t || log "open failed"
  finish 1
fi
if ! mv $t $b; then
  log "could not move the old app aside; keeping it"
  open $t || log "open failed"
  finish 1
fi
if ! mv $s $t; then
  log "could not move the new app into place"
  restore
  finish 1
fi
mkdir -p -- "\$(dirname -- $h)" 2>/dev/null
if ! printf pending > $h; then
  log "could not write the launch handshake"
  restore
  finish 1
fi
if open $t; then
  log "opened new app; waiting for its launch marker"
else
  log "open of new app failed"
fi
i=0
while [ \$i -lt ${launchTimeoutSeconds * 5} ]; do
  if [ "\$(cat -- $h 2>/dev/null)" = started ]; then
    rm -f -- $h
    rm -rf -- $b
    log "new app started; update complete"
    finish 0
  fi
  sleep 0.2; i=\$((i + 1))
done
if running; then
  log "no launch marker after ${launchTimeoutSeconds}s but the new app is running; leaving it and the backup in place"
  finish 0
fi
log "new app did not start within ${launchTimeoutSeconds}s; rolling back"
restore
finish 1
''';

    await File(scriptPath).writeAsString(script);
    final chmodResult = await Process.run('chmod', ['700', scriptPath]);
    if (chmodResult.exitCode != 0) {
      AppLogger.warning(
        'chmod 700 on updater script failed (exit ${chmodResult.exitCode}); '
        'continuing since script is invoked via bash.',
      );
    }
    return scriptPath;
  }

  // ---------------------------------------------------------------------------
  // Escaping helpers
  // ---------------------------------------------------------------------------

  /// Wraps a Windows path in double-quotes; internal double-quotes are escaped
  /// with a caret (^); percent signs are doubled to suppress batch expansion.
  static String _winEsc(String path) {
    return '"${path.replaceAll('%', '%%').replaceAll('"', '^"')}"';
  }

  /// Wraps a Unix path in single quotes; internal single quotes are closed,
  /// escaped with a backslash, and reopened.
  static String _shEsc(String path) {
    return "'${path.replaceAll("'", r"'\''")}'";
  }
}

/// Copies and verifies a package under elevation before invoking its installer.
/// Arguments are the source path, expected SHA-256, and package kind (deb/rpm).
const String linuxPackageInstallScript = r'''
set -eu
d=$(mktemp -d "${NAVIS_UPDATE_TMP:-/var/tmp}/navis-update.XXXXXX")
trap 'rm -rf -- "$d"' EXIT
cp -- "$1" "$d/pkg"
chmod 0644 "$d/pkg"
actual=$(sha256sum < "$d/pkg")
[ "${actual%% *}" = "$2" ] || exit 10
case "$3" in
  deb)
    command -v apt-get >/dev/null 2>&1 || exit 11
    mv -- "$d/pkg" "$d/pkg.deb"
    apt-get -o DPkg::Lock::Timeout=120 install -y --no-install-recommends "$d/pkg.deb"
    ;;
  rpm)
    command -v dnf >/dev/null 2>&1 || exit 11
    mv -- "$d/pkg" "$d/pkg.rpm"
    dnf install -y "$d/pkg.rpm"
    ;;
  *) exit 11 ;;
esac
''';
