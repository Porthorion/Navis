#!/usr/bin/env bash
# Compiles the runner's isolate_sidecar_dirs() on its own (glib only) and runs it
# in an isolated HOME/TMPDIR: Navis Dev gets its own data, cache and temp dirs,
# unsafe dirs and mkdir failures abort, the stable id creates nothing.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fail() { echo "linux_runner_dirs_test: $*" >&2; exit 1; }
if ! command -v pkg-config > /dev/null || ! pkg-config --exists glib-2.0 || ! command -v g++ > /dev/null; then
  echo 'linux_runner_dirs_test: skipped (needs g++ and glib-2.0 headers)'; exit 0
fi
tmp="$(mktemp -d "${TMPDIR:-/tmp}/navis-runner-dirs-test-XXXXXX")"
trap 'chmod -R u+w "${tmp}" 2>/dev/null; rm -rf "${tmp}"' EXIT
src="${SCRIPT_DIR}/../linux/runner/my_application.cc"
{
  # The runner's own system includes (minus GTK/Flutter), so a missing header fails here too; glib.h stands in for gtk.h.
  printf '#include <glib.h>\n'
  grep -E '^#include <' "${src}" | grep -vE 'flutter_linux|gdk|gtk'
  sed -n '/^static void make_private_dir_or_exit/,/^MyApplication\* my_application_new/p' "${src}" | sed '$d'
  printf 'int main() { isolate_sidecar_dirs(); const char* t = g_getenv("TMPDIR"); printf("TMPDIR=%%s\\n", t ? t : ""); return 0; }\n'
} > "${tmp}/runner.cc"
build() { g++ -std=c++17 -DAPPLICATION_ID="\"$1\"" -o "${tmp}/$2" "${tmp}/runner.cc" $(pkg-config --cflags --libs glib-2.0) || fail "compile $1 failed"; }
build com.navis.app.navis.dev dev
build com.navis.app.navis stable
id=com.navis.app.navis.dev
fresh() { rm -rf "${tmp}/home" "${tmp}/t"; mkdir -p "${tmp}/home" "${tmp}/t"; }
run() { # BIN -> stdout in out.log, stderr in err.log; returns its status
  env -i HOME="${tmp}/home" PATH="${PATH}" TMPDIR="${tmp}/t" "${tmp}/$1" > "${tmp}/out.log" 2> "${tmp}/err.log"
}
mode() { stat -c %a "$1"; }

# Fresh HOME: own data, cache and temp dirs (0700); parents stay 0755.
fresh; run dev || fail "fresh run failed: $(cat "${tmp}/err.log")"
for d in "${tmp}/home/.local/share/${id}" "${tmp}/home/.cache/${id}" "${tmp}/t/${id}"; do
  [[ -d ${d} && $(mode "${d}") == 700 ]] || fail "${d} missing or not 0700"
done
[[ $(mode "${tmp}/home/.local") == 755 && $(mode "${tmp}/home/.local/share") == 755 ]] || fail 'created parents are not 0755'
grep -qx "TMPDIR=${tmp}/t/${id}" "${tmp}/out.log" || fail "TMPDIR not set per id: $(cat "${tmp}/out.log")"
# A relaunch inherits the per-id TMPDIR and does not nest it.
env -i HOME="${tmp}/home" PATH="${PATH}" TMPDIR="${tmp}/t/${id}" "${tmp}/dev" > "${tmp}/out.log" 2>&1 || fail 'relaunch failed'
grep -qx "TMPDIR=${tmp}/t/${id}" "${tmp}/out.log" && [[ ! -e ${tmp}/t/${id}/${id} ]] || fail 'relaunch nested TMPDIR'

# The stable id creates nothing.
fresh; run stable || fail 'stable run failed'
[[ -z "$(find "${tmp}/home" "${tmp}/t" -mindepth 1)" ]] || fail 'stable id created dirs'
grep -qx "TMPDIR=${tmp}/t" "${tmp}/out.log" || fail 'stable id changed TMPDIR'

# Unsafe temp dirs refuse to start (no fallback to the shared /tmp).
fresh; ln -s "${tmp}/home" "${tmp}/t/${id}"
! run dev || fail 'symlinked temp dir accepted'
grep -q 'refusing to start' "${tmp}/err.log" || fail 'symlink refusal not explained'
fresh; : > "${tmp}/t/${id}"
! run dev || fail 'temp path that is a file accepted'
# Data or cache dir that cannot be made refuses to start.
fresh; mkdir -p "${tmp}/home/.local/share"; : > "${tmp}/home/.local/share/${id}"
! run dev || fail 'data path that is a file accepted'
grep -q 'refusing to start' "${tmp}/err.log" || fail 'data refusal not explained'
fresh; mkdir -p "${tmp}/home/.cache"; chmod 500 "${tmp}/home/.cache"
if [[ $(id -u) != 0 ]]; then ! run dev || fail 'unwritable cache home accepted'; fi
chmod 700 "${tmp}/home/.cache"
echo 'linux_runner_dirs_test: data, cache and temp isolation and refusals passed'
