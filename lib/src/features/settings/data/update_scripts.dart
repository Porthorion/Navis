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
  /// So it replaces the program file by file, by name, with the swap it shares
  /// with `linux/install.sh`: stage the new version and a copy of what it
  /// replaces in `<target>/.navis-update`, rename the new files into place, drop
  /// what only the old version had, relaunch. Any failure or signal puts the old
  /// files back and reopens the old app; a killed swap is undone by the next run.
  static String _linuxScript({
    required String target,
    required String staging,
    required String relaunch,
  }) =>
      '''
#!/usr/bin/env bash
APP=$target
S=$staging
R=$relaunch
'''
      r'''
WORK="${APP}/.navis-update"
# >>> swap: the same text in linux/install.sh and update_scripts.dart (a test compares them).
# Works on ${APP} and ${WORK}=${APP}/.navis-update, and says in PROBLEM why it returned 1.
# Only files of the program are moved or removed, one by one and by name; whatever else
# is in the app folder, lib and data included, is never touched. In ${WORK}:
#   pid   the updater at work          new  the new version (new.list: its files)
#   had   names of the files it replaces or drops, and old: a copy of them
# While files are being replaced, the file list in the app folder is a marker. The real
# list goes in last and so commits, and a tarball unpacked over a killed swap ends it too.
# Navis reads its version from STAMP: it goes in after everything else and comes back first,
# so that a half-updated app still reports the old version and is offered the update again.
LIST=data/.navis-files MARK=.navis-update/swap STAMP=data/flutter_assets/version.json PROBLEM='' OURS=0
here() { [[ -e $1 || -L $1 ]]; }
names() { # the files a NUL-separated list names, limited to where a bundle has files
  { LC_ALL=C grep -azE '^(navis$|lib/|data/)' "$1" 2>/dev/null | LC_ALL=C grep -azvE '(^|/)\.\.(/|$)' || true; } | LC_ALL=C sort -zu
}
# Bundles up to 1.5.5 carry no list of their files; these are the ones of 1.5.0 to 1.5.5.
# navis goes last: while it is there, a killed uninstall still looks like a Navis install.
unlisted_files() {
  local f a=data/flutter_assets
  for f in lib/{libapp,libflutter_linux_gtk,libsqlite3}.so lib/libmpv.so.2 \
    lib/lib{flutter_secure_storage_linux,media_kit_libs_linux,screen_retriever_linux,url_launcher_linux,window_manager}_plugin.so \
    data/icudtl.dat data/com.navis.app.navis.desktop data/icons/hicolor/{16x16,24x24,32x32,48x48,64x64,128x128,256x256,512x512}/apps/navis.png \
    data/licenses/{GPL-3.0,LGPL-2.1,libmpv-ffmpeg-NOTICE}.txt \
    ${a}/{AssetManifest.bin,FontManifest.json,NativeAssetsManifest.json,NOTICES.Z,LICENSE,version.json} \
    ${a}/assets/autoeq/{index.json,LICENSE} ${a}/assets/changelog/{chromatic.svg,navi.svg,README.md} \
    ${a}/assets/fonts/{InterVariable.ttf,OFL.txt} ${a}/fonts/MaterialIcons-Regular.otf \
    ${a}/assets/licenses/{color-names-MIT,LGPL-2.1,libmpv-ffmpeg-NOTICE,libmpv-macos-NOTICE,mimalloc-MIT,windows-smtc-crates}.txt \
    ${a}/lib/src/icon/{Navis_App_Icon.png,Navis_Logo.svg} ${a}/shaders/{ink_sparkle,stretch_effect}.frag \
    ${a}/packages/cupertino_icons/assets/CupertinoIcons.ttf ${a}/packages/material_ui/shaders/ink_sparkle.frag \
    ${a}/packages/flutter_local_notifications_web/web/notifications_service_worker.js \
    ${a}/packages/media_kit/assets/web/hls1.4.10.js navis; do printf '%s\0' "${f}"; done
}
marked() { grep -qazxF -- "${MARK}" "${APP}/${LIST}" 2>/dev/null; }
# The marker is there and belongs to the swap prepared in ${WORK}.
swapping() { marked && here "${WORK}/ready" && ! here "${WORK}/marker"; }
direct() { # no folder on the way to that file is a link, which would lead out of the app folder
  local d="$1"
  while [[ ${d} == */* ]]; do d="${d%/*}"; [[ ! -L ${APP}/${d} ]] || return 1; done
}
remove_files() { # the files named on stdin, then the folders that leaves empty
  local f dirs=()
  while IFS= read -r -d '' f; do
    if ! direct "${f}" || [[ -d ${APP}/${f} && ! -L ${APP}/${f} ]]; then continue; fi
    rm -f -- "${APP}/${f}" || return 1
    [[ ${f} != */* ]] || dirs+=("${f%/*}")
  done
  if [[ ${#dirs[@]} -gt 0 ]]; then (cd -- "${APP}" && rmdir -p --ignore-fail-on-non-empty -- "${dirs[@]}") 2>/dev/null || true; fi
}
place() { # rename every file below that folder to its place, except LIST and STAMP; can be repeated
  local d f files
  [[ -d $1 ]] || return 1
  while IFS= read -r -d '' d; do
    [[ ! -L ${APP}/${d} ]] && mkdir -p -- "${APP}/${d}" || return 1
    files=()
    for f in "$1/${d}"/* "$1/${d}"/.[!.]*; do
      if here "${f}" && [[ ( ! -d ${f} || -L ${f} ) && ${f} != "$1/${LIST}" && ${f} != "$1/${STAMP}" ]]; then files+=("${f}"); fi
    done
    [[ ${#files[@]} -eq 0 ]] || mv -f -t "${APP}/${d}" -- "${files[@]}" || return 1
  done < <(cd -- "$1" && find data lib -type d -print0 2>/dev/null)
  ! here "$1/navis" || mv -f -t "${APP}" -- "$1/navis"
}
stamp() { # rename STAMP below that folder to its place, if it is there
  ! here "$1/${STAMP}" || { direct "${STAMP}" && mkdir -p -- "${APP}/${STAMP%/*}" && mv -fT -- "$1/${STAMP}" "${APP}/${STAMP}"; }
}
undo() { # put the old version back; can be repeated until it worked
  local f
  marked || mv -fT -- "${WORK}/marker.undo" "${APP}/${LIST}" || return 1
  stamp "${WORK}/old" && place "${WORK}/old" || return 1
  # Of the files only the new version has, those that were already in place.
  remove_files < <(while IFS= read -r -d '' f; do
    [[ ${f} == "${LIST}" ]] || here "${WORK}/new/${f}" || printf '%s\0' "${f}"
  done < <(LC_ALL=C comm -z -13 "${WORK}/had" "${WORK}/new.list")) || return 1
  if here "${WORK}/old/${LIST}"; then mv -fT -- "${WORK}/old/${LIST}" "${APP}/${LIST}"; else rm -f -- "${APP}/${LIST}"; fi || return 1
  # Folders made for the new version; any that hold something stay.
  (cd -- "${WORK}/new" && find data lib -depth -type d -print0) | (cd -- "${APP}" && xargs -0 -r rmdir --) 2>/dev/null || true
}
drop_work() { rm -rf -- "${WORK}"; }
claim() { # take the work folder, first undoing a swap that was killed half-way
  local pid=''
  if here "${WORK}"; then
    pid="$(cat "${WORK}/pid" 2>/dev/null || true)"
    if [[ -n ${pid} && -d /proc/${pid} && -z $(find "${WORK}" -maxdepth 0 -mmin +60) ]]; then PROBLEM='another Navis update is running; try again when it is done'; return 1; fi
    PROBLEM="could not undo an interrupted update; the previous version's files are in ${WORK}/old"
    ! swapping || undo || return 1
    PROBLEM="could not remove ${WORK}"
    drop_work || return 1
  fi
  PROBLEM="cannot write to ${APP}"
  mkdir -- "${WORK}" || return 1
  OURS=1
  echo "$$" > "${WORK}/pid"
}
stage() { # with the new version in ${WORK}/new: refuse, or prepare all that swap and undo need
  local f d new="${WORK}/new"
  PROBLEM='the new version is incomplete'
  [[ -f ${new}/navis && -x ${new}/navis && ! -L ${new}/navis && -f ${new}/lib/libapp.so && -d ${new}/data ]] || return 1
  PROBLEM="could not prepare the new version in ${WORK} (is the disk full?)"
  (cd -- "${new}" && find navis lib data ! -type d -print0 > "${LIST}") || return 1
  names "${new}/${LIST}" > "${WORK}/new.list" && names "${APP}/${LIST}" > "${WORK}/old.list" || return 1
  # Killed updaters and uninstallers of 1.5.5 and older can leave a program without navis.
  if ! here "${APP}/${LIST}" && { here "${APP}/navis" || here "${APP}/lib/libapp.so" || here "${APP}/data/flutter_assets"; }; then
    unlisted_files | LC_ALL=C sort -zu > "${WORK}/old.list" || return 1
  fi
  LC_ALL=C sort -zu -- "${WORK}/old.list" "${WORK}/new.list" > "${WORK}/both.list" || return 1
  while IFS= read -r -d '' f; do
    d="${f}"
    while [[ ${d} == */* ]]; do
      d="${d%/*}"
      if here "${APP}/${d}" && [[ ! -d ${APP}/${d} || -L ${APP}/${d} || ! -w ${APP}/${d} ]]; then PROBLEM="${APP}/${d} is a link, a file or read-only"; return 1; fi
    done
    if [[ -L ${APP}/${f} || ( -e ${APP}/${f} && ! -d ${APP}/${f} ) ]]; then printf '%s\0' "${f}" || return 1; fi
  done < "${WORK}/both.list" > "${WORK}/had"
  mkdir -- "${WORK}/old" && (cd -- "${APP}" && xargs -0 -r cp -a --parents -t "${WORK}/old" -- < "${WORK}/had") || return 1
  { cat -- "${WORK}/both.list" && printf '%s\0' "${MARK}"; } > "${WORK}/marker" && cp -- "${WORK}/marker" "${WORK}/marker.undo" || return 1
  # A power cut during the swap must not find empty files.
  sync -f "${WORK}" 2>/dev/null || sync
  # A name that only the new version uses, and that is taken, is a file of the user. With an
  # emptied list that cannot be told; then names both have count as Navis's, or no update would work again.
  if [[ -s ${WORK}/old.list ]] || ! here "${APP}/navis"; then
    while IFS= read -r -d '' f; do
      if [[ ${f} != "${LIST}" ]] && here "${APP}/${f}" && { [[ -L ${APP}/${f} || ! -f ${APP}/${f} ]] || [[ $(sha256sum < "${APP}/${f}") != "$(sha256sum < "${new}/${f}")" ]]; }; then
        PROBLEM="${APP}/${f} is not part of Navis, but the new version needs that name. Move the file away and try again"
        return 1
      fi
    done < <(LC_ALL=C comm -z -13 "${WORK}/old.list" "${WORK}/new.list")
  fi
  : > "${WORK}/ready"
}
swap() { # until this is through, `undo` brings the old version back
  PROBLEM='could not put the new version in place'
  mkdir -p -- "${APP}/data" && mv -fT -- "${WORK}/marker" "${APP}/${LIST}" && place "${WORK}/new" || return 1
  remove_files < <(LC_ALL=C comm -z -23 "${WORK}/had" "${WORK}/new.list") || return 1
  stamp "${WORK}/new" || return 1
  mv -fT -- "${WORK}/new/${LIST}" "${APP}/${LIST}"
}
# <<< swap

# cd to the app folder first so the app runs with the correct working
# directory, then detach it fully from this script's session. The app must not
# inherit ignored signals.
relaunch() { (trap - HUP INT TERM; cd -- "$(dirname -- "$R")" && nohup "$R" </dev/null >/dev/null 2>&1 &); }
finish() {
  rm -rf -- "$S"
  rm -- "$0" 2>/dev/null
  exit "$1"
}
fail() {
  trap '' HUP INT TERM
  echo "navis-updater: $1; keeping the installed version" >&2
  # If undoing fails, the work folder holds the only copy of the old files.
  if [[ ${OURS} == 1 ]] && { ! swapping || undo; }; then drop_work; fi
  relaunch
  finish 1
}
sleep 2
trap '' HUP INT TERM
claim || fail "${PROBLEM}"
trap 'fail interrupted' HUP INT TERM
cp -a -- "$S" "${WORK}/new" || fail "could not copy the new version"
stage || fail "${PROBLEM}"
swap || fail "${PROBLEM}"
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
