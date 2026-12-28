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
method, outfile, upload, write_status, url, query = 'GET', None, None, False, '', {}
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
        query[k] = v
    elif arg.startswith('https://'): url = arg
u = urlparse(url)
key = u.path.lstrip('/')
if u.hostname.endswith('.r2.cloudflarestorage.com'):
    key = key.removeprefix('bucket/')
with open(os.environ['FAKE_LOG'], 'a') as log: log.write(f'{method} {key}\n')
store = Path(os.environ['FAKE_STORE'])
path = store / key
status, body = 200, b''
if 'list-type' in query:
    # ListObjectsV2 with two entries a page: keys, and with a delimiter the folders.
    prefix, folders = query['prefix'], query.get('delimiter') == '/'
    entries = set()
    for p in store.rglob('*'):
        name = str(p.relative_to(store))
        if not p.is_file() or not name.startswith(prefix): continue
        rest = name[len(prefix):]
        if folders and '/' in rest: entries.add(('CommonPrefixes', prefix + rest.split('/')[0] + '/'))
        else: entries.add(('Contents', name))
    entries = sorted(entries, key=lambda e: e[1])
    extra = os.getenv('FAKE_EXTRA_PREFIX' if folders else 'FAKE_EXTRA_KEY')
    if extra: entries.append(('CommonPrefixes' if folders else 'Contents', extra))
    name = os.getenv('FAKE_EXTRA_NAME')
    if name and not folders: entries.append(('Contents', prefix + name))
    start = int(query.get('continuation-token', '0'))
    root = ET.Element('ListBucketResult', xmlns='http://s3.amazonaws.com/doc/2006-03-01/')
    for kind, value in entries[start:start + 2]:
        ET.SubElement(ET.SubElement(root, kind), 'Prefix' if kind == 'CommonPrefixes' else 'Key').text = value
    # Endless means past the cap of 100 pages, but not for ever.
    more = start + 2 < len(entries) or (bool(os.getenv('FAKE_ENDLESS')) and start < 300)
    ET.SubElement(root, 'IsTruncated').text = str(more).lower()
    if more and not os.getenv('FAKE_NO_TOKEN'):
        ET.SubElement(root, 'NextContinuationToken').text = str(start + 2)
    body = ET.tostring(root)
    if os.getenv('FAKE_LIST_FAIL') == prefix: status = 500
elif method == 'PUT' and os.getenv('FAKE_FAIL_PUT') and key.endswith(os.environ['FAKE_FAIL_PUT']):
    status = 500
elif method == 'PUT':
    path.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(upload, path)
elif method == 'DELETE' and os.getenv('FAKE_FAIL_DELETE') and key.endswith(os.environ['FAKE_FAIL_DELETE']):
    status = 500
elif method == 'DELETE':
    path.unlink(missing_ok=True)
    if not any(path.parent.iterdir()): path.parent.rmdir()
elif not path.exists(): status = 404
elif method == 'HEAD':
    body = f'HTTP/1.1 200 OK\r\nx-amz-meta-sha256: {hashlib.sha256(path.read_bytes()).hexdigest()}\r\n'.encode()
else:
    body = path.read_bytes()
    if os.getenv('FAKE_CHANGED_DEV') and key == 'navis/channels/dev/manifest.json' and u.hostname.endswith('.r2.cloudflarestorage.com'):
        # Once the channel has moved, it reads as another publisher's again.
        previous = Path(os.environ['FAKE_PREVIOUS']).read_bytes()
        tag = lambda b: json.loads(base64.b64decode(json.loads(b)['payload']))['tag']
        if tag(body) != tag(previous): body = previous
    if u.hostname == 'downloads.porthorion.com' and key.endswith('.apk'):
        # FAKE_FAIL_VERIFY=after corrupts only once the channel has moved.
        fail = os.getenv('FAKE_FAIL_VERIFY')
        if fail and (fail != 'after' or 'PUT navis/channels/' in Path(os.environ['FAKE_LOG']).read_text()):
            body = b'corrupt'
        # Another publisher moves the channel while this one is checking its files.
        if os.getenv('FAKE_MOVE_CHANNEL'):
            shutil.copyfile(os.environ['FAKE_MOVE_CHANNEL'], store / 'navis/channels/dev/manifest.json')
if os.getenv('FAKE_READ_ERROR') and key.startswith('navis/channels/' + os.environ['FAKE_READ_ERROR']):
    status = 403
if method == 'HEAD' and status == 404: body = b'HTTP/1.1 404 Not Found\r\n'
if outfile: Path(outfile).write_bytes(body)
else: sys.stdout.buffer.write(body)
if write_status: print(status, end='')
if '--fail' in sys.argv or '-sSf' in sys.argv:
    if status >= 400:
        print(f'curl: (22) The requested URL returned error: {status}', file=sys.stderr)
        sys.exit(22)
PY
chmod +x "${tmp}/bin/curl"
cd "${tmp}/repo"
printf 'version: 1.5.0+10500\n' > pubspec.yaml
printf 'new apk bytes' > Navis-Dev-1.5.0-10502-arm64.apk
r2=./tool/r2_publish.sh
# A history of its own: a listed dev build names a commit on github/dev.
database=lib/src/database/navis_database.dart
mkdir -p lib/src/database
printf '  static const currentSchemaVersion = 100;\n' > "${database}"
printf '/build/\n/android/key.properties\n/*.apk\n/navis-*\n' > .gitignore
commit() { git add -A && git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false commit -qm "$1" --allow-empty; }
git init -q
commit start
git update-ref refs/remotes/github/dev HEAD
start="$(git rev-parse HEAD)"
c="--commit=${start}"
seed() {
  rm -rf "${FAKE_STORE}/navis"
  : > "${FAKE_LOG}"
  mkdir -p "${FAKE_STORE}/navis/channels/dev" "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501"
  printf 'old apk' > "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501/old.apk"
  printf 'old sums' > "${FAKE_STORE}/navis/releases/v1.5.0-dev.10501/SHA256SUMS.dev"
  sign_seed dev v1.5.0-dev.10501 10501
}
# envelope <out>: signs ${tmp}/payload.
envelope() {
  mkdir -p "$(dirname "$1")"
  openssl pkeyutl -sign -inkey "${tmp}/test.pem" -rawin -in "${tmp}/payload" -out "${tmp}/signature"
  jq -cn --arg payload "$(base64 -w0 "${tmp}/payload")" --arg signature "$(base64 -w0 "${tmp}/signature")" \
    '{payload:$payload,signature:$signature}' > "$1"
}
# sign_seed <channel> <tag> <build> [folder of the asset url] [commit]
sign_seed() {
  local channel="$1" tag="$2" build="$3"
  jq -cn --arg channel "${channel}" --arg tag "${tag}" --argjson build "${build}" \
    --arg folder "${4:-${tag}}" --arg commit "${5:-}" \
    '{schema:1,channel:$channel,version:"1.5.0",tag:$tag,build:$build,assets:{androidApk:{url:("https://downloads.porthorion.com/navis/releases/"+$folder+"/old.apk"),sha256:("a"*64),size:7}}}
     + (if $commit == "" then {} else {commit:$commit} end)' > "${tmp}/payload"
  envelope "${FAKE_STORE}/navis/channels/${channel}/manifest.json"
}
refused() {
  if "$@" > "${tmp}/refused.log" 2>&1; then fail "expected refusal: $*"; fi
}
seed
FAKE_READ_ERROR=dev refused "${r2}" check --channel=dev "${c}" --tag=v1.5.0-dev.10502
refused "${r2}" check --channel=dev "${c}" --tag=v1.5.0 --build=10501
refused "${r2}" check --channel=stable --tag=v1.5.0-dev.10502
refused "${r2}" check --channel=dev "${c}" --tag=v1.5.0-dev.10502 --build=10503
refused "${r2}" check --channel=dev "${c}" --tag=v1.5.0-dev.2100000000
refused "${r2}" check --channel=dev "${c}" --tag=v1.5.0-dev.10500
refused "${r2}" check --channel=dev "${c}" --tag=v1.4.9-dev.99999
"${r2}" check --channel=dev "${c}" --tag=v1.5.0-dev.10501 >/dev/null # idempotent retry
"${r2}" check --channel=staging --tag=v1.5.0-staging.10502 >/dev/null
"${r2}" check --channel=staging --tag=v1.5.0-dev.10502 >/dev/null
"${r2}" check --channel=stable --tag=v1.5.0 >/dev/null
"${r2}" publish --channel=dev "${c}" --tag=v1.5.0-dev.10502 --dry-run \
  Navis-Dev-1.5.0-10502-arm64.apk > "${tmp}/plan"
for object in releases/v1.5.0-dev.10502/Navis-Dev-1.5.0-10502-arm64.apk releases/v1.5.0-dev.10502/SHA256SUMS.dev channels/dev/manifest.json; do
  rg -Fq "DRY-RUN PUT navis/${object}" "${tmp}/plan" || fail "missing PUT ${object}"
done
if rg -q '^(PUT|DELETE) ' "${FAKE_LOG}"; then fail 'dry-run mutated S3'; fi
# Changed bytes can never replace an immutable object, even in dry-run.
seed
"${r2}" publish --channel=dev "${c}" --tag=v1.5.0-dev.10502 Navis-Dev-1.5.0-10502-arm64.apk > /dev/null
printf 'different bytes' > Navis-Dev-1.5.0-10502-arm64.apk
refused "${r2}" publish --channel=dev "${c}" --tag=v1.5.0-dev.10502 --dry-run Navis-Dev-1.5.0-10502-arm64.apk
printf 'new apk bytes' > Navis-Dev-1.5.0-10502-arm64.apk

# ── Pruning by age. Only clock numbers of dev_build_number.py count. ──
read -r offset epoch <<< "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import dev_build_number as d; print(d.OFFSET, d.EPOCH)' "${SCRIPT_DIR}")"
now="$(date +%s)"
day=86400
# build_at <seconds ago>; tag_at <seconds ago>
build_at() { echo $(( offset + now - epoch - $1 )); }
tag_at() { echo "v1.5.0-dev.$(build_at "$1")"; }
old1="$(tag_at $((10 * day)))" old2="$(tag_at $((9 * day)))" previous="$(tag_at $((8 * day)))"
staged="$(tag_at $((7 * day)))" urlref="$(tag_at $((6 * day)))" old3="$(tag_at $((3 * day + 3600)))"
young="$(tag_at $((3 * day - 3600)))" new="$(tag_at 0)" newer="v1.5.0-dev.$(( $(build_at 0) + 1 ))"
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
# put <folder> <file...>
put() {
  local folder="$1" name
  shift
  mkdir -p "${releases}/${folder}"
  for name in "$@"; do printf 'x' > "${releases}/${folder}/${name}"; done
}
# The live dev build is ${previous}. staging names ${staged} by tag only, stable
# names ${urlref} by an asset url only.
world() {
  rm -rf "${FAKE_STORE}/navis"
  : > "${FAKE_LOG}"
  put "${old1}" a.apk SHA256SUMS.dev manifest.dev.json
  put "${old2}" b.apk
  put "${old3}" c.apk
  local folder
  for folder in "${previous}" "${staged}" "${urlref}" "${young}" v1.5.0 "v1.5.0-staging.$(build_at $((10 * day)))" \
    v1.5.0-dev.10501 junk "${old1}.bak" "x${old1}" "v1.5.0-dev.0$(build_at $((10 * day)))"; do
    put "${folder}" old.apk
  done
  # With ${young}, the three newest below a new build: older ones can go.
  put "$(tag_at 3600)" old.apk
  put "$(tag_at 7200)" old.apk
  printf 'x' > "${releases}/loose-file"
  sign_seed dev "${previous}" "$(build_at $((8 * day)))"
  sign_seed staging "${staged}" 10501 v1.5.0
  sign_seed stable v1.5.0 10501 "${urlref}"
}
# The exact set of objects an age prune of world() removes.
printf '%s\n' "${old1}/SHA256SUMS.dev" "${old1}/a.apk" "${old1}/manifest.dev.json" "${old2}/b.apk" "${old3}/c.apk" \
  | sed 's|^|navis/releases/|' | sort > "${tmp}/expected"
deleted() { sed -n 's/^DELETE //p' "${FAKE_LOG}" | sort; }
planned() { sed -n 's/^DRY-RUN DELETE \([^ ]*\).*/\1/p' "$1" | sort; }
publish() { "${r2}" publish --channel=dev "${c}" "--tag=$1" "${@:2}" Navis-Dev-1.5.0-10502-arm64.apk; }
live_tag() { payload_of "${channel}" | jq -r .tag; }

world
publish "${new}" --dry-run > "${tmp}/plan"
diff "${tmp}/expected" <(planned "${tmp}/plan") || fail 'dry-run plans the wrong deletes'
no_writes 'prune --dry-run'
world
publish "${new}" > "${tmp}/publish" 2>&1
diff "${tmp}/expected" <(deleted) || fail 'pruned the wrong objects'
for message in "Keeping v1.5.0-dev.10501: not a clock build number" "Keeping ${previous}: it was live before this run" \
  "Keeping ${staged}: a channel manifest names it" "Keeping ${urlref}: a channel manifest names it" \
  "Keeping ${young}: not old enough"; do
  rg -Fq -- "${message}" "${tmp}/publish" || fail "not said: ${message}"
done
# The same tag again: what was live before it is no longer known.
put "${old2}" b.apk
: > "${FAKE_LOG}"
publish "${new}" > "${tmp}/again"
[[ -z "$(deleted)" ]] || fail 're-publish of the live tag pruned'
rg -Fq 'was already live' "${tmp}/again" || fail 're-publish did not say why nothing was pruned'
# Never for unlisted, staging or a shared tag.
for run in "publish ${new} --unlisted" "${r2} publish --channel=staging --tag=${new} Navis-Dev-1.5.0-10502-arm64.apk" \
  "publish v1.5.0"; do
  world
  [[ "${run}" != "publish v1.5.0" ]] || sign_seed dev "${previous}" 0
  ${run} > /dev/null
  [[ -z "$(deleted)" ]] || fail "pruned after: ${run}"
done
world
if FAKE_READ_ERROR=staging publish "${new}" --dry-run > "${tmp}/refused.log" 2>&1; then fail 'dry run hid a failed prune'; fi
if rg -Fq 'is published' "${tmp}/refused.log"; then fail 'dry run claims it published'; fi
no_writes 'failed prune --dry-run'
# A quiet fortnight: the three newest builds below the live one stay anyway.
world
rm -rf "${releases}"
for days in 20 19 18 17; do put "$(tag_at $((days * day)))" d.apk; done
put "${previous}" old.apk
publish "${new}" > /dev/null
diff <(for days in 20 19; do echo "navis/releases/$(tag_at $((days * day)))/d.apk"; done | sort) <(deleted) \
  || fail 'the newest builds below the live one were not kept'
# A failed verification deletes nothing.
world
FAKE_FAIL_VERIFY=after refused publish "${new}"
[[ -z "$(deleted)" && "$(live_tag)" == "${new}" ]] || fail 'cleanup preceded verification'
# The files are checked before the channel moves.
world
cp "${channel}" "${tmp}/before"
FAKE_FAIL_VERIFY=1 refused publish "${new}"
cmp "${tmp}/before" "${channel}" || fail 'channel moved to files that do not check out'
[[ ! -e "${releases}/${new}/manifest.dev.json" ]] || fail 'manifest stored for files that do not check out'

# prune_fails <message> <VAR=value>: the build is published, nothing is deleted
# and the run says both and fails.
prune_fails() {
  if (export "${2?}"; publish "${new}") > "${tmp}/refused.log" 2>&1; then fail "prune succeeded with $2"; fi
  rg -Fq -- "$1" "${tmp}/refused.log" || fail "expected '$1' with $2: $(cat "${tmp}/refused.log")"
  rg -Fq -- "${new} is published" "${tmp}/refused.log" || fail "did not say the build is published ($2)"
  [[ -z "$(deleted)" ]] || fail "deleted with $2"
  [[ "$(live_tag)" == "${new}" ]] || fail "channel did not move with $2"
}
export FAKE_PREVIOUS="${tmp}/previous-envelope"
world; prune_fails 'returned error' FAKE_LIST_FAIL=navis/releases/
world; prune_fails 'returned error' "FAKE_LIST_FAIL=navis/releases/${old2}/"
world; prune_fails 'Unexpected folder' FAKE_EXTRA_PREFIX=navis/other/
world; prune_fails 'Missing S3 continuation token' FAKE_NO_TOKEN=1
world; prune_fails 'too many cleanup pages' FAKE_ENDLESS=1
world; prune_fails 'Unexpected object' "FAKE_EXTRA_KEY=navis/releases/other/evil.apk"
world; prune_fails 'Unexpected object' FAKE_EXTRA_KEY=stray-root-object
world; prune_fails 'Unexpected object' FAKE_EXTRA_NAME=..
world; put "${old2}/sub" nested.apk; prune_fails 'Unexpected object' FAKE_NONE=1
world; put "${old2}" 'two words.apk'; prune_fails 'Unexpected object' FAKE_NONE=1
world; prune_fails 'reading channels/staging/manifest.json returned 403' FAKE_READ_ERROR=staging
world; prune_fails 'reading channels/stable/manifest.json returned 403' FAKE_READ_ERROR=stable
world
jq '.signature = "aW52YWxpZA=="' "${FAKE_STORE}/navis/channels/stable/manifest.json" > "${tmp}/forged"
cp "${tmp}/forged" "${FAKE_STORE}/navis/channels/stable/manifest.json"
prune_fails 'not signed by the pinned key' FAKE_NONE=1
world
cp "${channel}" "${FAKE_PREVIOUS}"
if FAKE_CHANGED_DEV=1 publish "${new}" > "${tmp}/refused.log" 2>&1; then fail 'pruned a changed channel'; fi
rg -Fq 'dev manifest changed' "${tmp}/refused.log" || fail "changed channel: $(cat "${tmp}/refused.log")"
[[ -z "$(deleted)" ]] || fail 'deleted after channel changed'
# Interrupted in the middle, then the next build: the rest goes.
world
FAKE_FAIL_DELETE="${old2}/b.apk" refused publish "${new}"
rg -Fq -- "${new} is published" "${tmp}/refused.log" || fail 'interrupted prune did not say the build is published'
[[ ! -e "${releases}/${old1}/a.apk" && -e "${releases}/${old2}/b.apk" && -e "${releases}/${old3}/c.apk" ]] || fail 'interruption left the wrong objects'
publish "${newer}" > /dev/null
for file in "${old2}/b.apk" "${old3}/c.apk" "${previous}/old.apk"; do
  [[ ! -e "${releases}/${file}" ]] || fail "not pruned on the next run: ${file}"
done
[[ -e "${releases}/${new}/SHA256SUMS.dev" ]] || fail 'the build before was pruned'

# ── point prunes forward, never back; --back --delete withdraws. ──
# stored <tag> <build>: an uploaded, unlisted build with its signed manifest.
stored() {
  put "$1"
  printf 'apk of %s' "$1" > "${releases}/$1/app.apk"
  jq -cn --arg tag "$1" --argjson build "$2" --arg sha "$(sha256sum "${releases}/$1/app.apk" | awk '{print $1}')" \
    --argjson size "$(stat -c %s "${releases}/$1/app.apk")" --arg commit "${start}" \
    '{schema:1,channel:"dev",version:"1.5.0",tag:$tag,build:$build,commit:$commit,assets:{androidApk:{url:("https://downloads.porthorion.com/navis/releases/"+$tag+"/app.apk"),sha256:$sha,size:$size}}}' > "${tmp}/payload"
  envelope "${releases}/$1/manifest.dev.json"
}
point_to() { "${r2}" point --channel=dev "--tag=$1" "${@:2}"; }
good="$(tag_at $((5 * day)))"
point_world() {
  world
  stored "${good}" "$(build_at $((5 * day)))"
  stored "${new}" "$(build_at 0)"
}
printf '%s\n' "${new}/app.apk" "${new}/manifest.dev.json" | sed 's|^|navis/releases/|' | sort > "${tmp}/withdrawn"
point_world
: > "${FAKE_LOG}"
point_to "${new}" --dry-run > "${tmp}/plan"
# ${good} is old and unreferenced here, so it is planned too.
{ cat "${tmp}/expected"; printf 'navis/releases/%s\n' "${good}/app.apk" "${good}/manifest.dev.json"; } | sort > "${tmp}/point-expected"
diff "${tmp}/point-expected" <(planned "${tmp}/plan") || fail 'point dry-run plans the wrong deletes'
no_writes 'point prune --dry-run'
point_to "${new}" > /dev/null
diff "${tmp}/point-expected" <(deleted) || fail 'point forward pruned the wrong objects'
point_world
sign_seed dev "${good}" "$(build_at $((5 * day)))"
: > "${FAKE_LOG}"
point_to "${new}" > /dev/null
[[ -e "${releases}/${good}/app.apk" ]] || fail 'point forward deleted the build that was live before'
put "${old2}" b.apk
: > "${FAKE_LOG}"
point_to "${good}" --back > /dev/null
[[ -z "$(deleted)" ]] || fail 'point --back without --delete removed something'
point_to "${new}" > /dev/null
: > "${FAKE_LOG}"
point_to "${good}" --back "--delete=${new}" --dry-run > "${tmp}/plan"
diff "${tmp}/withdrawn" <(planned "${tmp}/plan") || fail 'withdraw dry-run plans the wrong deletes'
no_writes 'withdraw --dry-run'
: > "${FAKE_LOG}"
point_to "${good}" --back "--delete=${new}" > /dev/null
diff "${tmp}/withdrawn" <(deleted) || fail 'withdraw removed the wrong objects'
[[ "$(live_tag)" == "${good}" ]] || fail 'withdraw did not move the channel'
# Still named by a channel: the channel moves, the files stay, the run fails.
point_world
point_to "${new}" > /dev/null
stored "${good}" "$(build_at $((5 * day)))"
sign_seed staging "${new}" 10501
: > "${FAKE_LOG}"
refused point_to "${good}" --back "--delete=${new}"
rg -Fq "a channel manifest names ${new}" "${tmp}/refused.log" || fail "withdraw of a named build: $(cat "${tmp}/refused.log")"
[[ -z "$(deleted)" && "$(live_tag)" == "${good}" ]] || fail 'withdrew a build a channel names'
point_world
refused_with '--delete belongs to point --back' point_to "${new}" "--delete=${new}"
refused_with '--delete belongs to point --back' "${r2}" check --channel=dev "${c}" "--tag=${newer}" "--delete=${new}"
# A live build that could never be deleted is refused before the channel moves.
for tag in v1.5.0 v1.5.0-dev.10501; do
  point_world
  sign_seed dev "${tag}" "$(build_at $((4 * day)))"
  refused_with 'needs a unique dev build tag' point_to "${good}" --back "--delete=${tag%.10501}"
  [[ "${tag}" == v1.5.0 ]] || refused_with 'cannot be deleted' point_to "${good}" --back "--delete=${tag}"
done

# The tag says what goes: not whatever happens to be live by now.
point_world
point_to "${new}" > /dev/null
stored "${good}" "$(build_at $((5 * day)))"
refused_with 'is not the live build' point_to "${good}" --back "--delete=${old2}"
refused_with 'Unknown option' point_to "${good}" --back --delete
refused_with 'needs a unique dev build tag' point_to "${good}" --back --delete=
# Interrupted after the channel moved: the same command finishes the delete.
FAKE_FAIL_DELETE="${new}/manifest.dev.json" refused point_to "${good}" --back "--delete=${new}"
rg -Fq 'run the same command again' "${tmp}/refused.log" || fail "interrupted withdraw: $(cat "${tmp}/refused.log")"
[[ "$(live_tag)" == "${good}" && ! -e "${releases}/${new}/app.apk" ]] || fail 'interruption left the wrong state'
refused_with 'needs a higher build' point_to "${good}" --back "--delete=${old2}"
refused_with 'needs a higher build' point_to "${good}" --back "--delete=${good}"
refused_with 'lower than the live' point_to "${good}" --back
: > "${FAKE_LOG}"
point_to "${good}" --back "--delete=${new}" > /dev/null
[[ "$(deleted)" == "navis/releases/${new}/manifest.dev.json" ]] || fail "rerun deleted: $(deleted)"
if rg -q '^PUT ' "${FAKE_LOG}"; then fail 'rerun moved the channel'; fi

seed
jq '.signature = "invalid"' "${FAKE_STORE}/navis/channels/dev/manifest.json" > "${tmp}/forged"
cp "${tmp}/forged" "${FAKE_STORE}/navis/channels/dev/manifest.json"
refused "${r2}" check --channel=dev "${c}" --tag=v1.5.0-dev.10502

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
# Portable Windows updaters up to 1.5.5 read windowsPortable and delete their whole folder:
# the zip stops the whole publish, also to GitHub, and is not kept from an older manifest.
seed
printf 'zip bytes' > navis-v1.5.0-windows.zip
printf 'exe bytes' > navis-v1.5.0-windows-installer.exe
for channel in stable staging; do
  refused "${r2}" publish --channel="${channel}" --tag=v1.5.0 navis-v1.5.0-windows.zip
  rg -q 'not publishing navis-v1.5.0-windows.zip' "${tmp}/refused.log" || fail 'no reason given for the Windows zip'
done
refused "${r2}" publish --channel=stable --tag=v1.5.0 --github navis-v1.5.0-windows-installer.exe navis-v1.5.0-windows.zip
rg -q 'not publishing navis-v1.5.0-windows.zip' "${tmp}/refused.log" || fail 'no reason given for the Windows zip on GitHub'
[[ -z "$(find "${FAKE_STORE}" -name '*windows*')" ]] || fail 'something was uploaded beside the refused Windows zip'
"${r2}" publish --channel=stable --tag=v1.5.0 navis-v1.5.0-windows-installer.exe > "${tmp}/windows" 2>&1
jq -r .payload "${FAKE_STORE}/navis/channels/stable/manifest.json" | base64 -d > "${tmp}/payload"
jq -e '.assets | keys == ["windowsInstaller"]' "${tmp}/payload" >/dev/null || fail 'the Windows installer has no manifest key'
jq -c '.assets |= {windowsPortable: .windowsInstaller}' "${tmp}/payload" > "${tmp}/old-payload"
openssl pkeyutl -sign -inkey "${tmp}/test.pem" -rawin -in "${tmp}/old-payload" -out "${tmp}/signature"
jq -cn --arg payload "$(base64 -w0 "${tmp}/old-payload")" --arg signature "$(base64 -w0 "${tmp}/signature")" \
  '{payload:$payload,signature:$signature}' > "${FAKE_STORE}/navis/channels/stable/manifest.json"
"${r2}" publish --channel=stable --tag=v1.5.0 navis-v1.5.0-windows-installer.exe > "${tmp}/windows"
jq -r .payload "${FAKE_STORE}/navis/channels/stable/manifest.json" | base64 -d \
  | jq -e '.assets | keys == ["windowsInstaller"]' >/dev/null || fail 'an older manifest carried windowsPortable over'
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
"${r2}" check --channel=dev "${c}" --tag=v1.5.0-dev.10502 >/dev/null

# Signed commit, stored manifest, --unlisted and point, on real publishes.
channel="${FAKE_STORE}/navis/channels/dev/manifest.json" # the loops above reused the name
a=Navis-Dev-1.5.0-10502-android-arm64-v8a.apk
b=Navis-Dev-1.5.0-10502-android-armeabi-v7a.apk
printf 'arm64 bytes' > "${a}"
printf 'arm32 bytes' > "${b}"
seed
cp "${channel}" "${tmp}/before"
FAKE_FAIL_PUT="${b}" refused "${r2}" publish --channel=dev "${c}" --tag=v1.5.0-dev.10502 --unlisted "${a}" "${b}"
[[ ! -e "${releases}/v1.5.0-dev.10502/manifest.dev.json" ]] || fail 'manifest stored before every file was uploaded'
cmp "${tmp}/before" "${channel}" || fail 'interrupted unlisted publish moved the channel'
"${r2}" publish --channel=dev "${c}" --tag=v1.5.0-dev.10502 --unlisted "${a}" "${b}" > "${tmp}/unlisted"
cmp "${tmp}/before" "${channel}" || fail 'unlisted publish moved the channel'
if rg -q '^DELETE |^PUT navis/channels/' "${FAKE_LOG}"; then fail 'unlisted publish pruned or wrote a channel'; fi
payload_of "${releases}/v1.5.0-dev.10502/manifest.dev.json" \
  | jq -e '.tag == "v1.5.0-dev.10502" and (.assets | keys == ["androidApk-arm64-v8a","androidApk-armeabi-v7a"])' >/dev/null || fail 'stored manifest wrong'
FAKE_FAIL_VERIFY=1 refused "${r2}" publish --channel=dev "${c}" --tag=v1.5.0-dev.10502 --unlisted "${a}" "${b}"
rg -Fq 'sha/size mismatch' "${tmp}/refused.log" || fail 'unlisted publish did not check the uploaded files'
: > "${FAKE_LOG}"
"${r2}" publish --channel=dev "${c}" --tag=v1.5.0-dev.10502 --unlisted --dry-run "${a}" "${b}" > "${tmp}/unlisted-plan"
rg -Fq 'Unlisted dry run' "${tmp}/unlisted-plan" || fail 'unlisted dry-run claims an upload'
no_writes 'unlisted --dry-run'
refused_with '--unlisted requires' "${r2}" publish --channel=stable --tag=v1.5.0 --unlisted "${a}"
refused_with '--commit takes' "${r2}" publish --channel=dev --tag=v1.5.0-dev.10502 --commit=abc "${a}"

# 10502 is uploaded, 10503 is published: go back, then forward again.
"${r2}" publish --channel=dev --tag=v1.5.0-dev.10503 "${c}" "${a}" > /dev/null
payload_of "${channel}" | jq -e --arg commit "${start}" '.commit == $commit' >/dev/null || fail 'commit missing from the signed payload'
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
refused_with '--back belongs' "${r2}" check --channel=dev "${c}" --tag=v1.5.0-dev.10504 --back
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

# ── One commit rule for every way a build becomes the listed one. ──
commit two
two="$(git rev-parse HEAD)"
git update-ref refs/remotes/github/dev HEAD
commit 'only on a branch'
side="$(git rev-parse HEAD)"
git reset -q --hard "${two}"
listed() { "${r2}" publish --channel=dev "--tag=v1.5.0-dev.$1" "${@:2}" "${a}"; }
seed
refused_with 'needs --commit' listed 10502
refused_with 'needs --commit' "${r2}" check --channel=dev --tag=v1.5.0-dev.10502
refused_with 'is not on github/dev' listed 10502 "--commit=${side}"
listed 10502 "--commit=${side}" --unlisted > /dev/null
refused_with 'is not on github/dev' point 10502
sign_seed dev v1.5.0-dev.10503 10503 '' "${two}"
refused_with 'is not on github/dev' point 10502 --back
# Older code never becomes the newest build.
sign_seed dev v1.5.0-dev.10501 10501 '' "${two}"
refused_with 'does not contain the live' listed 10503 "${c}"
refused_with 'does not contain the live' "${r2}" check --channel=dev "${c}" --tag=v1.5.0-dev.10503
for live in HEAD "$(printf 'b%.0s' {1..40})"; do
  sign_seed dev v1.5.0-dev.10501 10501 '' "${live}"
  refused_with 'does not contain the live' listed 10503 "--commit=${two}"
done
seed
listed 10502 "${c}" --unlisted > /dev/null
sign_seed dev v1.5.0-dev.10501 10501 '' "${two}"
refused_with 'does not contain the live' point 10502
# Going back is what --back is for.
sign_seed dev v1.5.0-dev.10503 10503 '' "${two}"
point 10502 --back > /dev/null

# ── Publishing a dev tag again loses nothing its stored manifest records. ──
printf 'kept notes' > "${tmp}/kept"
printf 'new notes' > "${tmp}/given"
dev_live() { payload_of "${channel}" | jq -e --arg commit "${start}" "$1" >/dev/null || fail "$2: $(payload_of "${channel}")"; }
both='.assets | keys == ["androidApk-arm64-v8a","androidApk-armeabi-v7a"]'
seed
listed 10502 "${c}" --unlisted "--notes-file=${tmp}/kept" "${b}" > /dev/null
refused_with 'was built from' listed 10502 "--commit=${two}"
listed 10502 > /dev/null
dev_live "(${both}) and .commit == \$commit and .notes == \"kept notes\"" 'republish lost something'
listed 10502 "--notes-file=${tmp}/given" > /dev/null
dev_live "(${both}) and .commit == \$commit and .notes == \"new notes\"" 'given notes did not win'
# The stored manifest is written first, so it wins when the channel lags behind.
printf 'newer notes' > "${tmp}/newer"
FAKE_FAIL_PUT=channels/dev/manifest.json refused listed 10502 "--notes-file=${tmp}/newer"
listed 10502 > /dev/null
dev_live '.notes == "newer notes"' 'older channel notes beat the stored ones'
seed
listed 10502 "--commit=${side}" --unlisted > /dev/null
refused_with 'is not on github/dev' listed 10502
git update-ref refs/remotes/github/dev HEAD

# ── No overwrite of a channel that moved, and one publisher at a time. ──
untouched() {
  if rg -q '^DELETE |^PUT navis/channels/' "${FAKE_LOG}"; then fail "wrote the channel: $1"; fi
  cmp "${tmp}/moved" "${channel}" || fail "overwrote a moved channel: $1"
}
seed
listed 10502 "${c}" --unlisted > /dev/null
sign_seed dev v1.5.0-dev.10501 10501
cp "${channel}" "${tmp}/before"
sign_seed dev v1.5.0-dev.10501 10501 v1.5.0-dev.10501 "${start}"
cp "${channel}" "${tmp}/moved"
for run in "listed 10503 ${c}" 'point 10502'; do
  cp "${tmp}/before" "${channel}"
  : > "${FAKE_LOG}"
  FAKE_MOVE_CHANNEL="${tmp}/moved" refused ${run}
  rg -Fq 'channel changed during this run' "${tmp}/refused.log" || fail "moved channel, ${run}: $(cat "${tmp}/refused.log")"
  untouched "${run}"
done
# A dev publish or point by hand waits for the release lock, and not for ever.
seed
listed 10502 "${c}" --unlisted > /dev/null
mkdir -p "${HOME}/.cache/navis/dev-releases"
exec 8>"${HOME}/.cache/navis/dev-releases/release.lock"
flock 8
for run in "${r2} publish --channel=dev --tag=v1.5.0-dev.10503 ${c} ${a}" "${r2} point --channel=dev --tag=v1.5.0-dev.10502"; do
  : > "${FAKE_LOG}"
  status=0
  timeout 3 ${run} > /dev/null 2>&1 || status=$?
  [[ "${status}" == 124 ]] || fail "did not wait for the lock: ${run} (${status})"
  no_writes "${run}"
done
exec 8>&-
printf '#!/usr/bin/env bash\necho "$*" > "%s"\nexit 1\n' "${tmp}/flock-args" > "${tmp}/bin/flock"
chmod +x "${tmp}/bin/flock"
refused_with 'after 2 hours' listed 10503 "${c}"
rg -Fxq -- '-w 7200 9' "${tmp}/flock-args" || fail 'the wait is not two hours'
rm "${tmp}/bin/flock"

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
[[ -z "${FAKE_DIRTY:-}" ]] || echo changed > stray
[[ -z "${FAKE_MOVE_HEAD:-}" ]] || git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false commit -qm moved --allow-empty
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
version=1.5.0
[[ -z "${FAKE_BAD_VERSION:-}" || "${!#}" != *-"${FAKE_BAD_VERSION}".apk ]] || version=1.4.9
printf "package: name='%s' versionCode='%s' versionName='%s'\n" "${FAKE_PACKAGE:-com.navis.app.navis.dev}" "${code}" "${version}"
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
commit base
git update-ref refs/remotes/github/dev HEAD
# A child that cannot use the inherited release lock would wait for hours.
timeout 120 ./tool/dev_release.sh --dry-run > "${tmp}/dev-plan" || fail "dev dry run: $?"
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
  'FAKE_BAD_CODE=armeabi-v7a:armeabi-v7a.apk package/version metadata' \
  'FAKE_BAD_VERSION=x86_64:x86_64.apk package/version metadata'; do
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
# The real publish: one manifest with both assets, an old build pruned.
seed
put "${old1}" old.apk Navis-Dev-linux.tar.gz
for age in 3600 7200 10800; do put "$(tag_at "${age}")" old.apk; done
# The child r2_publish.sh shares the lock this run holds; a deadlock would time out.
timeout 120 ./tool/dev_release.sh > "${tmp}/dev-publish"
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
[[ ! -e "${releases}/${old1}" && -f "${releases}/v1.5.0-dev.10501/old.apk" ]] || fail 'old build retained, or the previous one pruned'
rg -Fq "Linux download URL:" "${tmp}/dev-publish" || fail 'published run missed the Linux URL'
cmp "${channel}" "${releases}/v1.5.0-dev.${build}/manifest.dev.json" || fail 'dev release stored no manifest'
# Release notes: commit subjects since the commit of the live dev build.
fallback='Small fixes and internal work.'
# notes_since <commit in the live manifest>: the notes an unlisted build signs.
notes_since() {
  seed
  sign_seed dev v1.5.0-dev.10501 10501 '' "$1"
  git update-ref refs/remotes/github/dev HEAD
  ./tool/dev_release.sh --unlisted > /dev/null
  payload_of "${releases}/v1.5.0-dev.$(cat "${FAKE_BUILD}")/manifest.dev.json" | jq -r .notes
}
expect_notes() {
  local got
  got="$(notes_since "$1")"
  [[ "${got}" == "$2" ]] || fail "$3: wrong notes:
${got}"
}
base="$(git rev-parse HEAD)"
expect_notes "${base}" "${fallback}" 'no new commit'
commit 'feat(player): add the "one" button (#12) (#13)'
expect_notes "${base}" $'**New**\n- Add the "one" button' 'one title'
expect_notes '' "${fallback}" 'live manifest without a commit'
expect_notes "$(printf 'b%.0s' {1..40})" "${fallback}" 'unknown commit'
expect_notes 'not-a-commit' "${fallback}" 'malformed commit'
expect_notes 'HEAD~1' "${fallback}" 'a ref name instead of a commit'
expect_notes "$(git -c user.name=test -c user.email=test@example.invalid commit-tree -m other "${base}^{tree}")" \
  "${fallback}" 'commit that is not an ancestor'
seed
rm "${channel}"
./tool/dev_release.sh --unlisted > /dev/null
[[ "$(payload_of "${releases}/v1.5.0-dev.$(cat "${FAKE_BUILD}")/manifest.dev.json" | jq -r .notes)" == "${fallback}" ]] || fail 'no live manifest'
base="$(git rev-parse HEAD)"
# A branch commit is not public yet: its subjects stay out of an unlisted build.
commit 'feat: only on a branch'
seed
sign_seed dev v1.5.0-dev.10501 10501 '' "${base}"
./tool/dev_release.sh --unlisted > /dev/null
[[ "$(payload_of "${releases}/v1.5.0-dev.$(cat "${FAKE_BUILD}")/manifest.dev.json" | jq -r .notes)" == "${fallback}" ]] || fail 'notes of a branch commit'
git reset -q --hard "${base}"
for number in $(seq 1 40); do commit "fix: item ${number}"; done
commit 'chore: neither shown nor counted'
expect_notes "${base}" "$(echo '**Fixed**'; for number in $(seq 40 -1 26); do echo "- Item ${number}"; done; printf '\nAnd 25 more.')" '40 titles'
base="$(git rev-parse HEAD)"
long="$(printf 'a%.0s' {1..140})"
for subject in 'fix: say $(id) and `id`' "perf!: faster 'start' %s \"now\"!" 'fix: see https://example.invalid/x' \
  'fix: see www.example.invalid' 'fix: thanks @someone' 'fix: <b>bold</b>' 'fix: a > b' 'fix: [click' 'fix: click]' 'fix: back\slash' \
  $'fix: tab\there' $'fix: bidi \xe2\x80\xae text' "fix: ${long}" "fix: ${long}b" 'feat(ci): pipeline' 'fix(tool): script' \
  'fix(test): flake' 'feat(docs): page' 'fix(build): flags' 'fix(release): step' 'fix(deps): bump' 'docs: page' 'chore: tidy' \
  'refactor: move' 'Feature: no' 'fix: (#4)' 'fix(ui): same title (#1)' 'fix: Same title (#2)' 'feat: new thing!'; do
  commit "${subject}"
done
commit $'fix: clean subject\n\nSee https://example.invalid/issue @someone\nfix: from the body'
commit $'fix: $(id) stays text'
expect_notes "${base}" "**New**
- New thing!

**Faster**
- Faster 'start' %s \"now\"!

**Fixed**
- \$(id) stays text
- Clean subject
- Same title
- A${long:1}" 'hostile subjects'

# A trailing version is no part of a title, bare domains are links, and a revert
# takes its subject with it.
base="$(git rev-parse HEAD)"
for subject in 'fix: same button (1.5.6)' 'fix(ui): Same button (#3) (v1.5.6) (#4)' 'feat: scrobble to Last.fm' \
  'fix: see example.com' 'fix: see EXAMPLE.org/a' 'fix: a.net' 'fix: see x.example.io/path' 'fix: a.gg' 'fix: a.dev' \
  'fix: a.app now' 'fix: read.me' 'fix: a.xyz.' \
  'feat: taken back (#5)' 'Revert "feat: taken back (#5)" (#6)' 'Revert "fix: older than the range"' \
  'fix: landed again' 'Revert "fix: landed again"' 'fix: landed again' \
  'feat: put back (#7)' 'Revert "feat: put back (#7)" (#8)' 'Reapply "feat: put back (#7)" (#9)' \
  'feat: gone again' 'Revert "feat: gone again"' 'Reapply "feat: gone again"' 'Revert "Reapply "feat: gone again""'; do
  commit "${subject}"
done
expect_notes "${base}" $'**New**\n- Put back\n- Scrobble to Last.fm\n\n**Fixed**\n- Landed again\n- Same button' 'versions, domains, reverts'
# Merges are not read, any internal scope hides a title, and non-ASCII survives.
base="$(git rev-parse HEAD)"
git checkout -q -b side-notes
commit 'fix(sync,ci): both'
commit 'fix: Zürich – café ♪'
git checkout -q -
git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false merge -q --no-ff side-notes -m 'feat: a merge subject'
git branch -q -d side-notes
expect_notes "${base}" $'**Fixed**\n- Zürich – café ♪' 'merge, scope list, non-ASCII'

# Only committed code is built; a public build also has to be on github/dev.
printf 'stray' > stray
for mode in '' --unlisted; do
  seed
  refused_with 'not clean' ./tool/dev_release.sh ${mode}
done
rm stray
# The tree is checked again after the build, before anything is published.
base="$(git rev-parse HEAD)"
for broken in 'FAKE_DIRTY=1:not clean' 'FAKE_MOVE_HEAD=1:HEAD moved'; do
  seed
  refused env "${broken%%:*}" ./tool/dev_release.sh
  rg -Fq "${broken#*:}" "${tmp}/refused.log" || fail "after the build, ${broken%%:*}: $(cat "${tmp}/refused.log")"
  no_writes "${broken%%:*}"
  rm -f stray
  git reset -q --hard "${base}"
done
# NAVIS_DEV_CHECK looks at the finished files and can still stop the upload.
seed
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${@##*/}" > "%s"\nls "$@" > /dev/null\nexit "$(cat "%s")"\n' \
  "${tmp}/checked" "${tmp}/check-exit" > "${tmp}/check"
chmod +x "${tmp}/check"
echo 1 > "${tmp}/check-exit"
refused_with 'NAVIS_DEV_CHECK' env "NAVIS_DEV_CHECK=${tmp}/check" ./tool/dev_release.sh --unlisted
no_writes NAVIS_DEV_CHECK
[[ "$(sed -E 's/^Navis-Dev-[0-9.]+-[0-9]+-//' "${tmp}/checked" | paste -sd' ')" == \
  'android-arm64-v8a.apk android-armeabi-v7a.apk android-x86_64.apk linux.tar.gz' ]] || fail "checked: $(cat "${tmp}/checked")"
echo 0 > "${tmp}/check-exit"
env "NAVIS_DEV_CHECK=${tmp}/check" ./tool/dev_release.sh --unlisted > /dev/null
rg -q '^PUT ' "${FAKE_LOG}" || fail 'a passing check stopped the upload'
seed
refused_with '--own-risk only goes with' ./tool/dev_release.sh --own-risk
# Older code than the live build is refused before anything is built.
base="$(git rev-parse HEAD)"
commit newer
git update-ref refs/remotes/github/dev HEAD
newer_commit="$(git rev-parse HEAD)"
git reset -q --hard "${base}"
seed
sign_seed dev v1.5.0-dev.10501 10501 '' "${newer_commit}"
built="$(wc -l < "${FAKE_FLUTTER_LOG}")"
refused_with 'does not contain the live' ./tool/dev_release.sh
[[ "$(wc -l < "${FAKE_FLUTTER_LOG}")" == "${built}" ]] || fail 'built older code'
git update-ref refs/remotes/github/dev "${base}"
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
echo 'dev_release_test: all tag, build, signed manifest, notes, dry-run, pruning and dev APK checks passed'
