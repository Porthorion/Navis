#!/usr/bin/env bash
# Hermetic release tests: fake Flutter/Android tools and a local fake S3 store.
# No application, credentials, R2 requests or network publication are used.
set -euo pipefail
unset NAVIS_RELEASE_NOTES_URL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/r2_tags.sh"
fail() { echo "dev_release_test: $*" >&2; exit 1; }
tmp="$(mktemp -d "${TMPDIR:-/tmp}/navis-dev-release-test-XXXXXX")"
trap 'rm -rf "${tmp}"' EXIT

for channel in stable dev staging; do
  navis_r2_valid_tag v1.5.0 "${channel}" || fail "plain tag refused"
  for suffix in dev staging; do
    if navis_r2_valid_tag "v1.5.0-${suffix}.10501" "${channel}"; then
      [[ "${channel}" != stable ]] || fail "stable accepted build tag"
    else
      [[ "${channel}" == stable ]] || fail "channel build tag refused"
    fi
  done
  for tag in v1.5.0-beta.1 v1.5.0-dev.0 v1.5.0-dev.01 v1.5.0-dev.-1 v1.5.0-dev.1/evil v1.5; do
    if navis_r2_valid_tag "${tag}" "${channel}"; then fail "invalid tag ${tag}"; fi
  done
done
python3 - "${SCRIPT_DIR}" "${tmp}/counter" <<'PY'
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
import sys
import multiprocessing
sys.path.insert(0, sys.argv[1])
from dev_build_number import allocate_build, EPOCH, OFFSET, LIMIT
state = Path(sys.argv[2])
a = allocate_build(state, EPOCH)
b = allocate_build(state, EPOCH)
c = allocate_build(state, EPOCH - 100)
d = allocate_build(state, EPOCH + 86400)
assert a == OFFSET and b == a + 1 and c == b + 1 and d == OFFSET + 86400
with ProcessPoolExecutor(max_workers=4, mp_context=multiprocessing.get_context('fork')) as pool:
    values = list(pool.map(allocate_build, [state] * 16))
assert len(set(values)) == 16 and min(values) > d
(state / 'build-number').write_text(str(LIMIT - 1))
try:
    allocate_build(state, EPOCH)
except ValueError:
    pass
else:
    raise AssertionError('Android limit accepted')
print('build number: repeat, rollback, day boundary, concurrent allocation, Android limit OK')
PY
mkdir -p "${tmp}/repo/tool/lib" "${tmp}/repo/lib/src/utils" "${tmp}/bin" "${tmp}/store" "${tmp}/home"
cp "${SCRIPT_DIR}/r2_publish.sh" "${SCRIPT_DIR}/dev_release.sh" "${SCRIPT_DIR}/dev_app.sh" "${SCRIPT_DIR}/dev_build_number.py" "${tmp}/repo/tool/"
cp "${SCRIPT_DIR}/lib/"{r2_tags,r2_storage,github_release}.sh "${tmp}/repo/tool/lib/"
# A disposable key and pin, never the repository's real signing key.
openssl genpkey -algorithm ed25519 -out "${tmp}/test.pem" 2>/dev/null
pub="$(openssl pkey -in "${tmp}/test.pem" -pubout -outform DER | tail -c 32 | base64)"
printf "const updateSigningPublicKey = '%s';\n" "${pub}" > "${tmp}/repo/lib/src/utils/constants.dart"
export R2_ACCOUNT_ID=fake R2_BUCKET=bucket R2_PREFIX=navis R2_ACCESS_KEY_ID=fake R2_SECRET_ACCESS_KEY=fake
export NAVIS_UPDATE_SIGNING_KEY="${tmp}/test.pem"
export FAKE_STORE="${tmp}/store" FAKE_LOG="${tmp}/requests" FAKE_BUILD="${tmp}/build-number"
export PATH="${tmp}/bin:${PATH}" HOME="${tmp}/home"
cat > "${tmp}/bin/curl" <<'PY'
#!/usr/bin/env python3
import hashlib
import os
import json
import base64
from pathlib import Path
import shutil
import sys
from urllib.parse import urlparse
import xml.etree.ElementTree as ET
args = iter(sys.argv[1:])
method, outfile, upload, write_status, url, prefix, token = 'GET', None, None, False, '', '', ''
for arg in args:
    if arg in ('--aws-sigv4', '--user', '-H'):
        next(args)
    elif arg == '-o': outfile = next(args)
    elif arg == '-w': next(args); write_status = True
    elif arg == '-T': upload = next(args); method = 'PUT'
    elif arg == '-X': method = next(args)
    elif arg == '-I': method = 'HEAD'
    elif arg == '--data-urlencode':
        k, v = next(args).split('=', 1)
        if k == 'prefix': prefix = v
        if k == 'continuation-token': token = v
    elif arg.startswith('https://'): url = arg
u = urlparse(url)
key = u.path.lstrip('/')
if u.hostname.endswith('.r2.cloudflarestorage.com'):
    key = key.removeprefix('bucket/')
with open(os.environ['FAKE_LOG'], 'a') as log: log.write(f'{method} {key}\n')
store = Path(os.environ['FAKE_STORE'])
path = store / key
status, body = 200, b''
if prefix:
    root = ET.Element('ListBucketResult', xmlns='http://s3.amazonaws.com/doc/2006-03-01/')
    keys = sorted(str(p.relative_to(store)) for p in store.rglob('*')
                  if p.is_file() and str(p.relative_to(store)).startswith(prefix))
    # Two pages exercise pagination. Bad listing must never delete any key.
    if os.getenv('FAKE_BAD_LIST'): keys = ['navis/releases/current/evil.apk']
    page = keys[1:] if token else keys[:1]
    for k in page:
        entry = ET.SubElement(root, 'Contents')
        ET.SubElement(entry, 'Key').text = k
    more = len(keys) > 1 and not token
    ET.SubElement(root, 'IsTruncated').text = str(more).lower()
    if more: ET.SubElement(root, 'NextContinuationToken').text = 'next'
    body = ET.tostring(root)
elif method == 'PUT' and os.getenv('FAKE_FAIL_PUT') and key.endswith(os.environ['FAKE_FAIL_PUT']):
    status = 500
elif method == 'PUT':
    path.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(upload, path)
elif method == 'DELETE':
    path.unlink(missing_ok=True)
elif not path.exists(): status = 404
elif method == 'HEAD':
    body = f'HTTP/1.1 200 OK\r\nx-amz-meta-sha256: {hashlib.sha256(path.read_bytes()).hexdigest()}\r\n'.encode()
else:
    body = path.read_bytes()
    if os.getenv('FAKE_CHANGED_DEV') and key == 'navis/channels/dev/manifest.json' and u.hostname.endswith('.r2.cloudflarestorage.com'):
        payload = json.loads(base64.b64decode(json.loads(body)['payload']))
        if payload['tag'] == 'v1.5.0-dev.10502':
            body = Path(os.environ['FAKE_PREVIOUS']).read_bytes()
    if os.getenv('FAKE_FAIL_VERIFY') and u.hostname == 'downloads.porthorion.com' and key.endswith('.apk'):
        body = b'corrupt'
if os.getenv('FAKE_READ_ERROR') and key.startswith('navis/channels/'):
    status = 403
if method == 'HEAD' and status == 404: body = b'HTTP/1.1 404 Not Found\r\n'
if outfile: Path(outfile).write_bytes(body)
else: sys.stdout.buffer.write(body)
if write_status: print(status, end='')
if '--fail' in sys.argv or '-sSf' in sys.argv:
    if status >= 400: sys.exit(22)
PY
chmod +x "${tmp}/bin/curl"
cd "${tmp}/repo"
printf 'version: 1.5.0+10500\n' > pubspec.yaml
printf 'new apk bytes' > Navis-Dev-1.5.0-10502-arm64.apk
r2=./tool/r2_publish.sh
seed() {
  rm -rf "${FAKE_STORE}/navis"
  : > "${FAKE_LOG}"
  mkdir -p "${FAKE_STORE}/navis/channels/dev" "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501"
  printf 'old apk' > "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501/old.apk"
  printf 'old sums' > "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501/SHA256SUMS.dev"
  sign_seed dev v1.5.0-dev.10501 10501
}
sign_seed() {
  local channel="$1" tag="$2" build="$3"
  mkdir -p "${FAKE_STORE}/navis/channels/${channel}"
  jq -cn --arg channel "${channel}" --arg tag "${tag}" --argjson build "${build}" \
    '{schema:1,channel:$channel,version:"1.5.0",tag:$tag,build:$build,assets:{androidApk:{url:("https://downloads.porthorion.com/navis/releases/"+$tag+"/old.apk"),sha256:("a"*64),size:7}}}' > "${tmp}/payload"
  openssl pkeyutl -sign -inkey "${tmp}/test.pem" -rawin -in "${tmp}/payload" -out "${tmp}/signature"
  jq -cn --arg payload "$(base64 -w0 "${tmp}/payload")" --arg signature "$(base64 -w0 "${tmp}/signature")" \
    '{payload:$payload,signature:$signature}' > "${FAKE_STORE}/navis/channels/${channel}/manifest.json"
}
refused() {
  if "$@" > "${tmp}/refused.log" 2>&1; then fail "expected refusal: $*"; fi
}
seed
FAKE_READ_ERROR=1 refused "${r2}" check --channel=dev --tag=v1.5.0-dev.10502
refused "${r2}" check --channel=dev --tag=v1.5.0 --build=10501
refused "${r2}" check --channel=stable --tag=v1.5.0-dev.10502
refused "${r2}" check --channel=dev --tag=v1.5.0-dev.10502 --build=10503
refused "${r2}" check --channel=dev --tag=v1.5.0-dev.2100000000
refused "${r2}" check --channel=dev --tag=v1.5.0-dev.10500
refused "${r2}" check --channel=dev --tag=v1.4.9-dev.99999
"${r2}" check --channel=dev --tag=v1.5.0-dev.10501 >/dev/null # idempotent retry
"${r2}" check --channel=staging --tag=v1.5.0-staging.10502 >/dev/null
"${r2}" check --channel=staging --tag=v1.5.0-dev.10502 >/dev/null
"${r2}" check --channel=stable --tag=v1.5.0 >/dev/null
"${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --prune-previous --dry-run \
  Navis-Dev-1.5.0-10502-arm64.apk > "${tmp}/plan"
for object in releases/v1.5.0-dev.10502/Navis-Dev-1.5.0-10502-arm64.apk releases/v1.5.0-dev.10502/SHA256SUMS.dev channels/dev/manifest.json; do
  rg -Fq "DRY-RUN PUT navis/${object}" "${tmp}/plan" || fail "missing PUT ${object}"
done
for object in old.apk SHA256SUMS.dev; do
  rg -Fq "DRY-RUN DELETE navis/releases/v1.5.0-dev.10501/${object}" "${tmp}/plan" || fail "missing DELETE ${object}"
done
if rg -q '^(PUT|DELETE) ' "${FAKE_LOG}"; then fail 'dry-run mutated S3'; fi
cat "${tmp}/plan"
# Exercise the real publishing code against the fake store only: verification
# failure must retain the entire previous release; success prunes just that tag.
seed
FAKE_FAIL_VERIFY=1 refused "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --prune-previous Navis-Dev-1.5.0-10502-arm64.apk
if rg -q '^DELETE ' "${FAKE_LOG}"; then fail 'cleanup preceded verification'; fi
seed
export FAKE_PREVIOUS="${tmp}/previous-envelope"
cp "${FAKE_STORE}/navis/channels/dev/manifest.json" "${FAKE_PREVIOUS}"
FAKE_CHANGED_DEV=1 refused "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --prune-previous Navis-Dev-1.5.0-10502-arm64.apk
if rg -q '^DELETE ' "${FAKE_LOG}"; then fail 'deleted after channel changed'; fi
seed
"${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --prune-previous Navis-Dev-1.5.0-10502-arm64.apk > "${tmp}/publish"
[[ ! -f "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501/old.apk" ]] || fail 'old APK retained'
[[ ! -f "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501/SHA256SUMS.dev" ]] || fail 'old sums retained'
[[ -f "${FAKE_STORE}/navis/releases/v1.5.0-dev.10502/Navis-Dev-1.5.0-10502-arm64.apk" ]] || fail 'new APK removed'
manifest_build="$(jq -r .payload "${FAKE_STORE}/navis/channels/dev/manifest.json" | base64 -d | jq -r .build)"
[[ "${manifest_build}" == 10502 ]] || fail 'signed build missing'
# Changed bytes can never replace an immutable object, even in dry-run.
printf 'different bytes' > Navis-Dev-1.5.0-10502-arm64.apk
refused "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --dry-run Navis-Dev-1.5.0-10502-arm64.apk
seed
sign_seed staging v1.5.0-dev.10501 10501
refused "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --prune-previous --dry-run Navis-Dev-1.5.0-10502-arm64.apk
if rg -q '^DELETE ' "${FAKE_LOG}"; then fail 'deleted a referenced object'; fi
seed
FAKE_BAD_LIST=1 refused "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --prune-previous Navis-Dev-1.5.0-10502-arm64.apk
if rg -q '^DELETE ' "${FAKE_LOG}"; then fail 'deleted outside prefix'; fi
seed
sign_seed dev v1.5.0 10501
"${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --prune-previous --dry-run Navis-Dev-1.5.0-10502-arm64.apk > "${tmp}/shared"
rg -Fq 'Keeping previous shared tag v1.5.0' "${tmp}/shared" || fail 'shared tag not protected'
seed
jq '.signature = "invalid"' "${FAKE_STORE}/navis/channels/dev/manifest.json" > "${tmp}/forged"
cp "${tmp}/forged" "${FAKE_STORE}/navis/channels/dev/manifest.json"
refused "${r2}" check --channel=dev --tag=v1.5.0-dev.10502

# Stable publication still omits build and permits an identical retry.
seed
"${r2}" publish --channel=stable --tag=v1.5.0 --manifest-out="${tmp}/exported-manifest.json" --checksums-out="${tmp}/exported-sums" Navis-Dev-1.5.0-10502-arm64.apk > "${tmp}/stable"
cmp "${tmp}/exported-manifest.json" "${FAKE_STORE}/navis/channels/stable/manifest.json" || fail 'export differs from verified envelope'
jq -r .payload "${FAKE_STORE}/navis/channels/stable/manifest.json" | base64 -d | jq -e 'has("build") | not' >/dev/null || fail 'stable unexpectedly acquired build'
"${r2}" publish --channel=stable --tag=v1.5.0 Navis-Dev-1.5.0-10502-arm64.apk > "${tmp}/retry"
rg -Fq 'already uploaded, skipping' "${tmp}/retry" || fail 'identical retry replaced immutable bytes'
# The verify entry point compares the exact R2/GitHub bytes, using fake curl.
mkdir -p "${FAKE_STORE}/Porthorion/Navis/releases/download/v1.5.0"
cp "${FAKE_STORE}/navis/channels/stable/manifest.json" "${FAKE_STORE}/Porthorion/Navis/releases/download/v1.5.0/manifest.json"
"${r2}" verify --channel=stable --github > "${tmp}/mirror-verify"
cmp "${tmp}/exported-sums" "${FAKE_STORE}/navis/releases/v1.5.0/SHA256SUMS" || fail 'exported sums differ'
printf 'different envelope' > "${FAKE_STORE}/Porthorion/Navis/releases/download/v1.5.0/manifest.json"
refused "${r2}" verify --channel=stable --github
rg -q 'manifest bytes differ' "${tmp}/refused.log" || fail 'manifest mismatch was not detected'
# Installed updaters up to 1.5.5 read linuxPortable and delete the user's files, so
# the tarball is published as linuxBundle only, also when the tag is completed later.
seed
printf 'bundle bytes' > navis-v1.5.0-linux.tar.gz
printf 'deb bytes' > navis-v1.5.0-linux-amd64.deb
for channel in stable staging; do
  "${r2}" publish --channel="${channel}" --tag=v1.5.0 navis-v1.5.0-linux.tar.gz > "${tmp}/linux"
  jq -r .payload "${FAKE_STORE}/navis/channels/${channel}/manifest.json" | base64 -d \
    | jq -e '.assets | keys == ["linuxBundle"] and (.linuxBundle.url | endswith("/v1.5.0/navis-v1.5.0-linux.tar.gz"))' >/dev/null || fail "linux tarball key on ${channel}"
done
jq -r .payload "${FAKE_STORE}/navis/channels/stable/manifest.json" | base64 -d \
  | jq -c '.assets |= {linuxPortable: .linuxBundle}' > "${tmp}/payload"
openssl pkeyutl -sign -inkey "${tmp}/test.pem" -rawin -in "${tmp}/payload" -out "${tmp}/signature"
jq -cn --arg payload "$(base64 -w0 "${tmp}/payload")" --arg signature "$(base64 -w0 "${tmp}/signature")" \
  '{payload:$payload,signature:$signature}' > "${FAKE_STORE}/navis/channels/stable/manifest.json"
"${r2}" publish --channel=stable --tag=v1.5.0 navis-v1.5.0-linux-amd64.deb > "${tmp}/linux"
jq -r .payload "${FAKE_STORE}/navis/channels/stable/manifest.json" | base64 -d \
  | jq -e '.assets | keys == ["linuxBundle", "linuxDeb-amd64"]' >/dev/null || fail 'an older manifest carried linuxPortable over'
# The macOS DMG is uploaded and listed in SHA256SUMS, but never enters the signed manifest.
seed
printf 'zip bytes' > navis-v1.5.0-macos.zip
printf 'dmg bytes' > navis-v1.5.0-macos.dmg
"${r2}" publish --channel=stable --tag=v1.5.0 --checksums-out="${tmp}/dmg-sums" navis-v1.5.0-macos.zip navis-v1.5.0-macos.dmg > "${tmp}/dmg-publish"
[[ -f "${FAKE_STORE}/navis/releases/v1.5.0/navis-v1.5.0-macos.dmg" ]] || fail 'macOS DMG was not uploaded'
[[ -f "${FAKE_STORE}/navis/releases/v1.5.0/navis-v1.5.0-macos.zip" ]] || fail 'macOS zip was not uploaded'
jq -r .payload "${FAKE_STORE}/navis/channels/stable/manifest.json" | base64 -d > "${tmp}/dmg-manifest"
jq -e '.assets | keys == ["macosBundle"]' "${tmp}/dmg-manifest" >/dev/null || fail 'manifest must hold only the zip as macosBundle'
rg -q 'dmg' "${tmp}/dmg-manifest" && fail 'DMG leaked into the signed manifest'
rg -Fq "$(sha256sum navis-v1.5.0-macos.dmg | awk '{print $1}')  navis-v1.5.0-macos.dmg" "${FAKE_STORE}/navis/releases/v1.5.0/SHA256SUMS" || fail 'DMG missing from SHA256SUMS'
rg -Fq "$(sha256sum navis-v1.5.0-macos.zip | awk '{print $1}')  navis-v1.5.0-macos.zip" "${FAKE_STORE}/navis/releases/v1.5.0/SHA256SUMS" || fail 'zip missing from SHA256SUMS'
# An older manifest with no build retains the semver preflight behavior.
seed
jq 'del(.build)' "${tmp}/payload" > "${tmp}/legacy-payload"
openssl pkeyutl -sign -inkey "${tmp}/test.pem" -rawin -in "${tmp}/legacy-payload" -out "${tmp}/signature"
jq -cn --arg payload "$(base64 -w0 "${tmp}/legacy-payload")" --arg signature "$(base64 -w0 "${tmp}/signature")" \
  '{payload:$payload,signature:$signature}' > "${FAKE_STORE}/navis/channels/dev/manifest.json"
"${r2}" check --channel=dev --tag=v1.5.0-dev.10502 >/dev/null

# Signed commit, stored manifest, --unlisted and point, on real publishes.
channel="${FAKE_STORE}/navis/channels/dev/manifest.json"
releases="${FAKE_STORE}/navis/releases"
payload_of() { jq -r .payload "$1" | base64 -d; }
no_writes() { if rg -q '^(PUT|DELETE) ' "${FAKE_LOG}"; then fail "wrote to S3: $1"; fi; }
# refused_with <message> <command...>: refused for that reason, nothing written.
refused_with() {
  local message="$1"
  shift
  : > "${FAKE_LOG}"
  refused "$@"
  rg -Fq -- "${message}" "${tmp}/refused.log" || fail "expected '${message}' from $*: $(cat "${tmp}/refused.log")"
  no_writes "$*"
}
a=Navis-Dev-1.5.0-10502-android-arm64-v8a.apk
b=Navis-Dev-1.5.0-10502-android-armeabi-v7a.apk
printf 'arm64 bytes' > "${a}"
printf 'arm32 bytes' > "${b}"
seed
cp "${channel}" "${tmp}/before"
FAKE_FAIL_PUT="${b}" refused "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --unlisted "${a}" "${b}"
[[ ! -e "${releases}/v1.5.0-dev.10502/manifest.dev.json" ]] || fail 'manifest stored before every file was uploaded'
cmp "${tmp}/before" "${channel}" || fail 'interrupted unlisted publish moved the channel'
"${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --unlisted "${a}" "${b}" > "${tmp}/unlisted"
cmp "${tmp}/before" "${channel}" || fail 'unlisted publish moved the channel'
if rg -q '^DELETE |^PUT navis/channels/' "${FAKE_LOG}"; then fail 'unlisted publish pruned or wrote a channel'; fi
payload_of "${releases}/v1.5.0-dev.10502/manifest.dev.json" \
  | jq -e '.tag == "v1.5.0-dev.10502" and (.assets | keys == ["androidApk-arm64-v8a","androidApk-armeabi-v7a"])' >/dev/null || fail 'stored manifest wrong'
FAKE_FAIL_VERIFY=1 refused "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --unlisted "${a}" "${b}"
rg -Fq 'sha/size mismatch' "${tmp}/refused.log" || fail 'unlisted publish did not check the uploaded files'
: > "${FAKE_LOG}"
"${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --unlisted --dry-run "${a}" "${b}" > "${tmp}/unlisted-plan"
rg -Fq 'Unlisted dry run' "${tmp}/unlisted-plan" || fail 'unlisted dry-run claims an upload'
no_writes 'unlisted --dry-run'
refused_with '--unlisted requires' "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --unlisted --prune-previous "${a}"
refused_with '--unlisted requires' "${r2}" publish --channel=stable --tag=v1.5.0 --unlisted "${a}"
refused_with '--commit takes' "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --commit=abc "${a}"

# 10502 is uploaded, 10503 is published: go back, then forward again.
"${r2}" publish --channel=dev --tag=v1.5.0-dev.10503 "--commit=$(printf 'a%.0s' {1..40})" "${a}" > /dev/null
payload_of "${channel}" | jq -e '.commit == ("a" * 40)' >/dev/null || fail 'commit missing from the signed payload'
cmp "${channel}" "${releases}/v1.5.0-dev.10503/manifest.dev.json" || fail 'stored manifest differs from the channel'
stored_line="$(rg -n -m1 '^PUT .*10503/manifest.dev.json' "${FAKE_LOG}" | cut -d: -f1)"
channel_line="$(rg -n '^PUT navis/channels/dev/' "${FAKE_LOG}" | tail -1 | cut -d: -f1)"
[[ -n "${stored_line}" && "${stored_line}" -lt "${channel_line}" ]] || fail 'stored manifest not written before the channel'
point() { "${r2}" point --channel=dev "--tag=v1.5.0-dev.$1" "${@:2}"; }
refused_with 'not higher than the live' point 10503
refused_with 'not higher than the live' point 10502
refused_with 'lower than the live' point 10503 --back
: > "${FAKE_LOG}"
point 10502 --back --dry-run > "${tmp}/point-plan"
rg -Fq 'DRY-RUN PUT navis/channels/dev/manifest.json' "${tmp}/point-plan" || fail 'point dry-run has no plan'
no_writes 'point --dry-run'
point 10502 --back > "${tmp}/point"
cmp "${channel}" "${releases}/v1.5.0-dev.10502/manifest.dev.json" || fail 'point --back did not copy the stored bytes'
rg -Fq '==> Verified.' "${tmp}/point" || fail 'point did not verify'
refused_with 'lower than the live' point 10503 --back
point 10503 > /dev/null
cmp "${channel}" "${releases}/v1.5.0-dev.10503/manifest.dev.json" || fail 'point forward did not copy the stored bytes'
for tag in v1.5.0 v1.5.0-staging.10502; do
  refused_with 'unique dev build tag' "${r2}" point --channel=dev --tag="${tag}"
done
refused_with 'unique dev build tag' "${r2}" point --channel=staging --tag=v1.5.0-dev.10502
refused_with '--back belongs' "${r2}" check --channel=dev --tag=v1.5.0-dev.10504 --back
refused_with 'no stored manifest' point 10599 --back
mkdir -p "${releases}/v1.5.0-dev.10500"
cp "${releases}/v1.5.0-dev.10502/manifest.dev.json" "${releases}/v1.5.0-dev.10500/manifest.dev.json"
refused_with 'is not the manifest of' point 10500 --back
stored="${releases}/v1.5.0-dev.10502/manifest.dev.json"
cp "${stored}" "${tmp}/stored"
# resign <jq filter>: a stored manifest that differs but carries a valid signature.
resign() {
  payload_of "${tmp}/stored" | jq -c "$1" > "${tmp}/payload"
  openssl pkeyutl -sign -inkey "${tmp}/test.pem" -rawin -in "${tmp}/payload" -out "${tmp}/signature"
  jq -cn --arg payload "$(base64 -w0 "${tmp}/payload")" --arg signature "$(base64 -w0 "${tmp}/signature")" \
    '{payload:$payload,signature:$signature}' > "${stored}"
}
jq --arg p "$(payload_of "${tmp}/stored" | jq -c '.notes = "x"' | base64 -w0)" '.payload = $p' "${tmp}/stored" > "${stored}"
refused_with 'not signed by the pinned key' point 10502 --back
resign '.channel = "staging"'
refused_with 'not for the dev channel' point 10502 --back
resign '.assets = {}'
refused_with 'lists no assets' point 10502 --back
resign '.version = "1.4.0" | .build = 10503'
refused_with 'is not the manifest of' point 10502
cp "${tmp}/stored" "${stored}"
# An older version with a higher build would never be offered to anyone.
mkdir -p "${releases}/v1.4.0-dev.10600"
payload_of "${tmp}/stored" | jq -c '.version = "1.4.0" | .tag = "v1.4.0-dev.10600" | .build = 10600' > "${tmp}/payload"
openssl pkeyutl -sign -inkey "${tmp}/test.pem" -rawin -in "${tmp}/payload" -out "${tmp}/signature"
jq -cn --arg payload "$(base64 -w0 "${tmp}/payload")" --arg signature "$(base64 -w0 "${tmp}/signature")" \
  '{payload:$payload,signature:$signature}' > "${releases}/v1.4.0-dev.10600/manifest.dev.json"
refused_with 'would not take' "${r2}" point --channel=dev --tag=v1.4.0-dev.10600
printf 'arm32 bytez' > "${releases}/v1.5.0-dev.10502/${b}"
refused_with 'sha/size mismatch' point 10502 --back
rm "${releases}/v1.5.0-dev.10502/${b}"
refused_with 'not downloadable' point 10502 --back

# The one-command flow, using the actual dev_app script but fake build tools.
seed
refused ./tool/dev_release.sh --dry-run
rg -Fq 'android/key.properties is required' "${tmp}/refused.log" || fail 'signing preflight missing'
mkdir -p android "${tmp}/sdk/build-tools/1"
printf 'storeFile=fake\nstorePassword=fake\nkeyAlias=fake\n' > android/key.properties
export ANDROID_SDK_ROOT="${tmp}/sdk"
cat > "${tmp}/bin/flutter" <<'SHFLUTTER'
#!/usr/bin/env bash
set -euo pipefail
[[ "${NAVIS_ALLOW_DEBUG_SIGNED_RELEASE}" == 0 && "${NAVIS_APP_ID_SUFFIX}" == .dev && "${NAVIS_APP_NAME}" == 'Navis Dev' ]]
[[ "$*" != *--obfuscate* && "$*" == *--split-debug-info=* && "$*" == *--target-platform=android-arm* && "$*" == *--dart-define=NAVIS_UPDATE_CHANNEL=dev* ]]
echo "$*" >> "${FAKE_FLUTTER_LOG}"
for arg in "$@"; do
  case "${arg}" in --build-number=*) echo "${arg#--build-number=}" > "${FAKE_BUILD}" ;; esac
done
mkdir -p build/app/outputs/flutter-apk
if [[ "$*" == *--split-per-abi* ]]; then
  [[ "$*" == *--target-platform=android-arm,android-arm64,android-x64* ]]
  for abi in arm64-v8a armeabi-v7a x86_64; do
    printf 'fake apk %s' "${abi}" > "build/app/outputs/flutter-apk/app-${abi}-sideload-release.apk"
  done
else
  printf 'fake apk' > build/app/outputs/flutter-apk/app-sideload-release.apk
fi
SHFLUTTER
cat > "${tmp}/bin/keytool" <<'SHKEY'
#!/usr/bin/env bash
printf 'SHA256: aa:bb\n'
SHKEY
cat > "${tmp}/sdk/build-tools/1/apksigner" <<'SHSIGN'
#!/usr/bin/env bash
digest=aabb
[[ -z "${FAKE_BAD_SIGNER:-}" || "${!#}" != *-"${FAKE_BAD_SIGNER}".apk ]] || digest=ccdd
printf 'Signer #1 certificate SHA-256 digest: %s\n' "${digest}"
SHSIGN
cat > "${tmp}/sdk/build-tools/1/aapt" <<'SHAAPT'
#!/usr/bin/env bash
code="$(cat "${FAKE_BUILD}")"
[[ -z "${FAKE_BAD_CODE:-}" || "${!#}" != *-"${FAKE_BAD_CODE}".apk ]] || code=$((code + 2000))
printf "package: name='%s' versionCode='%s' versionName='1.5.0'\n" "${FAKE_PACKAGE:-com.navis.app.navis.dev}" "${code}"
SHAAPT
chmod +x "${tmp}/bin/"{flutter,keytool} "${tmp}/sdk/build-tools/1/"{aapt,apksigner}
# Fake Linux container build: asserts the Navis Dev identity contract, then
# writes the same files the real one does (a bundle dir and the tarball in the
# repo root). FAKE_LINUX_* switches break one property at a time.
mkdir -p tool/linux build/linux/x64/release/bundle
printf 'stable launcher bundle' > build/linux/x64/release/bundle/sentinel
cat > tool/linux/build_in_container.sh <<'SHBUILD'
#!/usr/bin/env bash
set -euo pipefail
[[ "${NAVIS_APP_ID_SUFFIX:-}" == .dev && "${NAVIS_APP_NAME:-}" == 'Navis Dev' ]] || { echo 'fake container: wrong identity env' >&2; exit 11; }
printf '%s\n' "$*" > "${FAKE_LINUX_LOG}"
bundle='' version='' name='' number='' channel=false pkg='' prefix='' symbols=''
for arg in "$@"; do
  case "${arg}" in
    --bundle-dir=*) bundle="${arg#*=}" ;;
    --version=*) version="${arg#*=}" ;;
    --build-name=*) name="${arg#*=}" ;;
    --build-number=*) number="${arg#*=}" ;;
    --package=*) pkg="${arg#*=}" ;;
    --asset-prefix=*) prefix="${arg#*=}" ;;
    --split-debug-info=*) symbols="${arg#*=}" ;;
    --dart-define=NAVIS_UPDATE_CHANNEL=dev) channel=true ;;
  esac
done
[[ -n "${bundle}" && "${bundle}" != build/linux/x64/release/bundle* && "${pkg}" == bundle && "${prefix}" == navis-dev \
  && "${channel}" == true && "${version}" == "v${name}" && -n "${number}" && "${symbols}" == /*/symbols-linux ]] \
  || { echo "fake container: bad arguments: $*" >&2; exit 12; }
[[ -z "${FAKE_LINUX_NO_TAR:-}" ]] || exit 0
id="com.navis.app.navis${FAKE_LINUX_SUFFIX-.dev}"
rm -rf "${bundle}"; mkdir -p "${bundle}/data/flutter_assets" "${symbols}"
printf 'ELF fake runner %s\0' "${FAKE_LINUX_BINID:-${id}}" > "${bundle}/navis"
printf '[Desktop Entry]\nName=Navis Dev\n' > "${bundle}/data/${id}.desktop"
printf '{"app_name":"navis","version":"%s","build_number":"%s"}' "${name}" "${FAKE_LINUX_BUILD:-${number}}" > "${bundle}/data/flutter_assets/version.json"
tar -czf "navis-dev-${version}-linux.tar.gz" -C "${bundle}" .
SHBUILD
chmod +x tool/linux/build_in_container.sh
export FAKE_LINUX_LOG="${tmp}/linux-args" FAKE_FLUTTER_LOG="${tmp}/flutter-args"
# The publisher only builds commits: make the fake tree one that is on github/dev.
database=lib/src/database/navis_database.dart
mkdir -p lib/src/database
printf '  static const currentSchemaVersion = 100;\n' > "${database}"
printf '/build/\n/android/key.properties\n/*.apk\n/navis-*\n' > .gitignore
commit() { git add -A && git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false commit -qm "$1" --allow-empty; }
git init -q
commit base
git update-ref refs/remotes/github/dev HEAD
./tool/dev_release.sh --dry-run > "${tmp}/dev-plan"
build="$(cat "${FAKE_BUILD}")"
for abi in arm64-v8a armeabi-v7a x86_64; do
  object="releases/v1.5.0-dev.${build}/Navis-Dev-1.5.0-${build}-android-${abi}.apk"
  rg -Fq "DRY-RUN PUT navis/${object}" "${tmp}/dev-plan" || fail "no ${abi} in the dev artifact plan"
  rg -Fq "APK download URL: https://downloads.porthorion.com/navis/${object}" "${tmp}/dev-plan" || fail "wrong ${abi} download URL"
done
[[ "$(wc -l < "${FAKE_FLUTTER_LOG}")" -eq 1 ]] || fail 'the three APKs did not come from one Flutter call'
[[ -d "${HOME}/.cache/navis/dev-releases/v1.5.0-dev.${build}/symbols" ]] || fail 'local symbols directory missing'
if rg -q '^(PUT|DELETE) ' "${FAKE_LOG}"; then fail 'dev dry-run mutated S3'; fi
FAKE_PACKAGE=com.navis.app.navis refused ./tool/dev_release.sh --dry-run
rg -Fq 'package/version metadata' "${tmp}/refused.log" || fail 'package validation missing'
# One bad file among the three stops everything before any remote write.
for broken in 'FAKE_BAD_SIGNER=armeabi-v7a:armeabi-v7a.apk release signer mismatch' \
  'FAKE_BAD_CODE=armeabi-v7a:armeabi-v7a.apk package/version metadata'; do
  seed
  refused env "${broken%%:*}" ./tool/dev_release.sh
  rg -Fq "${broken#*:}" "${tmp}/refused.log" || fail "wrong refusal for ${broken%%:*}: $(cat "${tmp}/refused.log")"
  no_writes "${broken%%:*}"
done
# Linux leg: dev identity into the container, own bundle dir, one tarball named for linuxBundle.
rg -Fq "DRY-RUN PUT navis/releases/v1.5.0-dev.${build}/Navis-Dev-1.5.0-${build}-linux.tar.gz" "${tmp}/dev-plan" || fail 'Linux tarball not in the publish plan'
rg -Fq "Linux download URL: https://downloads.porthorion.com/navis/releases/v1.5.0-dev.${build}/Navis-Dev-1.5.0-${build}-linux.tar.gz" "${tmp}/dev-plan" || fail 'wrong Linux download URL'
rg -Fq -- "--build-number=${build}" "${FAKE_LINUX_LOG}" || fail 'Linux build number differs from the APK'
rg -Fq -- '--build-name=1.5.0' "${FAKE_LINUX_LOG}" || fail 'Linux build name missing'
[[ "$(cat build/linux/x64/release/bundle/sentinel)" == 'stable launcher bundle' ]] || fail 'dev release touched the stable launcher bundle'
[[ -f build/dev-releases/linux-bundle/navis && ! -e navis-dev-v1.5.0-linux.tar.gz ]] || fail 'Linux bundle/tarball in the wrong place'
[[ -d "${HOME}/.cache/navis/dev-releases/v1.5.0-dev.${build}/symbols/linux" ]] || fail 'Linux symbols not kept next to the APK symbols'
[[ ! -e "build/dev-releases/v1.5.0-dev.${build}" ]] || fail 'Linux symbols left in the checkout'
# Any Linux problem stops the release before one remote write.
for broken in 'FAKE_LINUX_SUFFIX=' 'FAKE_LINUX_BINID=com.navis.app.navis' 'FAKE_LINUX_NO_TAR=1' 'FAKE_LINUX_BUILD=1'; do
  seed
  if env "${broken}" ./tool/dev_release.sh > "${tmp}/refused.log" 2>&1; then fail "expected refusal with ${broken}"; fi
  rg -Fq 'Linux' "${tmp}/refused.log" || fail "no Linux message for ${broken}"
  if rg -q '^(PUT|DELETE) ' "${FAKE_LOG}"; then fail "${broken} still wrote to S3"; fi
done
# The real publish: one manifest with both assets, the old tag pruned.
seed
printf 'old linux' > "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501/Navis-Dev-1.5.0-10501-linux.tar.gz"
./tool/dev_release.sh > "${tmp}/dev-publish"
build="$(cat "${FAKE_BUILD}")"
jq -r .payload "${FAKE_STORE}/navis/channels/dev/manifest.json" | base64 -d > "${tmp}/dev-manifest"
jq -e --argjson b "${build}" --arg commit "$(git rev-parse HEAD)" '.build == $b and .commit == $commit
  and (.assets | keys == ["androidApk-arm64-v8a","androidApk-armeabi-v7a","androidApk-x86_64","linuxBundle"])
  and ([.assets | to_entries[] | select(.key | startswith("androidApk")) |
        .value.url == "https://downloads.porthorion.com/navis/releases/v1.5.0-dev.\($b)/Navis-Dev-1.5.0-\($b)-android-\(.key | ltrimstr("androidApk-")).apk"] | all)
  and .assets.linuxBundle.url == "https://downloads.porthorion.com/navis/releases/v1.5.0-dev.\($b)/Navis-Dev-1.5.0-\($b)-linux.tar.gz"' \
  "${tmp}/dev-manifest" >/dev/null || fail 'dev manifest lacks the matching linuxBundle asset'
tarball="${FAKE_STORE}/navis/releases/v1.5.0-dev.${build}/Navis-Dev-1.5.0-${build}-linux.tar.gz"
[[ "$(jq -r .assets.linuxBundle.sha256 "${tmp}/dev-manifest")" == "$(sha256sum "${tarball}" | awk '{print $1}')" ]] || fail 'manifest sha256 differs from the tarball'
[[ ! -f "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501/old.apk" && ! -f "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501/Navis-Dev-1.5.0-10501-linux.tar.gz" ]] || fail 'previous tag (APK or Linux tarball) retained'
rg -Fq "Linux download URL:" "${tmp}/dev-publish" || fail 'published run missed the Linux URL'
cmp "${channel}" "${releases}/v1.5.0-dev.${build}/manifest.dev.json" || fail 'dev release stored no manifest'
# Only committed code is built; a public build also has to be on github/dev.
printf 'stray' > stray
for mode in '' --unlisted; do
  seed
  refused_with 'not clean' ./tool/dev_release.sh ${mode}
done
rm stray
seed
refused_with '--own-risk only goes with' ./tool/dev_release.sh --own-risk
commit branch
refused_with 'is not on github/dev' ./tool/dev_release.sh
seed
cp "${channel}" "${tmp}/before"
./tool/dev_release.sh --unlisted > "${tmp}/dev-unlisted"
build="$(cat "${FAKE_BUILD}")"
cmp "${tmp}/before" "${channel}" || fail 'dev_release --unlisted moved the channel'
if rg -q '^DELETE |^PUT navis/channels/' "${FAKE_LOG}"; then fail 'dev_release --unlisted pruned or wrote a channel'; fi
[[ -f "${releases}/v1.5.0-dev.${build}/manifest.dev.json" ]] || fail 'dev_release --unlisted stored no manifest'
rg -Fq 'APK download URL:' "${tmp}/dev-unlisted" || fail 'unlisted run printed no URL'
printf '  static const currentSchemaVersion = 101;\n' > "${database}"
commit schema
seed
refused_with 'database schema 101 is newer than 100' ./tool/dev_release.sh --unlisted
./tool/dev_release.sh --unlisted --own-risk > /dev/null
printf 'no schema here\n' > "${database}"
commit unreadable
refused_with 'cannot read currentSchemaVersion' ./tool/dev_release.sh --unlisted
git update-ref -d refs/remotes/github/dev
refused_with 'github/dev is unknown' ./tool/dev_release.sh --unlisted
# Default dev_app APK allocations increase without touching any channel. An
# exhausted allocator must stop the script before Flutter sees an empty code.
NAVIS_ALLOW_DEBUG_SIGNED_RELEASE=0 ./tool/dev_app.sh apk --target-platform=android-arm64 --split-debug-info="${tmp}/symbols" >/dev/null
manual1="$(cat "${FAKE_BUILD}")"
NAVIS_ALLOW_DEBUG_SIGNED_RELEASE=0 ./tool/dev_app.sh apk --target-platform=android-arm64 --split-debug-info="${tmp}/symbols" >/dev/null
manual2="$(cat "${FAKE_BUILD}")"
[[ "${manual2}" -gt "${manual1}" && "${manual1}" -gt "${build}" ]] || fail 'manual dev APK counter did not increase'
printf '2099999999\n' > "${HOME}/.cache/navis/dev-releases/build-number"
NAVIS_ALLOW_DEBUG_SIGNED_RELEASE=0 refused ./tool/dev_app.sh apk
[[ "$(cat "${FAKE_BUILD}")" == "${manual2}" ]] || fail 'Flutter called after counter exhaustion'
echo 'dev_release_test: all tag, build, signed manifest, dry-run, cleanup and dev APK checks passed'
