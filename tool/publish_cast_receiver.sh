#!/usr/bin/env bash
# tool/publish_cast_receiver.sh — publish receiver/ to R2 (navis/cast-receiver/).
#
# Usage: ./tool/publish_cast_receiver.sh [--dry-run]
# Manual, not run on merge. Settings come from tool/release.env (R2_*), as for
# r2_publish.sh. Both files are served no-cache: one URL forever, so receiver.js
# must stay backward compatible (see docs/features/casting.md, Custom Cast receiver).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRY_RUN=false
case "${1:-}" in
  "") ;;
  --dry-run) DRY_RUN=true ;;
  *) sed -n '3,4p' "${BASH_SOURCE[0]}" | sed 's/^# //'; exit 1 ;;
esac

if [[ -f "${SCRIPT_DIR}/release.env" ]]; then
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/release.env"
fi
: "${R2_PREFIX:=navis}"
if [[ "${DRY_RUN}" != true ]]; then
  : "${R2_ACCOUNT_ID:?Set R2_ACCOUNT_ID in tool/release.env}"
  : "${R2_BUCKET:?Set R2_BUCKET in tool/release.env}"
  : "${R2_ACCESS_KEY_ID:?Set R2_ACCESS_KEY_ID in tool/release.env}"
  : "${R2_SECRET_ACCESS_KEY:?Set R2_SECRET_ACCESS_KEY in tool/release.env}"
fi
# shellcheck source=lib/r2_storage.sh
source "${SCRIPT_DIR}/lib/r2_storage.sh"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

dir="${SCRIPT_DIR}/../receiver"
# receiver.js first: a failed second PUT then leaves old HTML with new (compatible) JS.
for entry in "receiver.js:text/javascript; charset=utf-8" "index.html:text/html; charset=utf-8"; do
  name="${entry%%:*}"
  upload "${dir}/${name}" "cast-receiver/${name}" "${entry#*:}" "no-cache" "$(sha256sum "${dir}/${name}" | awk '{print $1}')"
done
[[ "${DRY_RUN}" == true ]] && echo "Dry run, nothing uploaded." || echo "Published: https://downloads.porthorion.com/${R2_PREFIX}/cast-receiver/index.html"
