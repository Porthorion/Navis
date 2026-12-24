#!/usr/bin/env bash
# Navis per-user installer for Linux (x86_64, glibc 2.35+). No root needed.
#
#   install.sh [--yes] [TARBALL]   install the latest stable release, or the
#                                  given navis-vX.Y.Z-linux.tar.gz
#   install.sh --uninstall         remove what this script installed
#   install.sh --purge             uninstall and also delete Navis settings and data
#
# Everything is checked before the first file is written: the release manifest
# must carry a valid Ed25519 signature from the key pinned below (the same key
# the app trusts for updates), and the tarball must match the signed SHA-256.
#
# The app folder is not disposable: when ${XDG_DATA_HOME}/com.navis.app.navis does
# not exist, Navis keeps its library, settings and permanent downloads in
# ${XDG_DATA_HOME}/navis, next to the program. So this script only ever replaces
# or removes the program's own navis, lib and data, and in lib and data only files
# that came from a Navis bundle. Never move or delete the folder as a whole.
set -euo pipefail

# The whole body is one brace group, so bash parses all of it before running
# any of it: a download cut off mid-file is a syntax error, not a partial run.
{

# Same value as AppConstants.updateSigningPublicKey (raw 32-byte key, base64).
# tool/linux_install_test.sh fails if the two ever differ.
PINNED_KEY='vSq61OOmfZS6CNYHeddKudoDAjZa179002wz/wnKtGk='
TTY=/dev/tty
SYSTEM_APP=/opt/navis/navis
STABLE_MANIFEST_URL='https://downloads.porthorion.com/navis/channels/stable/manifest.json'
RELEASES_URL='https://github.com/Porthorion/Navis/releases/download'
APP_ID=com.navis.app.navis
# Cloudflare rejects bare curl user agents.
USER_AGENT='Navis-installer/1'
MAX_MANIFEST=1048576
MAX_TARBALL=1073741824

YES=0 MODE=install TARBALL=''
DATA='' CONFIG='' CACHE='' LAUNCHER='' DESKTOP='' MANIFEST='' FILE='' PAYLOAD=''
TMP='' APP='' WORK='' WORK_OURS=0 APP_CREATED=0 COMMITTED=0
VERSION='' ASSET_URL='' ASSET_SHA=''
# Minimum release this copy will install, so a replayed older signed manifest is refused.
# tool/lib/github_release.sh fills it with the released version when it attaches this
# script to a GitHub release; empty (as in the repo) means no floor.
NAVIS_MIN_VERSION=''
CREATED=() FRESH=()   # CREATED: paths recorded in the manifest; FRESH: those that did not exist before this run

die() { echo "install.sh: $*" >&2; exit 1; }
say() { echo "==> $*"; }

usage() {
  cat <<'EOF'
Usage: install.sh [--yes] [TARBALL]
       install.sh --uninstall
       install.sh --purge
       install.sh --help

Installs Navis into ~/.local/share/navis with a launcher in ~/.local/bin.
Quit Navis first. Files in that folder that are not part of the program,
your library and downloads included, are kept.
TARBALL is a downloaded navis-vX.Y.Z-linux.tar.gz; without it the latest
stable release is downloaded. --yes answers the install question (it never
answers questions about replacing files this script did not create).
EOF
}

here() { [[ -e $1 || -L $1 ]]; }

# --- the swap. ${APP}/.navis-update is shared with the in-app updater
# (lib/src/features/settings/data/update_scripts.dart): `new` holds the staged
# entries, `old` the replaced ones until all three are in place, `pid` the owner.
# It is inside the app folder so that every step is a rename on one filesystem.
undo_swap() { # put the old entries back; safe to repeat, does nothing when there is no `old`
  local e
  here "${WORK}/old" || return 0
  for e in navis data lib; do
    if here "${APP}/${e}" && ! here "${WORK}/new/${e}"; then mv -T -- "${APP}/${e}" "${WORK}/new/${e}" || return 1; fi
    if here "${WORK}/old/${e}"; then mv -T -- "${WORK}/old/${e}" "${APP}/${e}" || return 1; fi
  done
  rmdir -- "${WORK}/old"
}
drop_work() {
  # Folders only: files of the user in there are hard links to the ones in place.
  find "${WORK}" -type d ! -perm -u+w -exec chmod u+w {} + 2>/dev/null || true
  rm -rf --one-file-system -- "${WORK}"
}
claim_work() { # take over the work folder, first undoing a run that was killed half-way
  local pid=''
  if here "${WORK}"; then
    pid="$(cat "${WORK}/pid" 2>/dev/null || true)"
    if [[ -n ${pid} && -d /proc/${pid} && -z $(find "${WORK}" -maxdepth 0 -mmin +60) ]]; then
      die "another Navis update is running; try again when it is done"
    fi
    undo_swap || die "could not undo an interrupted update; the previous version's files are in ${WORK}/old"
    drop_work || die "could not remove ${WORK}"
  fi
  mkdir -- "${WORK}"
  WORK_OURS=1
  echo "$$" > "${WORK}/pid"
}

# shellcheck disable=SC2329  # runs via `trap cleanup EXIT` below
cleanup() {
  local rc=$? p keep=0
  trap '' INT TERM HUP   # a second signal must not interrupt the restore below
  # Before the commit point only: undo what this run did. Once COMMITTED the
  # new install is the truth and nothing here may roll it back.
  if [[ ${COMMITTED} != 1 ]]; then
    if [[ ${WORK_OURS} == 1 ]] && here "${WORK}/old"; then
      if undo_swap; then
        echo "install.sh: restored the previous Navis install" >&2
      else
        keep=1
        echo "install.sh: could not restore the previous install; its files are kept in ${WORK}/old. Run this script again to retry" >&2
      fi
    fi
    for p in ${FRESH[@]+"${FRESH[@]}"}; do rm -rf -- "${p}" || true; done
    if [[ -n ${MANIFEST} ]]; then rm -f -- "${MANIFEST}.tmp" || true; fi
  fi
  if [[ ${WORK_OURS} == 1 && ${keep} == 0 ]]; then
    drop_work || echo "install.sh: could not remove ${WORK}; it is safe to delete" >&2
  fi
  if [[ ${COMMITTED} != 1 && ${APP_CREATED} == 1 ]]; then rmdir -- "${APP}" 2>/dev/null || true; fi
  if [[ -n ${TMP} ]]; then rm -rf "${TMP}" || true; fi
  exit "${rc}"
}
trap cleanup EXIT

# --- prompts: always from the terminal, because stdin is the pipe in `curl | bash`
tty_open() {
  [[ -z ${TTY_OPEN:-} ]] || return 0
  if ( : <"${TTY}" ) 2>/dev/null; then exec 3<"${TTY}"; TTY_OPEN=1; return 0; fi
  return 1
}
prompt() { # TEXT -> REPLY
  tty_open || return 1
  printf '%s ' "$1" >&2
  IFS= read -r REPLY <&3 || REPLY=''
}
confirm() { # --yes answers this one
  [[ ${YES} == 1 ]] && return 0
  prompt "$1 [y/N]" || die "$1 Needs a terminal to ask; rerun with --yes."
  [[ ${REPLY} =~ ^[Yy] ]]
}
confirm_foreign() { # replacing something we did not create: --yes never answers
  prompt "$1 [y/N]" || die "$1 This needs an interactive terminal (--yes does not apply); nothing was changed."
  [[ ${REPLY} =~ ^[Yy] ]] || die "aborted; nothing was changed"
}

# --- network: transport() is the only code that talks to the network
check_url() { # URL [redirect]
  local u="$1"
  [[ ${u} != *..* ]] || die "refusing suspicious URL: ${u}"
  [[ ${u} =~ ^https://downloads\.porthorion\.com/navis/[A-Za-z0-9._/-]+$ ]] && return 0
  [[ ${u} =~ ^https://github\.com/Porthorion/Navis/releases/download/[A-Za-z0-9._/-]+$ ]] && return 0
  # GitHub serves release assets from its CDN.
  if [[ ${2:-} == redirect && ${u} =~ ^https://(objects|release-assets)\.githubusercontent\.com/[^[:space:]]+$ ]]; then return 0; fi
  die "refusing to use a URL outside the allowed hosts: ${u}"
}
transport() { # URL OUT MAX_BYTES -> prints the final URL after redirects
  curl -fsSL --proto '=https' --proto-redir '=https' --max-redirs 5 \
    --connect-timeout 20 --max-filesize "$3" \
    -A "${USER_AGENT}" -o "$2" -w '%{url_effective}' "$1"
}
# The redirect target is checked once the response is in (curl cannot veto a
# hop); integrity never rests on it, only on the signature and the SHA-256.
fetch() { # URL OUT MAX_BYTES
  local final
  check_url "$1"
  final="$(transport "$1" "$2" "$3")" || die "download failed: $1"
  check_url "${final}" redirect
}

# --- manifest: verify the signature first, then read only the verified bytes
only() { # REGEX LABEL [TEXT] -> the single match, else die
  local text="${3-${PAYLOAD}}" found
  found="$(grep -oE -- "$1" <<<"${text}" || true)"
  [[ -n ${found} && $(wc -l <<<"${found}") -eq 1 ]] || die "manifest has no single ${2} entry"
  printf '%s' "${found}"
}
verify_manifest() { # ENVELOPE_FILE -> VERSION ASSET_URL ASSET_SHA
  local envelope="$1" re payload_b64 sig_b64 pem="${TMP}/pinned.pem" obj key
  re='^\{"payload":"([A-Za-z0-9+/=]+)","signature":"([A-Za-z0-9+/=]+)"\}$'
  [[ $(wc -l <"${envelope}") -le 1 && $(<"${envelope}") =~ ${re} ]] || die "malformed release manifest"
  payload_b64="${BASH_REMATCH[1]}" sig_b64="${BASH_REMATCH[2]}"
  printf '%s' "${payload_b64}" | base64 -d > "${TMP}/payload.json" 2>/dev/null || die "malformed release manifest"
  printf '%s' "${sig_b64}" | base64 -d > "${TMP}/payload.sig" 2>/dev/null || die "malformed release manifest"
  {
    echo "-----BEGIN PUBLIC KEY-----"
    { printf '\x30\x2a\x30\x05\x06\x03\x2b\x65\x70\x03\x21\x00'; printf '%s' "${PINNED_KEY}" | base64 -d; } | base64
    echo "-----END PUBLIC KEY-----"
  } > "${pem}"
  openssl pkeyutl -verify -pubin -inkey "${pem}" -rawin -in "${TMP}/payload.json" -sigfile "${TMP}/payload.sig" >/dev/null 2>&1 \
    || die "the release manifest signature does not verify against the pinned Navis key; nothing was installed"
  PAYLOAD="$(<"${TMP}/payload.json")"
  only '"schema":1[,}]' 'schema 1' >/dev/null
  only '"channel":"stable"[,}]' 'stable channel' >/dev/null
  VERSION="$(only '"version":"[0-9]+\.[0-9]+\.[0-9]+"' version)"; VERSION="${VERSION#*:\"}"; VERSION="${VERSION%\"}"
  # Releases up to 1.5.5 name the tarball linuxPortable. Their in-app updaters delete
  # the user's files, so later releases use a key those updaters do not read.
  key=linuxBundle
  grep -qF -- '"linuxBundle":{' <<<"${PAYLOAD}" || key=linuxPortable
  obj="$(only "\"${key}\":\\{[^{}]*\\}" "${key}")"
  ASSET_URL="$(only '"url":"[^"]+"' "${key} url" "${obj}")"; ASSET_URL="${ASSET_URL#*:\"}"; ASSET_URL="${ASSET_URL%\"}"
  ASSET_SHA="$(only '"sha256":"[0-9a-f]{64}"' "${key} sha256" "${obj}")"; ASSET_SHA="${ASSET_SHA#*:\"}"; ASSET_SHA="${ASSET_SHA%\"}"
  # Like confirm_foreign, --yes never overrides this.
  [[ -z ${NAVIS_MIN_VERSION} ]] || version_ge "${VERSION}" "${NAVIS_MIN_VERSION}" \
    || die "the signed release is ${VERSION}, older than the minimum ${NAVIS_MIN_VERSION} this installer accepts (possible replay of an old release); nothing was installed"
}

# --- host checks
version_ge() { [[ $(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1) == "$2" ]]; }
need_tools() {
  local t missing=()
  for t in curl openssl sha256sum tar base64 ldd find xargs; do command -v "${t}" >/dev/null 2>&1 || missing+=("${t}"); done
  [[ ${#missing[@]} -eq 0 ]] || die "missing required tools: ${missing[*]}"
  [[ $(openssl version) =~ ^OpenSSL\ ([0-9]+) && ${BASH_REMATCH[1]} -ge 3 ]] || die "OpenSSL 3 or newer is required to verify signatures"
}
check_platform() {
  local glibc
  [[ $(uname -m) == x86_64 ]] || die "Navis for Linux is built for x86_64 only (this machine is $(uname -m))"
  glibc="$(getconf GNU_LIBC_VERSION 2>/dev/null || true)"; glibc="${glibc#glibc }"
  [[ ${glibc} =~ ^[0-9]+\.[0-9]+ ]] || die "glibc 2.35 or newer is required (this system does not report glibc)"
  version_ge "${glibc}" 2.35 || die "glibc 2.35 or newer is required (found ${glibc})"
}

# Quote a path for a desktop-file Exec key only when the spec requires it
# (same rule as tool/dev_app.sh; GLib 2.88 treats unconditional quotes as part of the path).
desktop_exec_quote() {
  local value="$1"
  if [[ ${value} =~ ^[A-Za-z0-9._/=+-]+$ ]]; then printf '%s' "${value}"; return; fi
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '"%s"' "${value}"
}

paths() {
  [[ ${HOME:-} == /* ]] || die "HOME must be an absolute path"
  local v
  v="${XDG_DATA_HOME:-}"; [[ ${v} == /* ]] || v="${HOME}/.local/share"
  while [[ ${v} == */ && ${v} != / ]]; do v="${v%/}"; done   # never record `share//navis`
  DATA="${v}"
  v="${XDG_CONFIG_HOME:-}"; [[ ${v} == /* ]] || v="${HOME}/.config"; CONFIG="${v}"
  v="${XDG_CACHE_HOME:-}"; [[ ${v} == /* ]] || v="${HOME}/.cache"; CACHE="${v}"
  for v in "${HOME}" "${DATA}" "${CONFIG}" "${CACHE}"; do
    [[ ${v} != *[[:cntrl:]]* ]] || die "refusing a directory path with control characters"
  done
  APP="${DATA}/navis"
  DESKTOP="${DATA}/applications/${APP_ID}.desktop"
  LAUNCHER="${HOME}/.local/bin/navis"
  MANIFEST="${DATA}/navis.install-manifest"
  WORK="${APP}/.navis-update"
}

# A running Navis has its library open and looks its folders up again while it runs.
refuse_running() { # WHAT-WAS-NOT-DONE
  local exe real
  real="$(readlink -m -- "${APP}")"
  while IFS= read -r exe; do
    if [[ ${exe} == "${real}/"* || ${exe} == "${real}".old.*/navis* || ${exe} == "${real}.backup/navis"* || ${exe} == "${SYSTEM_APP}"* ]]; then
      die "Navis is running. Quit it first; nothing was $1"
    fi
  done < <(readlink /proc/[0-9]*/exe 2>/dev/null || true)
}
has_library() { [[ -f $1/navis.sqlite.sqlite ]]; }
is_bundle() { [[ -f $1/navis && -f $1/lib/libapp.so && -d $1/data ]]; }
only_program() { # true when the app folder holds nothing but the program
  [[ -z $(find "${APP}/" -mindepth 1 -maxdepth 1 ! -name navis ! -name lib ! -name data ! -name .navis-update -print -quit) ]]
}

# Only the paths this installer creates; a damaged or edited manifest cannot widen that.
allowed_path() {
  local p="$1"
  [[ ${p} != *..* && ${p} != *[[:cntrl:]]* ]] || return 1
  [[ ${p} == "${APP}" || ${p} == "${LAUNCHER}" || ${p} == "${DESKTOP}" ]] && return 0
  # Icons are files (or symlinks); a directory there is never ours to remove.
  [[ ${p} == "${DATA}/icons/hicolor/"?* && ( ! -d ${p} || -L ${p} ) ]]
}
refresh_caches() {
  if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database "${DATA}/applications" >/dev/null 2>&1 || true; fi
  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t -q "${DATA}/icons/hicolor" >/dev/null 2>&1 || true
  fi
}
# Bundles up to 1.5.5 carry no list of their files; this is what they contained.
drop_unlisted() { # FOLDER
  rm -rf -- "$1/data/flutter_assets"
  rm -f -- "$1/navis" "$1/data/icudtl.dat" "$1/data/${APP_ID}.desktop" "$1"/data/icons/hicolor/*/apps/navis.png \
    "$1"/data/licenses/{GPL-3.0,LGPL-2.1,libmpv-ffmpeg-NOTICE,LicenseRef-Navis}.txt \
    "$1"/lib/{libapp,libflutter_linux_gtk,libsqlite3}.so "$1"/lib/lib*_plugin.so "$1"/lib/libmpv.so*
}
# Remove the program from the app folder, and the folder only if that leaves it empty.
remove_program() {
  local list="${APP}/data/.navis-files" e
  [[ -d ${APP} ]] || return 0
  for e in lib data; do
    # A linked folder is the user's own arrangement; what is in it stays.
    if [[ -L ${APP}/${e} ]]; then echo "left ${APP}/${e}: it is a link" >&2; list=/dev/null; fi
  done
  if [[ -s ${list} ]]; then
    (cd "${APP}" && own_files "${list}" | xargs -0 -r rm -f --) || echo "some program files in ${APP} could not be removed" >&2
  elif [[ ${list} != /dev/null ]]; then
    drop_unlisted "${APP}"
  fi
  for e in lib data; do
    if [[ -d ${APP}/${e} && ! -L ${APP}/${e} ]]; then find "${APP}/${e}" -depth -type d -empty -delete; fi
  done
  rmdir -- "${APP}" 2>/dev/null || true
}
# The NUL-separated list a bundle carries of its own files, limited to where they can be.
own_files() { LC_ALL=C grep -azE '^(navis$|lib/|data/)' "$1" | LC_ALL=C grep -azvE '(^|/)\.\.(/|$)'; }

do_uninstall() {
  local line p
  [[ -f ${MANIFEST} ]] || die "no install manifest at ${MANIFEST}; nothing to uninstall"
  # Validate every path before deleting any.
  while IFS= read -r line || [[ -n ${line} ]]; do
    [[ ${line} == "path "* ]] || continue
    allowed_path "${line#path }" || die "install manifest lists a path this installer never creates: ${line#path } (installed with a different XDG_DATA_HOME?); nothing was removed"
  done < "${MANIFEST}"
  refuse_running removed
  # Settle a half-done update before the first deletion.
  if [[ -d ${APP} ]]; then claim_work; drop_work; WORK_OURS=0; fi
  while IFS= read -r line || [[ -n ${line} ]]; do
    [[ ${line} == "path "* ]] || continue
    p="${line#path }"
    if [[ ${p} == "${LAUNCHER}" && ( ! -L ${p} || $(readlink "${p}") != "${APP}/navis" ) && ( -e ${p} || -L ${p} ) ]]; then
      echo "left ${p}: it no longer points at this install" >&2; continue
    fi
    if [[ ${p} == "${DESKTOP}" && -f ${p} ]] && ! { sed -n 's/^Exec=//p' "${p}" | grep -qF -- "${APP}"; }; then
      echo "left ${p}: it no longer starts this install" >&2; continue
    fi
    if [[ ${p} == "${APP}" ]]; then remove_program; else rm -f -- "${p}" || true; fi
  done < "${MANIFEST}"
  rm -f -- "${MANIFEST}"
  refresh_caches
  say "Navis was uninstalled. Settings and data were left in place (use --purge to delete them)."
  if here "${APP}"; then say "${APP} was kept: it holds files that are not part of the program, such as your Navis library and downloads."; fi
}

# What Navis itself stores in the app folder when it has no ${APP_ID} folder.
library_paths() {
  find "${APP}/" -mindepth 1 -maxdepth 1 \( -name 'navis.sqlite*' -o -name integration_cache \
    -o -name libCachedImageData.json -o -name navis_art_key -o -name 'navis_cover_art_cache*' \
    -o -name '.navis-cover-art-*' -o -name cover_colour_fields.bin -o -name changelog_seen_version.txt \
    -o -name startup-timeline.jsonl -o -name startup-worker.jsonl -o -name update_check_state.json \
    -o -name window_state.json -o -name autoeq-index.json -o -name shared_preferences.json \) -print0 2>/dev/null || true
  find "${APP}/audio/permanent" "${APP}/artwork/permanent" -maxdepth 0 -print0 2>/dev/null || true
}
do_purge() {
  local d dirs=() own=()
  for d in "${DATA}/${APP_ID}" "${CONFIG}/${APP_ID}" "${CACHE}/${APP_ID}"; do [[ -e ${d} ]] && dirs+=("${d}"); done
  while IFS= read -r -d '' d; do own+=("${d}"); done < <(library_paths)
  [[ -f ${MANIFEST} || ${#dirs[@]} -gt 0 || ${#own[@]} -gt 0 ]] || die "nothing to purge"
  refuse_running removed
  if [[ ${#own[@]} -gt 0 ]]; then dirs+=("the Navis library in ${APP}"); fi
  prompt "This also permanently deletes Navis settings, cache and data: ${dirs[*]:-nothing}. That includes permanent downloads, which live in ${DATA}/${APP_ID} (a folder a .deb/.rpm install of Navis shares) or in ${APP}. Type 'purge' to continue:" \
    || die "--purge needs an interactive terminal; nothing was removed"
  [[ ${REPLY} == purge ]] || die "aborted; nothing was removed"
  refuse_running removed
  if [[ -f ${MANIFEST} ]]; then do_uninstall; fi
  for d in "${DATA}/${APP_ID}" "${CONFIG}/${APP_ID}" "${CACHE}/${APP_ID}" ${own[@]+"${own[@]}"}; do rm -rf -- "${d}"; done
  rmdir -- "${APP}/audio" "${APP}/artwork" 2>/dev/null || true
  rmdir -- "${APP}" 2>/dev/null || true
  say "Settings and data were deleted. Saved sign-ins live in your system keyring and were not touched."
  if here "${APP}"; then say "${APP} was kept: it holds files that are not part of Navis."; fi
  for d in "${APP}".old.*/app "${APP}.backup"; do
    if has_library "${d}"; then say "An interrupted update left another Navis library in ${d}; delete it yourself if you do not need it."; fi
  done
}

# --- install
fetch_release() {
  local base
  if [[ -n ${TARBALL} ]]; then
    base="${TARBALL##*/}"
    [[ ${base} =~ ^navis-v([0-9]+\.[0-9]+\.[0-9]+)-linux\.tar\.gz$ ]] || die "expected a file named navis-vX.Y.Z-linux.tar.gz, got ${base}"
    [[ -f ${TARBALL} ]] || die "no such file: ${TARBALL}"
    local want="${BASH_REMATCH[1]}"
    say "Verifying release v${want}"
    fetch "${RELEASES_URL}/v${want}/manifest.json" "${TMP}/envelope.json" "${MAX_MANIFEST}"
    verify_manifest "${TMP}/envelope.json"
    [[ ${VERSION} == "${want}" ]] || die "the signed manifest is for version ${VERSION}, but the tarball is ${want}"
    # Hash and unpack a private copy, so the file cannot change after the check.
    cp -- "${TARBALL}" "${TMP}/navis.tar.gz"
    FILE="${TMP}/navis.tar.gz"
  else
    say "Reading the signed stable release manifest"
    fetch "${STABLE_MANIFEST_URL}" "${TMP}/envelope.json" "${MAX_MANIFEST}"
    verify_manifest "${TMP}/envelope.json"
    say "Downloading Navis ${VERSION}"
    fetch "${ASSET_URL}" "${TMP}/navis.tar.gz" "${MAX_TARBALL}"
    FILE="${TMP}/navis.tar.gz"
  fi
  local got
  got="$(sha256sum < "${FILE}")"; got="${got%% *}"
  [[ ${got} == "${ASSET_SHA}" ]] || die "the tarball's SHA-256 does not match the signed manifest; nothing was installed"
}

listed() { [[ -f ${MANIFEST} ]] && grep -qxF -- "path $1" "${MANIFEST}"; }

check_existing() {
  local installed=''
  if [[ -f ${MANIFEST} ]]; then
    installed="$(sed -n 's/^version //p' "${MANIFEST}" | head -n1)"
  elif here "${APP}"; then
    [[ -d ${APP} ]] || die "${APP} is not a folder; nothing was changed"
    if here "${APP}/navis"; then
      is_bundle "${APP}" || die "${APP} holds something called navis that is not this app; move it away first. Nothing was changed"
      confirm_foreign "${APP} holds a copy of Navis that was not created by this installer. Replace the program and keep the other files?"
    elif ! has_library "${APP}" && ! only_program; then
      confirm_foreign "${APP} exists but was not created by this installer. Install Navis into it and keep the files that are there?"
    fi
  fi
  if [[ -e ${LAUNCHER} || -L ${LAUNCHER} ]] && [[ $(readlink "${LAUNCHER}" 2>/dev/null || true) != "${APP}/navis" ]]; then
    confirm_foreign "${LAUNCHER} exists and does not point at this install. Replace it?"
  fi
  # tool/dev_app.sh writes this same file name for development builds.
  if [[ -e ${DESKTOP} || -L ${DESKTOP} ]] && ! listed "${DESKTOP}"; then
    confirm_foreign "${DESKTOP} exists and was not created by this installer. Replace it?"
  fi
  if [[ -x ${SYSTEM_APP} ]]; then
    confirm "A system package install of Navis exists at ${SYSTEM_APP}. Add a separate per-user copy anyway?" || die "aborted"
  fi
  if [[ -n ${installed} && ${installed} != "${VERSION}" ]] && version_ge "${installed}" "${VERSION}"; then
    echo "warning: this is an older release (${VERSION}) than the installed ${installed}; installing it anyway" >&2
  fi
  confirm "Install Navis ${VERSION} into ${APP}?" || die "aborted; nothing was changed"
}

# An interrupted run of an older installer (navis.old.*/app) or in-app updater
# (navis.backup, or navis/navis.backup) can hold the only copy of the library.
restore_parked_app() { # the app folder itself is missing: put the parked one back
  local d
  for d in "${APP}".old.*/app "${APP}.backup"; do
    if ! here "${APP}" && [[ ! -L ${d} ]] && is_bundle "${d}"; then mv -T -- "${d}" "${APP}"; fi
  done
  for d in "${APP}".old.*; do rmdir -- "${d}" 2>/dev/null || true; done
}
restore_parked_library() { # move a parked library back, unless Navis has another one by now
  local d f
  for d in "${APP}".old.*/app "${APP}.backup" "${APP}/navis.backup"; do
    if [[ -L ${d} ]] || ! has_library "${d}"; then continue; fi
    if here "${DATA}/${APP_ID}" || has_library "${APP}" || clashes "${d}"; then
      echo "note: an interrupted update left another Navis library in ${d}; it was not changed" >&2
      continue
    fi
    # The database goes last: until it is in place, a rerun repeats this.
    while IFS= read -r -d '' f; do
      here "${APP}/${f##*/}" || mv -T -- "${f}" "${APP}/${f##*/}"
    done < <(find "${d}" -mindepth 1 -maxdepth 1 ! -name navis ! -name lib ! -name data ! -name navis.sqlite.sqlite -print0)
    mv -T -- "${d}/navis.sqlite.sqlite" "${APP}/navis.sqlite.sqlite"
    say "Restored your library, which an interrupted update had left in ${d}"
  done
}
clashes() { # database side files on both sides must never be mixed
  local f
  for f in "$1"/navis.sqlite*; do if here "${APP}/${f##*/}"; then return 0; fi; done
  return 1
}

# Everything that can fail happens here, before the first entry of the app folder moves.
unpack() {
  local listing missing e f new="${WORK}/new" bundle="${WORK}/bundle" list="${APP}/data/.navis-files"
  listing="$(tar -tzf "${FILE}")" || die "cannot read the tarball"
  if grep -Eq '(^|/)\.\.(/|$)|^/' <<<"${listing}"; then die "the tarball contains unsafe paths"; fi
  refuse_running changed
  mkdir -p "${DATA}"
  restore_parked_app
  if ! here "${APP}"; then mkdir -- "${APP}"; APP_CREATED=1; fi
  claim_work
  mkdir -- "${bundle}" "${new}"
  tar -xzf "${FILE}" -C "${bundle}" --no-same-owner
  [[ -f ${bundle}/navis && -x ${bundle}/navis && ! -L ${bundle}/navis && -d ${bundle}/lib && -f ${bundle}/data/${APP_ID}.desktop ]] \
    || die "the tarball does not look like a Navis bundle"
  missing="$(LD_LIBRARY_PATH="${bundle}/lib" ldd "${bundle}/navis" 2>&1 | grep 'not found' || true)"
  if [[ -n ${missing} ]]; then
    printf '%s\n' "${missing}" >&2
    die "shared libraries are missing (listed above). Debian/Ubuntu: sudo apt install libgtk-3-0 libsecret-1-0 libpulse0 libasound2 (libasound2t64 on newer releases). Fedora: sudo dnf install gtk3 libsecret pulseaudio-libs alsa-lib"
  fi
  # Releases up to 1.5.5 do not carry the list of their own files yet.
  if [[ ! -s ${bundle}/data/.navis-files ]]; then
    (cd "${bundle}" && find navis lib data ! -type d -print0 > data/.navis-files)
  fi
  # The user's own files in lib and data come along as hard links, so the staged
  # folders are complete before the swap and nothing is lost if it never happens.
  for e in lib data; do
    here "${APP}/${e}" || continue
    [[ -d ${APP}/${e} && ! -L ${APP}/${e} ]] || die "${APP}/${e} is not a plain folder; nothing was changed"
    if [[ -s ${list} ]]; then
      while IFS= read -r -d '' f; do
        if [[ ${f} == "${e}/"* ]] && here "${APP}/${f}"; then die "${APP}/${f} is not part of Navis, but the new version needs that name. Move the file away and try again; nothing was changed"; fi
      done < <(LC_ALL=C comm -z -13 <(sort_list "${list}") <(sort_list "${bundle}/data/.navis-files"))
    fi
    if ! cp -al -- "${APP}/${e}" "${new}/${e}" 2>/dev/null; then
      rm -rf -- "${new:?}/${e}"
      cp -a -- "${APP}/${e}" "${new}/${e}" || die "could not stage ${APP}/${e}; nothing was changed"
    fi
  done
  if [[ ! -s ${list} && -f ${MANIFEST} ]]; then drop_unlisted "${new}"; fi
  for e in lib data; do
    here "${new}/${e}" || continue
    cp -a --remove-destination -- "${bundle}/${e}/." "${new}/${e}/" || die "a file in ${APP}/${e} is in the way of the new version; nothing was changed"
  done
  if [[ -s ${list} ]]; then # drop what only the old bundle shipped
    (cd "${new}" && LC_ALL=C comm -z -23 <(own_files "${list}" | sort_list -) <(sort_list "${bundle}/data/.navis-files") | LC_ALL=C grep -azE '^(lib|data)/' | xargs -0 -r rm -f --) || true
  fi
  for e in navis lib data; do
    here "${new}/${e}" || mv -T -- "${bundle}/${e}" "${new}/${e}"
  done
}
sort_list() { LC_ALL=C sort -z -- "$1"; }

# cleanup() works out what to undo from the folders alone, so every rename may fail or be cut off.
swap_in() {
  local e
  refuse_running changed
  # With a trap bash lets a running mv finish first, so cleanup() never races it.
  trap 'exit 130' INT TERM HUP
  mkdir -- "${WORK}/old"
  for e in lib data navis; do
    if here "${APP}/${e}"; then mv -T -- "${APP}/${e}" "${WORK}/old/${e}"; fi
    mv -T -- "${WORK}/new/${e}" "${APP}/${e}"
  done
}

track() { # PATH: record for the manifest; remember it for cleanup if it is new
  CREATED+=("$1")
  if [[ ! -e $1 && ! -L $1 ]]; then FRESH+=("$1"); fi
}

integrate() {
  local exec_quoted line f rel staged
  mkdir -p "$(dirname "${LAUNCHER}")" "${DATA}/applications"
  # A symlink, not a wrapper: the in-app updater works in the directory that
  # holds the resolved executable, which must be the app dir.
  track "${LAUNCHER}"
  ln -sfn "${APP}/navis" "${LAUNCHER}"
  # GLib 2.88+ refuses a desktop file whose Exec is not an absolute path or found in PATH.
  exec_quoted="$(desktop_exec_quote "${APP}/navis")"
  # Write a sibling and rename it over the target, so a symlink there is replaced, never followed.
  staged="$(mktemp "${DESKTOP}.XXXXXX")"
  FRESH+=("${staged}")
  while IFS= read -r line || [[ -n ${line} ]]; do
    case "${line}" in
      Exec=*) printf 'Exec=%s %%U\nTryExec=%s\n' "${exec_quoted}" "${APP}/navis" ;;
      TryExec=*) ;;
      *) printf '%s\n' "${line}" ;;
    esac
  done < "${APP}/data/${APP_ID}.desktop" > "${staged}"
  chmod 644 "${staged}"
  track "${DESKTOP}"
  mv -f "${staged}" "${DESKTOP}"
  while IFS= read -r -d '' f; do
    rel="${f#data/icons/hicolor/}"
    track "${DATA}/icons/hicolor/${rel}"
    install -Dm644 "${APP}/${f}" "${DATA}/icons/hicolor/${rel}"
  done < <(own_files "${APP}/data/.navis-files" | LC_ALL=C grep -az '^data/icons/hicolor/')
  CREATED+=("${APP}")
  {
    echo "# Written by the Navis installer; --uninstall removes the paths below, and in the app folder only the program."
    echo "version ${VERSION}"
    printf 'path %s\n' "${CREATED[@]}"
  } > "${MANIFEST}.tmp"
  mv "${MANIFEST}.tmp" "${MANIFEST}"
  COMMITTED=1
  # Past the commit point, removing the old program is best-effort: a read-only
  # subdir or a signal here must never bring the old install back.
  mv -T -- "${WORK}/old" "${WORK}/done" || true
  restore_parked_library
  # Without this folder Navis would keep its library in the app folder. When the
  # library already is there, creating it would make Navis open an empty one.
  if ! here "${DATA}/${APP_ID}" && only_program; then mkdir -- "${DATA}/${APP_ID}"; fi
  drop_work || echo "warning: could not remove the previous copy at ${WORK}; it is safe to delete" >&2
  WORK_OURS=0
  refresh_caches
}

install_main() {
  need_tools
  check_platform
  refuse_running changed
  TMP="$(mktemp -d "${TMPDIR:-/tmp}/navis-install.XXXXXX")"
  fetch_release
  check_existing
  unpack
  swap_in
  integrate
  say "Navis ${VERSION} is installed in ${APP}"
  if [[ ! -e ${DATA}/${APP_ID} ]] && has_library "${APP}"; then echo "note: your Navis library and downloads are in ${APP} too; do not delete that folder by hand." >&2; fi
  case ":${PATH}:" in
    *":${HOME}/.local/bin:"*) ;;
    *) echo "note: ${HOME}/.local/bin is not on your PATH; start Navis from the app menu or add it to PATH." >&2 ;;
  esac
  if command -v apt-get >/dev/null 2>&1 || command -v dnf >/dev/null 2>&1; then
    echo "tip: the .deb/.rpm packages on the releases page also keep Navis updated through your package manager." >&2
  fi
}

main() {
  local arg
  for arg in "$@"; do
    case "${arg}" in
      --yes|-y) YES=1 ;;
      --uninstall) MODE=uninstall ;;
      --purge) MODE=purge ;;
      --help|-h) usage; exit 0 ;;
      -*) usage >&2; die "unknown option: ${arg}" ;;
      *) [[ -z ${TARBALL} ]] || die "only one tarball can be given"; TARBALL="${arg}" ;;
    esac
  done
  [[ $(id -u) != 0 ]] || die "run this as your own user, not root: it installs under your home directory"
  paths
  case "${MODE}" in
    uninstall) do_uninstall ;;
    purge) do_purge ;;
    *) install_main ;;
  esac
}

main "$@"
exit $?
}
