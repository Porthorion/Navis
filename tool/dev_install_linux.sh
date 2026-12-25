#!/usr/bin/env bash
# Install (or remove) Navis Dev on this Linux desktop, next to the stable Navis.
#
#   ./tool/dev_install_linux.sh               latest signed dev-channel bundle from R2
#   ./tool/dev_install_linux.sh TARBALL       a local Navis-Dev-*-linux.tar.gz / navis-dev-v*-linux.tar.gz
#   ./tool/dev_install_linux.sh --uninstall   remove what this script installs
#
# Maintainer tool, not the public linux/install.sh (that one is stable-only and
# keeps its own manifest). Writes only: ~/.local/share/navis-dev (the bundle,
# whose program files the in-app updater later replaces), the ~/.local/bin/navis-dev
# symlink, applications/com.navis.app.navis.dev.desktop and icons/**/navis-dev.png.
# Never touches ~/.local/share/navis, ~/.local/bin/navis, com.navis.app.navis.desktop,
# navis.png or the app data dirs (com.navis.app.navis*). --uninstall keeps Navis Dev's data.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_ID=com.navis.app.navis.dev
PUBLIC_BASE='https://downloads.porthorion.com/'
USER_AGENT='Navis-dev-installer/1' # Cloudflare rejects bare curl user agents

die() { echo "dev_install_linux: $*" >&2; exit 1; }
say() { echo "==> $*"; }

[[ ${HOME:-} == /* ]] || die "HOME must be an absolute path"
[[ $(id -u) != 0 ]] || die "run this as your own user, not root"
DATA="${XDG_DATA_HOME:-}"; [[ ${DATA} == /* ]] || DATA="${HOME}/.local/share"
APP="${DATA}/navis-dev"
LAUNCHER="${HOME}/.local/bin/navis-dev"
DESKTOP="${DATA}/applications/${APP_ID}.desktop"

refresh_caches() {
  if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database "${DATA}/applications" >/dev/null 2>&1 || true; fi
  if command -v gtk-update-icon-cache >/dev/null 2>&1 && [[ -d ${DATA}/icons/hicolor ]]; then
    gtk-update-icon-cache -f -t -q "${DATA}/icons/hicolor" >/dev/null 2>&1 || true
  fi
}
# Same quoting as linux/install.sh: a plain absolute path, or a double-quoted one.
desktop_exec_quote() {
  local value="$1"
  if [[ ${value} =~ ^[A-Za-z0-9._/=+-]+$ ]]; then printf '%s' "${value}"; return; fi
  value="${value//\\/\\\\}"; value="${value//\"/\\\"}"
  printf '"%s"' "${value}"
}

uninstall() {
  [[ ! -e ${APP} && ! -L ${APP} ]] || [[ -f ${APP}/data/${APP_ID}.desktop ]] \
    || die "${APP} is not a Navis Dev bundle; nothing was removed"
  if [[ -L ${LAUNCHER} && $(readlink "${LAUNCHER}") == "${APP}/navis" ]]; then rm -f -- "${LAUNCHER}"; fi
  if [[ -f ${DESKTOP} ]] && sed -n 's/^Exec=//p' "${DESKTOP}" | grep -qF -- "${APP}"; then rm -f -- "${DESKTOP}"; fi
  if [[ -d ${DATA}/icons/hicolor ]]; then
    find "${DATA}/icons/hicolor" -path '*/apps/navis-dev.png' \( -type f -o -type l \) -delete
  fi
  rm -rf -- "${APP}"
  refresh_caches
  say "Navis Dev was uninstalled. Its settings and data (${DATA}/${APP_ID}) were left in place."
}

fetch_latest() { # sets TARBALL from the signed dev manifest
  local payload url sha
  # r2_publish.sh checks the Ed25519 signature against the pinned key and every asset's sha/size.
  "${SCRIPT_DIR}/r2_publish.sh" verify --channel=dev --manifest-out="${TMP}/envelope.json" >&2
  payload="${TMP}/payload.json"
  jq -er .payload "${TMP}/envelope.json" | base64 -d > "${payload}"
  url="$(jq -er '.assets.linuxBundle.url' "${payload}")" || die "the dev manifest has no Linux bundle yet (run tool/dev_release.sh on a build with the Linux leg)"
  sha="$(jq -er '.assets.linuxBundle.sha256' "${payload}")"
  [[ ${url} == "${PUBLIC_BASE}"* && ${url} != *..* ]] || die "unexpected download URL: ${url}"
  say "Downloading $(jq -r .tag "${payload}") (build $(jq -r '.build // "?"' "${payload}"))"
  curl -fsSL -A "${USER_AGENT}" -o "${TMP}/bundle.tar.gz" "${url}"
  [[ "$(sha256sum < "${TMP}/bundle.tar.gz" | cut -d' ' -f1)" == "${sha}" ]] || die "SHA-256 differs from the signed manifest; nothing was installed"
  TARBALL="${TMP}/bundle.tar.gz"
}

install_bundle() {
  local listing new old line f rel staged
  listing="$(tar -tzf "${TARBALL}")" || die "cannot read ${TARBALL}"
  if grep -Eq '(^|/)\.\.(/|$)|^/' <<<"${listing}"; then die "the tarball contains unsafe paths"; fi
  # Replacing an existing dir is only OK when it is Navis Dev's: the marker file ships in every bundle.
  if [[ -e ${APP} || -L ${APP} ]]; then
    [[ -f ${APP}/data/${APP_ID}.desktop && ! -L ${APP} ]] || die "${APP} exists and is not a Navis Dev bundle; not touching it"
  fi
  if [[ -e ${LAUNCHER} || -L ${LAUNCHER} ]]; then
    [[ -L ${LAUNCHER} && $(readlink "${LAUNCHER}") == "${APP}/navis" ]] || die "${LAUNCHER} exists and does not point at Navis Dev; not touching it"
  fi
  if [[ -f ${DESKTOP} ]]; then
    sed -n 's/^Exec=//p' "${DESKTOP}" | grep -qF -- "${APP}" || die "${DESKTOP} exists and does not start Navis Dev; not touching it"
  fi
  mkdir -p "${DATA}" "${HOME}/.local/bin" "${DATA}/applications"
  new="$(mktemp -d "${APP}.new.XXXXXX")"; NEW="${new}"
  tar -xzf "${TARBALL}" -C "${new}" --no-same-owner
  if [[ ! -x ${new}/navis || -L ${new}/navis || ! -d ${new}/lib || ! -f ${new}/data/${APP_ID}.desktop ]]; then
    rm -rf "${new}"; die "the tarball is not a Navis Dev bundle (needs navis, lib/ and data/${APP_ID}.desktop)"
  fi
  chmod 755 "${new}"
  # Park the old bundle, swap in the new one; put the old one back if that fails.
  old="$(mktemp -d "${APP}.old.XXXXXX")"
  if [[ -e ${APP} ]]; then mv "${APP}" "${old}/app"; fi
  mv "${new}" "${APP}" && NEW='' || { [[ ! -e ${old}/app ]] || mv "${old}/app" "${APP}"; rm -rf "${new}" "${old}"; die "could not move the new bundle into place"; }
  rm -rf "${old}"
  # A symlink, not a wrapper: the updater works in the directory holding the resolved executable.
  ln -sfn "${APP}/navis" "${LAUNCHER}"
  # GLib 2.88+ wants an absolute Exec. Stage a sibling and rename it over the target.
  staged="$(mktemp "${DESKTOP}.XXXXXX")"
  while IFS= read -r line || [[ -n ${line} ]]; do
    case "${line}" in
      Exec=*) printf 'Exec=%s %%U\nTryExec=%s\n' "$(desktop_exec_quote "${APP}/navis")" "${APP}/navis" ;;
      TryExec=*) ;;
      *) printf '%s\n' "${line}" ;;
    esac
  done < "${APP}/data/${APP_ID}.desktop" > "${staged}"
  chmod 644 "${staged}"
  mv -f "${staged}" "${DESKTOP}"
  while IFS= read -r -d '' f; do
    rel="${f#"${APP}/data/icons/hicolor/"}"
    install -Dm644 "${f}" "${DATA}/icons/hicolor/${rel}"
  done < <(find "${APP}/data/icons/hicolor" -name navis-dev.png -type f -print0 2>/dev/null)
  refresh_caches
  say "Navis Dev is installed in ${APP} (launcher ${LAUNCHER}); the stable Navis was not touched."
}

TARBALL='' MODE=install NEW=''
for arg in "$@"; do
  case "${arg}" in
    --uninstall) MODE=uninstall ;;
    -h|--help) sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option: ${arg}" ;;
    *) [[ -z ${TARBALL} ]] || die "only one tarball can be given"; TARBALL="${arg}" ;;
  esac
done
if [[ ${MODE} == uninstall ]]; then uninstall; exit 0; fi
for t in jq tar sha256sum base64 curl; do command -v "${t}" >/dev/null || die "${t} is required"; done
TMP="$(mktemp -d "${TMPDIR:-/tmp}/navis-dev-install.XXXXXX")"
trap 'rm -rf "${TMP}" ${NEW:+"${NEW}"}' EXIT
if [[ -n ${TARBALL} ]]; then
  [[ -f ${TARBALL} ]] || die "no such file: ${TARBALL}"
  echo "note: a local tarball is not signature-checked; use it only for your own builds." >&2
  cp -- "${TARBALL}" "${TMP}/local.tar.gz"; TARBALL="${TMP}/local.tar.gz"
else
  fetch_latest
fi
install_bundle
