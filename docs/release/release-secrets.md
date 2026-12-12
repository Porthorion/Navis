# Release Secrets & Credential Flow

This document defines the recommended secret handling model for Navis multi-OS releases.

## Goals

- Keep signing and API credentials out of git.
- Support local release automation (`tool/release.sh`) without hardcoding secrets.
- Keep credential setup reproducible across release operators.

## Secret classes

1. Update signing key and R2 API keys (every release)
2. Forgejo release API token (only for `--forgejo`, the 1.5.0 bridge release)
3. Android signing keystore and passwords
4. Google Play service account JSON for AAB upload automation
5. Apple signing identity + notarization credentials
6. Optional Linux package metadata (maintainer identity)
7. App Store Connect API key (iOS TestFlight upload)

## Storage policy

- Never commit secrets to the repository.
- Use local-only files and system keychains:
  - `tool/release.env` (already git-ignored)
  - the App Store Connect `.p8` key (mode 600) for iOS upload and macOS notarization;
    a macOS Keychain notarytool profile only as the notarization fallback
  - local `android/key.properties` and keystore files (never committed)
- The ListenBrainz token is a runtime user credential. It must stay in
  platform secure storage, not Drift or logs. (Last.fm shared secrets and
  session keys no longer exist; Last.fm scrobbling was removed.)
- Navis ships no Last.fm API key; see "Last.fm API key" below.

## Last.fm API key

No release secret. Release builds (`tool/release.sh`, `tool/play_release.sh`,
`tool/dev_release.sh`, the remote builders) do not bundle a Last.fm key, even
when `NAVIS_LASTFM_API_KEY` is set in the environment or `tool/release.env`;
users add their own key in Settings > Integrations. Last.fm requires the key
owner's paid plan from 1 Dec 2026, so Navis stopped shipping its own. Remove
any `NAVIS_LASTFM_API_KEY` line from `tool/release.env`; it is ignored. The only
way to bake a key in is a local `flutter run --dart-define=NAVIS_LASTFM_API_KEY=...`
for development.

## Cast receiver app id

`NAVIS_CAST_RECEIVER_APP_ID` in `tool/release.env` is the app id of the Navis Cast Web Receiver from the Google Cast
SDK Developer Console. It is not a credential (Cast app ids travel in the clear on the LAN), but it stays out of the
repository: `tool/release.sh`, `tool/play_release.sh` and `tool/dev_app.sh` pass it to every build as `--dart-define=NAVIS_CAST_RECEIVER_APP_ID`, including
the remote Linux and Windows builders (`--cast-receiver-app-id`) and `dev_app.sh linux-release`; an empty value is not
passed.
Leave it unset to build without the receiver (Cast devices then use the Default Media Receiver); `release.sh` warns when a
stable build has none. While the app is unpublished only registered test devices can launch it; every other device falls
back to the Default Media Receiver on its own (expected; to be verified on a device).

## Update signing key and R2 keys

Every release publishes to Cloudflare R2 with a signed update manifest; see
[release-r2.md](release-r2.md) for the full procedure.

- `NAVIS_UPDATE_SIGNING_KEY` in `tool/release.env` is the path to an Ed25519 PEM
  private key (default `~/.config/navis/update-signing-ed25519.pem`, mode 600). Its
  public half is pinned in `lib/src/utils/constants.dart` as `updateSigningPublicKey`;
  `tool/r2_publish.sh` refuses to sign with any other key. Keep the PEM outside the
  repository and never commit it.
- Back it up offline in the password manager. If it is lost, installed 1.5.0+ builds
  can no longer be updated automatically and users must reinstall a build that pins a
  new key.
- Rotation: if it leaks, ship a release signed with the old key that pins a new public
  key, then retire the old key. Do not rotate casually, since each installed build only
  trusts the key it shipped with.
- `R2_ACCOUNT_ID`, `R2_BUCKET`, `R2_PREFIX`, `R2_ACCESS_KEY_ID` and
  `R2_SECRET_ACCESS_KEY` live in `tool/release.env`. Create the access key as an R2 API
  token with Object Read & Write limited to the `downloads` bucket, and rotate it after
  device or personnel changes or suspected exposure. It cannot ship a different build
  on its own, because clients also check the manifest signature and each download's
  SHA-256, but it can break updates.
- `NAVIS_RELEASE_NOTES_URL` (optional) is public and not a secret.

## Forgejo token

Needed only for `release.sh --forgejo`. Put the token in local `tool/release.env`:

```bash
FORGEJO_URL="https://git.porthorion.com"
FORGEJO_REPO="khalifa/Navis"
FORGEJO_TOKEN="<token-with-release-write-scope>"
```

Rotation guidance:
- rotate after personnel/device changes
- rotate immediately if suspected exposure

## Android signing

Required local files:
- `android/key.properties`
- referenced keystore path from `storeFile=...`

Keep keystore + passwords in password manager and only provision on trusted release hosts.
`tool/release.sh` refuses Android publication without `android/key.properties`.
Gradle also rejects release builds without it; the
`NAVIS_ALLOW_DEBUG_SIGNED_RELEASE=1` escape hatch is for local development only
and does not bypass publication checks. Debug/profile signing is unaffected.

For Google Play continuity, the initial Play App Signing setup must use the
existing release signing key as the app signing key. If a separate upload key is
introduced later, keep it outside git and rotate it independently from the app
signing key.

## Google Play service account

Put only the local path in `tool/release.env`:

```bash
PLAY_SERVICE_ACCOUNT_JSON="/absolute/path/google-play-service-account.json"
PLAY_PACKAGE_NAME="com.navis.app.navis"
```

Use `tool/play_release.sh --dry-run` before creating a Play edit. Service
account JSON files must never be copied into the repository.

## macOS notarization

Set signing identity in shell or local env file:

```bash
export MACOS_SIGN_IDENTITY="Developer ID Application: <Team Name> (<TEAMID>)"
```

Notarization authenticates with the App Store Connect API key described below
(`ASC_KEY_ID`, `ASC_ISSUER_ID`, the `.p8` file); no `store-credentials` step is needed.

Fallback when the key is not available: store a keychain profile once and export its name.

```bash
xcrun notarytool store-credentials navis-notary-profile \
  --apple-id "<apple-id>" \
  --team-id "<team-id>" \
  --password "<app-specific-password>"
export MACOS_NOTARY_PROFILE="navis-notary-profile"
```

## App Store Connect API key

Used by `release.sh --ios-upload` and `release.sh --macos-notarize`; setup is in
[release-ios.md](release-ios.md). The team key (App Manager role) is a `.p8`
file saved once at `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8` (mode
600), which is where `altool` looks. `tool/release.env` holds only the
identifiers:

```bash
ASC_KEY_ID="<key-id>"
ASC_ISSUER_ID="<issuer-id>"
# ASC_KEY_PATH="/absolute/path/AuthKey_<key-id>.p8"   # optional override
```

`release.sh` fails before building when a variable or the key file is missing,
names the variable and never prints values. The key file never enters the
repository or a remote builder. Revoke the key in App Store Connect if the file
leaks or the release host changes.

## Recommended release-host checklist

- dedicated trusted machine for release operations
- full-disk encryption enabled
- screen lock and account password required
- no plaintext secret files outside intended local config paths
- `tool/release.env`, `android/key.properties` and the keystores are mode 600
  (`tool/security_audit.sh` fails otherwise)
- remote builders receive only tracked files (`git ls-files`), never these
  secrets; their sshd allows key logins from the LAN only
- split debug info (without Dart obfuscation) under
  `build/symbols/<platform>/<version>` stays on the release host and is never
  uploaded
- periodic token/password rotation

## Preflight before release

```bash
./tool/multi_os_host_preflight.sh --doctor
./tool/release_gate_core.sh
```

Then release as needed:

```bash
./tool/release.sh v0.x.y --targets=android,macos
./tool/release.sh v0.x.y --targets=macos --macos-notarize
```
