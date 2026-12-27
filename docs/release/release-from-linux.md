# Releasing Navis from a Linux Host

This document describes how to build and publish Navis release artifacts for all
supported platforms when your primary development machine is Linux.

## Platform Capabilities from Linux

| Platform | Build Host | Method |
|---|---|---|
| Linux | Linux with Docker | Ubuntu 22.04 container via `tool/linux/build_in_container.sh` |
| Android | Linux (native) | `flutter build apk` |
| Windows | Windows (remote via SSH) | `tool/remote_build_windows.sh` |
| macOS | macOS only — run release.sh directly on Mac | No `--macos-ssh`; Mac must orchestrate its own build |
| iOS | macOS only | Not scriptable from Linux |

> **Hard constraint:** Flutter desktop builds are strictly host-native. macOS builds
> require running `tool/release.sh` *on the Mac*; there is no remote-SSH path for macOS.
> Windows builds can be delegated to a remote Windows host via SSH from Linux.

---

## Release checklist

- Authenticate `gh` and configure the matching `github` remote before stable publication.
- Publish identical artifacts and the verified `manifest.json` to both sources;
  `release.sh` requires GitHub unless the emergency `--no-github` opt-out is explicit.
- After late Windows additions, mirror the merged manifest with `--github` and
  run `tool/r2_publish.sh verify --channel=stable --github` to check byte equality.

- A minor (or major) version bump resets every existing committed library on first launch; patch releases do not (legacy cache markers still renew once).

## Prerequisites

### 1. Flutter SDK

```bash
flutter --version          # Flutter 3.x stable
flutter doctor -v
```

### 2. Linux release container

Use Docker on an x86_64 host with Flutter and a bootstrapped pub cache.
The release pipeline always builds in Ubuntu 22.04, including from Arch,
then packages that one bundle as tar.gz, deb and/or rpm. Use
`--linux-package=all` to ship all three; see [release-linux.md](release-linux.md)
for memory caps, local-only builds, package verification and the AUR owner flow.
SSH Linux builders need the same Docker setup.

### 3. Android toolchain

Accept Android SDK licenses:

```bash
yes | flutter doctor --android-licenses
```

Keystore and `android/key.properties` must be provisioned locally. See
[release-secrets.md](release-secrets.md).

### 4. R2 publishing settings

Create `tool/release.env` (git-ignored) from `tool/release.env.example`:

```bash
R2_ACCOUNT_ID="<cloudflare-account-id>"
R2_BUCKET="downloads"
R2_PREFIX="navis"
R2_ACCESS_KEY_ID="<r2-access-key-id>"
R2_SECRET_ACCESS_KEY="<r2-secret-access-key>"
NAVIS_UPDATE_SIGNING_KEY="$HOME/.config/navis/update-signing-ed25519.pem"
```

Releases are published to R2 with a signed update manifest. Add `FORGEJO_URL`,
`FORGEJO_REPO` and `FORGEJO_TOKEN` only for the 1.5.0 `--forgejo` bridge release. See
[release-r2.md](release-r2.md) and [release-secrets.md](release-secrets.md).

---

## Release Artifacts

All artifacts follow the naming convention `<prefix>-<version>-<platform>.<ext>`:

| Target | Flag | Output filename |
|---|---|---|
| Android universal APK (default) | `--targets=android` | `navis-<tag>.apk` |
| Android architecture APKs (built alongside universal) | `--targets=android` | `navis-<tag>-android-<abi>.apk` |
| Linux portable bundle | `--targets=linux --linux-package=bundle` | `navis-v0.x.y-linux.tar.gz` |
| Linux Debian package | `--targets=linux --linux-package=deb` | `navis-v0.x.y-linux-amd64.deb` |
| Linux RPM package | `--targets=linux --linux-package=rpm` | `navis-v0.x.y-linux-x86_64.rpm` |
| All Linux packages | `--targets=linux --linux-package=all` | The three files above, from one bundle |
| Windows portable | `--targets=windows` | `navis-v0.x.y-windows.zip` |
| Windows installer | `--targets=windows --windows-package=exe` | `navis-v0.x.y-windows-installer.exe` |
| macOS bundle | `--targets=macos` (run on Mac) | `navis-v0.x.y-macos.zip` |

Dev channel assets are prefixed with `navis-dev-` instead of `navis-`.

Android `<abi>` values are `arm64-v8a`, `armeabi-v7a` and `x86_64` (no 32-bit
x86). Keep `navis-<tag>.apk` as the default download and the 1.4.x Forgejo bridge
asset. All APKs share the release build number because
`android/gradle.properties` enables `force-version-code-ignoring-abi=true`;
Flutter's per-ABI offsets are disabled so universal and split installs can
update over each other. Both builds retain separate symbols and validate every
APK before publishing. See [release-r2.md](release-r2.md#android-apks) for the
manifest keys and device-ABI fallback rules.

For full per-platform packaging details see:
- [release-macos.md](release-macos.md)
- [release-linux.md](release-linux.md)
- [release-windows.md](release-windows.md)

---

## Building Linux and Android Locally

```bash
# Android APK only (default)
./tool/release.sh v0.9.0

# Linux portable bundle + Android
./tool/release.sh v0.9.0 --targets=android,linux

# Linux .deb + Android
./tool/release.sh v0.9.0 --targets=android,linux --linux-package=deb
```

> See [release-linux.md](release-linux.md) for instructions on publishing both
> the `.deb` and `.tar.gz` in a single release.

---

## Building Windows via Remote SSH Builder

You need a Windows machine (physical, VM, or cloud) with:
- Flutter SDK on `PATH` for non-interactive SSH shells
- Visual Studio C++ build tools (Desktop development with C++)
- CMake + Ninja
- Inno Setup 6 (`ISCC.exe`) for `--windows-package=exe`
- OpenSSH Server running

### Enable OpenSSH on Windows (PowerShell, as Admin)

```powershell
Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
Start-Service sshd
Set-Service -Name sshd -StartupType Automatic
```

Harden it before it receives release builds. Allow key logins only, allow
only the build account, and keep the port reachable from the LAN only:

```powershell
$cfg = "$env:ProgramData\ssh\sshd_config"
# Prepend: the default file ends in a Match block, and sshd keeps the first value.
Set-Content $cfg (@('PasswordAuthentication no', 'AllowUsers <build-user>') + (Get-Content $cfg))
Restart-Service sshd
Set-NetFirewallRule -Name OpenSSH-Server-In-TCP -RemoteAddress LocalSubnet
```

### Configure SSH alias on Linux (`~/.ssh/config`)

```
Host windows-builder
    HostName 192.168.x.x
    User YourWindowsUser
    IdentityFile ~/.ssh/id_ed25519
    ServerAliveInterval 60
    ServerAliveCountMax 60
```

### Add to `tool/release.env`

```bash
NAVIS_WINDOWS_SSH="windows-builder"
NAVIS_WINDOWS_REMOTE_DIR=".navis/remote-windows-build"
```

### Run

```bash
# Windows portable ZIP + Android + Linux
./tool/release.sh v0.9.0 --targets=android,linux,windows

# Windows Inno Setup installer
./tool/release.sh v0.9.0 --targets=windows --windows-package=exe
```

The script (`tool/remote_build_windows.sh`) archives the local source, uploads to the
Windows machine over SCP, executes the build remotely, packages the output, and copies the
artifact back to the repo root.

---

## Building macOS

macOS builds **cannot** be delegated from Linux — `tool/release.sh` exits with an error if
`--targets=macos` is passed on a non-macOS host.

Run the macOS release directly on the Mac:

```bash
# On the Mac
export MACOS_SIGN_IDENTITY="Developer ID Application: ..."
# Notarizes with the App Store Connect API key (ASC_KEY_ID, ASC_ISSUER_ID, .p8); set
# MACOS_NOTARY_PROFILE="navis-notary-profile" only as a fallback.
./tool/release.sh v0.9.0 --targets=macos --macos-notarize
```

See [release-macos.md](release-macos.md) for full macOS build and notarization
instructions.

---

## Full Multi-Platform Release

### Build and verify 1.5.0 now; publish those files later

From a clean, committed checkout with `pubspec.yaml` at `1.5.0+10500`:

```bash
./tool/release.sh v1.5.0 --build-only --skip-checks \
  --targets=android,linux,windows --channel=stable \
  --linux-package=all --windows-package=exe \
  --windows-ssh=khalifa@192.168.122.100 --forgejo
```

This runs the existing universal and split Android builds, Ubuntu 22.04 Linux
container build (tar.gz, deb and rpm from one bundle), and remote Windows Inno
installer build. It retains split debug info locally without Dart obfuscation,
channel and Android self-update flags. Every APK passes the normal
metadata, signer and string checks; Linux packaging retains its bundle,
glibc and desktop-entry checks.
Android signing configuration is required now; R2 credentials,
the update signing key and Forgejo token are needed only on release day.

`--build-only` checks local Git state/tags without querying origin or R2.
It copies all eight artifacts to the git-ignored `dist/v1.5.0/` and stops
before any version change, commit, merge, tag, push or publication:

- `navis-v1.5.0.apk`
- `navis-v1.5.0-android-arm64-v8a.apk`
- `navis-v1.5.0-android-armeabi-v7a.apk`
- `navis-v1.5.0-android-x86_64.apk`
- `navis-v1.5.0-linux.tar.gz`
- `navis-v1.5.0-linux-amd64.deb`
- `navis-v1.5.0-linux-x86_64.rpm`
- `navis-v1.5.0-windows-installer.exe`

The bundle also contains `assets.txt` (one filename per line), `release.json`
(tag, channel, source commit and prerelease state), `release-notes.md`, and
`SHA256SUMS` covering the assets and those three handoff files. A repeat build
refuses to overwrite an existing dist directory. Keep the verified directory
and `build/symbols/`; symbols are never published. Root artifact copies
remain available for the existing headless package verification:

```bash
(cd dist/v1.5.0 && sha256sum -c SHA256SUMS)
./tool/linux/verify_packages.sh v1.5.0
```

The Windows builder must be running and reachable over SSH. Compilation and
Inno packaging are headless and do not require a desktop login. Log in to the
VM only when performing interactive installer/app verification. macOS and iOS
still require a Mac; `--all-platforms` cannot build them from Linux.

On release day, from a clean branch at the **same source commit**, with R2 and
Forgejo settings provisioned, run the command printed by build-only:

```bash
./tool/release.sh v1.5.0 --publish-from=dist/v1.5.0 --skip-checks --forgejo
```

This verifies the entire bundle and source commit before remote release
preconditions, skips all builds, then uses the existing fast-forward merge,
tag and push flow, `r2_publish.sh publish`, and Forgejo bridge release creation.
Both destinations receive the files named in `assets.txt` from dist, including
the unchanged universal APK, Windows installer, Debian and portable Linux
names that 1.4.x clients recognize. Stale root/build outputs cannot be selected.
The dist bundle remains after success or failure. R2 retries skip identical
uploads and refuse different bytes; after a tag was created, a retry also needs
`--allow-existing-version`. Forgejo creation retains its existing behavior:
if the release was already created, resolve that partial release before
retrying with `--forgejo`.

Add `--github` alongside `--forgejo` to publish the staged release on GitHub:

```bash
./tool/release.sh v1.5.0 --publish-from=dist/v1.5.0 --skip-checks --forgejo --github
```

`--github` requires `--publish-from`, an authenticated `gh` CLI and a Git remote
named `github`. The destination defaults to `Porthorion/Navis`; override it with
`NAVIS_GITHUB_REPO` and configure the remote to match. A missing remote or an
existing GitHub release for the tag fails before publication. After R2 and the
optional Forgejo publication succeed, it pushes `main` and the version tag to
`github`, creates a release using the staged notes and prerelease metadata,
and attaches exactly `assets.txt`'s files plus the dist `SHA256SUMS`. It verifies
every asset name and byte size with `gh release view`; a missing asset or size
mismatch fails and retains dist. It refuses to overwrite an existing release,
including a partial release from a failed attempt; resolve that release before
retrying. The signed R2 manifest remains the update channel.

These commands explicitly use `--skip-checks` to avoid `tool/check.sh`; run
the owner's chosen focused validation separately before building. Build-only
does not establish that the release-day remote preconditions will pass.

### Android + Linux + Windows (from Linux)

```bash
./tool/release.sh v0.9.0 \
  --targets=android,linux,windows \
  --linux-package=deb \
  --windows-package=exe
```

### Adding macOS

Run the macOS portion on the Mac. `tool/r2_publish.sh` writes `SHA256SUMS` and the
channel manifest once per tag and refuses to change them, so a macOS zip cannot be added
to a tag that `release.sh` already published from this host. Pass every artifact for the
tag, including the macOS zip, to a single `r2_publish.sh publish` call. See
[release-macos.md](release-macos.md) and [release-r2.md](release-r2.md).

### One release for all platforms

GitHub releases are immutable and the Apple assets need a Mac, so assemble the
whole release before publishing. Build `navis-<tag>-macos.zip`,
`navis-<tag>-macos.dmg` and `navis-<tag>-ios-sideload.ipa` on the Mac, copy them
into the Linux `dist/<tag>/`, append their names to `assets.txt`, and regenerate
`SHA256SUMS` over `assets.txt`, `release.json`, `release-notes.md` and every
listed asset. On release day one
`./tool/release.sh <tag> --publish-from=dist/<tag> --skip-checks` then sends the
same complete asset set to R2 and GitHub. A stable GitHub publish refuses a
bundle missing any Apple asset and names it; `--allow-missing-apple` is the
explicit exception. A direct build-and-publish run on Linux stops the same way
after pushing the tag and staging its `dist/<tag>-recovery.*` bundle, before R2
or a GitHub release exist: add the Mac files to that bundle as above and resume
with the printed `--publish-from` command.

---

## Dev Channel Releases

```bash
./tool/release.sh v0.9.1 --channel=dev --targets=android,linux --build-only
```

Assets will be named `navis-dev-v0.9.1.*` and stay local: `tool/dev_release.sh` publishes dev builds. The `dev` channel also sets the Android
sidecar identity (`com.navis.app.navis.dev`) so both channels coexist on the same device.

---

## Troubleshooting

### `Could not find compiler set in environment variable CXX: clang++`

```bash
sudo apt-get install -y clang
export CXX=clang++
export CC=clang
```

### `flutter build linux` fails in CI / Docker

Linux x86_64 releases bundle pinned LGPL libmpv (see
[release-linux.md](release-linux.md#bundled-lgpl-libmpv)); a verified cached
archive permits offline builds. Release compilation runs headlessly in
`tool/linux/Dockerfile` with GTK/libsecret development libraries and the
Ubuntu 22.04 ABI. It does not require an X server, Xvfb or an app launch.
Check Docker access, disk space and the build memory cap.

### Windows remote build times out

Windows Flutter builds can take 3–10 minutes on first run (MSVC compilation). Increase
`ServerAliveInterval` in `~/.ssh/config` (example above).

### Remote artifact not found after Windows build

Verify `flutter` is on `PATH` for non-interactive SSH shells on the Windows host:

```bash
ssh windows-builder "flutter --version"
```

If the command fails, add Flutter to the Windows user's system `PATH` (not just the
interactive shell PATH).
