#!/usr/bin/env bash
# Build and publish the Navis Dev APKs (one per ABI) and Linux x64 portable bundle
# on R2 (one release, one manifest, same build number). r2_publish.sh prunes dev
# builds older than three days once a listed build has verified, but keeps the newest.
# Usage: ./tool/dev_release.sh [--dry-run] [--unlisted [--own-risk]]
# Dry-run builds/signs locally and prints the remote PUT/VERIFY/DELETE plan.
# The release notes are the feat/fix/perf commit subjects since the live build.
# Needs a clean tree and a commit that is on github/dev. --unlisted uploads the
# build without touching the dev channel and may come from a branch.
# --own-risk lets --unlisted carry a newer database schema than github/dev. It is
# for a person at the keyboard, never for a timer.
# NAVIS_DEV_CHECK=<program>: gets the finished files as arguments; nothing is
# uploaded when it fails.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}/.."
PUBLISH_ARGS=()
UNLISTED=false
OWN_RISK=false
for arg in "$@"; do
  case "${arg}" in
    --dry-run) PUBLISH_ARGS+=(--dry-run) ;;
    --unlisted) UNLISTED=true ;;
    --own-risk) OWN_RISK=true ;;
    *) echo "Usage: ./tool/dev_release.sh [--dry-run] [--unlisted [--own-risk]]" >&2; exit 1 ;;
  esac
done
[[ "${OWN_RISK}" == false || "${UNLISTED}" == true ]] || { echo "Error: --own-risk only goes with --unlisted." >&2; exit 1; }
[[ "${UNLISTED}" == false ]] || PUBLISH_ARGS+=(--unlisted)
# Like release.sh, refuse debug signing before loading any secrets or building.
[[ -f android/key.properties ]] || {
  echo "Error: android/key.properties is required for Android releases." >&2; exit 1;
}
if [[ -f "${SCRIPT_DIR}/release.env" ]]; then
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/release.env"
fi

# Serialize the entire build/publish/cleanup on this coordinator, including
# different worktrees. The allocator has its own lock for manual dev APK builds.
# r2_publish.sh, run below, inherits the lock.
source "${SCRIPT_DIR}/lib/r2_storage.sh"
release_lock
# What is built must be a commit: the manifest names it.
COMMIT="$(git rev-parse HEAD)"
# Checked now and again right before publishing: a build takes long.
require_clean_commit() {
  local dirty head
  dirty="$(git status --porcelain)"
  head="$(git rev-parse HEAD)"
  [[ -z "${dirty}" ]] || { echo "Error: the working tree is not clean." >&2; exit 1; }
  [[ "${head}" == "${COMMIT}" ]] || { echo "Error: HEAD moved from ${COMMIT} to ${head} during this run." >&2; exit 1; }
}
require_clean_commit
git rev-parse --verify -q refs/remotes/github/dev >/dev/null || {
  echo "Error: github/dev is unknown; run 'git fetch github dev'." >&2; exit 1;
}
if [[ "${UNLISTED}" == true && "${OWN_RISK}" == false ]]; then
  schema_of() { sed -nE 's/^ *static const currentSchemaVersion = ([0-9]+);.*/\1/p'; }
  DATABASE=lib/src/database/navis_database.dart
  SCHEMA="$(schema_of < "${DATABASE}")"
  DEV_SCHEMA="$(git show "refs/remotes/github/dev:${DATABASE}" | schema_of)"
  [[ "${SCHEMA}" =~ ^[0-9]+$ && "${DEV_SCHEMA}" =~ ^[0-9]+$ ]] || {
    echo "Error: cannot read currentSchemaVersion here and on github/dev." >&2; exit 1;
  }
  (( SCHEMA <= DEV_SCHEMA )) || {
    echo "Error: database schema ${SCHEMA} is newer than ${DEV_SCHEMA} on github/dev. Whoever installs it cannot go back; --own-risk overrides." >&2
    exit 1
  }
fi

VERSION="$(sed -nE 's/^version: ([0-9]+\.[0-9]+\.[0-9]+)\+.*/\1/p' pubspec.yaml)"
[[ -n "${VERSION}" ]] || { echo "Error: cannot read pubspec version." >&2; exit 1; }
BUILD="$(python3 "${SCRIPT_DIR}/dev_build_number.py")"
TAG="v${VERSION}-dev.${BUILD}"
RELEASE_DIR="${HOME}/.cache/navis/dev-releases/${TAG}"
SYMBOLS_DIR="${RELEASE_DIR}/symbols"
mkdir -p "${SYMBOLS_DIR}" build/dev-releases
"${SCRIPT_DIR}/r2_publish.sh" check --tag="${TAG}" --channel=dev --build="${BUILD}" \
  "--commit=${COMMIT}" "--live-commit-out=${RELEASE_DIR}/live-commit" "${PUBLISH_ARGS[@]}"

# Release notes from commit subjects only. Without a live commit that HEAD
# descends from, or for a commit that is not public on github/dev, there are none.
LIVE_COMMIT="$(cat "${RELEASE_DIR}/live-commit")"
: > "${RELEASE_DIR}/subjects"
if [[ "${LIVE_COMMIT}" =~ ^[0-9a-f]{40}$ ]] && git merge-base --is-ancestor "${LIVE_COMMIT}" "${COMMIT}" 2>/dev/null &&
  git merge-base --is-ancestor "${COMMIT}" refs/remotes/github/dev; then
  git log --no-merges --no-show-signature --encoding=UTF-8 --format=%s "${LIVE_COMMIT}..${COMMIT}" \
    > "${RELEASE_DIR}/subjects"
fi
python3 - "${RELEASE_DIR}/subjects" > "${RELEASE_DIR}/notes.md" <<'PYNOTES'
import collections
import re
import sys
GROUPS = {'feat': 'New', 'perf': 'Faster', 'fix': 'Fixed'}
INTERNAL = {'ci', 'tool', 'test', 'docs', 'build', 'release', 'deps'}
# The update dialog turns these into links.
DOMAIN = re.compile(r'[\w-]\.(?:com|org|net|io|gg|dev|app|me|xyz)(?![\w-])', re.I)


def bare(text):
    """Without the trailing (#123) and (1.5.6) of a squash merge or release."""
    return re.sub(r'(\s*\((?:#[0-9]+|v?[0-9]+(?:\.[0-9]+)+)\))+\s*$', '', text).strip()


titles = {}  # title -> type, newest first
reverted = collections.Counter()  # newest first, so a revert is seen before its subject
with open(sys.argv[1], encoding='utf-8', errors='replace', newline='') as log:
    for subject in log.read().split('\n'):
        key = bare(subject)
        # git's title for the revert of a revert: the subject lands again.
        again = re.fullmatch(r'Reapply "(.*)"', key)
        if again and not reverted[key]:
            subject = again[1]
            key = bare(subject)
        if reverted[key]:
            reverted[key] -= 1
            continue
        revert = re.fullmatch(r'Revert "(.*)"', key)
        if revert:
            reverted[bare(revert[1])] += 1
            continue
        match = re.fullmatch(r'(feat|fix|perf)(?:\(([^()]*)\))?!?: (.+)', subject)
        if not match or INTERNAL & set(re.split(r'[,/ ]+', (match[2] or '').lower())):
            continue
        title = bare(match[3])
        title = title[:1].upper() + title[1:]
        # Nothing that could become a link, a mention or markup.
        if (not title or len(title) > 140 or not title.isprintable() or 'www.' in title.lower()
                or '://' in title or DOMAIN.search(title) or any(c in title for c in '@<>[]`\\')):
            continue
        titles.setdefault(title, match[1])
shown = list(titles.items())[:15]
blocks = []
for kind, heading in GROUPS.items():
    lines = [f'- {title}' for title, found in shown if found == kind]
    if lines:
        # Bold, not a heading: the update dialog only sizes paragraphs.
        blocks.append('\n'.join([f'**{heading}**', *lines]))
if len(titles) > len(shown):
    blocks.append(f'And {len(titles) - len(shown)} more.')
sys.stdout.reconfigure(encoding='utf-8')
print('\n\n'.join(blocks) or 'Small fixes and internal work.')
PYNOTES
PUBLISH_ARGS+=("--notes-file=${RELEASE_DIR}/notes.md")
echo "==> Building ${TAG}; symbols: ${SYMBOLS_DIR}"
NAVIS_APP_ID_SUFFIX=.dev NAVIS_APP_NAME='Navis Dev' NAVIS_ALLOW_DEBUG_SIGNED_RELEASE=0 \
  "${SCRIPT_DIR}/dev_app.sh" apk --target-platform=android-arm,android-arm64,android-x64 \
  --split-per-abi "--split-debug-info=${SYMBOLS_DIR}" "--build-number=${BUILD}" "--build-name=${VERSION}"
ABIS=(arm64-v8a armeabi-v7a x86_64)
APKS=()
for abi in "${ABIS[@]}"; do
  APKS+=("build/dev-releases/Navis-Dev-${VERSION}-${BUILD}-android-${abi}.apk")
  cp "build/app/outputs/flutter-apk/app-${abi}-sideload-release.apk" "${APKS[-1]}"
done

# Apply release.sh's metadata and signer checks before any remote write. Never
# print key.properties or passwords; keytool gets its password via environment.
SDK_DIR="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-${HOME}/Android/Sdk}}"
TOOLS_DIR="$(find "${SDK_DIR}/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1)"
[[ -x "${TOOLS_DIR}/aapt" && -x "${TOOLS_DIR}/apksigner" ]] || {
  echo "Error: Android aapt/apksigner build tools are required." >&2; exit 1;
}
STORE_FILE="$(sed -n 's/^storeFile=//p' android/key.properties)"
STORE_PASSWORD="$(sed -n 's/^storePassword=//p' android/key.properties)"
KEY_ALIAS="$(sed -n 's/^keyAlias=//p' android/key.properties)"
[[ -n "${STORE_FILE}" && -n "${STORE_PASSWORD}" && -n "${KEY_ALIAS}" ]] || {
  echo "Error: incomplete Android signing properties." >&2; exit 1;
}
[[ "${STORE_FILE}" == /* ]] || STORE_FILE="${SCRIPT_DIR}/../android/app/${STORE_FILE}"
EXPECTED_CERT="$(STORE_PASSWORD="${STORE_PASSWORD}" keytool -list -v -keystore "${STORE_FILE}" \
  -storepass:env STORE_PASSWORD -alias "${KEY_ALIAS}" 2>/dev/null \
  | awk -F': ' '/SHA256:/{gsub(":", "", $2); print tolower($2); exit}')"
for APK in "${APKS[@]}"; do
  BADGING="$("${TOOLS_DIR}/aapt" dump badging "${APK}")"
  APK_PACKAGE="$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<< "${BADGING}")"
  APK_CODE="$(sed -n "s/^package:.* versionCode='\([^']*\)'.*/\1/p" <<< "${BADGING}")"
  APK_VERSION="$(sed -n "s/^package:.* versionName='\([^']*\)'.*/\1/p" <<< "${BADGING}")"
  # Sidecar builds carry Gradle's "-sidecar" versionNameSuffix; the updater
  # ignores that label when comparing versions.
  [[ "${APK_PACKAGE}" == com.navis.app.navis.dev && "${APK_CODE}" == "${BUILD}" \
    && ( "${APK_VERSION}" == "${VERSION}" || "${APK_VERSION}" == "${VERSION}-sidecar" ) ]] || {
    echo "Error: ${APK##*/} package/version metadata does not match the release plan." >&2; exit 1;
  }
  ACTUAL_CERT="$("${TOOLS_DIR}/apksigner" verify --print-certs "${APK}" \
    | awk '/SHA-256 digest/{print tolower($NF); exit}')"
  [[ -n "${EXPECTED_CERT}" && "${EXPECTED_CERT}" == "${ACTUAL_CERT}" ]] || {
    echo "Error: ${APK##*/} release signer mismatch." >&2; exit 1;
  }
done

# Linux x64 Navis Dev bundle, built in the Ubuntu container into its own bundle
# dir (never build/linux/x64/release/bundle, which the stable launcher runs).
# The name makes r2_publish.sh file it under the linuxBundle manifest key, so
# the Linux Navis Dev self-updates from the same dev manifest as the phone.
LINUX_TAR="build/dev-releases/Navis-Dev-${VERSION}-${BUILD}-linux.tar.gz"
LINUX_SYMBOLS="${PWD}/build/dev-releases/${TAG}/symbols-linux"
rm -rf "${LINUX_TAR}" "navis-dev-v${VERSION}-linux.tar.gz" "${LINUX_SYMBOLS}"
echo "==> Building the Linux bundle for ${TAG}"
NAVIS_APP_ID_SUFFIX=.dev NAVIS_APP_NAME='Navis Dev' \
  "${SCRIPT_DIR}/dev_app.sh" linux-bundle --version="v${VERSION}" "--build-name=${VERSION}" \
  "--build-number=${BUILD}" "--split-debug-info=${LINUX_SYMBOLS}"
[[ -f "navis-dev-v${VERSION}-linux.tar.gz" ]] || {
  echo "Error: the Linux build produced no navis-dev-v${VERSION}-linux.tar.gz." >&2; exit 1;
}
mv "navis-dev-v${VERSION}-linux.tar.gz" "${LINUX_TAR}"
if [[ -d "${LINUX_SYMBOLS}" ]]; then rm -rf "${SYMBOLS_DIR}/linux"; mv "${LINUX_SYMBOLS}" "${SYMBOLS_DIR}/linux"; fi
rmdir "build/dev-releases/${TAG}" 2>/dev/null || true
# Like the APK metadata check: the bundle must be Navis Dev for this build.
LINUX_CHECK="$(mktemp -d)"
trap 'rm -rf "${LINUX_CHECK}"' EXIT
LINUX_ID=com.navis.app.navis.dev
tar -xzf "${LINUX_TAR}" -C "${LINUX_CHECK}" "./navis" "./data/${LINUX_ID}.desktop" ./data/flutter_assets/version.json 2>/dev/null \
  && grep -qaF "${LINUX_ID}" "${LINUX_CHECK}/navis" \
  && [[ "$(jq -r '"\(.version) \(.build_number)"' "${LINUX_CHECK}/data/flutter_assets/version.json")" == "${VERSION} ${BUILD}" ]] || {
  echo "Error: Linux bundle identity/version does not match the dev release plan (${LINUX_ID}, ${VERSION}+${BUILD})." >&2; exit 1;
}
if [[ -n "${NAVIS_DEV_CHECK:-}" ]]; then
  "${NAVIS_DEV_CHECK}" "${APKS[@]}" "${LINUX_TAR}" || { echo "Error: NAVIS_DEV_CHECK refused the files." >&2; exit 1; }
fi
require_clean_commit
"${SCRIPT_DIR}/r2_publish.sh" publish --tag="${TAG}" --channel=dev --build="${BUILD}" \
  "--commit=${COMMIT}" "${PUBLISH_ARGS[@]}" "${APKS[@]}" "${LINUX_TAR}"
for APK in "${APKS[@]}"; do
  echo "APK download URL: https://downloads.porthorion.com/${R2_PREFIX:-navis}/releases/${TAG}/$(basename "${APK}")"
done
echo "Linux download URL: https://downloads.porthorion.com/${R2_PREFIX:-navis}/releases/${TAG}/$(basename "${LINUX_TAR}")"
