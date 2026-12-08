#!/usr/bin/env bash
# Self-test for tool/test_shards.sh on a fixture tree.
set -euo pipefail

script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_shards.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/navis-shards-XXXXXX")"
trap 'rm -rf "${tmp}"' EXIT
export NAVIS_SHARDS_ROOT="${tmp}"
mkdir -p "${tmp}/test/a" "${tmp}/test/helpers"
mk() { seq "$2" >"${tmp}/$1"; }
mk test/root_test.dart 1
mk test/a/big_test.dart 50
mk test/a/mid_test.dart 20
mk test/a/tie_b_test.dart 5
mk test/a/tie_a_test.dart 5
mk test/helpers/not_a_suite.dart 99

fail() { echo "test_shards_test: $*" >&2; exit 1; }
want() { [[ "$("${script}" "$1" "$2")" == "$3" ]] || fail "shard $2/$1: got [$("${script}" "$1" "$2")]"; }

# Ranked: big, mid, tie_a, tie_b, root; helpers/ is not a suite.
want 2 0 $'test/a/big_test.dart\ntest/a/tie_a_test.dart\ntest/root_test.dart'
want 2 1 $'test/a/mid_test.dart\ntest/a/tie_b_test.dart'
"${script}" --check 2 >/dev/null || fail "--check 2 should pass"
"${script}" --check 5 >/dev/null || fail "--check 5 should pass"
if "${script}" --check 6 >/dev/null 2>&1; then fail "--check 6 must fail on an empty bucket"; fi
if "${script}" 2 2 >/dev/null 2>&1; then fail "index out of range must fail"; fi
if "${script}" 0 0 >/dev/null 2>&1; then fail "zero shards must fail"; fi
echo 'test_shards_test: ok'
