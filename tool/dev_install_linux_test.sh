#!/usr/bin/env bash
# Hermetic test for tool/dev_install_linux.sh: isolated HOME, throwaway Ed25519
# key, a fake curl serving a signed dev manifest and tarball. No network, and
# the caller's real home and Navis installs are never read or written.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fail() { echo "dev_install_linux_test: $*" >&2; exit 1; }
tmp="$(mktemp -d "${TMPDIR:-/tmp}/navis-dev-install-test-XXXXXX")"
trap 'chmod -R u+w "${tmp}" 2>/dev/null; rm -rf "${tmp}"' EXIT
unset XDG_DATA_HOME XDG_CACHE_HOME XDG_CONFIG_HOME XDG_STATE_HOME
export HOME="${tmp}/home dir"   # a space on purpose
mkdir -p "${HOME}" "${tmp}/bin" "${tmp}/repo/tool/lib" "${tmp}/repo/lib/src/utils"
cp "${SCRIPT_DIR}/dev_install_linux.sh" "${SCRIPT_DIR}/r2_publish.sh" "${tmp}/repo/tool/"
cp "${SCRIPT_DIR}/lib/"{r2_tags,r2_storage,github_release}.sh "${tmp}/repo/tool/lib/"
openssl genpkey -algorithm ed25519 -out "${tmp}/key.pem" 2>/dev/null
printf "const updateSigningPublicKey = '%s';\n" \
  "$(openssl pkey -in "${tmp}/key.pem" -pubout -outform DER | tail -c 32 | base64)" > "${tmp}/repo/lib/src/utils/constants.dart"
install_sh="${tmp}/repo/tool/dev_install_linux.sh"
export PATH="${tmp}/bin:${PATH}" FX="${tmp}/fx" FX_LOG="${tmp}/curl.log"
cat > "${tmp}/bin/curl" <<'SH'
#!/usr/bin/env bash
out='' url=''
while (( $# )); do
  case "$1" in -o) out="$2"; shift ;; -H|-A) shift ;; https://*) url="$1" ;; esac
  shift
done
echo "${url}" >> "${FX_LOG}"
# r2_publish.sh verify adds ?verify=...; the installer's own download has no query.
if [[ -n "${FX_ALT_TAR:-}" && "${url}" == *.tar.gz ]]; then cp "${FX_ALT_TAR}" "${out}"; exit 0; fi
src="${FX}/${url#https://downloads.porthorion.com/navis/}"; src="${src%%\?*}"
[[ -f "${src}" ]] || exit 22
cp "${src}" "${out}"
SH
chmod +x "${tmp}/bin/curl"

make_release() { # DIR BUILD: signed dev manifest + a Navis Dev bundle tarball under DIR
  local dir="$1" build="$2" tag="v1.5.0-dev.$2" b="${tmp}/bundle-$2" name="Navis-Dev-1.5.0-$2-linux.tar.gz"
  mkdir -p "${b}/lib" "${b}/data/icons/hicolor/48x48/apps" "${dir}/channels/dev" "${dir}/releases/${tag}"
  printf '#!/bin/sh\necho navis dev %s\n' "${build}" > "${b}/navis"; chmod +x "${b}/navis"
  printf 'lib' > "${b}/lib/libapp.so"; printf 'icon %s' "${build}" > "${b}/data/icons/hicolor/48x48/apps/navis-dev.png"
  printf '[Desktop Entry]\nName=Navis Dev\nExec=navis-dev %%U\nIcon=navis-dev\nStartupWMClass=com.navis.app.navis.dev\nType=Application\n' \
    > "${b}/data/com.navis.app.navis.dev.desktop"
  tar -czf "${dir}/releases/${tag}/${name}" -C "${b}" .
  jq -cn --arg tag "${tag}" --argjson build "${build}" --arg name "${name}" \
    --arg sha "$(sha256sum "${dir}/releases/${tag}/${name}" | cut -d' ' -f1)" --argjson size "$(stat -c %s "${dir}/releases/${tag}/${name}")" \
    '{schema:1,channel:"dev",version:"1.5.0",tag:$tag,build:$build,assets:{linuxPortable:{url:("https://downloads.porthorion.com/navis/releases/"+$tag+"/"+$name),sha256:$sha,size:$size}}}' > "${tmp}/payload"
  openssl pkeyutl -sign -inkey "${tmp}/key.pem" -rawin -in "${tmp}/payload" -out "${tmp}/sig"
  jq -cn --arg p "$(base64 -w0 "${tmp}/payload")" --arg s "$(base64 -w0 "${tmp}/sig")" '{payload:$p,signature:$s}' > "${dir}/channels/dev/manifest.json"
  cp "${dir}/releases/${tag}/${name}" "${tmp}/${name}"
}
make_release "${tmp}/fx" 10501

# The owner's stable install, seeded so any write to it shows up.
l="${HOME}/.local"
mkdir -p "${l}/share/navis/lib" "${l}/bin" "${l}/share/applications" "${l}/share/icons/hicolor/48x48/apps" "${l}/share/com.navis.app.navis"
printf 'stable' > "${l}/share/navis/navis"; printf 'x' > "${l}/share/navis/lib/libapp.so"
printf 'version 1.5.0\npath %s\n' "${l}/share/navis" > "${l}/share/navis.install-manifest"
ln -s "${l}/share/navis/navis" "${l}/bin/navis"
printf '[Desktop Entry]\nName=Navis\nExec=%s %%U\n' "${l}/bin/navis" > "${l}/share/applications/com.navis.app.navis.desktop"
printf 'stable icon' > "${l}/share/icons/hicolor/48x48/apps/navis.png"
printf 'db' > "${l}/share/com.navis.app.navis/navis.sqlite"
stable_snap() {
  ( cd "${l}" && { find share/navis share/com.navis.app.navis share/navis.install-manifest bin/navis share/applications/com.navis.app.navis.desktop \
      share/icons/hicolor/48x48/apps/navis.png -printf '%p %y %l %m\n'
    find share/navis share/com.navis.app.navis share/navis.install-manifest share/applications/com.navis.app.navis.desktop \
      share/icons/hicolor/48x48/apps/navis.png -type f -exec sha256sum {} +; } | sort )
}
# Desktop and icon caches are rebuilt by the system tools; they are not Navis files.
all_files() { find "${HOME}" -mindepth 1 \( -type f -o -type l \) ! -name "*.cache" | sort; }
refused() { if "$@" > "${tmp}/out.log" 2>&1; then fail "expected refusal: $*"; fi; }
before="$(stable_snap)"; files_before="$(all_files)"

# 1. Install from the signed manifest.
"${install_sh}" > "${tmp}/out.log" 2>&1 || { cat "${tmp}/out.log" >&2; fail "install failed"; }
app="${l}/share/navis-dev"
[[ "$("${app}/navis")" == 'navis dev 10501' ]] || fail 'bundle not installed'
[[ -L "${l}/bin/navis-dev" && "$(readlink "${l}/bin/navis-dev")" == "${app}/navis" ]] || fail 'launcher is not a symlink to the bundle'
desktop="${l}/share/applications/com.navis.app.navis.dev.desktop"
grep -qx "Exec=\"${app}/navis\" %U" "${desktop}" || grep -qx "Exec=${app}/navis %U" "${desktop}" || fail 'Exec not absolute'
grep -qx "TryExec=${app}/navis" "${desktop}" || fail 'TryExec missing'
grep -qx 'Icon=navis-dev' "${desktop}" || fail 'Navis Dev icon name lost'
[[ "$(cat "${l}/share/icons/hicolor/48x48/apps/navis-dev.png")" == 'icon 10501' ]] || fail 'dev icon not installed'
[[ "$(stable_snap)" == "${before}" ]] || fail 'install changed the stable Navis files'
find "${l}/share" -maxdepth 1 -name 'navis-dev.*' | grep -q . && fail 'temp dirs left behind'
# Everything new is Navis Dev's own.
all_files | diff <(echo "${files_before}") - | grep '^>' | grep -v -e 'navis-dev' -e 'com.navis.app.navis.dev.desktop' && fail 'install wrote outside the Navis Dev paths'

# 2. Idempotent, and a newer build replaces the old bundle (the updater's swap works on the same dir).
"${install_sh}" > "${tmp}/out.log" 2>&1 || fail "re-install failed"
make_release "${tmp}/fx" 10502
"${install_sh}" > "${tmp}/out.log" 2>&1 || fail "upgrade failed"
[[ "$("${app}/navis")" == 'navis dev 10502' && "$(cat "${l}/share/icons/hicolor/48x48/apps/navis-dev.png")" == 'icon 10502' ]] || fail 'upgrade did not replace the bundle'
[[ "$(stable_snap)" == "${before}" ]] || fail 'upgrade changed the stable Navis files'
find "${l}/share" -maxdepth 1 -name 'navis-dev.*' | grep -q . && fail 'temp dirs left behind after upgrade'

# 3. Uninstall removes exactly the Navis Dev files and keeps its data.
mkdir -p "${l}/share/com.navis.app.navis.dev"; printf 'dev db' > "${l}/share/com.navis.app.navis.dev/navis.sqlite"
"${install_sh}" --uninstall > "${tmp}/out.log" 2>&1 || fail "uninstall failed"
[[ "$(stable_snap)" == "${before}" ]] || fail 'uninstall changed the stable Navis files'
all_files | diff <(printf "%s\n%s\n" "${files_before}" "${l}/share/com.navis.app.navis.dev/navis.sqlite" | sort) - || fail "uninstall left or removed other files: $(all_files | diff <(echo "${files_before}") - | head -5)"
"${install_sh}" --uninstall > /dev/null 2>&1 || fail 'uninstall of nothing failed'

# 4. Refusals leave the machine untouched.
snap="$(all_files)"
cp -r "${tmp}/fx" "${tmp}/fx-bad"
jq '.signature = "AAAA"' "${tmp}/fx/channels/dev/manifest.json" > "${tmp}/fx-bad/channels/dev/manifest.json"
FX="${tmp}/fx-bad" refused "${install_sh}"
rg -Fq 'signature' "${tmp}/out.log" || fail 'forged manifest was not refused for its signature'
printf 'tampered' >> "${tmp}/fx-bad/releases/v1.5.0-dev.10502/Navis-Dev-1.5.0-10502-linux.tar.gz"
cp "${tmp}/fx/channels/dev/manifest.json" "${tmp}/fx-bad/channels/dev/manifest.json"
FX="${tmp}/fx-bad" refused "${install_sh}"
# The installer re-checks the hash of what it downloads itself (verify passes, the second download differs).
printf 'swapped bundle' > "${tmp}/alt.tar.gz"
FX_ALT_TAR="${tmp}/alt.tar.gz" refused "${install_sh}"
rg -Fq 'SHA-256 differs' "${tmp}/out.log" || fail 'the installer did not check the sha of its own download'
mkdir -p "${tmp}/fx-none/channels/dev"; jq '.payload |= (@base64d | fromjson | del(.assets.linuxPortable) | tojson | @base64)' "${tmp}/fx/channels/dev/manifest.json" > "${tmp}/fx-none/channels/dev/manifest.json"
FX="${tmp}/fx-none" refused "${install_sh}"
[[ "$(all_files)" == "${snap}" ]] || fail 'a refused install wrote files'
# A bundle without the Navis Dev marker (the stable one) is refused.
mkdir -p "${tmp}/stable-b/lib"; printf '#!/bin/sh\n' > "${tmp}/stable-b/navis"; chmod +x "${tmp}/stable-b/navis"
tar -czf "${tmp}/stable.tar.gz" -C "${tmp}/stable-b" .
refused "${install_sh}" "${tmp}/stable.tar.gz"
rg -Fq 'not a Navis Dev bundle' "${tmp}/out.log" || fail 'stable bundle accepted'
# Things Navis Dev does not own are never replaced.
mkdir -p "${l}/share/navis-dev"; printf 'foreign' > "${l}/share/navis-dev/file"
refused "${install_sh}" "${tmp}/Navis-Dev-1.5.0-10502-linux.tar.gz"
[[ "$(cat "${l}/share/navis-dev/file")" == foreign ]] || fail 'foreign navis-dev dir was replaced'
"${install_sh}" --uninstall > "${tmp}/out.log" 2>&1 && fail 'uninstall removed a foreign navis-dev dir'
rg -Fq 'is not a Navis Dev bundle' "${tmp}/out.log" || fail 'uninstall did not say why it refused'
[[ "$(cat "${l}/share/navis-dev/file")" == foreign ]] || fail 'uninstall deleted a foreign navis-dev dir'
rm -rf "${l}/share/navis-dev"
ln -s /bin/true "${l}/bin/navis-dev"
refused "${install_sh}" "${tmp}/Navis-Dev-1.5.0-10502-linux.tar.gz"
[[ "$(readlink "${l}/bin/navis-dev")" == /bin/true ]] || fail 'foreign launcher was replaced'
rm "${l}/bin/navis-dev"
printf '[Desktop Entry]\nExec=other\n' > "${l}/share/applications/com.navis.app.navis.dev.desktop"
refused "${install_sh}" "${tmp}/Navis-Dev-1.5.0-10502-linux.tar.gz"
rm "${l}/share/applications/com.navis.app.navis.dev.desktop"
[[ "$(stable_snap)" == "${before}" ]] || fail 'refusals changed the stable Navis files'

# 5. A local tarball installs too.
"${install_sh}" "${tmp}/Navis-Dev-1.5.0-10502-linux.tar.gz" > "${tmp}/out.log" 2>&1 || fail 'local tarball install failed'
[[ "$("${app}/navis")" == 'navis dev 10502' ]] || fail 'local tarball not installed'
[[ "$(stable_snap)" == "${before}" ]] || fail 'local install changed the stable Navis files'
echo 'dev_install_linux_test: install, upgrade, uninstall, refusals and stable-untouched checks passed'
