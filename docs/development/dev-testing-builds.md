# Dev Testing Builds (Side-by-Side)

This guide explains how to create and run "dev" builds without overwriting your stable install.

## Goal

- Keep your stable app installed.
- Install/run a separate dev variant.
- Ensure in-app updater checks the correct release channel.

## Android (Fully Side-by-Side)

Use the helper script:

```bash
./tool/dev_app.sh run -d <device-id>
```

Or build a dev APK:

```bash
./tool/dev_app.sh apk
```

`apk` and `dhu` allow debug signing of local dev release-mode APKs when
`android/key.properties` is absent, using `NAVIS_ALLOW_DEBUG_SIGNED_RELEASE=1`.
Set that variable to `0` to require real keys. Published Android releases via
`tool/release.sh` always require the properties file and signer verification.

Defaults used by `tool/dev_app.sh`:

- `NAVIS_APP_ID_SUFFIX=.dev`
- `NAVIS_APP_NAME="Navis Dev"`
- `--dart-define=NAVIS_UPDATE_CHANNEL=dev`

Result:

- Stable package remains `com.navis.app.navis`
- Dev package installs as `com.navis.app.navis.dev`
- On Linux Navis Dev is the app id `com.navis.app.navis.dev`: its own data dir
  (`~/.local/share/com.navis.app.navis.dev`), temp dir, keyring entries, icon
  (`navis-dev`) and desktop entry. `./tool/dev_app.sh linux` runs that identity
  and installs nothing; `linux-icon` and `linux-release` always build and install
  the stable Navis.

### Linux Navis Dev install and self-update

`./tool/dev_release.sh` also publishes the Linux bundle (see
[../release/release-r2.md](../release/release-r2.md), which also covers the three
Android APKs, `--unlisted` and `r2_publish.sh point`). Install it next to the
stable Navis with:

```bash
./tool/dev_install_linux.sh              # latest signed dev-channel bundle
./tool/dev_install_linux.sh Navis-Dev-<version>-<build>-linux.tar.gz   # local tarball
./tool/dev_install_linux.sh --uninstall  # keeps Navis Dev's data
```

It verifies the manifest signature and the tarball hash, then writes only
`~/.local/share/navis-dev`, the `~/.local/bin/navis-dev` symlink, the
`com.navis.app.navis.dev.desktop` entry and `navis-dev` icons. After that the
app updates itself from the dev channel. `tool/dev_install_linux_test.sh` runs
the installer in an isolated `HOME`.

## Desktop (Testing Without Replacing Stable)

For an interactive Linux setup or sync edge case, launch an isolated copy of
the existing local Navis profile:

```bash
./tool/dev_app.sh run -d linux --first-setup
./tool/dev_app.sh run -d linux --bad-cache
./tool/dev_app.sh run -d linux --force-setup
./tool/dev_app.sh run -d linux --manual-cache-reset
./tool/dev_app.sh run -d linux --playback-recovery
./tool/dev_app.sh run -d linux --partial-album
./tool/dev_app.sh run -d linux --server-error
./tool/dev_app.sh run -d linux --genres
./tool/dev_app.sh run -d linux --fresh-login
```

`--first-setup` clears server-derived library and sync progress in the copy,
keeps the saved account, and reopens the full-screen first build followed by
onboarding. `--bad-cache` removes the cache-layout version marker so the
production mandatory cache-upgrade route performs its reset and rebuild; with
`--offline` the app opens with the old library until the network returns.
`--force-setup` reopens the first-time customization page on an already usable
catalog. The two cache-reset commands and playback recovery enter their corresponding full-screen
rebuild routes. `--partial-album` and `--server-error` use a local Subsonic
fixture for reproducible incomplete album detail and initial catalog failure;
both begin at first setup. `--genres` uses the same fixture with five
albums whose songs carry genre tags (spelling variants, several genres per
song, a legacy `genre`-only album, a non-Latin name and an untagged song) and
begins at first setup too. `--fresh-login` starts with an empty local profile
and opens Login.

Append `--offline` or `--metered` to a preset to begin on the matching network
gate. The launcher prints its isolated run directory. From another terminal,
restore or change the simulated network, or repair the fixture response:

```bash
./tool/dev_app.sh scenario build/dev-sync-scenarios/<run-directory> online
./tool/dev_app.sh scenario build/dev-sync-scenarios/<run-directory> offline
./tool/dev_app.sh scenario build/dev-sync-scenarios/<run-directory> metered
./tool/dev_app.sh scenario build/dev-sync-scenarios/<run-directory> server-fix
./tool/dev_app.sh scenario build/dev-sync-scenarios/<run-directory> server-break
```

Presets run a **profile-mode** Linux app because they use the clone-only
authenticated diagnostics controls; ordinary `dev_app.sh run` retains its
debug/hot-reload behavior. They snapshot the default local database at
`~/.local/share/com.navis.app.navis/navis.sqlite.sqlite` into
`build/dev-sync-scenarios/`, falling back to the old Documents database only
when the new file is absent and the old file exists. They never reset that
source, and remove copied download/cache references and outbound queues.
The app keeps its app-support, cache and temporary files in the run directory
(`support/` and `cache/`), so window geometry, update-check state, image caches
and the What's New marker never touch `~/.local/share/com.navis.app.navis/`;
copied credentials stay in memory. Presets other than `--fresh-login` mark the
running version's What's New as seen. An already authenticated local profile is required except for
`--fresh-login`, and the onboarding/repair/cache presets require a usable
catalog. Use `--scenario-source /absolute/path/to/navis.sqlite.sqlite` to
choose another source, or set `NAVIS_DIAGNOSTICS_PRIMARY_DB`; the explicit
flag takes precedence. Each invocation creates a new copy; its directory can be
deleted after the app exits.

The presets use the production 600-second sync lease duration. This keeps a
large first catalog fenced through its atomic promotion; the diagnostics default
of six seconds remains reserved for interruption-owner tests.

For desktop targets, use channel-aware release assets and run from extracted bundles.

Example:

```bash
./tool/release.sh v0.3.1 --channel=dev --targets=linux --build-only
./tool/release.sh v0.3.2 --channel=dev --targets=macos --build-only
./tool/release.sh v0.3.3 --channel=dev --targets=windows --build-only
# macOS orchestration with remote desktop builders
./tool/release.sh v0.3.4 --channel=dev --targets=linux,windows --linux-ssh="linux-builder" --windows-ssh="windows-builder" --build-only
```

Asset naming:

- Stable: `navis-<tag>-...`
- Dev: `navis-dev-<tag>-...`

Recommendation:

- Keep dev artifacts in a separate folder.
- Prefer running dev from unpacked artifact locations instead of replacing an installed stable app.

## Linux Packaging Modes

For Linux target builds, choose output mode:

```bash
./tool/release.sh v0.3.0 --targets=linux --linux-package=bundle
./tool/release.sh v0.3.0 --targets=linux --linux-package=deb
```

- `bundle` -> `tar.gz` portable bundle
- `deb` -> `.deb` package (requires `dpkg-deb` on the Linux build host/builder)

## Updater Channel Mapping

Updater behavior is controlled by compile-time channel:

- `NAVIS_UPDATE_CHANNEL=stable` (default)
  - reads `https://downloads.porthorion.com/navis/channels/stable/manifest.json`
- `NAVIS_UPDATE_CHANNEL=dev`
  - reads `https://downloads.porthorion.com/navis/channels/dev/manifest.json`
- `NAVIS_UPDATE_CHANNEL=staging`
  - reads `.../channels/staging/manifest.json`; no shipped build uses it, so it is
    the channel for testing the updater end to end (see [release-r2.md](../release/release-r2.md))

Each manifest is signed and names its channel; a build rejects a manifest for another
channel. Assets are picked by manifest key (`androidApk`, `windowsInstaller`,
`windowsPortable`, `macosBundle`, `linuxDeb-<arch>`, `linuxBundle`), not by file name.
Stable release tags stay plain `vX.Y.Z`; dev/staging additionally accept
`vX.Y.Z-<channel>.<build>`. Equal-version dev/staging offers compare the signed
manifest build with the installed build number. See [release-r2.md](../release/release-r2.md)
for `./tool/dev_release.sh`, the monotonic dev APK counter, dry-run and cleanup.
A channel never moves to an older version/build, except through
`r2_publish.sh point --back` on dev.
Settings -> About shows the dev build as `X.Y.Z-dev.<build>` (tap copies it); stable shows `X.Y.Z`.

Dev-channel builds also record the playback transport trace and offer Settings ->
About -> Copy Playback Trace and Save Playback Trace (redacted JSON, see
[development-workflow.md](development-workflow.md)). Every channel, stable
included, has About -> Save Recent Logs (redacted recent warnings and errors as
text); diagnostics builds return the same text at
`GET /v1/diagnostics/recent-logs`.

## iOS Note

Automated side-by-side iOS app installation (different bundle identifier) is not yet scripted in this repository.

Current recommendation:

- Keep stable installs intact.
- Use Android sidecar + desktop artifacts for rapid dev-channel testing.
- Add an iOS flavor/bundle-id split when iOS side-by-side testing becomes a priority.
