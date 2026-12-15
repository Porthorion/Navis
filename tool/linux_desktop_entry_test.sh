#!/usr/bin/env bash
# Assert ./tool/dev_app.sh linux-icon installs a GLib-resolvable desktop
# launcher, and that the Navis Dev identity never reaches the stable launcher or
# desktop entry. Uses an isolated HOME so it never touches the caller's files.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

fail() {
  echo "linux_desktop_entry_test: $*" >&2
  exit 1
}

tmp_home="$(mktemp -d "${TMPDIR:-/tmp}/navis-desktop-entry-XXXXXX")"
cleanup() {
  rm -rf "${tmp_home}"
}
trap cleanup EXIT

export HOME="${tmp_home}"
unset XDG_DATA_HOME XDG_CACHE_HOME XDG_CONFIG_HOME XDG_STATE_HOME

cd "${REPO_ROOT}"
# The stable launcher installer ignores a dev identity exported by the caller.
NAVIS_APP_ID_SUFFIX=.dev NAVIS_APP_NAME='Navis Dev' "${SCRIPT_DIR}/dev_app.sh" linux-icon >/dev/null

launcher="${tmp_home}/.local/bin/navis"
desktop="${tmp_home}/.local/share/applications/com.navis.app.navis.desktop"

[[ -f "${desktop}" ]] || fail "desktop file was not installed: ${desktop}"
[[ -x "${launcher}" ]] || fail "launcher missing or not executable: ${launcher}"

exec_value="$(sed -n 's/^Exec=//p' "${desktop}" | head -n1)"
[[ -n "${exec_value}" ]] || fail "desktop file has no Exec key"

if [[ "${exec_value}" == navis\ * || "${exec_value}" == navis ]]; then
  fail "Exec is PATH-relative (${exec_value}); GLib 2.88+ will reject it"
fi

exec_bin="${exec_value}"
exec_bin="${exec_bin% \%U}"
exec_bin="${exec_bin% \%u}"
exec_bin="${exec_bin% \%F}"
exec_bin="${exec_bin% \%f}"
exec_bin="${exec_bin#\"}"
exec_bin="${exec_bin%\"}"
[[ "${exec_bin}" == /* ]] || fail "Exec is not an absolute path: ${exec_value}"
[[ -x "${exec_bin}" ]] || fail "Exec target is not executable: ${exec_bin}"
[[ "${exec_bin}" == "${launcher}" ]] ||
  fail "Exec target (${exec_bin}) is not the installed launcher (${launcher})"

if ! grep -q "PROJECT_ROOT=${REPO_ROOT}" "${launcher}" &&
  ! grep -q "PROJECT_ROOT='${REPO_ROOT}'" "${launcher}" &&
  ! grep -q "PROJECT_ROOT=\"${REPO_ROOT}\"" "${launcher}"; then
  fail "launcher does not pin PROJECT_ROOT to the repository"
fi
if ! grep -q 'build/linux/x64/release/bundle/navis' "${launcher}"; then
  fail "launcher does not run the Linux release bundle"
fi
# Diagnostics scripts rebuild the profile bundle as clone builds of a copied
# profile; the launcher once ran whichever bundle was newest (issue #45).
if grep -Eq 'x64/(profile|debug)' "${launcher}"; then
  fail "launcher can run a profile or debug bundle"
fi
bash -n "${launcher}" || fail "launcher is not valid bash"

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "${desktop}" ||
    fail "desktop-file-validate rejected ${desktop}"
fi

if [[ "$(uname -s)" == Linux ]]; then
  python3 - "${desktop}" "${launcher}" <<'PY' || fail "GIO rejected the desktop file"
import sys

path, launcher = sys.argv[1], sys.argv[2]
try:
    import gi

    gi.require_version("GioUnix", "2.0")
    from gi.repository import GioUnix
except (ImportError, ValueError) as exc:
    print(f"linux_desktop_entry_test: skip GIO check ({exc})", file=sys.stderr)
    sys.exit(0)

app = GioUnix.DesktopAppInfo.new_from_filename(path)
if app is None:
    raise SystemExit("Gio.DesktopAppInfo.new_from_filename returned NULL")
executable = app.get_executable()
if executable != launcher:
    raise SystemExit(f"GIO executable {executable!r} != launcher {launcher!r}")
PY
fi

# A fake flutter records the identity env each dev_app.sh mode builds with.
fake_bin="${tmp_home}/fake-bin"
mkdir -p "${fake_bin}"
cat >"${fake_bin}/flutter" <<'FAKE'
#!/usr/bin/env bash
printf 'suffix=[%s] name=[%s] args=%s\n' "${NAVIS_APP_ID_SUFFIX-unset}" "${NAVIS_APP_NAME-unset}" "$*" >>"${FAKE_FLUTTER_LOG}"
FAKE
chmod +x "${fake_bin}/flutter"
export FAKE_FLUTTER_LOG="${tmp_home}/flutter.log"

# linux-release builds and installs the stable app: empty suffix, stable files.
rm -f "${launcher}" "${desktop}" "${FAKE_FLUTTER_LOG}"
PATH="${fake_bin}:${PATH}" NAVIS_APP_ID_SUFFIX=.dev NAVIS_APP_NAME='Navis Dev' \
  "${SCRIPT_DIR}/dev_app.sh" linux-release >/dev/null
grep -q '^suffix=\[\] name=\[Navis\] args=build linux --release' "${FAKE_FLUTTER_LOG}" ||
  fail "linux-release saw a dev identity: $(cat "${FAKE_FLUTTER_LOG}")"
[[ -x "${launcher}" && -f "${desktop}" ]] || fail "linux-release did not install the stable launcher"

# linux with the default (dev) identity runs Navis Dev and installs nothing.
rm -rf "${tmp_home}/.local"
rm -f "${FAKE_FLUTTER_LOG}"
PATH="${fake_bin}:${PATH}" "${SCRIPT_DIR}/dev_app.sh" linux >/dev/null
grep -q '^suffix=\[\.dev\] name=\[Navis Dev\] args=run -d linux' "${FAKE_FLUTTER_LOG}" ||
  fail "linux did not run with the dev identity: $(cat "${FAKE_FLUTTER_LOG}")"
[[ ! -e "${launcher}" && ! -e "${desktop}" ]] ||
  fail "linux with a dev identity installed the stable launcher or desktop entry"
[[ -z "$(find "${tmp_home}/.local" -type f 2>/dev/null)" ]] ||
  fail "linux with a dev identity wrote user files: $(find "${tmp_home}/.local" -type f)"

echo "linux_desktop_entry_test: ok"
