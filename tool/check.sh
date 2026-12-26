#!/usr/bin/env bash
set -euo pipefail

# The steps use relative paths and the lock follows this script, so work in its repo.
CDPATH= cd -- "$(dirname "${BASH_SOURCE[0]}")/.."

# Re-exec with inherited, verified ownership; direct callers and the full gate coordinate.
if [[ "${1:-}" != --locked-check ]]; then
  mkdir -p build/check
  check_evidence="$(mktemp -d build/check/run-XXXXXXXX)"
  echo "[check] retained logs: ${check_evidence}"
  exec python3 tool/heavy_lock.py --owner "${check_evidence}" bash tool/check.sh --locked-check "${check_evidence}"
fi
shift
tmp_log_dir="${1:?missing check evidence directory}"
shift
# The marker only prevents recursion; this wrapper verifies the actual inherited locks.
python3 tool/heavy_lock.py --verify

# shellcheck source=tool/lib/check_test_log.sh
source tool/lib/check_test_log.sh

min_tmp_kb=262144
if df --output=avail /tmp >/dev/null 2>&1; then
  tmp_available_kb="$(df --output=avail /tmp | tail -n1 | tr -d ' ')"
else
  tmp_available_kb="$(df -k /tmp | awk 'NR==2 {print $4}')"
fi

if [[ "${tmp_available_kb}" -lt "${min_tmp_kb}" ]]; then
  echo "[check] Insufficient /tmp space: ${tmp_available_kb}KB available; need at least ${min_tmp_kb}KB." >&2
  echo "[check] Free disk space and rerun ./tool/check.sh" >&2
  exit 1
fi

step_number=0
run_step() {
  local label="$1"
  shift
  step_number=$((step_number + 1))
  run_step_capture "$label" "${tmp_log_dir}/step-${step_number}.log" "$@"
}

# shellcheck source=tool/lib/check_capture.sh
source tool/lib/check_capture.sh

# cmake -P writes fixtures under the current directory; keep them out of the repo.
run_cmake_script() {
  local script work status=0
  script="$(pwd)/$1"
  work="$(mktemp -d)"
  (cd "${work}" && cmake -P "${script}") || status=$?
  rm -rf "${work}"
  return "${status}"
}

run_step "playback harness tooling" python3 tool/playback_harness_test.py
# The gate's process cleanup needs Linux pidfd and child-subreaper support.
if [[ "$(uname -s)" == Linux ]]; then
  run_step "heavy ownership and capture" python3 tool/validation_gate_test.py
else
  echo "[check] Skipping heavy ownership and capture: Linux-only (pidfd, child-subreaper)."
fi
run_step "test log guard" ./tool/check_test_log_test.sh
run_step "test shard assignment" ./tool/test_shards_test.sh
run_step "linux desktop entry" ./tool/linux_desktop_entry_test.sh
run_step "linux install script" ./tool/linux_install_test.sh
run_step "Linux runner sidecar dirs" ./tool/linux_runner_dirs_test.sh
run_step "macOS libmpv fetch script" ./tool/libmpv_fetch_macos_test.sh
run_step "release tag guard" ./tool/release_tag_guard_test.sh
run_step "dev release and R2 publishing" ./tool/dev_release_test.sh
# GNU find/stat/tar only; the installer is Linux-only anyway.
if [[ "$(uname -s)" == Linux ]]; then
  run_step "Navis Dev Linux installer" ./tool/dev_install_linux_test.sh
else
  echo "[check] Skipping Navis Dev Linux installer: Linux-only."
fi
run_step "GitHub update publication" ./tool/github_release_test.sh
run_step "iOS release path" ./tool/ios_release_test.sh
run_step "macOS DMG wiring" ./tool/macos_dmg_test.sh
run_step "macOS notarization auth" ./tool/macos_notarize_test.sh
run_step "release notes failure guard" ./tool/release_notes_test.sh
run_step "native equalizer response" ./tool/equalizer_native_test.sh
run_step "Android repeat runner contract" ./tool/android_repeat_runner_test.sh
# Gradle compiles the Android app module; macOS hosts run no Android builds.
if [[ "$(uname -s)" != Darwin ]]; then
  run_step "Android repeat bridge JVM" ./tool/android_repeat_native_test.sh
else
  echo "[check] Skipping Android repeat bridge JVM: no Android builds on macOS hosts."
fi
run_step "Windows SQLite asset verification" python3 tool/sqlite3_windows_asset_test.py
run_step "diagnostics profile preparation" python3 tool/diagnostics_profile_test.py
run_step "auth lifecycle fixture options" python3 -m unittest tool.auth_lifecycle_fixture_server_test
run_step "live seek app identity guard" python3 tool/live_seek_stress_test.py
run_step "ReplayGain analyzer clamp rules" python3 tool/replaygain_boost_analyze_test.py
run_step "sync scenario preparation" python3 -m unittest tool.dev_sync_scenario_test
run_step "rescan harness filter read" python3 -m unittest tool.rescan_snapshot_diagnostics_test
run_step "sync diagnostics action attribution" python3 -m unittest tool.sync_diagnostics_action_test
run_step "libmpv Windows download fallback" run_cmake_script tool/libmpv_download_test.cmake
run_step "libmpv Linux bundle" run_cmake_script tool/libmpv_bundle_test.cmake
run_step "Linux app identity" run_cmake_script tool/linux_identity_test.cmake
run_step "format check" ./tool/dart_format.sh --check
run_step "code generation" dart run build_runner build
run_step "analyze" flutter analyze --no-fatal-infos
run_step "dead code" dart run tool/dead_code_check.dart
# A separate package: the root test run does not reach it.
run_step "tag reader tests" bash -c 'cd third_party/navis_tags && dart test'
# custom_lint is temporarily disabled pending analyzer/riverpod_lint compatibility
# run_step "custom lint" dart run custom_lint

# A missing native SQLite must fail the database suites, not skip them.
export NAVIS_REQUIRE_SQLITE=1

# One suite run covers the migration and critical suites too. CI=true adds coverage.
test_args=()
[[ "${CI:-false}" == "true" ]] && test_args+=(--coverage)
run_step_capture \
  "tests" \
  "${tmp_log_dir}/all-tests.log" \
  flutter test ${test_args[@]+"${test_args[@]}"}
assert_no_blocking_warnings "${tmp_log_dir}/all-tests.log"

echo "[check] All checks passed."
