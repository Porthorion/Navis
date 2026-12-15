# Linux: Navis Dev next to Navis

Navis Dev is the `.dev` sidecar (the same one Android has) on Linux. Both apps
run at once; the stable Navis is never touched.

| Surface | Navis | Navis Dev |
|---|---|---|
| App id | `com.navis.app.navis` | `com.navis.app.navis.dev` |
| Data | `~/.local/share/com.navis.app.navis` | `~/.local/share/com.navis.app.navis.dev` |
| Temp (`TMPDIR`) | `/tmp` | `/tmp/com.navis.app.navis.dev` |
| Keyring | `com.navis.app.navis` items | `com.navis.app.navis.dev` items |
| Install dir / launcher | `~/.local/share/navis`, `~/.local/bin/navis` | `~/.local/share/navis-dev`, `~/.local/bin/navis-dev` |
| Desktop entry / icon | `com.navis.app.navis.desktop`, `navis` | `com.navis.app.navis.dev.desktop`, `navis-dev` |

The identity comes from `NAVIS_APP_ID_SUFFIX`/`NAVIS_APP_NAME`
(`linux/CMakeLists.txt`, checked by `tool/linux_identity_test.cmake`). The runner
pre-creates the data dir, because `path_provider` would otherwise fall back to
`~/.local/share/<executable name>`, which is the stable install directory.

Install and update: `tool/dev_install_linux.sh` (see
[../development/dev-testing-builds.md](../development/dev-testing-builds.md)),
then the app updates itself from the signed dev manifest (`linuxPortable`),
published by `tool/dev_release.sh` ([../release/release-r2.md](../release/release-r2.md)).
`~/.local/bin/navis-dev` must stay a symlink: the updater replaces the directory
that holds the resolved executable.

Pointing Navis and Navis Dev at the same custom download folder is unsupported:
both apps would track and clean the same files. Give each its own folder.

Design: both apps may listen for casting discovery (SSDP, shared port with reuse) and
register separate MPRIS names (`navis` and `navis_dev`) so media keys reach each
app's own player; the runtime proof for this is tracked in BE-39 P3.
