# Linux: Navis Dev next to Navis

Navis Dev is the `.dev` sidecar (the same one Android has) on Linux. Both apps
run at once; the stable Navis is never touched.

| Surface | Navis | Navis Dev |
|---|---|---|
| App id | `com.navis.app.navis` | `com.navis.app.navis.dev` |
| Data | `~/.local/share/com.navis.app.navis` | `~/.local/share/com.navis.app.navis.dev` |
| Cache | `~/.cache/com.navis.app.navis` | `~/.cache/com.navis.app.navis.dev` |
| Temp (`TMPDIR`) | `/tmp` | `/tmp/com.navis.app.navis.dev` |
| Keyring | `com.navis.app.navis` items | `com.navis.app.navis.dev` items |
| Install dir / launcher | `~/.local/share/navis`, `~/.local/bin/navis` | `~/.local/share/navis-dev`, `~/.local/bin/navis-dev` |
| Desktop entry / icon | `com.navis.app.navis.desktop`, `navis` | `com.navis.app.navis.dev.desktop`, `navis-dev` |

The identity comes from `NAVIS_APP_ID_SUFFIX`/`NAVIS_APP_NAME`
(`linux/CMakeLists.txt`, checked by `tool/linux_identity_test.cmake`). The runner
pre-creates the data and cache dirs, because `path_provider` would otherwise fall back to
`~/.local/share/navis` and `~/.cache/navis` (named after the executable, which is `navis`
in both apps), the stable app's dirs. It also gives Navis Dev its own `TMPDIR`. If it cannot
create these dirs, or `/tmp/com.navis.app.navis.dev` is a symlink, not a directory or not
yours, Navis Dev exits with an error instead of sharing the stable app's dirs
(`tool/linux_runner_dirs_test.sh`). A non-stock app id also never adopts the legacy
`~/Documents/navis.sqlite.sqlite`.

The suffix is read by every Linux build, not only the scripts: if your shell exports
`NAVIS_APP_ID_SUFFIX` (for example `.sidecar` for Android), a bare `flutter build linux` or
`flutter run -d linux` builds a sidecar app too. `tool/dev_app.sh linux-release` and
`linux-icon` ignore the export and always build the stable Navis. Container builds
(`tool/linux/build_in_container.sh`) put a `navis-dev` bundle in `build/dev-releases/linux-bundle`,
never in the stable launcher's `build/linux/x64/release/bundle`, and `--bundle-dir` only
accepts paths under `build/dev-releases/`.

Install and update: `tool/dev_install_linux.sh` (see
[../development/dev-testing-builds.md](../development/dev-testing-builds.md)),
then the app updates itself from the signed dev manifest (`linuxBundle`),
published by `tool/dev_release.sh` ([../release/release-r2.md](../release/release-r2.md)).
`~/.local/bin/navis-dev` must stay a symlink: the updater replaces the program files in the directory
that holds the resolved executable.

Pointing Navis and Navis Dev at the same custom download folder is unsupported:
both apps would track and clean the same files. Give each its own folder.

MPRIS: Navis Dev announces `Navis Dev` and a `DesktopEntry`; the stable app keeps its old
root properties and deliberately sends no `DesktopEntry`, so its MPRIS output stays unchanged.

Design: both apps may listen for casting discovery (SSDP, shared port with reuse) and
register separate MPRIS names (`navis` and `navis_dev`) so media keys reach each
app's own player; the runtime proof for this is tracked in BE-39 P3.
