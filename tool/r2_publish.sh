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
#   ./tool/r2_publish.sh point   --tag=<vX.Y.Z-dev.N> --channel=dev [--back] [--dry-run]
# publish/check also accept --build=<int>; dev/staging tags can be
# vX.Y.Z-<channel>.<build>. publish accepts --dry-run and --prune-previous
# (unique dev tags only). Dry-run signs locally and prints remote operations.
# On dev it also takes --commit=<full sha> (added to the signed manifest) and
# --unlisted (upload and store the manifest, never write the channel or prune).
#
# point makes an already uploaded dev build the current one by copying its stored
# manifest (releases/<tag>/manifest.dev.json) to the channel. It needs a higher
# build than the live one, or a lower one with --back.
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
PRUNE_PREVIOUS=false
PUBLISH_GITHUB=false
MANIFEST_OUT=""
CHECKSUMS_OUT=""
COMMIT=""
UNLISTED=false
BACK=false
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
    --prune-previous) PRUNE_PREVIOUS=true ;;
    --commit=*) COMMIT="${arg#--commit=}" ;;
    --unlisted) UNLISTED=true ;;
    --back) BACK=true ;;
    --notes-file=*) NOTES_FILE="${arg#--notes-file=}" ;;
    --*) echo "Unknown option: ${arg}" >&2; usage ;;
    *) FILES+=("${arg}") ;;
  esac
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
[[ "${PRUNE_PREVIOUS}" == false || ( "${MODE}" == publish && "${CHANNEL}" == dev && "${TAG}" == *-dev.* ) ]] || {
  echo "Error: --prune-previous requires publish on a unique dev build tag." >&2; exit 1;
}

[[ -z "${COMMIT}" || ( "${MODE}" == publish && "${CHANNEL}" == dev && "${COMMIT}" =~ ^[0-9a-f]{40}$ ) ]] || {
  echo "Error: --commit takes a full commit sha on a dev publish." >&2; exit 1;
}
[[ "${UNLISTED}" == false || ( "${MODE}" == publish && "${CHANNEL}" == dev && "${TAG}" == *-dev.* \
  && "${PRUNE_PREVIOUS}" == false ) ]] || {
  echo "Error: --unlisted requires publish on a unique dev build tag, without --prune-previous." >&2; exit 1;
}
[[ "${BACK}" == false || "${MODE}" == point ]] || { echo "Error: --back belongs to point." >&2; exit 1; }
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
trap 'rm -rf "${WORK_DIR}"' EXIT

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

# Deletes only keys enumerated from the previous dev release namespace.
delete_object() {
  if [[ "${DRY_RUN}" == true ]]; then
    echo "DRY-RUN DELETE ${R2_PREFIX}/$1 (after new manifest verifies)"
  else
    echo "==> Deleting ${R2_PREFIX}/$1"
    s3_curl --fail -X DELETE "$(s3_url "$1")" -o /dev/null
  fi
}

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
    *-windows.zip) echo "windowsPortable" ;;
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

# Copies the stored, already signed manifest of an uploaded build to the channel.
point() {
  local stored="releases/${TAG}/manifest.dev.json" live_build live_version
  # A dev release in flight would otherwise overwrite this a moment later.
  mkdir -p "${HOME}/.cache/navis/dev-releases"
  exec 9>"${HOME}/.cache/navis/dev-releases/release.lock"
  flock 9
  read_manifest "${stored}" dev "${WORK_DIR}/target.json"
  [[ "$(cat "${WORK_DIR}/target.json")" != '{}' ]] || { echo "Error: ${TAG} has no stored manifest." >&2; return 1; }
  cp "${WORK_DIR}/read-envelope.json" "${WORK_DIR}/stored-envelope.json"
  jq -e --arg tag "${TAG}" --argjson build "${BUILD}" '.tag == $tag and .build == $build' \
    "${WORK_DIR}/target.json" >/dev/null || { echo "Error: ${stored} is not the manifest of ${TAG}." >&2; return 1; }
  read_channel_manifest dev "${WORK_DIR}/current-payload.json"
  live_build="$(jq -r '.build // 0' "${WORK_DIR}/current-payload.json")"
  live_version="$(jq -r '.version // empty' "${WORK_DIR}/current-payload.json")"
  if [[ "${BACK}" == true ]]; then
    (( BUILD < live_build )) || { echo "Error: --back needs a build lower than the live ${live_build}." >&2; return 1; }
  else
    (( BUILD > live_build )) || { echo "Error: build is not higher than the live ${live_build}; use --back to go back." >&2; return 1; }
    ! semver_gt "${live_version}" "$(semver_core "${TAG}")" || {
      echo "Error: dev is at ${live_version}; installed apps would not take ${TAG}." >&2; return 1;
    }
  fi
  check_assets "${WORK_DIR}/target.json"
  upload "${WORK_DIR}/stored-envelope.json" "${MANIFEST_KEY}" "application/json" "no-cache" \
    "$(sha256sum "${WORK_DIR}/stored-envelope.json" | awk '{print $1}')"
  if [[ "${DRY_RUN}" == true ]]; then
    echo "DRY-RUN VERIFY ${PUBLIC_ROOT}/${MANIFEST_KEY} -> ${TAG} (after PUT)"
    return
  fi
  verify
  cmp -s "${WORK_DIR}/envelope.json" "${WORK_DIR}/stored-envelope.json" || {
    echo "Error: the live manifest differs from the stored one of ${TAG}." >&2; return 1;
  }
}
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

if [[ "${MODE}" == "check" ]]; then
  echo "==> R2 publish preconditions OK for ${TAG} on ${CHANNEL}."
  exit 0
fi

# A release is often published in several runs (one per package or host). When
# the channel already points at this tag, keep its assets and add the new ones.
ASSETS_JSON='{}'
if [[ "${PREVIOUS_TAG}" == "${TAG}" ]]; then
  # A manifest from an older copy of this script can still carry linuxPortable.
  ASSETS_JSON="$(jq -c '.assets | (if has("linuxPortable") then {linuxBundle: .linuxPortable} + . else . end) | del(.linuxPortable)' \
    "${WORK_DIR}/current-payload.json")"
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
[[ -n "${NOTES_FILE}" ]] && NOTES="$(cat "${NOTES_FILE}")"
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

# Stored beside the files (and before the channel moves) for `point`.
if [[ "${CHANNEL}" == dev ]]; then
  upload "${WORK_DIR}/manifest.json" "releases/${TAG}/manifest.dev.json" "application/json" "no-cache" \
    "$(sha256sum "${WORK_DIR}/manifest.json" | awk '{print $1}')"
fi
if [[ "${UNLISTED}" == true ]]; then
  if [[ "${DRY_RUN}" == true ]]; then
    echo "==> Unlisted dry run: nothing uploaded; ${MANIFEST_KEY} would stay unchanged."
  else
    check_assets "${WORK_DIR}/payload.json"
    echo "==> Unlisted: ${TAG} is uploaded; ${MANIFEST_KEY} is unchanged."
  fi
  exit 0
fi

echo "==> Publishing ${MANIFEST_KEY} -> ${TAG}"
upload "${WORK_DIR}/manifest.json" "${MANIFEST_KEY}" "application/json" "no-cache" \
  "$(sha256sum "${WORK_DIR}/manifest.json" | awk '{print $1}')"

# Cleanup is deliberately part of publishing, after verification. It has no
# standalone delete mode and never touches plain stable/shared release tags.
prune_previous() {
  [[ -n "${PREVIOUS_TAG}" && "${PREVIOUS_TAG}" != "${TAG}" ]] || return 0
  if [[ ! "${PREVIOUS_TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+-dev\.[1-9][0-9]*$ ]]; then
    echo "==> Keeping previous shared tag ${PREVIOUS_TAG}; only unique dev tags are pruned."
    return
  fi
  local prefix="${R2_PREFIX}/releases/${PREVIOUS_TAG}/" channel token="" page=0 key
  for channel in stable dev staging; do
    if [[ "${DRY_RUN}" == true && "${channel}" == dev ]]; then
      cp "${WORK_DIR}/payload.json" "${WORK_DIR}/guard.json"
    else
      read_channel_manifest "${channel}" "${WORK_DIR}/guard.json"
    fi
    if [[ "${channel}" == dev ]]; then
      [[ "$(jq -r '.tag' "${WORK_DIR}/guard.json")" == "${TAG}" ]] || {
        echo "Error: dev manifest changed before cleanup; no objects deleted." >&2; return 1;
      }
    fi
    local referenced
    referenced="$(jq -r --arg url "${PUBLIC_BASE}/${prefix}" --arg tag "${PREVIOUS_TAG}" \
      '.tag == $tag or any(.assets[]?; .url | startswith($url))' "${WORK_DIR}/guard.json")"
    if [[ "${referenced}" == true ]]; then
      echo "Error: ${channel} still references ${PREVIOUS_TAG}; no objects deleted." >&2; return 1
    fi
  done
  : > "${WORK_DIR}/delete-keys"
  # S3 ListObjectsV2 is XML. Parse with Python's standard library, including
  # pagination, rather than relying on a new AWS CLI dependency.
  while :; do
    page=$((page + 1))
    local list_args=(--get --data-urlencode 'list-type=2' --data-urlencode "prefix=${prefix}")
    [[ -z "${token}" ]] || list_args+=(--data-urlencode "continuation-token=${token}")
    s3_curl --fail "${list_args[@]}" \
      "https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com/${R2_BUCKET}" -o "${WORK_DIR}/list.xml"
    python3 - "${WORK_DIR}/list.xml" "${prefix}" "${WORK_DIR}/delete-keys" "${WORK_DIR}/token" <<'PYXML'
import sys
import xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
ns = '{http://s3.amazonaws.com/doc/2006-03-01/}'
if root.tag != f'{ns}ListBucketResult' or root.findtext(f'{ns}IsTruncated') not in ('true', 'false'):
    raise ValueError('Invalid S3 listing response')
with open(sys.argv[3], 'a') as out:
    for node in root.findall(f'{ns}Contents/{ns}Key'):
        key = node.text or ''
        name = key.removeprefix(sys.argv[2])
        if not key.startswith(sys.argv[2]) or not name or any(
            c not in 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-' for c in name
        ):
            raise ValueError('Unexpected object outside the flat dev release namespace')
        out.write(key + '\n')
truncated = root.findtext(f'{ns}IsTruncated') == 'true'
token = root.findtext(f'{ns}NextContinuationToken') or ''
if truncated and not token:
    raise ValueError('Missing S3 continuation token')
with open(sys.argv[4], 'w') as out:
    out.write(token if truncated else '')
PYXML
    token="$(cat "${WORK_DIR}/token")"
    [[ -n "${token}" ]] || break
    [[ "${page}" -lt 100 ]] || { echo "Error: too many cleanup pages." >&2; return 1; }
  done
  while IFS= read -r key; do
    delete_object "${key#"${R2_PREFIX}/"}"
  done < "${WORK_DIR}/delete-keys"
}

if [[ "${DRY_RUN}" == true ]]; then
  echo "DRY-RUN VERIFY ${PUBLIC_ROOT}/${MANIFEST_KEY} -> ${TAG} (after PUT)"
else
  verify
  [[ "$(jq -r '.tag' "${WORK_DIR}/verify-payload.json")" == "${TAG}" ]] || {
    echo "Error: verified manifest does not point to ${TAG}; cleanup refused." >&2; exit 1;
  }
fi
if [[ "${PRUNE_PREVIOUS}" == true ]]; then
  prune_previous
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
