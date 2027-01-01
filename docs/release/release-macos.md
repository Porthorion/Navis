# Releasing Navis for macOS

Application metadata uses the 2026 Khalifa (Porthorion) copyright from
`macos/Runner/Configs/AppInfo.xcconfig`.

Navis for macOS is distributed as a `.app` bundle inside a `.zip` archive. Users download
the zip, extract it, and drag the app to `/Applications`. The built-in auto-updater handles
all subsequent updates.

---

## Platform constraint

macOS builds require a macOS host running Xcode. There is no cross-compilation path from
Linux or Windows and no `--macos-ssh` flag. Run `tool/release.sh` directly on the Mac.

---

## Prerequisites

### 1. Flutter SDK

```bash
flutter --version          # Flutter 3.47.5 or newer (Swift Package Manager on)
flutter doctor -v
```

### 2. Xcode

Install from the Mac App Store (Xcode ≥ 15 recommended). Complete first-launch setup:

```bash
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch
```

### 3. CocoaPods

```bash
brew install cocoapods
```

Flutter builds the plugins that ship a Swift package with Swift Package Manager, and the committed
`macos/Runner.xcodeproj` already carries that integration, so a build leaves the
tree clean. CocoaPods is still needed because `media_kit_libs_macos_audio` has no
Swift package yet.

### 4. uv (DMG layout)

```bash
brew install uv           # or https://docs.astral.sh/uv/; provides `uvx`
```

`tool/macos_dmg.sh` runs a pinned `dmgbuild` through `uvx` (fetched on first use).

### 5. Run the preflight script

```bash
./tool/multi_os_host_preflight.sh --doctor
```

Resolve any failures before building.

### 6. R2 publishing settings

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

## Bundled libmpv

macOS bundles Navis's own audio-only LGPL libmpv (universal arm64 + x86_64,
deployment target 12.0) through the vendored
`third_party/media_kit_libs_macos_audio` package (see its `NAVIS.md`), not
media-kit's libmpv-darwin-build. It is mpv `eb0ee1031590b3f369a5b783e8aa91eeaaded7e6`
(`-Dgpl=false`) and FFmpeg `151814650`, the same commits as Linux and Windows,
with FFmpeg's `volume`, `biquad` and `equalizer` filters for the equalizer,
`alimiter` for the Loud ReplayGain preset,
mpv's internal `scaletempo` for tempo and Apple SecureTransport for TLS. The
framework links only macOS system libraries.

- **Pin**: `libmpv-macos-universal-lgpl-20261130.tar.gz`, SHA-256
  `69ed210e86934c01690ebe9bb4df3b4e7db9b6489463c432744f1a4c74cca8ad`, is pinned in
  `third_party/media_kit_libs_macos_audio/macos/fetch_libmpv.sh`; `pod install`
  downloads it from
  `https://downloads.porthorion.com/navis/third-party/libmpv-macos-universal-lgpl-20261130/`,
  verifies the SHA-256 and fails the build otherwise. There is no upstream
  fallback.
- **Local build or rebuild**: run `tool/libmpv/build_macos_lgpl.sh` (see
  [the recipe README](../../tool/libmpv/README.md#macos)) and build with
  `NAVIS_LIBMPV_MACOS_ARCHIVE=<path to the tarball>`; the archive must still
  match the pinned SHA-256. CocoaPods runs the fetch script only on
  `pod install`; after a pin or archive change, delete `macos/Pods/Manifest.lock`
  (or `flutter clean`) so the next build re-runs it. A podspec build phase runs
  `fetch_libmpv.sh --check` (offline) before every compile and fails the build
  with that instruction when the extracted framework's stamp does not match the
  pin, so a stale `Pods` directory cannot keep an old libmpv.
- **Release operator**: before the first release that pins it (a build without
  the upload cannot fetch libmpv), upload these from
  `~/Library/Caches/navis-libmpv-build/out/libmpv-macos-universal-lgpl-20261130/`
  to R2 `navis/third-party/libmpv-macos-universal-lgpl-20261130/` (no flat copy
  elsewhere):
  - `libmpv-macos-universal-lgpl-20261130.tar.gz`
  - `SOURCES.md` and `BUILDINFO.txt`
  - `patches/` (`mpv-macos-coreaudio-channelmap.patch`)
  - the seven source archives from `src/` (`ffmpeg-151814650.tar.gz`,
    `mpv-eb0ee1031590b3f369a5b783e8aa91eeaaded7e6.tar.gz`,
    `libplacebo-v7.360.1.tar.gz`, `libass-0.17.5.tar.xz`,
    `freetype-2.13.3.tar.xz`, `fribidi-1.0.16.tar.xz`, `harfbuzz-10.2.0.tar.xz`),
    next to `SOURCES.md` (it says they are "in this folder").

  Then check `shasum -a 256` of the downloaded tarball against the pin. The in-app
  notice (`assets/licenses/libmpv-macos-NOTICE.txt`) links that `SOURCES.md`.

## Stream certificates

Navis sets `tls-verify=yes` on every desktop player. On macOS the libmpv's
SecureTransport verifies stream servers against the system trust store (the
keychain and the system roots) with no CA file: public certificates play, and
self-signed, wrong-host, expired and untrusted-root certificates are refused.
For IP-literal hosts the host name is not matched, but the certificate chain
is still verified.

The macOS backend (SecureTransport) supports TLS up to 1.2. A server that
accepts only TLS 1.3 therefore cannot stream on macOS even though sign-in
(Dart's own TLS stack) works; keep TLS 1.2 enabled on the Navidrome reverse
proxy.

## Code Signing

### Why signing matters

macOS Gatekeeper blocks apps from unrecognized developers. Without a valid Developer ID
signature, users must right-click → Open and dismiss a warning on every launch. Unsigned
apps also block the auto-updater on some macOS configurations.

### Developer ID Application certificate (required for public distribution)

Enroll in the Apple Developer Program ($99/year), then create a **Developer ID Application**
certificate in Xcode or Keychain Access.

Find your signing identity:

```bash
security find-identity -v -p codesigning
# Look for: Developer ID Application: <Team Name> (<TEAMID>)
```

Add to `tool/release.env`:

```bash
MACOS_SIGN_IDENTITY="Developer ID Application: Your Team Name (XXXXXXXXXXX)"
```

---

## Notarization

### Why notarization is required

macOS 10.15+ requires any app distributed outside the App Store to be notarized by Apple.
Without notarization, Gatekeeper shows a hard block ("can't be opened because Apple cannot
check it for malicious software") with no safe override for standard users.

### Authentication

**Recommended: the App Store Connect API key.** `release.sh --macos-notarize` reuses the key
that `--ios-upload` already uses (`ASC_KEY_ID`, `ASC_ISSUER_ID` and the `.p8` at
`ASC_KEY_PATH` or `~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8`, see
[release-ios.md](release-ios.md)) and hands it to `notarytool` as `--key`, `--key-id` and
`--issuer`. No `store-credentials` step and no keychain item are needed.

**Fallback: a keychain profile**, used only when the key variables or file are missing.
`xcrun notarytool store-credentials` needs an app-specific password from
[appleid.apple.com](https://appleid.apple.com) (Sign-In and Security):

```bash
xcrun notarytool store-credentials navis-notary-profile \
  --apple-id "you@example.com" \
  --team-id "XXXXXXXXXXX" \
  --password "xxxx-xxxx-xxxx-xxxx"
```

Then add to `tool/release.env`:

```bash
MACOS_NOTARY_PROFILE="navis-notary-profile"
```

The standalone scripts take the same choice: `macos_notarize.sh --notary-key=<p8>
--notary-key-id=<id> --notary-issuer=<id>` or `--notary-profile=<name>`; `macos_dmg.sh` takes
`--notary-key <p8> --notary-key-id <id> --notary-issuer <id>` or `--notary-profile <name>`.
The key wins when both are given; with neither, the script fails.

### Verify after notarization

```bash
spctl --assess --type execute --verbose=4 Navis.app
# Expected output: "accepted"
```

---

## Using the Release Script

### Development / internal build (no signing)

Only for testing internally. Will trigger Gatekeeper warnings for any external user.

```bash
./tool/release.sh v0.x.y --targets=macos
```

### Production release (with notarization)

```bash
./tool/release.sh v0.x.y --targets=macos --macos-notarize
```

### macOS + Android in one pass

```bash
./tool/release.sh v0.x.y --targets=android,macos --macos-notarize
```

### Dev channel

```bash
./tool/release.sh v0.x.y --channel=dev --targets=macos --build-only
```

Asset naming: `navis-dev-v0.x.y-macos.zip`

### What the script does

1. Runs `./tool/check.sh` (format, analyze, test) — skip with `--skip-checks`.
2. Calls `flutter build macos --release`.
3. **With `--macos-notarize`:** calls `tool/macos_notarize.sh` which signs → notarizes →
   staples → packages with `ditto`.
4. **Without `--macos-notarize`:** packages with `ditto -c -k --keepParent`.
5. Builds `navis-v0.x.y-macos.dmg` from the same app with `tool/macos_dmg.sh` (see
   [DMG for first installs](#dmg-for-first-installs)). The window layout is written by
   `dmgbuild` through `uvx`, so it needs [uv](https://docs.astral.sh/uv/) but no desktop
   session or Finder Automation permission; `--no-macos-dmg` skips the step with a notice.
6. Bumps `pubspec.yaml`, commits, tags, pushes.
7. Uploads `navis-v0.x.y-macos.zip` to R2 and publishes the signed channel manifest
   (manifest key `macosBundle`). The DMG is uploaded next to it and listed in
   `SHA256SUMS`, but is not in the manifest. A Forgejo release is created only with
   `--forgejo`.

---

## DMG for first installs

`navis-<tag>-macos.dmg` is the notarized download for a first install: a light Navis-styled
window with the app and an `Applications` shortcut. It is **not** an updater asset. The
self-updater still installs `navis-<tag>-macos.zip` (manifest key `macosBundle`, see
`lib/src/features/settings/data/update_install_mode.dart`); `tool/r2_publish.sh` uploads the
DMG and adds it to `SHA256SUMS` but keeps it out of the signed manifest, so older apps are
unaffected.

- **Build:** `tool/macos_dmg.sh --app <Navis.app> --output <file.dmg>
  [--sign-identity <id>] [--notary-key <p8> --notary-key-id <id> --notary-issuer <id> |
  --notary-profile <profile>]`. `release.sh` runs it after the zip,
  from the same app (already stapled with `--macos-notarize`), and passes
  `MACOS_SIGN_IDENTITY` and the notary auth only with `--macos-notarize`. It stages the
  app, an `Applications` symlink, the HiDPI background (`.background.tiff`) and the volume
  icon into a ULFO image and lays out the window with `dmgbuild` (pinned in the script and run
  as `uvx --from dmgbuild==<version> dmgbuild`, which writes `.DS_Store` directly: no Finder
  scripting), then signs, notarizes and staples the DMG. Without the two options the DMG is
  unsigned (internal builds).
- **Art:** `assets/macos/dmg/background.svg` (660x400 pt: light `#F9F7F4`..`#EDEAE5` field,
  one Inter instruction line, an arrow and faint wave lines at the foot; no logo, since the app
  icon already carries it). Finder draws icon labels in black on a background picture, so the
  area under the labels must stay light. The committed PNGs are rendered with
  `FONTCONFIG_FILE=$PWD/assets/macos/dmg/fonts.conf` and `PANGOCAIRO_BACKEND=fc` so Inter loads
  from `assets/fonts` (the default CoreText backend on macOS ignores fontconfig and silently
  falls back to Helvetica); from
  the repo root:
  ```bash
  cd assets/macos/dmg && export FONTCONFIG_FILE=$PWD/fonts.conf PANGOCAIRO_BACKEND=fc && \
    rsvg-convert -w 660 -h 400 background.svg -o background.png && \
    rsvg-convert -w 1320 -h 800 background.svg -o background@2x.png
  ```
  Icon slots (app x=170, Applications x=490, y=190) live in both the SVG and
  `tool/macos_dmg.sh`; change them together.
- **Install (users):** open the DMG (it mounts as "Install Navis"), drag Navis onto Applications, eject the disk image, then
  open Navis from Applications.
- **Test:** `bash tool/macos_dmg_test.sh` (staged-bundle allowlist, manifest-key helpers and the rendered dmgbuild settings; no hdiutil needed). `bash tool/dev_release_test.sh` covers the DMG upload, its absence from the signed manifest and its `SHA256SUMS` line against a fake R2.

---

## Why `ditto`, not `zip`

macOS app bundles contain symlinks and extended attributes (including the code signature
itself). The standard `zip` command on macOS strips these, invalidating the code signature.
`ditto -c -k --keepParent` preserves them correctly. Always use `ditto` to package `.app`
bundles.

---

## Manual Packaging (without the release script)

```bash
flutter build macos --release --dart-define=NAVIS_UPDATE_CHANNEL=stable

APP_PATH="build/macos/Build/Products/Release/Navis.app"
ditto -c -k --keepParent "${APP_PATH}" navis-v0.x.y-macos.zip
```

---

## User Installation

1. Download `navis-v0.x.y-macos.zip` from the releases page.
2. Double-click the zip to extract `Navis.app`.
3. Drag `Navis.app` to `/Applications`.
4. If the build is notarized: double-click to launch. No warning.
5. If not notarized: right-click → Open → Open (once). Subsequent launches are normal.

Once installed, the auto-updater handles all future updates.

---

## Auto-Updater Behavior

When a new version is detected:

1. **Location check:** verifies that `/Applications` (or wherever the `.app` lives) is
   writable. If not, shows "Download Manually" and links to the release notes page (or
   the download page on the Navis website). An app running from a disk image
   (`/Volumes/...`) or from App Translocation (`/AppTranslocation/...`, what macOS does to
   a quarantined app opened from Downloads) is read-only: the dialog then says "Move Navis
   to the Applications folder to update it."
2. Downloads `navis-vX.Y.Z-macos.zip` to the system temp directory.
3. Checks its size and SHA-256 against the signed manifest. A mismatch deletes the file
   and shows "The update download was damaged"; nothing is extracted.
4. Extracts using `ditto -xk`, which preserves the code signature.
5. Checks that the extracted `<App>.app` exists and passes
   `codesign --verify --deep --strict`. If not, the update is refused with the same
   "damaged" message **while the old app keeps running**.
6. Writes a bash updater script to temp and launches it detached, then exits.

The updater script (`UpdateScripts.writeMacosScript`; Linux portable and Windows use
their own scripts):
- Waits for the old process (by pid, up to 20 s) to exit. If it never does, nothing is
  touched and the existing app is reopened.
- Moves the current `.app` to `<App>.app.backup`, then the new `.app` into place.
- Writes `pending` to `~/Library/Application Support/<bundle id>/navis-update-handshake`
  and opens the new app.
- The new app rewrites that file as `started` once it has rendered its first frame
  (`UpdateService.confirmMacosLaunch` → `MacosUpdate.confirmLaunch`, a post-frame callback in `main.dart`). The script waits up
  to 30 s for it.
- Seen: deletes the backup. Not seen and no process runs from the new bundle (the new app
  crashed or never started), or `open`, a move or the handshake write failed: writes
  `rollback` to the handshake, moves the new app aside, restores the backup and opens the
  old app, so the user is never left without Navis. If the restore move itself fails,
  both apps are kept. A leftover that cannot be removed before a move aborts the update
  instead of nesting one app inside another.
- Not seen but a process still runs from the new bundle: the new app is alive, so nothing
  is moved or deleted and the backup stays; the next launch removes it.
- Appends every step to `~/Library/Logs/Navis/update.log` (trimmed past ~100 KB).

At every launch, with no update script waiting (no fresh `pending` or `rollback`
handshake file), the app deletes a leftover `<App>.app.backup` next to its bundle. A
handshake file more than 5 minutes old (or dated that far in the future) is treated as
left by a killed script. A sync-diagnostics clone skips this cleanup.

### Operator checks

- **Before publishing**: `codesign --verify --deep --strict --verbose=2 Navis.app`
  on the built app, and `spctl --assess --type execute --verbose=4 Navis.app`
  after notarization. The updater runs the same `codesign --verify --deep --strict`
  on the extracted app and refuses a zip that fails it, so a bad signature
  shows up for users as "The update download was damaged. Try again." with the
  old app still running.
- **"Move Navis to the Applications folder to update it."**: the app runs from the
  zip's Downloads copy (App Translocation) or a disk image. The user drags it to
  `/Applications`, opens it from there and checks again; nothing is wrong with the
  release.
- **An update fails or reverts to the old version**: read
  `~/Library/Logs/Navis/update.log` (every step is timestamped; `restored previous app`
  marks a rollback, `restore FAILED` and `backup kept` mean `Navis.app.backup`
  next to the app is the good copy). Then
  `~/Library/Application Support/com.navis.app.navis/navis-update-handshake` (`pending`,
  `started` or `rollback`) and, for a refused zip, the app log lines
  `Staged app failed codesign`. A crash on first start is the usual cause of a rollback,
  so check the new build launches on a clean machine before publishing.

Limits: the launch marker is written after the first frame, so it proves the new app got
past startup, not that it stays up afterwards. A new app that is running but has not
written the marker (for example a slow first launch) is never rolled back; only an app
that is not running is. Ad-hoc (non-notarized) zips can still
be published under the `macosBundle` key by running `tool/release.sh` without
`--macos-notarize`; the updater only checks the manifest hash and that the bundle's
signature is intact, not that it is notarized.

`tool/macos_notarize.sh` signs inside-out: nested frameworks, dylibs, XPC services and
helper apps first, then the app, all with `--options runtime --timestamp` and no `--deep`.
Only the app gets `--entitlements macos/Runner/Release.entitlements`. Verification still
uses `--deep --strict`.

---

## Troubleshooting

### Build fails: `Pod install failed` / CocoaPods errors

```bash
brew install cocoapods
cd macos && pod install --repo-update
```

### Notarization fails: `The team ID in the signing certificate does not match`

The `MACOS_SIGN_IDENTITY` string must exactly match the certificate in Keychain, including
the team ID in parentheses. Run `security find-identity -v -p codesigning` to see the
exact string.

### Notarization fails: `No Keychain password item found for profile`

On some Macs a stored profile vanishes right after `store-credentials` reports success. Use
the App Store Connect API key instead (see [Authentication](#authentication)). If you rely on
the profile, its name must match exactly what was stored:

```bash
xcrun notarytool history --keychain-profile navis-notary-profile
```

### Users see "damaged and can't be opened" even after notarization

This usually means the archive was created with `zip` instead of `ditto`, stripping the
signature. Recreate the zip with `ditto -c -k --keepParent Navis.app navis.zip`.

### Auto-updater uses `ditto` to extract — what if `ditto` is not available?

`ditto` ships with macOS and is located at `/usr/bin/ditto`. It is always present.

### `xcrun notarytool` not found

Requires Xcode command-line tools:

```bash
xcode-select --install
```
