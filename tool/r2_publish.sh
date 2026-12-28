#!/usr/bin/env bash
# tool/r2_publish.sh — publish Navis update artifacts and a signed manifest to R2.
#
# Navis 1.5.0+ reads https://downloads.porthorion.com/navis/channels/<channel>/manifest.json.
# See docs/release/release-r2.md for the bucket layout, manifest schema and key handling.
#
# Usage:
#   ./tool/r2_publish.sh publish --tag=<vX.Y.Z> --channel=<stable|dev|staging> [--notes-file=<md>] FILE...
#   ./tool/r2_publish.sh verify  --channel=<stable|dev|staging>
#   ./tool/r2_publish.sh check   --tag=<vX.Y.Z> --channel=<stable|dev|staging>
#   ./tool/r2_publish.sh point   --tag=<vX.Y.Z-dev.N> --channel=dev [--back [--delete=<tag>]] [--dry-run]
# publish/check also accept --build=<int>; dev/staging tags can be
# vX.Y.Z-<channel>.<build>. publish accepts --dry-run: it signs locally and prints
# the remote operations.
# On dev, publish/check also take --commit=<full sha> (added to the signed manifest)
# and --unlisted (upload and store the manifest, never write the channel or prune).
# A listed build needs a commit on github/dev that contains the live build's commit.
# check accepts --live-commit-out=<file>: the commit of the live manifest, if any.
#
# point makes an already uploaded dev build the current one by copying its stored
# manifest (releases/<tag>/manifest.dev.json) to the channel. It needs a higher
# build than the live one, or a lower one with --back.
#
# Once verified, publishing or pointing a unique dev tag deletes dev builds older
# than three days, except the one live before, the three newest below the live one
# and any a channel manifest names. point --back never prunes; with --delete=<tag>
# it removes that build, which must be the one it moves away from.
#
# publish uploads each FILE to navis/releases/<tag>/ (never overwriting a different
# file), rewrites SHA256SUMS, then signs and uploads the channel manifest last, and
# finally runs verify. Re-running the same publish is safe: identical files are skipped.
# Publishing more files for the tag the channel already points at (for example the
# Windows installer after the Linux run) adds them to that manifest.
# verify downloads the public manifest, checks its signature against the key pinned in
# lib/src/utils/constants.dart, and checks every asset's size and SHA-256.
# check runs publish's preconditions only (settings, signing key, channel order);
# release.sh runs it before building and tagging.
#
# Settings come from tool/release.env: R2_ACCOUNT_ID, R2_BUCKET, R2_PREFIX,
# R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY, NAVIS_UPDATE_SIGNING_KEY (publish and check).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUBLIC_BASE="https://downloads.porthorion.com"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/lib/r2_tags.sh"

usage() {
  sed -n '7,11p' "${BASH_SOURCE[0]}" | sed 's/^# //'
  exit 1
}

MODE="${1:-}"
[[ "${MODE}" =~ ^(publish|verify|check|point)$ ]] || usage
shift

TAG=""
CHANNEL=""
NOTES_FILE=""
BUILD=""
DRY_RUN=false
PUBLISH_GITHUB=false
MANIFEST_OUT=""
CHECKSUMS_OUT=""
COMMIT=""
UNLISTED=false
BACK=false
DELETE=false
DELETE_TAG=""
LIVE_COMMIT_OUT=""
FILES=()
for arg in "$@"; do
  case "${arg}" in
    --tag=*) TAG="${arg#--tag=}" ;;
    --channel=*) CHANNEL="${arg#--channel=}" ;;
    --build=*) BUILD="${arg#--build=}" ;;
    --dry-run) DRY_RUN=true ;;
    --github) PUBLISH_GITHUB=true ;;
    --manifest-out=*) MANIFEST_OUT="${arg#--manifest-out=}" ;;
    --checksums-out=*) CHECKSUMS_OUT="${arg#--checksums-out=}" ;;
    --commit=*) COMMIT="${arg#--commit=}" ;;
    --unlisted) UNLISTED=true ;;
    --back) BACK=true ;;
    --delete=*) DELETE=true; DELETE_TAG="${arg#--delete=}" ;;
    --live-commit-out=*) LIVE_COMMIT_OUT="${arg#--live-commit-out=}" ;;
    --notes-file=*) NOTES_FILE="${arg#--notes-file=}" ;;
    --*) echo "Unknown option: ${arg}" >&2; usage ;;
    *) FILES+=("${arg}") ;;
  esac
done

# Before any upload, so that neither R2 nor GitHub (--github) gets it.
for file in "${FILES[@]}"; do
  [[ "${file}" != *-windows.zip ]] || {
    echo "Error: not publishing ${file##*/}: portable Windows updaters up to 1.5.5 would delete the user's files. Publish the installer." >&2; exit 1;
  }
done

[[ "${CHANNEL}" =~ ^(stable|dev|staging)$ ]] || { echo "Error: --channel must be lowercase letters (stable, dev, staging)." >&2; exit 1; }

if [[ "${MODE}" != verify ]]; then
  navis_r2_valid_tag "${TAG}" "${CHANNEL}" || {
    echo "Error: --tag must be vX.Y.Z (or vX.Y.Z-${CHANNEL}.<build> off stable)." >&2; exit 1;
  }
  if [[ "${TAG}" =~ -(dev|staging)\. ]]; then
    tag_build="${TAG##*.}"
    [[ -z "${BUILD}" || "${BUILD}" == "${tag_build}" ]] || {
      echo "Error: --build must match the tag's build number." >&2; exit 1;
    }
    BUILD="${tag_build}"
  fi
fi
[[ -z "${BUILD}" || ( "${BUILD}" =~ ^[1-9][0-9]{0,9}$ && "${BUILD}" -lt 2100000000 ) ]] || {
  echo "Error: --build must be a positive Android versionCode below 2100000000." >&2; exit 1;
}
[[ -z "${COMMIT}" || ( "${MODE}" =~ ^(publish|check)$ && "${CHANNEL}" == dev && "${COMMIT}" =~ ^[0-9a-f]{40}$ ) ]] || {
  echo "Error: --commit takes a full commit sha on a dev publish or check." >&2; exit 1;
}
[[ "${UNLISTED}" == false || ( "${MODE}" =~ ^(publish|check)$ && "${CHANNEL}" == dev && "${TAG}" == *-dev.* ) ]] || {
  echo "Error: --unlisted requires publish on a unique dev build tag." >&2; exit 1;
}
[[ "${BACK}" == false || "${MODE}" == point ]] || { echo "Error: --back belongs to point." >&2; exit 1; }
[[ "${DELETE}" == false || "${BACK}" == true ]] || { echo "Error: --delete belongs to point --back." >&2; exit 1; }
[[ "${DELETE}" == false || "${DELETE_TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-dev\.[1-9][0-9]*$ ]] || {
  echo "Error: --delete= needs a unique dev build tag." >&2; exit 1;
}
[[ -z "${LIVE_COMMIT_OUT}" || "${MODE}" == check ]] || { echo "Error: --live-commit-out belongs to check." >&2; exit 1; }
[[ "${MODE}" != point || ( "${CHANNEL}" == dev && "${TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-dev\.[1-9][0-9]*$ ) ]] || {
  echo "Error: point requires --channel=dev and a unique dev build tag." >&2; exit 1;
}

if [[ -f "${SCRIPT_DIR}/release.env" ]]; then
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/release.env"
fi
: "${R2_PREFIX:=navis}"
PUBLIC_ROOT="${PUBLIC_BASE}/${R2_PREFIX}"
MANIFEST_KEY="channels/${CHANNEL}/manifest.json"

for tool in curl jq openssl sha256sum base64 python3; do
  command -v "${tool}" >/dev/null || { echo "Error: '${tool}' is required." >&2; exit 1; }
done

WORK_DIR="$(mktemp -d)"
PRUNING=""
LEFTOVER="What is left goes with a later prune."
[[ "${DELETE}" == false ]] || LEFTOVER="To finish the delete, run the same command again."
trap 'status=$?
  [[ -z "${PRUNING}" || "${status}" == 0 ]] || echo "Error: cleanup failed, but ${PRUNING} is published and verified on dev. ${LEFTOVER}" >&2
  rm -rf "${WORK_DIR}"' EXIT

# The Ed25519 public key the app trusts (base64 of the raw 32 bytes).
pinned_public_key() {
  # dart format may wrap the value onto the next line.
  grep -A1 'updateSigningPublicKey *=' "${SCRIPT_DIR}/../lib/src/utils/constants.dart" \
    | grep -o "'[A-Za-z0-9+/=]*'" | head -1 | tr -d "'"
}

# Writes a PEM public key for openssl from a base64 raw Ed25519 key.
write_public_pem() {
  local raw_b64="$1" out="$2"
  {
    echo "-----BEGIN PUBLIC KEY-----"
    { printf '\x30\x2a\x30\x05\x06\x03\x2b\x65\x70\x03\x21\x00'; echo -n "${raw_b64}" | base64 -d; } | base64
    echo "-----END PUBLIC KEY-----"
  } > "${out}"
}

# ─── S3 API helpers (curl SigV4; R2 region is "auto") ───────────────────────
# shellcheck source=lib/r2_storage.sh
source "${SCRIPT_DIR}/lib/r2_storage.sh"

# Prints the sha256 recorded on an existing object, "none" when the object is
# absent, or fails on any other response.
remote_sha256() {
  local headers status
  headers="$(s3_curl -I "$(s3_url "$1")")"
  status="$(echo "${headers}" | head -1 | awk '{print $2}')"
  case "${status}" in
    200) echo "${headers}" | tr -d '\r' | awk -F': ' 'tolower($1)=="x-amz-meta-sha256"{print $2}' | grep . || echo "unknown" ;;
    404) echo "none" ;;
    *) echo "Error: HEAD $1 returned ${status}" >&2; return 1 ;;
  esac
}

content_type_for() {
  case "$1" in
    *.apk) echo "application/vnd.android.package-archive" ;;
    *.exe) echo "application/vnd.microsoft.portable-executable" ;;
    *.zip) echo "application/zip" ;;
    *.dmg) echo "application/x-apple-diskimage" ;;
    *.deb) echo "application/vnd.debian.binary-package" ;;
    *.tar.gz) echo "application/gzip" ;;
    *) echo "application/octet-stream" ;;
  esac
}

# Manifest asset key for a release file name (install mode plus architecture).
asset_key_for() {
  case "$1" in
    *-android-arm64-v8a.apk) echo "androidApk-arm64-v8a" ;;
    *-android-armeabi-v7a.apk) echo "androidApk-armeabi-v7a" ;;
    *-android-x86_64.apk) echo "androidApk-x86_64" ;;
    *.apk) echo "androidApk" ;;
    *-windows-installer.exe) echo "windowsInstaller" ;;
    # No key for *-windows.zip: portable updaters up to 1.5.5 read windowsPortable and
    # delete the whole app folder, with any files the user keeps in it.
    *-macos.zip) echo "macosBundle" ;;
    *-ios-sideload.ipa) echo "iosSideload" ;;
    *-linux-amd64.deb) echo "linuxDeb-amd64" ;;
    *-linux-arm64.deb) echo "linuxDeb-arm64" ;;
    *-linux-x86_64.rpm) echo "linuxRpm-x86_64" ;;
    # Never linuxPortable: in-app updaters up to 1.5.5 read it and delete the user's files.
    *-linux.tar.gz) echo "linuxBundle" ;;
    *) echo "" ;;
  esac
}

# The first-install DMG sits next to the macosBundle zip: uploaded and listed in
# SHA256SUMS, never in the manifest (the updater installs the zip). Prints its
# checksum line from the object already on R2; $1 is a manifest payload file.
dmg_sum_line() {
  local url name sha
  url="$(jq -r '.assets.macosBundle.url // empty' "$1")"
  [[ -n "${url}" ]] || return 0
  name="$(basename "${url%.zip}.dmg")"
  sha="$(remote_sha256 "releases/$(jq -r '.tag // empty' "$1")/${name}")" || return 1
  if [[ "${sha}" == none || "${sha}" == unknown ]]; then
    echo "Warning: ${name} has no sha256 on R2; it is not listed in SHA256SUMS." >&2
  else
    printf '%s  %s\n' "${sha}" "${name}"
  fi
}

semver_core() { local v="${1#v}"; v="${v%%[-+]*}"; echo "${v}"; }
# Succeeds when $1 > $2 (semver core).
semver_gt() {
  [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" == "$1" ]]
}

# Every asset of a manifest payload answers with its signed size and SHA-256.
check_assets() {
  jq -e '.assets | length > 0' "$1" >/dev/null || { echo "Error: manifest lists no assets." >&2; return 1; }
  local failed=0 key url sha size
  while IFS=$'\t' read -r key url sha size; do
    if [[ "${url}" != "${PUBLIC_ROOT}/"* ]]; then
      echo "    ${key}: FAIL url is not under ${PUBLIC_ROOT}/"; failed=1; continue
    fi
    # The query string bypasses the edge cache so the origin object is checked.
    if ! curl -sSf "${url}?verify=$(date +%s)" -o "${WORK_DIR}/asset"; then
      echo "    ${key}: FAIL not downloadable"; failed=1; continue
    fi
    local got_sha got_size
    got_sha="$(sha256sum "${WORK_DIR}/asset" | awk '{print $1}')"
    got_size="$(stat -c %s "${WORK_DIR}/asset")"
    if [[ "${got_sha}" == "${sha}" && "${got_size}" == "${size}" ]]; then
      echo "    ${key}: OK (${size} bytes)"
    else
      echo "    ${key}: FAIL sha/size mismatch"; failed=1
    fi
    rm -f "${WORK_DIR}/asset"
  done < <(jq -r '.assets | to_entries[] | [.key, .value.url, .value.sha256, (.value.size|tostring)] | @tsv' "$1")
  [[ "${failed}" == "0" ]] || { echo "Error: verification failed." >&2; return 1; }
}

verify() {
  local pinned
  pinned="$(pinned_public_key)"
  [[ -n "${pinned}" ]] || { echo "Error: updateSigningPublicKey not found in constants.dart" >&2; return 1; }
  write_public_pem "${pinned}" "${WORK_DIR}/pinned.pem"

  echo "==> Verifying ${PUBLIC_ROOT}/${MANIFEST_KEY}"
  curl -sSf -H 'Cache-Control: no-cache' "${PUBLIC_ROOT}/${MANIFEST_KEY}?v=$(date +%s)" -o "${WORK_DIR}/envelope.json"
  jq -r '.payload' "${WORK_DIR}/envelope.json" | base64 -d > "${WORK_DIR}/verify-payload.json"
  jq -r '.signature' "${WORK_DIR}/envelope.json" | base64 -d > "${WORK_DIR}/verify-sig.bin"
  openssl pkeyutl -verify -pubin -inkey "${WORK_DIR}/pinned.pem" -rawin \
    -in "${WORK_DIR}/verify-payload.json" -sigfile "${WORK_DIR}/verify-sig.bin" >/dev/null \
    || { echo "Error: manifest signature does not verify against the pinned key." >&2; return 1; }
  echo "    signature OK"

  local payload_channel
  payload_channel="$(jq -r '.channel' "${WORK_DIR}/verify-payload.json")"
  [[ "${payload_channel}" == "${CHANNEL}" ]] || { echo "Error: manifest channel is ${payload_channel}" >&2; return 1; }
  echo "    version $(jq -r '.version' "${WORK_DIR}/verify-payload.json"), channel ${payload_channel}"

  check_assets "${WORK_DIR}/verify-payload.json"
  echo "==> Verified."
}

# shellcheck source=lib/github_release.sh
source "${SCRIPT_DIR}/lib/github_release.sh"
if [[ "${PUBLISH_GITHUB}" == true && "${CHANNEL}" != stable ]]; then
  echo 'Error: --github requires the stable channel.' >&2; exit 1
fi
export_verified_metadata() {
  if [[ -n "${MANIFEST_OUT}" ]]; then cp "${WORK_DIR}/envelope.json" "${MANIFEST_OUT}"; fi
  if [[ -n "${CHECKSUMS_OUT}" ]]; then
    { jq -r '.assets | to_entries[] | "\(.value.sha256)  \(.value.url | split("/") | last)"' \
        "${WORK_DIR}/verify-payload.json"; dmg_sum_line "${WORK_DIR}/verify-payload.json"; } \
      | sort -k2 > "${CHECKSUMS_OUT}"
  fi
}
if [[ "${MODE}" == "verify" ]]; then
  verify
  if [[ "${PUBLISH_GITHUB}" == true ]]; then
    navis_github_verify_manifest "$(jq -r '.tag' "${WORK_DIR}/verify-payload.json")" "${WORK_DIR}/envelope.json"
  fi
  export_verified_metadata
  exit 0
fi
if [[ "${PUBLISH_GITHUB}" == true ]]; then
  navis_github_preflight "${TAG}" true
  gh release view "${TAG}" --repo "${NAVIS_GITHUB_REPO:-Porthorion/Navis}" --json tagName >/dev/null 2>&1 || {
    echo 'Error: create the initial GitHub release with release.sh before mirroring additions.' >&2; exit 1;
  }
fi

# ─── Publish ────────────────────────────────────────────────────────────────
[[ "${MODE}" == check || "${MODE}" == point ]] || (( ${#FILES[@]} > 0 )) || { echo "Error: no files given." >&2; exit 1; }
: "${R2_ACCOUNT_ID:?Set R2_ACCOUNT_ID in tool/release.env}"
: "${R2_BUCKET:?Set R2_BUCKET in tool/release.env}"
: "${R2_ACCESS_KEY_ID:?Set R2_ACCESS_KEY_ID in tool/release.env}"
: "${R2_SECRET_ACCESS_KEY:?Set R2_SECRET_ACCESS_KEY in tool/release.env}"
if [[ "${MODE}" != point ]]; then
: "${NAVIS_UPDATE_SIGNING_KEY:?Set NAVIS_UPDATE_SIGNING_KEY in tool/release.env}"
[[ -r "${NAVIS_UPDATE_SIGNING_KEY}" ]] || { echo "Error: cannot read ${NAVIS_UPDATE_SIGNING_KEY}" >&2; exit 1; }

# Refuse to sign with a key the app does not trust.
SIGNING_PUB="$(openssl pkey -in "${NAVIS_UPDATE_SIGNING_KEY}" -pubout -outform DER | tail -c 32 | base64)"
if [[ "${SIGNING_PUB}" != "$(pinned_public_key)" ]]; then
  echo "Error: NAVIS_UPDATE_SIGNING_KEY does not match updateSigningPublicKey in constants.dart." >&2
  exit 1
fi
fi

VERSION="$(semver_core "${TAG}")"

# Read origin and authenticate the current manifest before using its build,
# tag or assets for ordering, merging or cleanup. Only 404 means absent.
read_manifest() {
  local object="$1" channel="$2" out="$3" status
  status="$(s3_curl -o "${WORK_DIR}/read-envelope.json" -w '%{http_code}' "$(s3_url "${object}")")"
  if [[ "${status}" == 404 ]]; then
    printf '{}\n' > "${out}"
    return
  fi
  [[ "${status}" == 200 ]] || { echo "Error: reading ${object} returned ${status}." >&2; return 1; }
  jq -er '.payload' "${WORK_DIR}/read-envelope.json" | base64 -d > "${out}"
  jq -er '.signature' "${WORK_DIR}/read-envelope.json" | base64 -d > "${WORK_DIR}/read-sig.bin"
  write_public_pem "$(pinned_public_key)" "${WORK_DIR}/pinned.pem"
  openssl pkeyutl -verify -pubin -inkey "${WORK_DIR}/pinned.pem" -rawin \
    -in "${out}" -sigfile "${WORK_DIR}/read-sig.bin" >/dev/null || {
      echo "Error: ${object} is not signed by the pinned key." >&2; return 1;
    }
  jq -e --arg channel "${channel}" \
    '.schema == 1 and .channel == $channel and (.version | type == "string")
     and (.tag | type == "string") and (.assets | type == "object")
     and all(.assets[]; type == "object" and (.url | type == "string"))
     and (.build == null or (.build | type == "number" and . >= 0 and . == floor))' \
    "${out}" >/dev/null || { echo "Error: ${object} is malformed or not for the ${channel} channel." >&2; return 1; }
}
read_channel_manifest() { read_manifest "channels/$1/manifest.json" "$1" "$2"; }

# Right before the channel PUT: it must still be what this run started from.
channel_unchanged() {
  read_channel_manifest "${CHANNEL}" "${WORK_DIR}/now-payload.json"
  cmp -s "${WORK_DIR}/current-payload.json" "${WORK_DIR}/now-payload.json" || {
    echo "Error: the ${CHANNEL} channel changed during this run; not overwriting it." >&2; return 1;
  }
}

# The one rule for a build that becomes the listed one: its commit is on
# github/dev and does not leave the live build's commit behind. Reads
# current-payload.json. With $2=back only the first half; --unlisted needs neither.
require_commit() {
  local commit="$1" live repo="${SCRIPT_DIR}/.."
  [[ "${commit}" =~ ^[0-9a-f]{40}$ ]] || {
    echo "Error: a listed dev build needs --commit, the full sha it was built from." >&2; return 1;
  }
  git -C "${repo}" merge-base --is-ancestor "${commit}" refs/remotes/github/dev || {
    echo "Error: ${commit} is not on github/dev." >&2; return 1;
  }
  [[ "${2:-}" != back ]] || return 0
  live="$(jq -r '.commit // empty' "${WORK_DIR}/current-payload.json")"
  [[ -z "${live}" ]] ||
    { [[ "${live}" =~ ^[0-9a-f]{40}$ ]] && git -C "${repo}" merge-base --is-ancestor "${live}" "${commit}"; } || {
      echo "Error: ${commit} does not contain the live build's commit ${live}." >&2; return 1;
    }
}

# ─── Pruning old dev builds ─────────────────────────────────────────────────
# Deletes only keys that prune listed itself, under releases/<dev tag>/.
delete_object() {
  if [[ "${DRY_RUN}" == true ]]; then
    echo "DRY-RUN DELETE ${R2_PREFIX}/$1 (after new manifest verifies)"
  else
    echo "==> Deleting ${R2_PREFIX}/$1"
    s3_curl --fail -X DELETE "$(s3_url "$1")" -o /dev/null
  fi
}

# Appends to $2 the keys of the flat folder $1 or, with $3=folders, the names of
# the folders right under $1. S3 ListObjectsV2 is XML: parsed with Python's
# standard library, including pagination, rather than a new AWS CLI dependency.
list_r2() {
  local prefix="$1" out="$2" mode="${3:-files}" token="" page=0
  while :; do
    page=$((page + 1))
    local list_args=(--get)
    [[ -z "${token}" ]] || list_args+=(--data-urlencode "continuation-token=${token}")
    [[ "${mode}" != folders ]] || list_args+=(--data-urlencode 'delimiter=/')
    list_args+=(--data-urlencode 'list-type=2' --data-urlencode "prefix=${prefix}")
    s3_curl --fail "${list_args[@]}" \
      "https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com/${R2_BUCKET}" -o "${WORK_DIR}/list.xml"
    python3 - "${WORK_DIR}/list.xml" "${prefix}" "${out}" "${WORK_DIR}/token" "${mode}" <<'PYXML'
import re
import sys
import xml.etree.ElementTree as ET
xml, prefix, out_path, token_path, mode = sys.argv[1:]
root = ET.parse(xml).getroot()
ns = '{http://s3.amazonaws.com/doc/2006-03-01/}'
if root.tag != f'{ns}ListBucketResult' or root.findtext(f'{ns}IsTruncated') not in ('true', 'false'):
    raise ValueError('Invalid S3 listing response')
safe = '[A-Za-z0-9._-]+'
with open(out_path, 'a') as out:
    if mode == 'folders':
        for node in root.findall(f'{ns}CommonPrefixes/{ns}Prefix'):
            folder = node.text or ''
            name = folder.removeprefix(prefix)
            if not folder.startswith(prefix) or not name.endswith('/') or name.count('/') != 1:
                raise ValueError('Unexpected folder outside the releases namespace')
            # Any other name is not one of ours and stays.
            if re.fullmatch(safe, name[:-1]):
                out.write(name[:-1] + '\n')
    else:
        for node in root.findall(f'{ns}Contents/{ns}Key'):
            key = node.text or ''
            name = key.removeprefix(prefix)
            # curl would resolve a dot segment to another folder.
            if not key.startswith(prefix) or name in ('.', '..') or not re.fullmatch(safe, name):
                raise ValueError('Unexpected object outside the flat dev release namespace')
            out.write(key + '\n')
truncated = root.findtext(f'{ns}IsTruncated') == 'true'
token = root.findtext(f'{ns}NextContinuationToken') or ''
if truncated and not token:
    raise ValueError('Missing S3 continuation token')
with open(token_path, 'w') as out:
    out.write(token if truncated else '')
PYXML
    token="$(cat "${WORK_DIR}/token")"
    [[ -n "${token}" ]] || break
    [[ "${page}" -lt 100 ]] || { echo "Error: too many cleanup pages." >&2; return 1; }
  done
}

# Prints the tags in file $2 that are dev builds numbered by dev_build_number.py's
# clock and more than $1 seconds old by that number.
clock_builds() {
  python3 -B - "${SCRIPT_DIR}" "$1" "$2" <<'PYAGE'
import re
import sys
import time
sys.path.insert(0, sys.argv[1])
from dev_build_number import EPOCH, OFFSET
for tag in open(sys.argv[3]).read().split('\n'):
    match = re.fullmatch(r'v[0-9]+\.[0-9]+\.[0-9]+-dev\.([1-9][0-9]*)', tag)
    if not match:
        continue
    build = int(match[1])
    if build < OFFSET:
        print(f'==> Keeping {tag}: not a clock build number.', file=sys.stderr)
    elif time.time() - (EPOCH + build - OFFSET) > int(sys.argv[2]):
        print(tag)
    else:
        print(f'==> Keeping {tag}: not old enough.', file=sys.stderr)
PYAGE
}

# Deletes dev builds older than three days, or with $1 the one just withdrawn.
# Kept: what was live before this run and what any channel manifest names.
# DEV_PLAN stands in for the dev channel in a dry run. Every step that cannot be
# read stops the script (errexit), so never call this from a condition.
prune() {
  local withdrawn="${1:-}" releases="${R2_PREFIX}/releases/" tag channel key named newest=""
  : > "${WORK_DIR}/folders"
  if [[ -n "${withdrawn}" ]]; then
    printf '%s\n' "${withdrawn}" > "${WORK_DIR}/folders"
    clock_builds -2100000000 "${WORK_DIR}/folders" > "${WORK_DIR}/candidates"
  else
    list_r2 "${releases}" "${WORK_DIR}/folders" folders
    clock_builds 259200 "${WORK_DIR}/folders" > "${WORK_DIR}/candidates"
    # After a quiet spell, or with a wrong clock, age alone would take them all.
    newest="$(sed -nE 's/^v[0-9]+\.[0-9]+\.[0-9]+-dev\.([1-9][0-9]*)$/\1 &/p' "${WORK_DIR}/folders" \
      | awk -v live="${BUILD}" '$1 + 0 < live + 0' | sort -k1,1nr | awk 'NR <= 3 {print $2}')"
  fi
  : > "${WORK_DIR}/delete-keys"
  while IFS= read -r tag; do
    if [[ -z "${withdrawn}" && "${tag}" == "${PREVIOUS_TAG}" ]]; then
      echo "==> Keeping ${tag}: it was live before this run."
      continue
    fi
    if grep -qxF -- "${tag}" <<< "${newest}"; then
      echo "==> Keeping ${tag}: one of the three newest builds below the live one."
      continue
    fi
    list_r2 "${releases}${tag}/" "${WORK_DIR}/delete-keys"
  done < "${WORK_DIR}/candidates"
  # Read the channels last, right before deleting.
  for channel in stable dev staging; do
    if [[ "${DRY_RUN}" == true && "${channel}" == dev ]]; then
      cp "${DEV_PLAN}" "${WORK_DIR}/guard-${channel}.json"
    else
      read_channel_manifest "${channel}" "${WORK_DIR}/guard-${channel}.json"
    fi
  done
  [[ "$(jq -r '.tag' "${WORK_DIR}/guard-dev.json")" == "${TAG}" ]] || {
    echo "Error: dev manifest changed before cleanup; no objects deleted." >&2; return 1;
  }
  while IFS= read -r tag; do
    named="$(jq -s --arg tag "${tag}" \
      'any(.[]; .tag == $tag or any(.assets[]?; .url | contains("/releases/\($tag)/")))' \
      "${WORK_DIR}"/guard-{stable,dev,staging}.json)"
    if [[ "${named}" != false ]]; then
      echo "==> Keeping ${tag}: a channel manifest names it."
      [[ -z "${withdrawn}" ]] || { echo "Error: a channel manifest names ${tag}; nothing deleted." >&2; return 1; }
      continue
    fi
    while IFS= read -r key; do
      [[ "${key}" != "${releases}${tag}/"* ]] || delete_object "${key#"${R2_PREFIX}/"}"
    done < "${WORK_DIR}/delete-keys"
  done < "${WORK_DIR}/candidates"
}

# Runs after a verified publish or point on dev.
cleanup() {
  # A withdraw names what goes, so it needs no memory of the build before.
  if [[ -z "${1:-}" && "${PREVIOUS_TAG}" == "${TAG}" ]]; then
    echo "==> ${TAG} was already live, so the build before it is unknown: nothing pruned."
    return
  fi
  [[ "${DRY_RUN}" == true ]] || PRUNING="${TAG}"
  prune "$@"
  PRUNING=""
}

# Copies the stored, already signed manifest of an uploaded build to the channel.
point() {
  local stored="releases/${TAG}/manifest.dev.json" live_build live_version rerun=false
  read_manifest "${stored}" dev "${WORK_DIR}/target.json"
  [[ "$(cat "${WORK_DIR}/target.json")" != '{}' ]] || { echo "Error: ${TAG} has no stored manifest." >&2; return 1; }
  cp "${WORK_DIR}/read-envelope.json" "${WORK_DIR}/stored-envelope.json"
  jq -e --arg tag "${TAG}" --argjson build "${BUILD}" '.tag == $tag and .build == $build' \
    "${WORK_DIR}/target.json" >/dev/null || { echo "Error: ${stored} is not the manifest of ${TAG}." >&2; return 1; }
  read_channel_manifest dev "${WORK_DIR}/current-payload.json"
  live_build="$(jq -r '.build // 0' "${WORK_DIR}/current-payload.json")"
  live_version="$(jq -r '.version // empty' "${WORK_DIR}/current-payload.json")"
  PREVIOUS_TAG="$(jq -r '.tag // empty' "${WORK_DIR}/current-payload.json")"
  if [[ "${DELETE}" == true ]]; then
    printf '%s\n' "${DELETE_TAG}" > "${WORK_DIR}/delete-tag"
    [[ -n "$(clock_builds -2100000000 "${WORK_DIR}/delete-tag")" ]] || {
      echo "Error: ${DELETE_TAG} cannot be deleted: not a clock-numbered dev build." >&2; return 1;
    }
    # The channel is already on the target: an earlier run stopped while deleting.
    [[ "${PREVIOUS_TAG}" != "${TAG}" ]] || rerun=true
  fi
  if [[ "${rerun}" == true ]]; then
    (( ${DELETE_TAG##*.} > BUILD )) || { echo "Error: --delete needs a higher build than ${TAG}." >&2; return 1; }
  elif [[ "${BACK}" == true ]]; then
    (( BUILD < live_build )) || { echo "Error: --back needs a build lower than the live ${live_build}." >&2; return 1; }
    [[ "${DELETE}" == false || "${DELETE_TAG}" == "${PREVIOUS_TAG}" ]] || {
      echo "Error: ${DELETE_TAG} is not the live build; that is ${PREVIOUS_TAG}." >&2; return 1;
    }
    require_commit "$(jq -r '.commit // empty' "${WORK_DIR}/target.json")" back
  else
    (( BUILD > live_build )) || { echo "Error: build is not higher than the live ${live_build}; use --back to go back." >&2; return 1; }
    ! semver_gt "${live_version}" "$(semver_core "${TAG}")" || {
      echo "Error: dev is at ${live_version}; installed apps would not take ${TAG}." >&2; return 1;
    }
    require_commit "$(jq -r '.commit // empty' "${WORK_DIR}/target.json")"
  fi
  check_assets "${WORK_DIR}/target.json"
  if [[ "${rerun}" == false ]]; then
    channel_unchanged
    upload "${WORK_DIR}/stored-envelope.json" "${MANIFEST_KEY}" "application/json" "no-cache" \
      "$(sha256sum "${WORK_DIR}/stored-envelope.json" | awk '{print $1}')"
  fi
  if [[ "${DRY_RUN}" == true ]]; then
    echo "DRY-RUN VERIFY ${PUBLIC_ROOT}/${MANIFEST_KEY} -> ${TAG} (after PUT)"
  else
    verify
    cmp -s "${WORK_DIR}/envelope.json" "${WORK_DIR}/stored-envelope.json" || {
      echo "Error: the live manifest differs from the stored one of ${TAG}." >&2; return 1;
    }
  fi
  DEV_PLAN="${WORK_DIR}/target.json"
  if [[ "${BACK}" == false ]]; then
    cleanup
  elif [[ "${DELETE}" == true ]]; then
    cleanup "${DELETE_TAG}"
  fi
}
if [[ "${CHANNEL}" == dev && "${MODE}" != check ]]; then release_lock; fi
if [[ "${MODE}" == point ]]; then
  point
  exit 0
fi

read_channel_manifest "${CHANNEL}" "${WORK_DIR}/current-payload.json"
current_version="$(jq -r '.version // empty' "${WORK_DIR}/current-payload.json")"
PREVIOUS_TAG="$(jq -r '.tag // empty' "${WORK_DIR}/current-payload.json")"
if [[ -n "${current_version}" ]]; then
  if [[ "${current_version}" != "${VERSION}" ]] && ! semver_gt "${VERSION}" "${current_version}"; then
    echo "Error: ${CHANNEL} is already at ${current_version}; refusing to publish ${VERSION}." >&2
    exit 1
  fi
  current_build="$(jq -r '.build // 0' "${WORK_DIR}/current-payload.json")"
  if [[ "${CHANNEL}" != stable && "${current_version}" == "${VERSION}" && "${current_build}" -gt 0 ]]; then
    if [[ -z "${BUILD}" || "${BUILD}" -lt "${current_build}" ||
          ( "${BUILD}" == "${current_build}" && "${TAG}" != "${PREVIOUS_TAG}" ) ]]; then
      echo "Error: ${CHANNEL} already has build ${current_build}; refusing a non-increasing build." >&2
      exit 1
    fi
  fi
fi

# What this run knows about the tag already: the channel's manifest when it names
# the tag and, on dev, the manifest stored beside its files, which wins (it is
# written first).
printf '{}\n' > "${WORK_DIR}/known.json"
if [[ "${CHANNEL}" == dev ]]; then
  read_manifest "releases/${TAG}/manifest.dev.json" dev "${WORK_DIR}/known.json"
  jq -e --arg tag "${TAG}" '. == {} or .tag == $tag' "${WORK_DIR}/known.json" >/dev/null || {
    echo "Error: the stored manifest under ${TAG} is for another tag." >&2; exit 1;
  }
fi
if [[ "${PREVIOUS_TAG}" == "${TAG}" ]]; then
  jq -s '.[1] * .[0]' "${WORK_DIR}/known.json" "${WORK_DIR}/current-payload.json" > "${WORK_DIR}/merged.json"
  mv "${WORK_DIR}/merged.json" "${WORK_DIR}/known.json"
fi
if [[ "${CHANNEL}" == dev ]]; then
  known_commit="$(jq -r '.commit // empty' "${WORK_DIR}/known.json")"
  [[ -z "${COMMIT}" || -z "${known_commit}" || "${COMMIT}" == "${known_commit}" ]] || {
    echo "Error: ${TAG} was built from ${known_commit}, not ${COMMIT}." >&2; exit 1;
  }
  COMMIT="${COMMIT:-${known_commit}}"
  if [[ "${UNLISTED}" == false ]]; then require_commit "${COMMIT}"; fi
fi

if [[ "${MODE}" == "check" ]]; then
  [[ -z "${LIVE_COMMIT_OUT}" ]] || jq -r '.commit // empty' "${WORK_DIR}/current-payload.json" > "${LIVE_COMMIT_OUT}"
  echo "==> R2 publish preconditions OK for ${TAG} on ${CHANNEL}."
  exit 0
fi

# A release is often published in several runs (one per package or host): keep
# the assets already known for this tag and add the new ones.
# A manifest from an older copy of this script can still carry these two keys.
ASSETS_JSON="$(jq -c '(.assets // {}) | (if has("linuxPortable") then {linuxBundle: .linuxPortable} + . else . end) | del(.linuxPortable, .windowsPortable)' \
  "${WORK_DIR}/known.json")"
if [[ "${ASSETS_JSON}" != '{}' ]]; then
  echo "==> Adding to the existing ${TAG} manifest ($(jq -r 'keys | join(", ")' <<< "${ASSETS_JSON}"))"
fi
for file in "${FILES[@]}"; do
  name="$(basename "${file}")"
  key="$(asset_key_for "${name}")"
  if [[ -z "${key}" && "${name}" != *-macos.dmg ]]; then
    echo "==> Skipping ${name} (no updater install mode)"
    continue
  fi
  sha="$(sha256sum "${file}" | awk '{print $1}')"
  size="$(stat -c %s "${file}")"
  object="releases/${TAG}/${name}"
  existing="$(remote_sha256 "${object}")"
  if [[ "${existing}" == "none" ]]; then
    echo "==> Uploading ${name} (${size} bytes)"
    upload "${file}" "${object}" "$(content_type_for "${name}")" "public, max-age=31536000, immutable" "${sha}"
  elif [[ "${existing}" == "${sha}" ]]; then
    echo "==> ${name} already uploaded, skipping"
  else
    echo "Error: ${object} already exists with different content; release files are never overwritten." >&2
    exit 1
  fi
  [[ -n "${key}" ]] || continue   # download-only DMG: uploaded, not in the manifest
  ASSETS_JSON="$(jq -c --arg k "${key}" --arg url "${PUBLIC_ROOT}/${object}" --arg sha "${sha}" --argjson size "${size}" \
    '. + {($k): {url: $url, sha256: $sha, size: $size}}' <<< "${ASSETS_JSON}")"
done
[[ "${ASSETS_JSON}" != '{}' ]] || { echo "Error: no updater assets among the given files." >&2; exit 1; }

# SHA256SUMS lists every asset of the tag, so it changes as runs add assets.
printf '{"tag": "%s", "assets": %s}\n' "${TAG}" "${ASSETS_JSON}" > "${WORK_DIR}/sums-input.json"
{ jq -r '.assets | to_entries[] | "\(.value.sha256)  \(.value.url | split("/") | last)"' \
    "${WORK_DIR}/sums-input.json"; dmg_sum_line "${WORK_DIR}/sums-input.json"; } \
  | sort -k2 > "${WORK_DIR}/SHA256SUMS"
SUMS_NAME="SHA256SUMS"
[[ "${CHANNEL}" == "stable" ]] || SUMS_NAME="SHA256SUMS.${CHANNEL}"
upload "${WORK_DIR}/SHA256SUMS" "releases/${TAG}/${SUMS_NAME}" "text/plain; charset=utf-8" "no-cache" \
  "$(sha256sum "${WORK_DIR}/SHA256SUMS" | awk '{print $1}')"

NOTES=""
if [[ -n "${NOTES_FILE}" ]]; then
  NOTES="$(cat "${NOTES_FILE}")"
elif [[ "${CHANNEL}" == dev ]]; then
  NOTES="$(jq -r '.notes // empty' "${WORK_DIR}/known.json")"
fi
jq -cn \
  --arg channel "${CHANNEL}" --arg version "${VERSION}" --arg tag "${TAG}" \
  --arg published "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg notes "${NOTES}" \
  --arg notes_url "${NAVIS_RELEASE_NOTES_URL:-}" --argjson assets "${ASSETS_JSON}" \
  --argjson build "${BUILD:-null}" --arg commit "${COMMIT}" \
  '{schema: 1, channel: $channel, version: $version, tag: $tag, published_at: $published, assets: $assets}
   + (if $build == null then {} else {build: $build} end)
   + (if $notes == "" then {} else {notes: $notes} end)
   + (if $notes_url == "" then {} else {notes_url: $notes_url} end)
   + (if $commit == "" then {} else {commit: $commit} end)' \
  > "${WORK_DIR}/payload.json"
openssl pkeyutl -sign -inkey "${NAVIS_UPDATE_SIGNING_KEY}" -rawin \
  -in "${WORK_DIR}/payload.json" -out "${WORK_DIR}/payload.sig"
jq -cn --arg payload "$(base64 -w0 "${WORK_DIR}/payload.json")" --arg signature "$(base64 -w0 "${WORK_DIR}/payload.sig")" \
  '{payload: $payload, signature: $signature}' > "${WORK_DIR}/manifest.json"

# Files before manifests: none names a file that does not check out.
[[ "${DRY_RUN}" == true ]] || check_assets "${WORK_DIR}/payload.json"
# Stored beside the files (and before the channel moves) for `point`.
if [[ "${CHANNEL}" == dev ]]; then
  upload "${WORK_DIR}/manifest.json" "releases/${TAG}/manifest.dev.json" "application/json" "no-cache" \
    "$(sha256sum "${WORK_DIR}/manifest.json" | awk '{print $1}')"
fi
if [[ "${UNLISTED}" == true ]]; then
  if [[ "${DRY_RUN}" == true ]]; then
    echo "==> Unlisted dry run: nothing uploaded; ${MANIFEST_KEY} would stay unchanged."
  else
    echo "==> Unlisted: ${TAG} is uploaded; ${MANIFEST_KEY} is unchanged."
  fi
  exit 0
fi

echo "==> Publishing ${MANIFEST_KEY} -> ${TAG}"
channel_unchanged
upload "${WORK_DIR}/manifest.json" "${MANIFEST_KEY}" "application/json" "no-cache" \
  "$(sha256sum "${WORK_DIR}/manifest.json" | awk '{print $1}')"

if [[ "${DRY_RUN}" == true ]]; then
  echo "DRY-RUN VERIFY ${PUBLIC_ROOT}/${MANIFEST_KEY} -> ${TAG} (after PUT)"
else
  verify
  [[ "$(jq -r '.tag' "${WORK_DIR}/verify-payload.json")" == "${TAG}" ]] || {
    echo "Error: verified manifest does not point to ${TAG}; cleanup refused." >&2; exit 1;
  }
fi
if [[ "${CHANNEL}" == dev && "${TAG}" == *-dev.* ]]; then
  DEV_PLAN="${WORK_DIR}/payload.json"
  cleanup
fi

# Export only the fetched, authenticated envelope after every R2 asset verified.
if [[ "${DRY_RUN}" == false ]]; then
  export_verified_metadata
  if [[ "${PUBLISH_GITHUB}" == true ]]; then
    cp "${WORK_DIR}/envelope.json" "${WORK_DIR}/manifest.json"
    printf '%s\n' 'See the signed release notes in the Navis updater.' > "${WORK_DIR}/github-notes.md"
    navis_github_publish "${TAG}" false "${WORK_DIR}/github-notes.md" "${WORK_DIR}/manifest.json" \
      "${FILES[@]}" "${WORK_DIR}/SHA256SUMS"
  fi
elif [[ "${PUBLISH_GITHUB}" == true ]]; then
  echo "DRY-RUN GitHub upload ${TAG}: assets and verified manifest.json; compare manifest bytes"
fi
