# Quality Gates & Releases

Releases are built and published locally with `tool/release.sh`; `tool/check.sh` is the full local gate. GitHub Actions (`.github/workflows/ci.yml`) runs the steps of `check.sh`, spread over jobs, plus platform builds on every pull request and on pushes to `dev` and `release/**`. Jobs:

- `changes`: classifies the diff (pull request: merge base to head; push: `before..after`). `code=false` only when every changed file is under `docs/`, `.github/ISSUE_TEMPLATE/` or `.github/DISCUSSION_TEMPLATE/`, or is a `*.md`, and nothing is under `.github/workflows/` or `tool/`. A new branch, force-push, empty diff or diff error fails open to `code=true`. The five heavy jobs below need it and are skipped when `code=false`, so a docs-only change still reports the required `ci` check without running them. It also outputs `windows` (see `windows`).
  - **Tested-tree skip (push only):** when a passing same-repo pull request run already tested the identical git tree, the push reports `code=false`, so a squash-merge of a tested PR does not run the heavy jobs again; the step summary links the run. The `tested-tree` job (pull requests, after `ci` succeeds with `code=true`) uploads a `tested-tree-<tree sha>` artifact with 7-day retention; the push looks it up through the artifacts API and ignores expired artifacts and fork runs. The skip needs a readable push diff that leaves `pubspec.lock`, `pubspec.yaml` and `.github/workflows/**` alone, because dev push runs are the only writers of the shared caches; a new branch or an unreadable diff never skips. A force-push with a readable diff may skip, since an identical tree is identical code. A missing artifact, an API or git error fails open to the normal rules, i.e. a full run.
- `static`: bootstrap, format check, `build_runner build` followed by a diff check (committed generated code must be current), analyze, the dead-code check, the tag reader tests, and the self-tests of the release, packaging, installer and Python tooling.
- `test`: five parallel shards that skip `build_runner` because generated code is committed. Shards are file-based: `tool/test_shards.sh 5 <index>` ranks every `*_test.dart` by line count and deals whole files round-robin, and the job runs `flutter test <those files>`. One suite, `navis_audio_handler_navigation_queue_test.dart`, takes 18 minutes by itself, so each shard runs a fifth of its cases (`--total-shards 5 --shard-index`) after its other files. `flutter test --shard-index` splits test cases, so every shard still loaded and compiled nearly all 640 files, which dominated the run time. Each shard fails the job on an empty file list, on test failures or a runner shutdown crash, and on the blocking app warnings in `assert_no_blocking_warnings` (`tool/lib/check_test_log.sh`).
- `native`: prepares JDK 21, Android SDK 37 and Flutter's Android artifacts, then
  runs the pure native fixtures and the repeat bridge runner/contract, then
  `./gradlew checkReleaseAarMetadata :app:checkSideloadReleaseAarMetadata`, which
  fails when any Android module's `compileSdk` is below what a dependency needs
  (nothing is packaged, so it sets `NAVIS_ALLOW_DEBUG_SIGNED_RELEASE=1`). It uses
  [setup-java](https://github.com/actions/setup-java) and the runner image's
  preinstalled Android SDK (`sdkmanager` adds platform 37); the job has a
  15-minute deadline and requires no emulator or secrets.
- `tooling`: the playback harness and validation gate Python suites, Bash syntax checks, and the shard script self-test plus `tool/test_shards.sh --check 5` (every test file lands in exactly one non-empty bucket), and a guard that fails when something `tool/check.sh` runs is in no job here (see [Playback tooling](#playback-tooling-and-final-fixture-evidence)).
- `ios`: on `macos-latest` (free for this public repository), bootstrap then `flutter build ios --simulator --debug` with a 45-minute deadline. It proves the iOS project, its SwiftPM plugins and the vendored Darwin audio code compile. The simulator build is used because it needs no signing or provisioning and is the same build the simulator runtime loop runs; a device or release build (`--release --no-codesign`) adds only the device slice and ahead-of-time compile, which only a local release build exercises today. The job also runs what needs a Mac, which no Ubuntu job can: the pitch-stage C test (`NAVIS_NATIVE_C_ONLY=1 ./tool/equalizer_native_test.sh`), `flutter test test/src/features/settings/data/macos_update_test.dart` (its "running new app without a marker" test is skipped off macOS; targeted file only, because the full suite has macOS-local failures and golden diffs), `./tool/libmpv_fetch_macos_test.sh`, and `xcodebuild test` for the `Runner` scheme (the `macos/RunnerTests` XCTests: dock menu, controls menu, last-window close/quit). The Runner is the XCTest host, so the step first runs `flutter build macos --debug --config-only` (Flutter ephemeral files and `pod install`; CocoaPods ships on the runner image) and builds ad-hoc signed (`CODE_SIGN_IDENTITY=-`, no team or secrets). To run it locally: `flutter build macos --debug --config-only`, then the same `xcodebuild test` command as the workflow (see `.github/workflows/ci.yml`). It uses no secrets. When GitHub has no Mac runner free for 15 minutes it cancels this job with no step run and the run fails; `.github/workflows/retry-mac-runner.yml` then reruns the failed jobs of that run, up to four times. It never retries a real failure or a run that a newer one on the branch has replaced, and GitHub runs it from the copy on `main`.
- `windows`: on `windows-latest` (45-minute deadline), `flutter pub get` then `flutter build windows --debug`, which compiles the Windows runner and the Rust SMTC plugin through cargokit. `tool/bootstrap.sh` is not used (it needs `python3` and only resolves dev dependencies). It runs when `changes` reports `windows=true`: a pull request touching `windows/`, `third_party/`, `pubspec.yaml`, `pubspec.lock`, `tool/libmpv` or `.github/workflows/`, or any non-docs push (also when the tested-tree skip applies). A diff error counts as true.
- `tested-tree`: pull requests only; records the tested tree for the skip above. It is not part of `ci`, and a failed upload only costs a full run on push.
- `ci`: waits for `changes`, the five heavy jobs and `windows`. With `code=true` every heavy job must have succeeded; with `code=false` every one must have been skipped; `windows` must have succeeded or been skipped according to `windows=true|false`; anything cancelled, failed or unexpected fails it. This is the one status to require in branch protection ([git-workflow.md](git-workflow.md#github-settings)).

`.github/workflows/cache-cleanup.yml` deletes the Actions caches of a pull request's `refs/pull/<number>/merge` ref when it closes (they are unreadable elsewhere and count against the 10 GB limit). Fork pull requests get a read-only token, so the step is allowed to fail.

`tool/check.sh` and the CI `test` job set `NAVIS_REQUIRE_SQLITE=1`: a missing native SQLite then fails the database suites (`sqliteAvailable` in `test/helpers/test_database.dart` throws) instead of skipping them.

The `static`, `test`, `native` and `ios` jobs cache `.dart_tool/hooks_runner/shared/sqlite3/build`, (one entry per job, keyed on `pubspec.lock`). With a warm cache the `sqlite3` package's build hook reuses its prebuilt library after checking its hash, so a GitHub release-download outage does not fail the job; a cold cache (new key) still downloads.

Windows media-session changes additionally require the Windows-only isolated
GMTC validation command described in `docs/development/development-workflow.md`:
`tool/windows_smtc_diagnostics.ps1`. It runs after Linux smoke and focused
tests; it is not a replacement for `./tool/check.sh`.
The seek gate sends `TimeSpan` ticks to GMTC and checks the paused position
within 500 ms of five seconds. Restored playback and real play/pause commands
are checked again after restart, with app-owned screenshots retained.

`tool/dev_app.sh run -d linux` accepts interactive, isolated sync/setup
presets. Their profile-mode clone and fixture flows are documented in
`docs/development/dev-testing-builds.md`; they are exploratory launchers, not quality-gate
replacements. Changes to their launch or preparation behavior require focused
scenario tests (`python3 -m unittest tool.dev_sync_scenario_test`), the Linux
app/API runtime loop, and this repository gate. Clone launchers seed
app-support state such as the What's New marker under `<root>/support/`, where
desktop clone builds keep it (see `docs/development/development-workflow.md`).

Diagnostics database defaults are shared through `tool/diagnostics_profile.py`:
application support first (Linux `~/.local/share/com.navis.app.navis/`, macOS
`~/Library/Application Support/com.navis.app.navis/`), the Documents file only
as an existing legacy fallback, with `NAVIS_DIAGNOSTICS_PRIMARY_DB` retaining clone overrides.
Run `python3 -m unittest tool/dev_sync_scenario_test.py tool/diagnostics_profile_test.py`
for path selection, shell-launcher defaults and scenario preparation without
launching the app. Primary certification keeps its normal-path restriction.
`tool/auth_lifecycle_fixture_server.py` writes `host` (the `--bind` address, or
`127.0.0.1` for a wildcard bind) beside `port` in its handshake; the launchers
that sign a clone in to the fixture use it, defaulting to `127.0.0.1`.

Artist queue changes additionally verify early playback and background queue
growth without a modal using `python3 tool/artist_playback_diagnostics.py`.
This bounded Linux fixture gate verifies a three-release artist starting with
one loaded album, Play/Shuffle membership, remote streaming, automatic partial
recovery, expanded cached release hydration, repeated append occurrences,
queue persistence and clean restart. It uses a disposable copied database,
loopback server, process-local credentials and app-owned screenshots; inspect
its PNGs as described in `docs/development/development-workflow.md`.

Changes to the desktop media_kit adapter's mpv properties or the bundled
libmpv additionally run `python3 tool/stream_open_diagnostics.py`. This bounded
Linux fixture gate requires that a 404 stream never reaches a yt-dlp on `PATH`
(libmpv's ytdl hook stays off), that ordinary streams still play, and that an
Azuracast-style ICY radio station plays and stops through its station card,
and that a stream served with an untrusted certificate is refused
(`tls-verify`).

Regenerate Windows SMTC licence notices after Rust dependency changes with
`python3 tool/generate_rust_notices.py` (see `docs/release/release-windows.md`). The script
uses the locked Windows graph and locally fetched Cargo registry sources. Licence
file matching ignores case. A crate without a licence file gets full text for
every SPDX identifier from tracked `tool/data/spdx/` templates; unsupported
fallbacks fail generation. Identical texts share a notice reference.

The colour-name table is generated separately with
`dart run tool/generate_color_names.dart`; `build_runner` does not own it.
Keep its pinned CSV and output together (see `tool/data/color_names/README.md`).

Android Gradle release tasks require `android/key.properties` unless
`NAVIS_ALLOW_DEBUG_SIGNED_RELEASE=1` explicitly permits local debug signing.
Named release tasks fail during configuration; aggregate tasks selecting release
variants fail before task execution. Debug/profile tasks keep their fallback.
`tool/dev_app.sh apk` and `dhu` opt in for local dev APKs (an explicit `0`
retains the strict check). `tool/check.sh` builds no release APKs.
`test/tool/android_release_signing_test.dart` exercises the publication
preflight and local dev opt-in in temporary fixtures with a fake Flutter
executable, without builds, launches or credentials.

Windows libmpv uses a Navis-built LGPL pin with a single verified R2 URL;
remote builds no longer seed the obsolete media_kit archive. Run
`cmake -P tool/libmpv_download_test.cmake` for offline cache, retry and cleanup
checks (downloads are simulated). Also run with
`-DDOWNLOAD_SOURCE="$PWD/linux/CMakeLists.txt"` for the Linux downloader and
`cmake -P tool/libmpv_bundle_test.cmake` for extraction, install and opt-out.
`cmake -P tool/linux_identity_test.cmake` checks the Linux app-identity block
(`NAVIS_APP_ID_SUFFIX`: stable id by default, `.dev` Navis Dev, bad suffixes refused).
Linux release packaging uses the bundled LGPL libmpv rather than a system-mpv
Debian dependency; both packaging paths keep PulseAudio and ALSA loader
dependencies. The separate `tool/libmpv/` recipe publishes binaries and source
archives; see the Windows/Linux release guides for pin updates.

Release notes are generated from `changelog_data.dart`. Write pending entries
as short descriptions of what users notice, merge overlapping changes and
keep their entry types consistent. Historical service announcements can carry
later-removal notes so they do not imply current support. Validate the data,
screen/provider and release-notes CLI with the focused files in
`test/src/features/changelog/`.

## Quality Gate (`tool/check.sh`)

Run before every commit (automatically enforced if the pre-commit hook is enabled):

```bash
./tool/check.sh
```

Checks performed (in order, fail-fast):
1. `/tmp` disk-space preflight
2. Flutter test-log guard fixtures (`tool/check_test_log_test.sh`), test shard
   assignment (`tool/test_shards_test.sh`) and Linux
   desktop-entry installer (`tool/linux_desktop_entry_test.sh`, which also covers the container and
   SSH build identity guards), the runner's sidecar dir isolation (`tool/linux_runner_dirs_test.sh`), and, on Linux, the Navis Dev
   installer (`tool/dev_install_linux_test.sh`, isolated `HOME`, fake curl)
3. Native equalizer response/PCM (Android JVM and the Darwin C DSP, which needs
   a C compiler and is skipped with a message without one) and progressive HTTP
   retry/repeat fixtures (`tool/equalizer_native_test.sh`), Android repeat runner contract
   (`tool/android_repeat_runner_test.sh`) and bridge JVM suites
   (`tool/android_repeat_native_test.sh`; it runs every app JVM unit suite, not
   only the repeat ones), the sync scenario, rescan harness filter read, sync action attribution and libmpv
   download/bundle self-tests (the `static` CI job also runs these and the
   release shell tests), the release-notes failure guard (`tool/release_notes_test.sh`; only a
   missing changelog may fall back to generic notes) and the live-seek app
   identity guard (`tool/live_seek_stress_test.py`; a blank suffix must never
   target the real app package)
4. `./tool/dart_format.sh --check` (reports without rewriting; excludes
   vendored CargoKit, which is checked from its own directory)
5. `dart run build_runner build`
6. `flutter analyze --no-fatal-infos`
7. `dart run tool/dead_code_check.dart` (public declarations, l10n, assets,
   font families and dependencies; new or stale findings and empty baseline
   reasons fail, including test-only declarations unless annotated
   `@visibleForTesting` or baselined with a reason; release/dev tool callers
   count as real use). See
   [baseline maintenance](development-workflow.md#quality-gate).
8. Full `flutter test` in one run (it includes the Drift migration and critical
   routing/provider/playback/library sync suites), with `--coverage` when
   `CI=true`; the log is scanned for failures and the blocking warnings in
   `assert_no_blocking_warnings`

The dead-code CLI self-tests invoke its shared library entry point against
temporary fixtures in-process, avoiding a Dart subprocess compilation per check.

Android repeat bridge fixtures require bootstrap, JDK 21, Android SDK 37,
Python 3 (stdlib only) and GNU `timeout`. Run `flutter precache --android` once
if Flutter's wrapper cache is absent. `tool/android_repeat_native_test.sh` copies
missing ignored wrapper launch/JAR files from that cache, preserving the repository's
pinned distribution URL and checksum. It runs `:app:testSideloadDebugUnitTest`
with `--tests '*JustAudioRepeat*Test' --tests '*JustAudioReplayGainBoost*Test'`
(the two repeat suites and the ReplayGain boost suite, including future added
cases), without installing an APK or starting a device. The runner forces the
sideload test flavor, uses one Gradle worker and in-process Kotlin, bounds the
Gradle JVM to a 2 GiB heap / 768 MiB metaspace / 256 MiB code cache, and disables
persistent daemons. GNU `timeout` limits the invocation to ten minutes with a
ten-second kill grace. Failures and timeout status propagate to `check.sh` and
the CI `native` job. The runner reports the executed count from Gradle's result
XML and requires nonzero, failure-free execution in each named suite, including
when Gradle reuses up-to-date results. Its hermetic contract covers wrapper setup,
flags, counts and failure propagation. Stdlib checks of the maintained workflow
job blocks and inline run steps reject commented-out/removed steps, swallowed
failures, conditional skips and step/job `continue-on-error`, including for the
contract's own step. Unsupported workflow layouts, quoted
`if`/`continue-on-error` keys and YAML anchors, aliases or merges in the `native`
and `ci` jobs fail closed. Twenty-seven committed negative variants prove these checks without a third-party YAML dependency.
The CI native job's actions are pinned to full SHAs with version comments.
Allow about 3.5 GiB host memory for the observed clean-checkout JVM run; cold-cache
time and hosted CI headroom remain unmeasured.

Native EQ fixtures use an available JDK, or Android Studio's bundled JDK.
`ANDROID_STUDIO_JDK` may select an alternate JDK directory. They validate
filter responses, measured PCM gain, headroom, channel isolation, and bypass;
they do not replace Android build and actual device/runtime validation.

The script also checks `/tmp` disk space before starting to prevent misleading test hangs.
Every Flutter test step (including CI coverage) checks its captured log for a
nonzero failure count in the last progress line, `Some tests failed`, or
`One or more uncaught errors occurred shutting down`, even if Flutter exits 0.
The guard strips ANSI sequences and handles carriage-return progress updates;
it prints matching lines and fails the gate.
Captured test logs also reject the repeated `node.built` and `!child.attached`
semantics assertions. The focused runtime gate for these failures is
`./tool/presentation_diagnostics.sh clone / tooltip-semantics`; it checks the
Home player tooltips with app-owned semantics before and after clean restart.

Android Auto projection manifest validation is available as a focused manual
gate:

```bash
./tool/verify_android_auto_manifest.sh
```

It checks that release discovery metadata and the app-owned
`com.ryanheise.audioservice.NavisAudioService` are present and no privileged
media-browser bind permission blocks Android Auto.

Mix and radio runtime checks use an isolated Linux diagnostics clone. The
clone-only `/v1/mix/*` API exercises production providers and queue commits;
an optional Last.fm key file must be owned by the current user and mode 600.
The Last.fm key precedence (a local `NAVIS_LASTFM_API_KEY` define, then the
key saved in Settings) remains unchanged.

Rapid playback navigation has a focused Linux runtime gate:

```bash
NAVIS_DIAGNOSTICS_CREDENTIAL_PATH=/path/to/private-password-file \
NAVIS_DIAGNOSTICS_USERNAME=your-username \
python3 tool/rapid_playback_diagnostics.py
```

The credential file must be a private regular file. The runner clones the
local database, sends overlapping Next/Previous bursts through the authenticated
production handler, checks Pause during a row selection and the final player
state, captures an app-owned screenshot, and repeats the status check after a
clean restart. Evidence lives
under `build/rapid-playback/`. Run it for navigation, queue loading, and player
recovery or adapter changes in addition to `./tool/check.sh`; set
`NAVIS_RAPID_QUEUE_LENGTH=500` for the large-queue case.

Seeking, lyric-follow interaction and audio-adapter changes also require
`python3 tool/seek_reliability_diagnostics.py --platform linux`, and the Android
variant on a disposable emulator when available (see development workflow).
The muted synthetic profile tests early/overlapping seeks, Play/Pause preservation,
backward bursts, completed caches and WAV/MP3/FLAC/Opus with Range fault modes,
then repeats after a clean start. Keep unsupported/failing Range outcomes distinct
from supported seek acceptance. Retain app-owned screenshots and separate platform
evidence under `build/seek-reliability/`; this runtime gate complements the unit,
widget and full quality checks. For changes to seek settlement, recovery or
remote loading, also run `tool/live_seek_stress.py` against a disposable live
account, throttled and unthrottled, on Linux and an Android emulator (see
"Live-server seek stress" in the development workflow); it needs credentials,
so it is a manual gate, not part of `check.sh`.

Android Auto's service-first regression has a separate Android phone-emulator
gate. It builds only the `.dev` sidecar, force-stops it, and binds an external
MediaBrowser client without launching `MainActivity`:

```bash
./tool/android_auto_cold_start_diagnostics.sh
```

The debug sidecar install permits a version downgrade while retaining sidecar
app data, so a newer local dev build does not block this gate.

The diagnostic requires exactly one running, non-automotive Android emulator.
It asserts the service connects within 10 seconds, exposes the four Navis root
tabs, completes audio bootstrap, and emits no fatal Android or Flutter logs.
It complements, but does not replace, the physical-phone DHU projection check.

Compatible shell diagnostics helpers live in `tool/lib/diagnostics.sh`;
callers retain their scenario-specific defines and traps. See
[Development Workflow](development-workflow.md) for new-script guidance.

Library sync metered-network guardrails are exercised by the clone diagnostics
suite (`./tool/sync_diagnostics.sh clone`). Its post-report Library screenshot
is an app-owned artifact for visual verification of the pending hydration
notice. The suite records the matching idle sync status after the performance
sample so Library tab queries do not alter that sample. The saved report's
`databaseCanarySlowSamples` trace attributes reads above 100 ms to their sync
phase and observed event-loop delay without changing the canary thresholds.
`slowFrameSamples` records build/raster detail and approximate sync phase for
frames over the 100 ms maximum. Automatic cellular work remains a single
probe, while a foreground manual check is certified as
`manualMeteredLimitedDiscovery` with one newest-album page, no artist sweep or
bulk-song index, and no more than three album details.
The harness verifies those counts against the durable attempts created after
each action, so an earlier repair result cannot satisfy a later guardrail.
It can simulate network cost overrides without cellular hardware. The focused
action-correlation regression check is `python3 -m unittest
tool.sync_diagnostics_action_test`.

`tool/perf_diagnostics.py` is a manual before/after measurement tool, not a
gate: it needs a real server credential file and the network, and its numbers
depend on the host. Run it around performance-sensitive changes and record the
comparison.

Target-hydration controller isolation has a separate clone-only Linux gate:

```bash
./tool/sync_target_lane_diagnostics.sh
```

It seeds distinct future per-server automatic and retry-cooldown deadlines in
the isolated fixture, then uses the production automatic-sync endpoint to
prove that the app does not start or relabel catalog work before its normal
deadline. It drives a repeated
Home-to-Library-to-Liked transition through the live router and the same
Library-section provider as the visible rail, asserting that catalog status,
aggregate catalog counts, and the controller ledger are unchanged. It then
repeats the Home-to-Liked navigation while the clone is explicitly offline,
then sends an album target request through the production controller and makes
the same assertion while that request is active. It captures the Liked and
Sync Settings presentations and repeats the health/status/screenshot checks
after a clean restart, asserting that the automatic deadline itself did not
move and that both reported deadlines equal the persisted sync-state row. The
retry cooldown must also be unchanged unless a catalog check ran after the
restart (for example, an interrupted Check for updates in the cloned profile).
A completed or budget-limited partial check must have cleared it, and a failed
one must have scheduled a new one. The clone uses the desktop secure-storage
password; when that store is locked or unavailable, set
`NAVIS_DIAGNOSTICS_CREDENTIAL_PATH` to a private password file. The gate stops
with an explicit error if the clone loses its server session.
It also exports and validates the bounded redacted `durableRuns` history, ensuring
target hydration is attributable without sensitive server or library fields and
reaches a recorded terminal outcome rather than merely being accepted.

Unchanged-cursor manual album discovery has its own isolated Linux gate:

```bash
./tool/manual_discovery_diagnostics.sh
```

It copies the primary database into an isolated profile, points it at a
loopback Subsonic fixture that adds one album to a known artist without moving
`getIndexes.lastModified`, and invokes the running app's Check for updates API
while the running app is offline. The gate verifies deferred delta discovery in
the redacted ledger, restores Wi-Fi, and invokes the production automatic entry
point to prove the queued user work runs before its otherwise-future automatic
deadline. It observes only a narrow authenticated album-existence contract,
checks the resumed durable run and its correlated attempt telemetry for
`getIndexes`, newest-list, artist-detail,
and album-detail calls, then opens the discovered album after a clean restart.
It rejects blank compositor screenshots and never sends data to a real server.
With `NAVIS_MANUAL_DISCOVERY_OMIT_EXISTING=1` and
`NAVIS_MANUAL_DISCOVERY_FORCE_MANUAL_RESUME=1`, the same isolated gate returns
a partial artist detail and proves a user Check for updates retains an omitted
existing sibling album while importing the new one.

Server-rescan reconciliation has its own isolated Linux gate,
`python3 tool/rescan_snapshot_diagnostics.py`, which serves the fixture's
`rescan` scenario and asserts a retag, removals and a new scan token reach the
library through Check for updates, the 24 h automatic throttle, and the
metered-network restrictions (see development-workflow.md).

The live clone suite requires the no-override cellular Repair Library action
to defer for `waitingForMobileConsent` before creating repair work or sending
requests. A false `updatesAvailable` value is valid for this consent state.

Large-deletion repair confirmation has a separate deterministic gate:

```bash
./tool/repair_confirmation_diagnostics.sh
```

It creates a fixture candidate with enough server-missing rows to require the
production confirmation boundary, verifies that the committed catalog survives
the pending state and a clean restart, then issues the explicit confirming
Repair Library action and verifies atomic promotion plus its durable redacted
before/after/removal operation-ledger entry. The fixture is isolated and never
modifies a configured server or primary profile. It stamps the clone with the
current library sync model so an older source export cannot start an unrelated
model-upgrade repair during the confirmation restart. The fixture also uses
the production ten-minute sync lease so the large local promotion can finish
without the diagnostic default's six-second expiry. Its inspected Sync Settings
screenshots accompany a saved `repair-confirm-report.json`; the gate also
requires its artist-count database canary to stay within 100 ms at p95 and
500 ms at maximum during the confirmation repair. The screenshot capture must
show the matching `Last library change` summary, proving the
durable evidence is visible to the user as well as the diagnostics API.

First-login and logout ownership are exercised separately with:

```bash
./tool/auth_lifecycle_diagnostics.sh clone
./tool/auth_lifecycle_diagnostics.sh partial
./tool/auth_lifecycle_diagnostics.sh existing-catalog
```

This clone-only Linux profile gate covers the `/initial-sync` route, offline
recovery and app-owned screenshots, safe catalog promotion and restart,
playback-to-sign-out teardown, queue/activity cleanup, and setup cancellation,
including a new sign-in in the same process after a cancel.
The `partial` mode separately proves that a committed catalog with only
incomplete album details opens Home, retains its incomplete state across a
clean restart, and later hydrates the missing tracks through automatic sync.
The `existing-catalog` mode proves that keep-data sign-out and sign-in returns
a completed profile to Home. It also proves that a wipe sign-out or a
cancelled setup followed by a new sign-in starts a fresh setup in the same
process, and that an interrupted first setup with an already promoted catalog
leaves `/initial-sync` through a full scan instead of repeating incremental
discovery. The `partial` mode also repeats manual cache reset and Repair
Library in one process.
It uses a deterministic loopback Subsonic fixture and isolated credential file;
it never reads device third-party credentials or enables personalized Last.fm
or ListenBrainz discovery, and it must never be run in primary-certification
mode.

`tool/presentation_diagnostics.sh` may enable the clone-only
`cachedListenBrainzPresentation` override for an explicit weekly-playlist
route. That path reads only the isolated weekly cache through production
providers; it does not copy, validate, log, or return ListenBrainz credentials
or usernames.
For a remote Search playback capture, it verifies a ready player and advancing
position through the authenticated playback status before accepting the result;
the `playing` flag alone does not prove that audio started.
Its optional remote-seek path verifies resumed progress after a 30-second seek
on both sides of a clean restart.
It may also enable `artistTopTracksPresentationFixture` for an explicit local
artist Top Tracks route. That fixture supplies deterministic rows through the
production provider and never requires a Last.fm key or contacts the configured
server.

Leaving a custom download folder has a focused isolated Linux gate:

```bash
./tool/download_folder_diagnostics.sh
```

An empty clone profile signs in to the loopback lifecycle fixture and
downloads the fixture song into app storage. It then chooses a fixture folder
inside the run root that already holds a user's copy of the song, and turns
the folder off through the Downloads settings switch and its confirmation
dialog. After a clean restart it chooses the folder again, then switches to a
second folder that holds its own copy of the song, which must be adopted in
place. The gate snapshots every file in both folders (path, size, sha256) and
requires the snapshots to stay unchanged from the moment each folder is
chosen. It never reads the primary profile or a real download
folder. Open the `folder-on`, `turn-off-dialog`, `folder-off` and
`restart-folder-off` screenshots. It supplements but does not replace
`./tool/check.sh`, and does not cover Android SAF folders.

Desktop volume restart behavior has a focused manual runtime gate:

```bash
./tool/volume_memory_diagnostics.sh
```

It launches the Linux profile app against an isolated clone, authenticates via
the app API, and verifies volume, mute, Unmute, persistence, and clean restart.
It supplements but does not replace `./tool/check.sh`.

Playback settings autosave has a focused manual runtime gate:

```bash
./tool/playback_settings_diagnostics.sh
```

It signs an isolated clone in to the loopback fixture, flips Scrobbling on the
mounted Playback settings screen, and verifies that the ListenBrainz account,
unmetered-only background sync and desktop volume survive the save and a clean
restart, and that neither the save nor a desktop volume write restarts weekly
ListenBrainz discovery. It supplements but does not replace `./tool/check.sh`.

Current-song row presentation has a focused isolated Linux runtime gate:

```bash
NAVIS_DIAGNOSTICS_PRIMARY_DB=/absolute/path/to/navis.sqlite.sqlite \
  ./tool/playback_indicator_diagnostics.sh clone
```

It verifies authenticated app startup, current/inactive indicators, paused
marker persistence, song switching, app-owned screenshots, log cleanliness,
and a clean restart. The agent must open and inspect the generated PNGs; file
creation alone is not visual confirmation. It supplements but does not replace
`./tool/check.sh`. Set
`NAVIS_QUALITY_GATE_RESULT=passed` for the final post-gate run so its sanitized
validation record includes the quality-gate result.

Visible Flutter changes without a more focused scenario use the generic
presentation gate:

```bash
NAVIS_DIAGNOSTICS_PRIMARY_DB=/absolute/path/to/navis.sqlite.sqlite \
  ./tool/presentation_diagnostics.sh clone / home
```

It drives the live router through the authenticated Navis API, waits for the
acknowledged destination route to settle, and captures the Flutter surface
before and after a clean restart. It validates artifact
containment, PNG metadata, hashes, and permissions, but the agent remains
responsible for opening both images and inspecting the affected region.
AT-SPI and external desktop automation are not substitutes for this gate.
For Search ordering and presentation, set
`NAVIS_PRESENTATION_SEARCH_QUERY`, use route `/search`, and optionally set
`NAVIS_PRESENTATION_SEARCH_REQUIRE_MIXED=1`; the harness asserts relevance-
first/source-tie ordering through the production provider and captures the
settled results before and after restart.
For the recoverable empty failure state, use an intentionally unmatched query
with `NAVIS_PRESENTATION_FORCE_SEARCH_REMOTE_FAILURE=1`. This clone-only switch
sets the authenticated diagnostics override before the production Search
provider runs; it must never be used outside the isolated clone profile.
Set `NAVIS_PRESENTATION_OPEN_NOW_PLAYING=1` to capture the current clone
profile's Now Playing overlay without depending on remote stream playback.
Set `NAVIS_PRESENTATION_SEARCH_FILTER=songs` and
`NAVIS_PRESENTATION_SEARCH_PLAY_REMOTE=1` to additionally play the first remote
song through the production queue path and capture its Now Playing metadata.
For the real Albums filtered-empty state, run
`NAVIS_PRESENTATION_LIBRARY_FILTER_QUERY='no-match' ./tool/presentation_diagnostics.sh clone /library library-filtered-empty`.
For Radio's equivalent, run
`NAVIS_PRESENTATION_RADIO_FILTER_QUERY='no-match' ./tool/presentation_diagnostics.sh clone '/library?section=radio' radio-filtered-empty`.
The Radio path enables a deterministic station fixture; both drive the
production Library filter through its authenticated diagnostics control and
capture the state before and after a clean restart.
For a populated Artist Top Tracks review, run
`NAVIS_PRESENTATION_ARTIST_TOP_TRACKS_FIXTURE=1 ./tool/presentation_diagnostics.sh clone '/library/artists/<artist-id>/top-tracks' artist-top-tracks`.
It applies deterministic clone-only rows before navigating to the production
detail screen.
For the persistent error-notice treatment, run
`NAVIS_PRESENTATION_ERROR_NOTICE=1 ./tool/presentation_diagnostics.sh clone / error-notice`.
It posts a bounded diagnostics-only error to the mounted global notice host,
then captures the visible recovery surface before and after a clean restart.

Desktop layout changes also run the isolated window-mode scenario:

```bash
NAVIS_DIAGNOSTICS_PRIMARY_DB=/absolute/path/to/navis.sqlite.sqlite \
  ./tool/desktop_layout_diagnostics.sh
```

The scenario exercises the authenticated window API and captures 1306×853
standard, 1159×678 short, 887×900 compact, and minimum 800×600 Desktop View.
It also captures the canonical 720×405 Mini Player, its manually resized
560×360 minimum, the Desktop transition gate at both 799×599 and the short
799×444 edge case, the Mini transition gate, canonical Keep Mini restoration,
and a clean Linux profile restart. Desktop captures must retain Favorite,
Lyrics, Queue, Mini Player, and the full volume control without overflow; Mini
captures must keep volume below transport/actions and centered tight metadata,
and every transition choice must remain fully visible. The diagnostic
re-observes the settled Flutter surface after desktop resize or restart
transitions before final capture, so an intermediate compositor frame cannot
count as visual evidence.

### Branding Regeneration

When the canonical `lib/src/icon/Navis_Logo.svg` changes, run:

```bash
./tool/generate_platform_icons.sh
```

This ImageMagick-backed generator refreshes the runtime PNG sources and all
Android, iOS, macOS, Linux, and Windows icon outputs. Android adaptive and
status-bar variants and every macOS downscale are part of the generated
contract. Desktop and Android launchers must retain transparent pixels outside
the circular badge; iOS is intentionally flattened to the required opaque
canvas. Inspect representative platform outputs over light and dark
backgrounds, including the smallest notification/desktop sizes, before running
`./tool/check.sh`.

On Linux, `./tool/dev_app.sh linux` installs a content-addressed user icon, a
`~/.local/bin/navis` launcher, and a desktop file whose `Exec` is that
absolute launcher path, then refreshes the desktop/icon caches before launch.
Use `./tool/dev_app.sh linux-icon` to perform only that cache-safe refresh.
The launcher runs only the release bundle (`./tool/dev_app.sh linux-release`);
`tool/linux_desktop_entry_test.sh` fails if it can run a profile or debug
bundle, which diagnostics scripts overwrite with clone builds.

### Core Gate

Use for the focused release checks when the full development test matrix is not
required:

```bash
./tool/release_gate_core.sh
./tool/release_gate_core.sh --quick
```

## Release (`tool/release.sh`)

Builds selected release artifacts, tags the commit, and publishes the assets plus a signed update manifest to Cloudflare R2 (`tool/r2_publish.sh`) — all from the local machine. A Forgejo release is created only with `--forgejo` (the 1.5.0 bridge for 1.4.x installs). See [release-r2.md](../release/release-r2.md).

### Setup (one-time)

1. Install `jq`:
   ```bash
   # macOS
   brew install jq
   # Linux
   sudo apt install jq
   ```

2. Copy `tool/release.env.example` to `tool/release.env` (git-ignored) and fill in
   the R2 settings and the update signing key path:
   ```bash
   R2_ACCOUNT_ID="<cloudflare-account-id>"
   R2_BUCKET="downloads"
   R2_PREFIX="navis"
   R2_ACCESS_KEY_ID="<r2-access-key-id>"
   R2_SECRET_ACCESS_KEY="<r2-secret-access-key>"
   NAVIS_UPDATE_SIGNING_KEY="$HOME/.config/navis/update-signing-ed25519.pem"
   ```
   Add `FORGEJO_URL`, `FORGEJO_REPO` and `FORGEJO_TOKEN` only if you pass `--forgejo`.
   Key handling is in [release-secrets.md](../release/release-secrets.md).

3. Ensure the script is executable:
   ```bash
   chmod +x tool/release.sh
   ```

### Usage

```bash
./tool/release.sh v0.2.0
./tool/release.sh v0.2.0 --channel=dev --build-only
./tool/release.sh v0.2.0 --targets=android,macos
./tool/release.sh v0.2.0 --all-platforms
./tool/release.sh v0.2.0 --targets=linux --linux-package=deb
./tool/release.sh v0.2.0 --targets=windows --windows-package=exe
./tool/release.sh v0.2.0 --targets=macos --macos-notarize
./tool/release.sh v0.2.0 --targets=ios --build-only --ios-upload
./tool/release.sh v0.2.0 --targets=linux,windows --linux-ssh="linux-builder" --windows-ssh="windows-builder"
./tool/release.sh v0.2.0 --allow-existing-version
```

Or via Makefile:
```bash
make release VERSION=v0.2.0
```

### What it does

The default one-phase behavior below is unchanged. For advance builds,
`--build-only` uses the same build/package/validation paths, checks only local
tags (`release_tag_guard.sh --local-only`), skips R2/Forgejo preconditions, and
stages assets, metadata and release notes with `SHA256SUMS` in git-ignored
`dist/<tag>/`. It requires the release version already committed in pubspec and
stops before any Git mutation or publication. It refuses to overwrite dist.
`--publish-from=dist/<tag>` skips builds and build-host/signing-tool requirements;
it verifies all staged checksums and requires a clean checkout at the recorded
source commit and version before normal remote checks and Git/R2/Forgejo steps.
Build flags cannot be combined with publish-from. The staged channel and
prerelease state are retained; an explicit conflicting value is rejected.
Dist files remain available after publication. Both modes retain the normal
quality gate unless `--skip-checks` is supplied. See the
[two-phase 1.5.0 flow](../release/release-from-linux.md#build-and-verify-150-now-publish-those-files-later).
`test/tool/release_dist_test.dart` runs copied scripts with stub Git, builders,
R2 and curl via PATH in isolated temporary directories; it covers flag errors,
publication isolation, source/checksum guards and exact dist-file uploads.

1. Fails if the requested version was already released, meaning its tag
   (for example `v1.4.1`) exists locally or on origin
   (`tool/release_tag_guard.sh`), unless `--allow-existing-version` is passed
   for an intentional rebuild or retry; the retry then reuses that tag instead
   of creating it. `pubspec.yaml` already naming the version is expected:
   development starts the next version as soon as work on it begins (see
   "Versioning" in [agentic-engineering.md](agentic-engineering.md)), so the
   script reports it and continues. It also fails when it cannot read origin's
   tags. `tool/release_tag_guard_test.sh` covers these cases in
   `tool/check.sh`.
2. Requires `android/key.properties` when Android is selected, before loading
   secrets or running gates. Publication never accepts the local debug-signing
   opt-in, and signer validation fails if the properties file disappears.
   Runs `./tool/check.sh` unless `--skip-checks` is passed.
3. Builds selected artifacts for requested targets (`android`, `ios`, `macos`, `linux`, `windows`).
   Android builds produce the universal `navis-<tag>.apk` plus
   `navis-<tag>-android-<abi>.apk` for `arm64-v8a`, `armeabi-v7a` and `x86_64`.
   The universal remains the default download and the 1.4.x Forgejo bridge asset.
   Each build cleans stale Flutter/Gradle outputs; the universal is staged at
   the repo root before the split build, and same-name root assets are removed
   before copying. Dart obfuscation is disabled; `--split-debug-info` retains
   symbols separately under
   `build/symbols/android/<tag>/{universal,split-per-abi}/`.
   `force-version-code-ignoring-abi=true` in `android/gradle.properties` skips
   Flutter's ABI version-code offsets, so all four APKs share the release build
   number and can update over one another. See [release-r2.md](../release/release-r2.md).
   `ios` builds a signed App Store IPA into `build/ios/ipa/` (never a release
   asset); `--ios-upload` uploads it with `altool`, after a preflight of `ASC_KEY_ID`,
   `ASC_ISSUER_ID` and the key file. A stable run first builds an unsigned
   sideload IPA with `NAVIS_IOS_SIDELOAD=true` and attaches it as
   `<prefix>-<tag>-ios-sideload.ipa`; an iOS-only dev run needs `--build-only`
   ([release-ios.md](../release/release-ios.md)). `tool/ios_release_test.sh`
   covers this with stubbed tools.
   Linux x86_64 builds use the Ubuntu 22.04 container, preserving glibc 2.35
   compatibility, release AOT with split debug info and separate LGPL libmpv.
   Select `--linux-package=bundle|deb|rpm|all`; `all` packages one bundle three ways.
   Package launchers use absolute desktop Exec paths and the existing icons.
   See [release-linux.md](../release/release-linux.md) for capped local-only builds,
   package installation checks and AUR maintenance.
   Windows target outputs the Inno Setup `.exe` installer; the `.zip` is refused
   ([release-windows.md](../release/release-windows.md)). The installer's silent update relaunch uses
   `runasoriginaluser` to avoid restarting Navis with installer elevation.
   macOS target can optionally sign + notarize +
   staple before packaging (`--macos-notarize`). On non-Linux/non-Windows
   hosts, Linux/Windows desktop builds can be delegated to remote SSH builders
   (`--linux-ssh`, `--windows-ssh`).
4. Validates every Android APK package name, version name/code, signing certificate,
   retired active Listen Together/Voyage string absence, and the Artist Top
   Tracks Album Queue marker before upload.
5. Passes `--dart-define=NAVIS_UPDATE_CHANNEL=<stable|dev>` to Flutter builds.
   No build bundles a Last.fm key (see "Last.fm key" below).
6. For `--channel=dev`, defaults Android sidecar identity to `.dev` / `Navis Dev`.
7. Creates an annotated git tag and pushes main/current branch/tag.
8. Publishes to R2 with `tool/r2_publish.sh publish`: uploads each updater asset to
   `navis/releases/<tag>/`, writes `SHA256SUMS`, signs and uploads the channel manifest
   last, then verifies it against the pinned key and the uploaded files. Assets with no
   updater install mode are skipped.
9. With `--forgejo` only, creates a Forgejo release (`prerelease=true` for the dev
   channel or when `--prerelease` is passed) and uploads the same assets to it.
   Both calls load Authorization from a mode-600 header file in the private
   release secrets directory (`curl -H @file`, curl 7.55+), which the EXIT trap
   removes. The token stays out of curl's command-line arguments.
10. Stable non-prerelease releases require GitHub publication by default. The
    preflight checks `gh` authentication and a matching `github` remote before
    building or publishing. `--no-github` is an emergency escape hatch with a
    warning that GitHub-source users will miss the release. After R2 verifies
    all signed metadata and artifact hashes, the script uploads the same
    envelope as `manifest.json`, the artifacts and complete `SHA256SUMS`.
    It rejects non-stable GitHub publishing and stable `--prerelease` without
    explicit `--no-github`, including staged metadata. It checks uploaded
    names/sizes and requires matching GitHub/R2 manifest bytes before success.
    Direct runs retain unique recovery bundles before R2 publication; a later
    failure prints a non-zero result and an exact `--publish-from` retry command.
    See [release recovery](../release/release-r2.md#recovering-when-r2-succeeds-and-github-fails).
    `--allow-existing-version` permits late additions using `--clobber`;
    standalone `r2_publish.sh publish --github` mirrors additions too.
    Run `r2_publish.sh verify --channel=stable --github` for cross-host checks.
    `tool/github_release_test.sh` and `tool/dev_release_test.sh` test these paths
    with stub executables, disposable signing keys and a local fake store.

Before building anything (after the version checks), `release.sh` runs
`tool/r2_publish.sh check`, which fails early if an R2 setting or the signing key is
missing, the signing key does not match `updateSigningPublicKey` in
`lib/src/utils/constants.dart`, or the channel already holds a newer version. The
built files stay on disk until every publish step succeeds, so a failed upload is
retried with `./tool/r2_publish.sh publish --tag=<tag> --channel=<channel> --notes-file=<md> <files…>`.
Stable release tags must be plain `vX.Y.Z`; dev/staging also accept
`vX.Y.Z-<channel>.<build>`. Other suffixes such as `-beta.1` remain rejected.
`tool/dev_release.sh [--dry-run] [--unlisted [--own-risk]]` builds release-signed
Navis Dev sidecar APKs (one per ABI) and the Linux x64 Navis Dev bundle (container build, own bundle
dir), publishes both in one unique build with notes from the commit subjects, and
after verification deletes dev builds older than three days. It needs a clean tree and, unless `--unlisted`, a commit
on `github/dev`; `--unlisted` leaves the dev channel alone, and
`r2_publish.sh point` can make that build current later. It reuses `dev_app.sh` and `r2_publish.sh`; symbols stay
in `~/.cache/navis/dev-releases/`. Build numbering and deletion guards are in
[release-r2.md](../release/release-r2.md). `tool/check.sh` runs `tool/dev_release_test.sh`
using fake build tools, a fake container build and S3, without a build, launch or remote operation.
`r2_publish.sh` refuses to replace a release file whose content differs,
so a given tag is published once with all its files.

Use `--allow-existing-version` only when intentionally rebuilding a version
that was already tagged, such as retrying failed artifact publication. Normal
releases advance the version so installed apps can detect updates; which
increment to use is set out in "Versioning" in
[agentic-engineering.md](agentic-engineering.md). Before 2026-10-03 the guard
compared `pubspec.yaml` instead of the tag, so a version set early on `dev`
needed this flag; it no longer does.

### Release channels

- `stable` channel assets are named `navis-<tag>.*`
- `dev` channel assets are named `navis-dev-<tag>.*`

The app updater uses `NAVIS_UPDATE_CHANNEL` to pick the manifest
(`navis/channels/<channel>/manifest.json`) and rejects a manifest whose signed
`channel` differs. It selects the asset by manifest key, not by file name; see
"Signed manifest and download verification" in [architecture.md](../architecture.md).

### Required environment variables

| Variable | Description |
|---|---|
| `R2_ACCOUNT_ID` | Cloudflare account ID that owns the bucket |
| `R2_BUCKET` | R2 bucket name (`downloads`) |
| `R2_ACCESS_KEY_ID` | R2 API token key ID with Object Read & Write on the bucket |
| `R2_SECRET_ACCESS_KEY` | R2 API token secret |
| `NAVIS_UPDATE_SIGNING_KEY` | Path to the Ed25519 PEM private key that signs update manifests; must match `updateSigningPublicKey` |

Needed only with `--forgejo` (the 1.5.0 bridge release for 1.4.x installs):

| Variable | Description |
|---|---|
| `FORGEJO_URL` | Forgejo instance URL (e.g. `https://forgejo.example.com`) |
| `FORGEJO_REPO` | Repository path (e.g. `user/Navis`) |
| `FORGEJO_TOKEN` | API token with release write access |

Optional variables:

| Variable | Description |
|---|---|
| `R2_PREFIX` | Key prefix inside the bucket (default `navis`) |
| `NAVIS_RELEASE_NOTES_URL` | HTTPS link on `navis.porthorion.com` shown as the release notes link in the update dialog |
| `NAVIS_DEB_MAINTAINER` | Linux Debian maintainer override (default `Porthorion <support@porthorion.com>`) |
| `MACOS_SIGN_IDENTITY` | Developer ID Application signing identity used by `--macos-notarize` |
| `MACOS_NOTARY_PROFILE` | `xcrun notarytool` keychain profile, the fallback for `--macos-notarize` when `ASC_KEY_ID`, `ASC_ISSUER_ID` and the API key file are not all present |
| `NAVIS_LINUX_SSH` | Default SSH target for remote Linux builder |
| `NAVIS_WINDOWS_SSH` | Default SSH target for remote Windows builder |
| `NAVIS_LINUX_REMOTE_DIR` | Remote Linux working dir relative to remote HOME |
| `NAVIS_WINDOWS_REMOTE_DIR` | Remote Windows working dir relative to remote HOME |
| `NAVIS_WINDOWS_FLUTTER_DIR` | Optional Windows-host Flutter SDK directory for remote builds |

Set these in `tool/release.env` or export them in your shell.

### Last.fm key

Navis ships no Last.fm API key (Last.fm requires the key owner's paid plan from
1 Dec 2026). No build script bundles one, even when `NAVIS_LASTFM_API_KEY` is set
in the environment or `tool/release.env`: `release.sh`, `play_release.sh`,
`dev_release.sh`, `dev_app.sh`, `remote_build_linux.sh` and
`remote_build_windows.sh` pass no key define, and the release scripts no longer
scan artifacts for one. Users add their own key in Settings > Integrations.

`AppConstants.lastFmApiKey` reads a plain `--dart-define=NAVIS_LASTFM_API_KEY=...`
for local `flutter run` development only; the key field is hidden while that
define supplies a key.

### Linux package updater checks

`tool/linux/verify_packages.sh` checks the installed owner of `/opt/navis/navis`
as root in Ubuntu 22.04, Debian 12 and Fedora; it no longer expects a manual
write-access fallback. `NAVIS_LINUX_PACKAGE_DIR` selects an absolute artifact
directory for isolated diagnostics instead of the repository root.
`tool/linux/package_update_diagnostics.sh` reuses the R2 publisher/transport and
the source-safe handshake/API helpers in `r2_update_diagnostics.sh`. It builds
profile-mode staging packages with matching embedded versions, supports remote
package/pid/temp-cleanup assertions, and runs real root-script upgrades in the
three verification images. Normal release builds still default to release mode.
See [the Linux release guide](../release/release-linux.md#package-updater-runtime-diagnostics-r1r9)
for usage, owner-driven checks and cleanup. Shell syntax checks alone do not
certify polkit, apt/dnf, dialog states or relaunch; retain R1–R9 runtime evidence.

### Additional packaging prerequisites

Android builds use AGP 9.3.1, the checksum-pinned Gradle 9.5.0 wrapper and Kotlin
2.4.20 with built-in Kotlin enabled. Compile SDK remains 37, target SDK 36,
minimum SDK 24 and Java/Kotlin bytecode target 17. Flutter 3.47.5 still calls
legacy variant APIs, so `android.newDsl=false` is required despite built-in
Kotlin support. This is the compatibility setting described in Flutter's
[migration guide](https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-app-developers).
Remove it when stable Flutter supports the public AGP API surface; AGP 10 must
not be adopted while that legacy dependency remains. Plugin-owned Media3
versions remain resolved by just_audio rather than independently overridden.

The owned Windows SMTC adapter uses the tracked
`third_party/navis_windows_smtc/Cargo.lock` workspace lockfile. CargoKit builds
with `--locked`; dependency updates must regenerate and review this workspace
lock rather than allowing release builds to resolve a different Rust graph.
Do not use a nested `rust/Cargo.lock` as the dependency source of truth.
CargoKit's artifact hash includes the workspace manifest and authoritative lock
for workspace members, so dependency-only fixes and release-profile changes
cannot reuse an artifact keyed solely by unchanged Rust source.
Bootstrap resolves the owned packages' development dependencies as well as the
root app graph, so a fresh checkout can analyze their generators and drivers.

Remote Windows builds prepare the SQLite DLL from the exact root-lockfile
release before contacting the builder. `tool/sqlite3_windows_asset.py` verifies
the download against `asset_hashes.dart` in that resolved Pub package; the
Windows script checks the transferred hash again and uses the supported native
hook's bundled-file source. Missing downloads, wrong release metadata or hash
mismatches fail the build. No older DLL cache fallback or published hook-source
patch is used. The local host needs the resolved Pub cache and network access
to obtain the DLL; the Windows host can remain offline for this native asset.
The asset helper's success/failure tests run in `tool/check.sh`.

- Windows installer mode (`--windows-package=exe`)
  - Requires Inno Setup 6 (`ISCC.exe`) on the Windows build host.
  - Install from https://jrsoftware.org/isdl.php and ensure `ISCC.exe` is on `PATH`.
- macOS notarization mode (`--macos-notarize`)
  - Requires a valid Developer ID Application certificate in keychain.
  - Authenticates with the App Store Connect API key (`ASC_KEY_ID`, `ASC_ISSUER_ID`, the `.p8`
    file; the same key as `--ios-upload`). Without it, requires a `notarytool` keychain profile:
    ```bash
    xcrun notarytool store-credentials navis-notary-profile \
      --apple-id "<apple-id>" \
      --team-id "<team-id>" \
      --password "<app-specific-password>"
    ```

Credential governance and secure handling reference:
`docs/release/release-secrets.md`

Remote desktop build architecture and setup:
`docs/release/multi-os-build-from-mac.md`

## Dependency Health (manual)

Run periodically to check for outdated packages:

```bash
flutter pub outdated
dart pub outdated
```

Or via Makefile:
```bash
make outdated
```

## Release Workflow Summary

The intended flow for shipping a feature or fix:

1. Work on `dev` branch (or a `phase/` branch merged into `dev`).
2. Run `./tool/check.sh` — all checks pass.
3. Commit with Conventional Commits format.
4. When ready to release: merge `dev` → `main`.
5. Run `./tool/release.sh v0.x.0` from `main`.
6. The script handles everything: checks, build, tag, R2 upload and signed manifest.

The manual discovery gate also calls `GET /v1/library/album?verifySongs=true`
(with the fixture album `id`) and requires `persistedSongCount` before and after
restart. A hydration flag or declared server count alone is insufficient proof
that an album's tracks were actually stored.

For sync/outbox changes, the loopback manual-discovery gate accepts
`NAVIS_ANNOTATION_FIXTURE=true` and verifies offline favorites/ratings delivery
using exact typed Subsonic parameters. It enables delivery only to the isolated
loopback fixture and discards copied pending annotations. Sync interaction traces
can reset diagnostics metrics and drive the mounted Albums scroll controller
through clone-only authenticated API endpoints; inspect resulting screenshots
and keep timing interpretation consistent with `docs/development/development-workflow.md`.


Android worker certification can use the isolated profile-sidecar fixture
contract in `docs/development/development-workflow.md`. The opt-in
`NAVIS_DIAGNOSTICS_ANDROID_WORKER_FIXTURE` permits that sidecar's production
secure storage for cross-engine session recovery; it is ignored outside an
Android clone build with a nonempty application suffix. This is separate from
the default in-memory clone credential workflow and from primary certification.

The auth/manual-discovery fixture returns album-specific detail identities for
both its existing and newest album, and an explicit not-found error for unknown
IDs. This permits worker continuation tests to verify every declared fixture
album without accidentally exercising an unrelated identity-mismatch failure.

Large clone-mode first-sync certification can set
`NAVIS_SYNC_DIAGNOSTICS_LEASE_SECONDS=600` at compile time to retain production
lease duration during atomic promotion. `tool/dev_app.sh` applies that value to
its interactive sync presets. Keep the default accelerated lease for
interrupted-owner scenarios; neither mode bypasses the write fence.


Attempt-telemetry changes require migration coverage for schema v77, bounded
phase/transport retention, retry attribution, interrupted recovery, privacy and
terminal-row immutability. In the isolated Linux repair/restart loop, capture
`GET /v1/sync/attempts` and check that the report's `reportedAttempt.attemptId`
matches `sync.runAttemptId` even when auxiliary work completes later. Verify
request/byte totals, publication-phase ordering and the same persisted attempt
after restart. Telemetry capture completion alone is not sync completion.

Frame-attribution changes preserve the legacy build-plus-raster `frames` field
and test independent `frameBuild`, `frameRaster` and `frameSpan` timing, the
5,000-sample cap and atomic window reset. Runtime evidence must state library
size, playback/sync activity and renderer; a no-sync scrolling control cannot
stand in for playback-under-sync certification.

### Responsive layout evidence

For changes to bounded grids, adaptive song rows, Home shelves/carousel,
station cards or desktop playback-time layout, run the focused geometry,
settings migration, occurrence-action, timer and shell regressions, then the
normal full gate. `tool/presentation_diagnostics.sh clone / responsive-layout`
records the initial/restarted Linux pane matrix, preference persistence and
clean logs through authenticated production owners. Its extra captures must
be opened and assessed; Android touch and orientation require separate
sidecar runtime evidence. The clone-only appearance endpoint contract tests
protect input validation, targeted persistence and certification-mode isolation.

For the album-motion/number-header follow-up, the `responsive-polish` label
adds real album-opening and scoped Liked paging actions on both launches.
Inspect all captures and retain the timed route, hover/accessibility, keyboard
paging and number-column alignment tests. The library-action contract tests
reject unsupported payloads, unauthenticated requests and primary certification.

Playback adjustment changes additionally use
`./tool/playback_adjustment_diagnostics.sh` for the isolated Linux runtime,
native PCM frequency checks (440→550 Hz at locked 1.25×, unchanged pitch after
unlocking), linked preset persistence, the desktop player Speed popover and
speed-shortcut round trip, the mini Equalizer popover, preset selection and
return-to-origin navigation, and restart loop. Capture requires PulseAudio/PipeWire
tools and NumPy. The quality gate includes the new conversion/controller, paired
handler, storage, API and responsive widget regression tests through the full
suite; native device/host coverage must still be reported separately.

### ReplayGain boost release evidence

Playback changes that touch the ReplayGain boost (rule, handler send path or the
media_kit adapter) also run `tool/replaygain_boost_diagnostics.sh` on Linux; it
is not part of `./tool/check.sh` because it needs a profile build, a PulseAudio
null sink and a compositor. The Android stage runs `--scenarios a1` against an
emulator (`a3` for the loudness presets and limiter). Windows (the `\\?\` path key) is not covered. See [development-workflow.md](development-workflow.md).

### Equalizer release evidence

The quality gate includes native JVM response/PCM fixtures as well as Dart,
controller, migration, and adaptive widget tests. `tool/equalizer_diagnostics.sh`
adds real Linux output measurements and restart/screenshots; APK builds and the
isolated Android API driver add native bridge/lifecycle evidence. These checks
do not replace physical Android listening or Windows/macOS runtime validation.
See [equalizer.md](../features/equalizer.md).

EQ validation includes the v85 working-draft migration, independent
preset/mode recovery, grouped editing history, precision-preserving band
editors, and clone-only presentation controls. The Linux EQ diagnostics driver
checks preview/cancel with captured PCM as well as persistence and screenshots;
the Android driver checks the corresponding native status and mounted controls
in an isolated sidecar.

Graph EQ validation additionally covers coordinate mapping, precise inline
editing, gesture cancellation/grouped Undo, checkpoint failures and stale edits,
overlap selection, keyboard/large-text layouts, AutoEQ round trips, and a measured
32-band runtime profile through authenticated presentation diagnostics.

Windows SMTC diagnostics use `--no-pub` with a prepared dependency graph,
allow up to five minutes for native build/startup, and wait for restored app
presentation before capturing screenshots. On failure they retain only selected
playback-state fields for diagnosis. Windows PowerShell 5.1 cleanup terminates
the task-owned process tree if authenticated shutdown does not finish.

Apple native runtime checks are deferred by the project owner while Apple
development is unavailable. Record that limitation instead of blocking
non-Apple upgrade handoff or claiming an Apple pass. Emulator media-browser
and MediaSession tests are Android integration evidence; full DHU projection
requires the full Google Android Auto phone component and remains a separate
check. See `docs/platforms/android-auto-testing.md` for the seeded Dev fixture gate.

## Retired phase close-out helpers

The one-off Phase 1 and Phase 4 codec close-out scripts and their Make targets
were removed on 2026-10-13. They were not part of bootstrap, the quality gate
or test infrastructure. Use `./tool/check.sh` and `./tool/release_gate_core.sh`
for maintained gates; see [development-workflow.md](development-workflow.md)
and [troubleshooting.md](troubleshooting.md) for focused database tests and
runtime codec certification. Historical results remain in the progress log.

### Android media-service upgrade contract

The repeat bridge suites run automatically through
`./tool/android_repeat_native_test.sh` in `check.sh` and the CI `native` job.
After changing audio_service or the app-owned media service, configure
`JAVA_HOME` for the Android build's JDK and run
`cd android && ./gradlew :app:testSideloadDebugUnitTest --tests '*NavisAudioServiceRecoveryTest' --tests '*JustAudioRecoveryPositionTest' --tests '*JustAudioRepeatBoundaryTest' --tests '*JustAudioRepeatCallbackTest' --tests '*JustAudioReplayGainBoostTest'`.
This reflects on the private listener and handler-interface names/types relied
on by the lifecycle repair. The position test exercises the vendored Android
error-event path and requires the actual player position before idle/error
publication. The repeat-boundary fixture exercises the actual bridge's loop
policy, playlist-tag eligibility scan and guarded posted action after an
app-visible pause; it drives the posted action directly without a Looper or audio
device. The callback suite additionally reaches production scheduling without
pre-setting `repeatPending`, drives timeline/item listeners with distinct UIDs,
and models app-thread-first as well as native-update-first delivery. App JVM
tests use Android stubs that return defaults, with a host-only Handler queue
provided in test sources. It records actual `post(Runnable)` calls and runs the
captured lambda later, so missing posts, stale captured revisions, completion
suppression and callback tails are exercised. Android Looper scheduling and
native playback-thread timing still require runtime coverage. Run these after
changing just_audio too.
Follow with the profile-clone recovery fixtures in
[development-workflow.md](development-workflow.md); JVM reflection checks alone
do not prove media-session commands or engine survival.

Seek-drag diagnostics contract coverage in `sync_diagnostics_server_test.dart`
checks clone-only authorization and bounded scripted/flick inputs; presentation
controller tests verify one held pointer, intermediate moves and one release.

Playback prefetch checks use the `repeat/chain_end` fixture and gates documented
in [Playback runtime harness](development-workflow.md#playback-runtime-harness).
The repeat fixture uses 30× transcodes to finish current and next files within
its bounded wait; network-free seek classification also verifies the final file.
Seek-oracle self-checks cover raw and offset native clock blips, persistent
rewinds, slow returns and queue/source identity changes.
Repeat-driver checks reject clock blips before real wraps and still reject
missing or duplicate loops. `repeat_one_fill` waits for the backend's song
duration (never seeks from 0), uses disjoint per-duration wrap windows and ends
its observation before a second loop; fixtures cover a zero duration at start, a
true 5 s loop and the 300 s case.

Emulator-boot self-checks (fake adb and clock) cover an adb that stays
`unauthorized`/`offline` (reconnect at 40 s, `InfraError` at 90 s from the first
bad poll even if the state flaps (10 s of a steady `device` state ends the episode), a failed serial-scoped reconnect is an
`InfraError`), and the one boot retry on a fresh guest. Pairing
self-checks cover the interleaved base/fix schedule and that its merged evidence
still verifies. None of these starts an emulator or a runtime matrix.

Android cut-splice self-checks reject a missing/zero base `cutsObserved` count (a splicing base has zero reloads), use
only cut cells for the frozen median, and reject decoded files whose length
differs by more than 20 ms even when RMS over their common prefix is zero.
`cut5` is included only in Android's full case list. These unit checks do not
replace the Android base-vs-fix run.

Memory-soak self-checks cover swap-out with a flat `Pss + SwapPss` total,
identical negative slopes, real growth and missing kernel fields in either
variant, including a single incomplete repetition. The harness gates the total
from `smaps_rollup`; resident PSS is informational and Dart heap stays gated.

## Playback tooling and final fixture evidence

Local `./tool/check.sh` retains every captured step log in a unique
`build/check/run-*` directory and propagates both command and tee failures.
It now includes `python3 tool/playback_harness_test.py` and
`python3 tool/validation_gate_test.py` (Linux only: it needs pidfd and
child-subreaper support, so other hosts skip it with a message); existing
checks remain required.
CI's focused `tooling` job runs these two Python suites (NumPy for PCM oracle
self-checks) plus Bash syntax checks. The aggregate `ci` job requires it. This
adds no duplicate Flutter suite and starts no runtime matrix, build or emulator.

Before: run check.sh, Linux `ab --all --full`, then Android `ab --all --full`
separately. After: `python3 tool/playback_harness.py gate --base github/release/1.5`.
See the [exact commands, deadlines, locks and handoff protocol](development-workflow.md#final-fixture-gate-and-ownership).
The gate retains all 424 A/B fixture cells, per-step logs and machine/human
summaries. Missing platforms, incomplete evidence, changed candidates, capture
failures and timeouts never pass. Explicit reuse requires exact source/base,
Flutter/configuration/environment, full-platform cells and intact artifacts;
no automatic reuse or substitute run is inferred.

Exit 0 establishes only the quality gate and the complete Linux/Android fixture
matrices. The [coverage map](playback-validation-coverage.md) keeps standalone
diagnostics, native service tests, OS controls, live-server and applicable
physical/manual acceptance outstanding. Independent reviewers assess those
artifacts and gaps; fixture evidence cannot certify whole playback acceptance.
Task C owns actual heavy execution and runtime acceptance for this workflow.

Bounded-command cleanup uses Linux child-subreapers and pidfds, retaining inherited
locks through descendant reaping. Focused real subprocess tests in
`tool/validation_gate_test.py ProcessCleanup` cover nested separate sessions,
TERM-resistant descendants, an already-exited parent, timeout and cancellation,
original error retention, lock retention and an unrelated surviving control.
These small tests do not establish app/emulator cleanup or platform acceptance.
See the [workflow cleanup contract and limitations](development-workflow.md#final-fixture-gate-and-ownership).
