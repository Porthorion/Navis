# Signed updates from Porthorion or GitHub

From 1.5.0 on, Navis checks for updates at
`https://downloads.porthorion.com/navis/channels/<channel>/manifest.json` and
downloads release files from the same host. Versions before 1.5.0 read the
Forgejo releases API instead. 1.5.0 is the bridge release: it goes out through
Forgejo, R2 and GitHub. Stable users may choose R2 or GitHub; dev and staging
always use R2. Both stable sources publish the same signed envelope and artifacts.

## Bucket layout

Cloudflare account `996fdfc369ba7a04b1fd6fef7434cd3a`, bucket `downloads`,
custom domain `downloads.porthorion.com`. The bucket is shared with other
Porthorion projects; Navis owns the `navis/` prefix.

```
navis/channels/stable/manifest.json   Cache-Control: no-cache
navis/channels/dev/manifest.json      Cache-Control: no-cache
navis/channels/staging/manifest.json  test channel; no shipped build reads it
navis/releases/<tag>/<asset>          Cache-Control: public, max-age=31536000, immutable
navis/releases/<tag>/SHA256SUMS      Cache-Control: no-cache (SHA256SUMS.<channel> off stable)
navis/releases/<tag>/manifest.dev.json  Cache-Control: no-cache (dev publishes; read by `point`)
navis/cast-receiver/{index.html,receiver.js}  Cache-Control: no-cache (tool/publish_cast_receiver.sh)
```

Release files (everything except `SHA256SUMS`) are immutable: `tool/r2_publish.sh` refuses to replace an object
whose content differs, and Cloudflare's edge keeps serving a cached copy for a
year anyway. Fix a bad release by publishing a newer version, and never delete and re-upload a
release file under the same name: clients behind a cache that still holds the old bytes
would fail the SHA-256 check for up to a year. Channels never
move to an older version, or to an older build at the same version on dev/staging;
the one exception is `point --back` on dev. The stored `manifest.dev.json` of a dev
tag is metadata like `SHA256SUMS`, not a release file.

## Manifest

The manifest file is a signed envelope:

```json
{ "payload": "<base64 of the payload JSON bytes>", "signature": "<base64 Ed25519 signature over those bytes>" }
```

The decoded payload:

```json
{
  "schema": 1,
  "channel": "stable",
  "version": "1.5.1",
  "build": 10501,
  "tag": "v1.5.1",
  "published_at": "2026-11-01T12:00:00Z",
  "notes": "markdown release notes (optional)",
  "notes_url": "https://navis.porthorion.com/... (optional)",
  "assets": {
    "androidApk": { "url": "https://downloads.porthorion.com/navis/releases/v1.5.1/navis-v1.5.1.apk", "sha256": "<hex>", "size": 123 }
  }
}
```

Asset keys are based on the `UpdateInstallMode` names: `androidApk`,
`androidApk-arm64-v8a`, `androidApk-armeabi-v7a`, `androidApk-x86_64`,
`windowsInstaller`, `macosBundle`, `iosSideload`, `linuxDeb-amd64`,
`linuxDeb-arm64`, `linuxRpm-x86_64` and `linuxBundle`. Starting with 1.5.1,
`linuxRpm` selects the matching RPM architecture key for in-app installation
through dnf. A missing package architecture is never replaced with a Debian
asset. Portable installs and AUR/unknown owners use `linuxBundle`; the latter only for
notes, and update through their package manager. Releases up to 1.5.5 published the tarball as
`linuxPortable`. That key must not come back on any channel, because the updater of those versions
deletes the user's files; `r2_publish.sh` never writes it and renames it when it
completes an older manifest of the same tag. The same goes for `windowsPortable` (the Windows ZIP),
which is left out. See [release-linux.md](release-linux.md#updating-without-touching-the-users-files). The stable
unsigned sideload IPA (`navis-<tag>-ios-sideload.ipa`) is published under
`iosSideload`. The iOS sideload build selects only that key, verifies its URL,
size and digest like any asset, and then links to the GitHub release page: iOS
cannot install an update itself, so the IPA is never downloaded in-app. The
App Store IPA is never published. Additional asset keys do not change
schema 1; clients ignore keys they do not select.

`commit` is the full sha of the built commit, in dev publishes only; the app
ignores it.

`build` is an optional integer in the signed payload. Stable compares only
semver. Dev and staging also accept an equal semver when `build` is greater
than the installed `PackageInfo.buildNumber`. A lower semver is never offered,
even with a higher build. Missing `build` retains semver-only behavior; malformed
build values are rejected. The schema stays at 1, so older manifests work.

The app accepts an update only when the signature verifies against
`AppConstants.updateSigningPublicKey`, the payload's `channel` matches its own
channel, the version/build is newer under those rules, and the signed asset URL is
under the selected source’s allowed prefix (R2 by default). After downloading, it checks the file's
size and SHA-256 before installing anything. Anyone who can write to the
bucket can therefore break updates, but cannot ship a different build.

### Choosing the source

Stable builds persist `porthorion` (default) or `github` beside integration
settings. R2 uses `channels/stable/manifest.json`; GitHub uses
`https://github.com/Porthorion/Navis/releases/latest/download/manifest.json`.
Both serve identical signed envelopes. GitHub downloads are derived only after
verification from the signed stable `tag` and signed artifact basename; the
signed size and SHA-256 remain unchanged. Dev and staging always use R2.
The UI source control is hidden for iOS and store-delivered Android installs.

Only HTTPS on the exact R2 base or selected GitHub repository's release-download
prefix is allowed. GitHub redirects may also reach `objects.githubusercontent.com`
and `release-assets.githubusercontent.com`; every hop is checked before contact.
No failure contacts the other source. A source change resets the verified cache
and throttle, including across restarts.

### Android APKs

Starting with 1.5.0, `tool/release.sh <tag> --targets=android` produces all four APKs:

| Asset | Manifest key | Purpose |
|---|---|---|
| `navis-<tag>.apk` | `androidApk` | Universal, default manual download and fallback |
| `navis-<tag>-android-arm64-v8a.apk` | `androidApk-arm64-v8a` | ARM 64-bit |
| `navis-<tag>-android-armeabi-v7a.apk` | `androidApk-armeabi-v7a` | ARM 32-bit |
| `navis-<tag>-android-x86_64.apk` | `androidApk-x86_64` | x86 64-bit |

Flutter does not build a 32-bit x86 APK. Keep the universal filename exactly
`navis-<tag>.apk`: 1.4.x Forgejo clients look for it during the 1.5.0 bridge
release. Dev-channel `release.sh` builds use the `navis-dev` prefix.
The 1.5.0+ updater reads `Build.SUPPORTED_ABIS[0]` through the existing Android
distribution channel and prefers the corresponding split asset. Missing split
assets, unknown ABIs and unavailable device metadata fall back to `androidApk`.
That works on stable; a dev manifest has no generic `androidApk`, so such a device
gets no offer there.
The chosen asset still requires the signed URL, size and SHA-256 checks.

`android/gradle.properties` sets `force-version-code-ignoring-abi=true`.
Flutter's Gradle plugin reads this property and skips its usual split APK
`abiVersionCode * 1000 + versionCode` override. Universal and split APKs
therefore share the release build number (10500 for 1.5.0), allowing updates
between them without an ABI offset causing a downgrade. Every APK must pass
package, version name/code, release-certificate and release-string
validation before publication.

The universal APK is copied outside `build/app` before the split build cleans
its outputs. Both builds use the same sideload flavor and Dart defines, with
`--split-debug-info` and no Dart obfuscation; their symbols remain separate under
`build/symbols/android/<tag>/universal/` and
`build/symbols/android/<tag>/split-per-abi/`.

## Publishing

`tool/release.sh` builds, tags, and then calls `tool/r2_publish.sh publish`.
Before it builds anything it runs `tool/r2_publish.sh check`, which fails if
the R2 settings are missing, if the signing key does not match the key pinned
in `constants.dart`, or if the channel already holds a newer version.

For a two-phase release, `release.sh <tag> --build-only` instead stages the
validated selected assets and checksums under `dist/<tag>/`, without R2
checks or Git/release publication. `release.sh <tag> --publish-from=dist/<tag>`
verifies the staged files and source commit, repeats the normal remote
preconditions, and runs the same Git and R2 publication flow without rebuilding.
The channel, prerelease state and notes come from the bundle; `--forgejo` is
still required on release day for the 1.5.0 bridge. The dist files are retained.
GitHub publication is automatic for stable releases; `--github` remains accepted explicitly:

```bash
./tool/release.sh v1.5.0 --publish-from=dist/v1.5.0 --skip-checks --forgejo --github
```

Stable, non-prerelease publication requires GitHub by default, including direct
build-and-publish runs. Before building or publishing, `release.sh` checks `gh`
authentication and a `github` remote matching `Porthorion/Navis` (or the existing
`NAVIS_GITHUB_REPO` override). `--build-only` stays local. An emergency
`--no-github` escape hatch prints a warning: users who selected GitHub will not
see this release. GitHub publishing is stable-only: `--github --channel=dev`
is rejected. `--prerelease` on stable is also rejected unless `--no-github` is
explicit, including when the prerelease flag comes from a staged bundle. Use
`tool/dev_release.sh` (or standalone R2 staging publication) for prereleases.

After R2 verifies the signature and every artifact's size and SHA-256,
`release.sh` takes the exact fetched envelope and attaches it as `manifest.json`
alongside the same artifacts and `SHA256SUMS` on GitHub. It checks uploaded names
and sizes, then downloads GitHub's manifest and compares its bytes with the
verified R2 envelope. Signature verification remains pinned to the same key;
there is no API token in the app and no GitHub API lookup.

### Recovering when R2 succeeds and GitHub fails

R2 publication completes first. A GitHub push, upload, asset check or manifest
comparison failure exits non-zero and prints `R2 succeeded but GitHub is not
verified` plus an exact, shell-quoted `Resume:` command. A run with GitHub
enabled cannot succeed without the final manifest byte comparison. The explicit
`--no-github` emergency opt-out remains the exception and prints its warning.

Run the printed command from the same checkout, after resolving the reported
failure. For example (replace the directory with the one printed):

```sh
./tool/release.sh v1.5.0 --publish-from=dist/v1.5.0-recovery.ABC123 --allow-existing-version --skip-checks --github
```

Direct build-and-publish runs retain a checksummed bundle under a unique
`dist/<tag>-recovery.<suffix>/` before publishing to R2. Existing
`--publish-from` runs reuse their original bundle. Keep the bundle and the
checkout at its recorded source commit until recovery succeeds. Resume verifies
its checksums and source/tag identity, republishes to R2 without rebuilding,
then creates the missing GitHub release or retries uploads with `--clobber`.
It finishes only after GitHub's downloaded manifest matches the freshly verified
R2 envelope. Immutable artifacts are reused; retrying may refresh the signed
manifest's publication timestamp on both hosts.

The resume command omits `--forgejo` to avoid creating the bridge release twice.
If the interruption was in that optional bridge step, complete any missing
Forgejo publication separately. `--skip-checks` reuses the release's prior
validation; it does not skip bundle, R2 or GitHub verification.

For late additions such as the Windows installer, use `release.sh` with
`--allow-existing-version`, or explicitly mirror the merged manifest and new
asset with:

```sh
./tool/r2_publish.sh publish --channel=stable --tag=v1.5.0 --github <installer.exe>
./tool/r2_publish.sh verify --channel=stable --github
```

Standalone `publish --github` requires an existing GitHub release; initial
creation belongs to `release.sh`. The existing GitHub release keeps its earlier assets; `gh release upload
--clobber` replaces `manifest.json` and `SHA256SUMS` and uploads the added assets.
A failed GitHub step leaves R2 ahead until the operator retries; the app never
falls back between sources. The manifest comparison also detects this gap.
Standalone R2 publication without `--github` does not update GitHub.

See [release-from-linux.md](release-from-linux.md#build-and-verify-150-now-publish-those-files-later)
for the exact 1.5.0 build, verify and publish commands.

- 1.5.0 only: `./tool/release.sh v1.5.0 --forgejo …` also creates the Forgejo
  release that 1.4.x installs look for.
- Later releases: `./tool/release.sh v1.5.1 …`.
- More files for the same version (another Linux package, or the
  macOS zip built on a Mac): run `release.sh` again with `--allow-existing-version`,
  or `tool/r2_publish.sh publish --github` with just those files. When the channel already
  points at that tag, the new assets are added to its manifest (after checking the
  current manifest's signature) and `SHA256SUMS` is rewritten.
- Retry a failed upload: the artifacts stay in `build/` until every publish
  step succeeds, so run
  `./tool/r2_publish.sh publish --tag=v1.5.1 --channel=stable --notes-file=<md> <files…>`
  again. Files that were already uploaded are skipped.
- Check what clients see: `./tool/r2_publish.sh verify --channel=stable --github`. It
  checks the signature against the pinned key and downloads every asset from
  origin (bypassing the edge cache) to compare its size and SHA-256.

Uploads use the S3 API through `curl --aws-sigv4`, so no AWS CLI or rclone is
needed. The settings live in the git-ignored `tool/release.env`; see
`tool/release.env.example`.

## Navis Dev releases (Android APK and Linux bundle)

From the Linux coordinator with Android release signing configured and the R2
settings in `tool/release.env`, run:

```sh
./tool/dev_release.sh --dry-run
./tool/dev_release.sh
./tool/dev_release.sh --unlisted   # upload only; the dev channel stays as it is
```

Each run builds release-signed `.dev` sidecar APKs for `arm64-v8a`,
`armeabi-v7a` and `x86_64` in one Flutter call (`--split-per-abi`), through
`dev_app.sh apk`, with `NAVIS_UPDATE_CHANNEL=dev`, no Dart obfuscation and split
debug info. All three have the same `versionCode`
(`force-version-code-ignoring-abi` in `android/gradle.properties`). Dry-run does the
local build, validates each APK's package, version and release certificate, signs the planned manifest, and performs read-only R2
checks. It prints `DRY-RUN PUT`, `DRY-RUN VERIFY` and `DRY-RUN DELETE` operations;
it does not upload or delete. The last lines print the APK and Linux download URLs.
Release signing is required even in dry-run; debug signing is refused.

The working tree must be clean, because the signed manifest names the built
commit (`commit`); it is checked again after the build, and `HEAD` must not have
moved. A listed build also has to follow the commit rule below. `--unlisted` may
come from any commit, but is refused when `currentSchemaVersion` is higher than on `github/dev`:
whoever installs such a build cannot go back to a normal one. `--own-risk`
overrides that; it is for a person at the keyboard, never for a timer.

`NAVIS_DEV_CHECK=<program>` runs your own check on the finished files (the APKs,
then the tarball, as arguments) before anything is uploaded, for example for
strings of the build machine. When it fails, nothing is uploaded.

After the APK, the script builds the Linux x64 Navis Dev bundle with
`dev_app.sh linux-bundle` (the Ubuntu container of
[release-linux.md](release-linux.md); it needs Docker and about 6 GiB of RAM and
adds several minutes). The bundle uses the same version name, build number and
dev defines, the `.dev` Linux identity (`com.navis.app.navis.dev`) and its own
bundle dir `build/dev-releases/linux-bundle`, so the stable launcher's
`build/linux/x64/release/bundle` is never replaced. The tarball is renamed
`Navis-Dev-<version>-<build>-linux.tar.gz`, which `r2_publish.sh` files under the
`linuxBundle` manifest key. Before any remote write the script checks that the
tarball holds `data/com.navis.app.navis.dev.desktop`, that the runner binary
carries the dev id and that `data/flutter_assets/version.json` matches the
version and build; a mismatch or missing file stops the release. APK and tarball
go out in one `r2_publish.sh` call: one manifest, one tag. The Linux app then self-updates from this manifest like the
phone does (`linuxBundle` manifest key, see
[../platforms/linux-navis-dev.md](../platforms/linux-navis-dev.md)).

The version name remains the semver from `pubspec.yaml`. `dev_build_number.py`
allocates `max(10,500,000 + seconds since 2026-01-01 00:00:00 UTC, previous + 1)`.
The locked counter at `~/.cache/navis/dev-releases/build-number` is shared across
worktrees. It prevents collisions for repeated builds in the same second and
keeps numbers increasing across days and clock rollback. Numbers must exceed
10500 and remain below Android's 2,100,000,000 limit; exhaustion fails before
building. Manual `dev_app.sh apk` builds use the same allocator unless an explicit
Flutter `--build-number` is supplied. Dry-runs and failed builds consume numbers.
Keep the counter; gaps are harmless. Use one coordinator for publishing: its
`release.lock` serializes the complete dev build/publish/cleanup, and a dev
`publish` or `point` started by hand takes the same lock. Waiting for it ends with
an error after 2 hours. Right before the channel is written it is read again; a
channel that changed during the run is not overwritten. The R2 preflight rejects
stale builds from other machines. The lock is local, so do not run competing
publishers on other hosts.

### Commit rule

A listed dev `publish` (and its `check`) and a forward `point` need a commit that
is on `github/dev` (the local remote-tracking ref; fetch first) and, when the live
manifest names a commit, is that commit or a descendant of it. `point --back` needs
only the first half, `--unlisted` neither. `publish` takes the commit from
`--commit=<full sha>` or from the tag's stored manifest; `release.sh --channel=dev`
only builds.

Publishing a dev tag again keeps the assets, commit and notes of its stored
manifest (and of the channel, when it names the tag). Given files and notes win; a
different commit is refused.

Each build uses `v<version>-dev.<build>` as its R2 tag and
`Navis-Dev-<version>-<build>-android-<abi>.apk` as its immutable APK names
(manifest keys `androidApk-<abi>`; there is no generic `androidApk`). No Git tag or
pubspec change is made. Symbols stay under
`~/.cache/navis/dev-releases/<tag>/symbols` (Linux ones in `.../symbols/linux`); the APKs and tarball stay in `build/dev-releases/`.
`r2_publish.sh` infers the signed `build` from the unique tag, or accepts
`--build=<int>` (which must agree with the tag). Dev and staging accept
`v<version>-dev.<build>` and `v<version>-staging.<build>`; stable tags stay strictly
`vX.Y.Z`. Staging can therefore test the same dev tag; any live staging reference
protects that tag from dev cleanup.

### Release notes

`dev_release.sh` writes them from commit subjects only, from the `commit` of the
live dev manifest to `HEAD`: `feat`, `perf` and `fix` titles under New, Faster
and Fixed (bold lines), newest first, each once, at most 15, then "And N more."
Scopes `ci`, `tool`, `test`, `docs`, `build`, `release` and `deps` are left out,
trailing `(#123)` or `(1.5.6)` is removed, and a title that could become a link
(a bare domain such as `name.com` included), a mention or markup (or is longer
than 140 characters) is dropped. A `Revert "<subject>"` removes that subject
from the notes. Work that users cannot see is titled `refactor:`, which keeps it
out. Without a live `commit` that is an ancestor of `HEAD`, for a commit that is
not on `github/dev`, or without such a title, the notes read "Small fixes and
internal work."

### Pruning

After a listed publish or a forward `point` on dev has verified, `r2_publish.sh`
deletes the files of every tag that is all of: `vX.Y.Z-dev.N` with `N` from the
clock of `dev_build_number.py`, older than three days by that number, not one of
the three newest dev builds below the live one, not the tag that was live before
the run, and not named (tag or asset URL) by the
stable, dev or staging manifest, all three read and authenticated right before
the delete. Everything else stays. A listing or manifest that cannot be read, an
unexpected object in a tag's folder or a dev channel that no longer names the new
build deletes nothing. The run then fails and says that the build is published.
Publishing the already live tag again prunes nothing, because the build before it
is no longer known. Unlisted runs never prune.

Builds installed before the equal-version comparison change need the updated
sidecar installed once manually.

The plan can also be checked for an already-built APK, without rebuilding:

```sh
./tool/r2_publish.sh publish --channel=dev --tag=v1.5.0-dev.10500001 \
  --commit=<full sha> --dry-run build/dev-releases/Navis-Dev-1.5.0-10500001-android-*.apk
```

Run `./tool/dev_release_test.sh` for hermetic tag, counter, signed manifest,
immutable asset, `--unlisted`, `point`, git state, release notes, dry-run, pruning and APK
validation coverage. It uses disposable keys, fake Flutter/Android tools and a
local fake S3 store. `tool/check.sh` includes this shell test.

### Stored manifest, unlisted builds and `point`

Every dev publish also stores its signed manifest at
`releases/<tag>/manifest.dev.json`, after the files and before the channel. Every
file is checked (signed size and SHA-256) before the channel is written.
`--unlisted` stops there: it checks the uploaded files, never writes the channel
manifest and never prunes. Its build installs over an existing Navis Dev from the
printed link and moves to the next listed build by itself.

`point` makes an uploaded build the current one by copying its stored manifest
to the dev channel, byte for byte:

```sh
./tool/r2_publish.sh point --channel=dev --tag=v1.5.0-dev.10500001 [--back [--delete=<tag>]] [--dry-run]
```

It refuses, before writing, a tag without a stored manifest, a manifest that is
not signed by the pinned key or does not belong to that tag, a file that does not
answer with the signed size and SHA-256, and a build that is not higher than the
live one, or breaks the commit rule. `--back` requires a lower build instead. Installed apps never downgrade:
after `--back`, those on the bad build wait for the next one.

`--back` alone removes nothing. To withdraw a bad build, add `--delete=<tag>`
with the live tag: once the channel is verified on the older build, that tag's
files are deleted, whatever their age. It fails if a manifest still names the tag
(the channel has moved by then), and refuses up front if the tag is not the live
one or not a clock numbered dev build. If the delete is interrupted, run the same
command again: with the channel already on the target it only deletes, and only a
tag with a higher build than the target. Only builds that were not pruned can be pointed at.

## Signing key

Created once with:

```sh
(umask 077; openssl genpkey -algorithm ed25519 -out ~/.config/navis/update-signing-ed25519.pem)
openssl pkey -in ~/.config/navis/update-signing-ed25519.pem -pubout -outform DER | tail -c 32 | base64
```

The second command prints the value for `updateSigningPublicKey`. Keep the
private key outside the repository, with an offline backup in the password
manager. **If it is lost, installed 1.5.0+ builds can no longer be updated**;
users would have to reinstall a build with a new pinned key by hand. If it
leaks, ship a release (signed with the old key) that pins a new key, then
retire the old one.

## Testing a channel without users

Shipped builds only read `stable` or `dev`. To test end to end, build with
`--dart-define=NAVIS_UPDATE_CHANNEL=staging`, publish a newer version to
`staging` with `tool/r2_publish.sh publish --channel=staging …`, and use the
diagnostics routes `GET /v1/diagnostics/update`,
`POST /v1/diagnostics/update/check` and `POST /v1/diagnostics/update/download`
(download plus size and SHA-256 check, no install) to see what the app decided.
`tool/r2_update_diagnostics.sh` automates this on Linux: it launches a profile clone on
`staging`, then checks a missing manifest, a signed offer, a verified download, a corrupt
asset, a forged manifest, and a full apply, swap and relaunch.
`tool/r2_update_diagnostics_android.sh` builds a `.r2test` profile sideload APK and runs the
same offer, download, corrupt and forged checks on a booted emulator (installing the APK
needs the system prompt, so it stops before install). Delete the
staging objects afterwards.

## Forgejo during the transition

1.4.x installs keep polling
`https://git.porthorion.com/api/v1/repos/khalifa/Navis/releases` and download
1.5.0 from there. That endpoint and the 1.5.0 asset downloads must stay
readable without signing in until 1.4.x installs are gone. The exception is
`navis-v1.5.0-linux.tar.gz`: it must not be on that release, because the updater of
1.4.x deletes everything else in the app folder when it applies it (see
[release-linux.md](release-linux.md#updating-without-touching-the-users-files)).
`release.sh --forgejo` leaves the Linux tarball out. Before making the
repository private, move the releases to a public releases-only repository at
the same path, or serve compatible JSON from a proxy.
