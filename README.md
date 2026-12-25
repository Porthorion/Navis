<div align="center">

<img src="docs/assets/readme/logo-256.png" alt="Navis logo" width="112" height="112">

# Navis

**A free, open-source music player for Navidrome and other Subsonic / OpenSubsonic servers.**

[![CI](https://img.shields.io/github/actions/workflow/status/Porthorion/Navis/ci.yml?branch=dev&style=flat-square&label=CI)](https://github.com/Porthorion/Navis/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Porthorion/Navis?style=flat-square&color=e8a598)](https://github.com/Porthorion/Navis/releases/latest)
[![License: GPL v3+](https://img.shields.io/badge/license-GPL--3.0--or--later-blue?style=flat-square)](LICENSE)
[![Platforms](https://img.shields.io/badge/platforms-Android%20%7C%20iOS%20%7C%20Windows%20%7C%20macOS%20%7C%20Linux-555?style=flat-square)](#download)
[![OpenSubsonic](https://img.shields.io/badge/API-OpenSubsonic%20%7C%20Subsonic-6f42c1?style=flat-square)](https://opensubsonic.netlify.app/)
[![Stars](https://img.shields.io/github/stars/Porthorion/Navis?style=flat-square&color=f5c518)](https://github.com/Porthorion/Navis/stargazers)

[**Website**](https://navis.porthorion.com) · [**Download**](#download) · [**Screenshots**](#screenshots) · [**Discussions**](https://github.com/Porthorion/Navis/discussions) · [**Report a bug**](https://github.com/Porthorion/Navis/issues/new/choose) · [**Contribute**](CONTRIBUTING.md)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/hero-dark.webp">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/hero-light.webp">
  <img src="docs/assets/readme/hero-dark.webp" alt="Navis on desktop and phone" width="860">
</picture>

</div>

## Why Navis

Navis connects straight to **your own music server**, which can have a second address (home network or outside) that Navis switches between by itself. There's no Navis account, no tracking and no cloud in between. Your library, playlists and artwork are kept on the device, so browsing stays instant, and downloaded music keeps playing when the network doesn't.

<table>
<tr>
<td width="50%" valign="top">

### 🎨 Make it yours
Light, Dark and OLED, four **Color Styles**, colours taken from the album art, saved Looks, corner and density options, and Flat Surfaces.

### 🎧 Playback done right
Gapless playback and crossfade, an **equalizer** (simple, 10-band or fully parametric) with AutoEQ headphone profiles, speed and pitch controls, ReplayGain with Quiet, Normal, Loud and Custom loudness presets, and synced lyrics.

On Linux, Windows and macOS (release builds), Fast Seeking can play an Opus 256 kbps stream when you
seek beyond a lossless download on a server with offset support. The original
keeps downloading for the cache; seek back into the downloaded part or replay
the song to return to lossless.

### 📥 Downloads and offline playback
Download albums and playlists to the device, backed by a smart rolling cache. Downloaded music plays with no connection.

</td>
<td width="50%" valign="top">

### 🚗 Everywhere you listen
**Android Auto** (with shuffle and repeat buttons), lock-screen and notification controls, Siri on iOS, Windows media controls, Linux MPRIS, desktop keyboard shortcuts and a Mini Player.

### 📻 Discover more
Browse by genre, play internet radio stations from your server, and get Personal Radio, Instant Mix, ListenBrainz **Weekly Jams & Exploration**, Deezer new releases and "This Is" playlists, all matched to songs on your server.

### 🔒 Private by design
Every online service has its own switch. Turn off *Online services* and Navis only ever talks to your server.

</td>
</tr>
</table>

## Screenshots

<div align="center">

<img src="docs/assets/readme/phone-home.webp" alt="Home on Android" width="31%">&nbsp;
<img src="docs/assets/readme/phone-now-playing.webp" alt="Now Playing on Android" width="31%">&nbsp;
<img src="docs/assets/readme/phone-lyrics.webp" alt="Synced lyrics on Android" width="31%">

<br><br>

<img src="docs/assets/readme/desktop-home.webp" alt="Desktop Home" width="49%">&nbsp;
<img src="docs/assets/readme/desktop-album.webp" alt="Desktop album page" width="49%">

<br><br>

<img src="docs/assets/readme/color-styles.webp" alt="Color Styles in Light, Dark and OLED" width="98%">

</div>

## Download

| Platform | Get it | Requirements |
|---|---|---|
| **Android** | [Website](https://navis.porthorion.com) · [GitHub Releases](https://github.com/Porthorion/Navis/releases/latest) | Android 7.0+. One universal APK, or per-architecture APKs |
| **Windows** | Installer from the [website](https://navis.porthorion.com) or [Releases](https://github.com/Porthorion/Navis/releases/latest) | Windows 10 / 11, x64 |
| **Linux** | `.deb`, `.rpm`, portable `.tar.gz` or the [per-user install script](#linux-install-script) | x86_64, glibc 2.35+ (Ubuntu 22.04+, Debian 12+, Fedora). AUR coming soon |
| **macOS** | Notarized DMG or zip from [navis.porthorion.com](https://navis.porthorion.com) and each GitHub release | macOS 12+, universal (Apple silicon and Intel). [Status](#macos-status) |
| **iOS** | Unsigned sideload IPA from [navis.porthorion.com](https://navis.porthorion.com); the App Store is coming soon | iOS 16+, iPhone and iPad. [Status](#ios-status) |

Official downloads are served from Porthorion's Cloudflare R2 storage (`downloads.porthorion.com`). Each GitHub release carries identical copies plus a `SHA256SUMS` file, so you can check any download with `sha256sum -c SHA256SUMS`. Navis updates itself from a signed release manifest.

### macOS status

Each release has a notarized DMG and zip for macOS, linked from [navis.porthorion.com](https://navis.porthorion.com) (the Mac App Store is planned for 1.6). It plays and caches like the other desktop builds, with Now Playing and media keys, a Dock menu and a Controls menu, a sign-in saved in the login keychain, and self-update that restores the previous app if the new one does not start. Release builds also have the equalizer and Fast Seeking. Known limits:

- Streaming needs a server that allows TLS 1.2 or lower: the macOS player backend cannot connect to a TLS 1.3-only server (sign-in still works).
- Now Playing and the media keys only include Navis after it has played audio once in a launch (a macOS rule).
- It is a universal build, but Intel Macs are untested: no Intel hardware was available. Feedback is welcome through [GitHub issues](https://github.com/Porthorion/Navis/issues).
- Debug builds use AVFoundation instead of libmpv (unless `NAVIS_ENABLE_MEDIA_KIT_DEBUG=true`), so they have no equalizer or Fast Seeking.

Open work is tracked in the [1.6 milestone](https://github.com/Porthorion/Navis/milestone/1).

### iOS status

The iOS build is not on the App Store yet; App Store distribution is coming soon. Each release has an unsigned IPA (`navis-<tag>-ios-sideload.ipa`, linked from [navis.porthorion.com](https://navis.porthorion.com)) for AltStore or SideStore, which sign and install it with your own Apple ID. That build checks for updates and, when one exists, links to the release page; iOS cannot install it for you, so install the new IPA the same way. TestFlight and App Store builds never check for updates. It has been checked on the iOS simulator only. It streams, downloads and caches in Navis's usual order (permanent download, rolling cache, stream), including from plain-http LAN servers and https servers, and it has the equalizer, a sign-in saved in the keychain, downloads visible in the Files app (under Navis, On My iPhone), and larger-text and Reduce Motion support. Known limits:

- Nothing has run on a physical iPhone yet. Lock screen and Control Center Now Playing, AirPods, interruptions, the local network prompt, Siri and VoiceOver are device checks still pending ([iOS testing playbook](docs/platforms/ios-testing-playbook.md)).
- A download deleted in the Files app is dropped from your downloads at the next launch rather than downloaded again; remove downloads inside Navis.
- On the narrowest phones (iPhone SE and mini) the Now Playing transport buttons stay at 40 pt.
- Fast Seeking, notifications and background library sync are not available.
- CarPlay, widgets and Live Activities, an output device button and share links are planned for 1.6.
- Siri plays music from your library ("Play a song, album, artist or playlist in Navis") from 1.5.3.

Open work is tracked in the [1.6 milestone](https://github.com/Porthorion/Navis/milestone/1).

### Linux install script

For a per-user install without root (Navis in `~/.local/share/navis`, a launcher in `~/.local/bin`, an app-menu entry), download the script, read it, then run it:

```bash
curl -fsSLO https://raw.githubusercontent.com/Porthorion/Navis/main/linux/install.sh
less install.sh
bash install.sh
```

If you trust the repository, `curl -fsSL https://raw.githubusercontent.com/Porthorion/Navis/main/linux/install.sh | bash` does the same in one step. The script installs only after the release manifest's signature verifies against Navis's pinned update key and the tarball matches its signed SHA-256. Pass a downloaded `navis-vX.Y.Z-linux.tar.gz` to install that version, or `--uninstall` / `--purge` to remove it. To update, quit Navis and run the script again. It replaces only the program: if your library and downloads are in `~/.local/share/navis` too, they stay. Each stable GitHub release also carries `install.sh` with its line in `SHA256SUMS`. Do not update or uninstall with the `install.sh` attached to releases 1.5.2 to 1.5.5: it deletes the whole folder, and a library and downloads in there are lost.

**Works with** [Navidrome](https://www.navidrome.org), the server Navis is developed and tested against, and other Subsonic / OpenSubsonic servers such as Gonic and Airsonic-Advanced. If your server misbehaves, please [tell us](https://github.com/Porthorion/Navis/issues/new?template=server_compatibility.yml).

## Build from source

You need Flutter 3.47.5+ (stable) and the toolchain for your platform: Android SDK, Linux desktop packages, Visual Studio + Rust for Windows, or Xcode + CocoaPods for macOS (see [release-macos](docs/release/release-macos.md) for the libmpv fetch and `NAVIS_LIBMPV_MACOS_ARCHIVE`). Details are in the [development workflow](docs/development/development-workflow.md).
The full quality gate additionally needs JDK 21, Android SDK 37 and GNU `timeout`
for the Android host JVM fixtures.

```bash
git clone https://github.com/Porthorion/Navis.git
cd Navis
./tool/bootstrap.sh   # once: checks Flutter and resolves dependencies
flutter run           # on a connected device or desktop
./tool/check.sh       # format, codegen, analysis, dead code and tests
```

## Contributing

Bug reports and ideas are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first.

Pull requests are invited after an issue: open one first, and a maintainer will say whether and how to send a patch (see [CONTRIBUTING.md](CONTRIBUTING.md)). Invited pull requests target `dev` (or `release/X.Y` when fixing a shipped release line), and `./tool/check.sh` must pass.

- 💬 [Ask a question or share an idea](https://github.com/Porthorion/Navis/discussions)
- 🐞 [Report a bug](https://github.com/Porthorion/Navis/issues/new?template=bug_report.yml)
- ✨ [Suggest an improvement](https://github.com/Porthorion/Navis/issues/new?template=enhancement.yml)
- 🔌 [Server compatibility problem](https://github.com/Porthorion/Navis/issues/new?template=server_compatibility.yml)
- 🔒 Security issues: report them privately, as described in [SECURITY.md](SECURITY.md)

If Navis is useful to you, a ⭐ helps other people find it.

## Documentation

- [Documentation index](docs/README.md): where everything lives
- [Technical overview](docs/development/technical-overview.md): platform status, media integrations and tech stack
- [Architecture](docs/architecture.md) · [Integrations and privacy](docs/features/integrations.md) · [Equalizer](docs/features/equalizer.md)
- [Release guides](docs/release/): Android/R2, Linux, Windows, macOS and secrets
- Contributors using AI agents: start with [AGENTS.md](AGENTS.md)

## License

Navis is free software published by [Porthorion](https://navis.porthorion.com) under the [GNU General Public License v3.0 or later](LICENSE). Third-party components keep their own licences, which are listed in the app under Settings › About › Open-source licenses. The Navis name and logo are not covered by the GPL; see [TRADEMARK.md](TRADEMARK.md).

Navis bundles the [Inter](https://github.com/rsms/inter) typeface under the SIL Open Font License 1.1 ([assets/fonts/OFL.txt](assets/fonts/OFL.txt)).
