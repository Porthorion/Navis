#!/usr/bin/env bash
# File-based test sharding for CI. package:test's own --shard-index deals out
# test CASES, so every shard still loads (compiles) nearly every file; dealing
# whole files keeps each shard's compile work to its own files.
#   tool/test_shards.sh <total> <index>   print shard <index>'s files, one per line
#   tool/test_shards.sh --check <total>   every file in exactly one bucket, none empty
# Files are ranked by line count (largest first, ties by path) and dealt
# round-robin, which balances the big suites across shards.
set -euo pipefail
cd "${NAVIS_SHARDS_ROOT:-$(dirname "${BASH_SOURCE[0]}")/..}"
export LC_ALL=C

all_files() { find test -name '*_test.dart' | sort; }

ranked() {
  all_files | while IFS= read -r f; do
    printf '%s\t%s\n' "$(wc -l <"$f" | tr -d ' ')" "$f"
  done | sort -t "$(printf '\t')" -k1,1nr -k2,2 | cut -f2
}

bucket() { ranked | awk -v n="$1" -v k="$2" '(NR - 1) % n == k'; }

die() { echo "test_shards: $*" >&2; exit 2; }
positive() { [[ "$1" =~ ^[1-9][0-9]*$ ]] || die "not a positive integer: $1"; }

if [[ "${1:-}" == --check ]]; then
  total="${2:-}"; positive "${total}"
  seen="$(for ((i = 0; i < total; i++)); do
    b="$(bucket "${total}" "${i}")"
    [[ -n "${b}" ]] || { echo "test_shards: bucket ${i} is empty" >&2; exit 1; }
    printf '%s\n' "${b}"
  done | sort)"
  [[ "${seen}" == "$(all_files)" ]] || { echo "test_shards: buckets do not cover every test file exactly once" >&2; exit 1; }
  echo "test_shards: ok (${total} buckets, $(all_files | wc -l | tr -d ' ') files)"
else
  total="${1:-}"; index="${2:-}"; positive "${total}"; [[ "${index}" =~ ^[0-9]+$ && "${index}" -lt "${total}" ]] || die "index must be 0..$((total - 1))"
  bucket "${total}" "${index}"
fi
