# Navis agent guide

Navis is a GPL-3.0-or-later Flutter client for Subsonic/OpenSubsonic servers. It targets Android, iOS, macOS, Linux, and Windows.
The current version and supported SDK constraints live in `pubspec.yaml`.

## Start here

1. Read [docs/README.md](docs/README.md), then the relevant subsystem document.
2. Read [docs/development/agentic-engineering.md](docs/development/agentic-engineering.md) before
   changing implementation, tooling, or documentation.
3. Inspect the relevant implementation, interfaces, callers, configuration,
   and tests before editing. Search before loading unrelated large files.
4. Make the smallest complete change and update required documentation in the
   same change. Record material removals or deprecations in
   [docs/history/removed-features.md](docs/history/removed-features.md).
5. Select focused validation first. Runtime-affecting work must complete the
   runtime loop in [docs/development/development-workflow.md](docs/development/development-workflow.md).
6. Record completion evidence in the PR. Architecture and decision docs are
   updated once per PR or release, and only for lasting changes, not per
   commit. Plans, hand-offs, progress notes and audits live in a gitignored
   `ops/` folder outside version control; the public repo keeps contributor
   docs only.
7. Review the complete diff and run `./tool/check.sh` before handoff, except
   for documentation-only changes where proportional validation is sufficient.

`AGENTS.md` is the concise, always-loaded entry point. The canonical workflow,
definition of done, documentation lifecycle, and tool-neutral policy are in
`docs/development/agentic-engineering.md`; do not duplicate that policy in tool-specific
files. More-specific instructions, if present, override this file for their
directory.

## Project map

```
lib/main.dart                 # bootstrap and root ProviderContainer
lib/src/api/                  # Subsonic, Last.fm, LRCLIB clients/models
lib/src/database/             # Drift database, migrations, tables, DAOs
lib/src/features/<feature>/   # feature-first data/domain/presentation modules
lib/src/providers/            # application composition root
lib/src/routing/              # go_router, adaptive shell, desktop commands
lib/src/common_widgets/       # shared UI
test/src/                     # mirrors lib/src/
tool/                         # bootstrap, diagnostics, quality, release scripts
docs/                         # active and historical documentation
third_party/                  # tracked, vendored runtime dependencies
```

The application is a single Flutter app, not a monorepo. Its main boundaries
are feature modules, the Riverpod composition root, Drift persistence, and
platform runners/services. See `docs/architecture.md` for the detailed data
flows and platform contracts.

## Non-negotiable engineering rules

- Use Riverpod for application infrastructure. Never instantiate
  `NavisDatabase` outside provider DI; tests hard-fail on this warning.
- `app_providers.dart` is the composition root and may import features for DI;
  do not create circular feature-to-feature dependencies.
- Do not mutate providers during widget build. Handle all `AsyncValue` states.
- Preserve playback source priority: permanent download → rolling cache →
  direct stream. Read the playback section of `docs/architecture.md` first.
- Preserve the router's narrow auth refresh contract; do not rebuild it from
  broad/timestamped configuration state.
- Work on every Subsonic-compatible server. Decide from protocol answers;
  never require one server product, its behavior, or other tools in a user's
  setup. This includes changes that cope with retagged or renamed music.
- Navigate through `NavService` and build locations with `AppRoutes`
  (`lib/src/routing/`); never write route strings or call GoRouter directly
  from features. A source guard test enforces this.
- Database changes require a stepwise migration, generated Drift output, and
  `test/src/database/migrations/navis_migration_test.dart` updates.
- After Freezed, JSON, Drift table, or DAO changes run `make gen` and commit
  the generated source required by the repository workflow.
- User-visible behavior changes require an entry in
  `lib/src/features/changelog/changelog_data.dart`, the single source for the
  in-app changelog and the release notes that
  `tool/generate_release_notes.dart` renders.
- If the version in `pubspec.yaml` is already released (its `v<version>` tag
  exists), start the next version before new work: bump it and add its
  changelog entry. Patch +0.0.1 for fixes, minor +0.1.0 for reworks, major
  only for a milestone; see "Versioning" in `docs/development/agentic-engineering.md`.
- Listen Together/Voyage is retired. Do not restore its networking, sessions,
  settings, queue sync, or visible UI without an explicit product decision.
- Genre browsing returned in 1.5.2 (product decision 2026-11-03): per-song
  genres from the server's own tags, merged by `genreKey`, with a Genres
  Library section, genre pages, chips and local search results. Do not split
  tags client-side, add a Home shelf, an Android Auto genre browse node,
  alias editing or genre recommendations without an explicit product
  decision.
- Never commit credentials, put real values in examples, reset unrelated work,
  weaken tests/security, or silently make public breaking changes.
- Adding, changing or removing a design element (floating bar, mini player,
  search, card ...) includes its appearance settings (Flat Surfaces areas,
  colour styles, corners, previews, docs) in every place it shows. Shadows and
  gradients go through `NavisColorStyleData.shadows` / `.gradient` with their
  `FlatArea`; `test/src/theme/flat_decoration_guard_test.dart` fails on one
  that does not and is not listed, with a reason, in
  `flat_decoration_exceptions.json`.


## Writing

Applies to every issue, pull request and comment an agent drafts.

- Lead with the outcome, in plain concrete language and active voice.
- Cut filler, hype and repetition. Keep facts, evidence, uncertainty and exact
  identifiers, commands and logs unchanged.
- Everything on GitHub is public: no private hostnames, IPs, local paths,
  credentials or personal data.
- Include the AI disclosure and follow
  [docs/development/ai-contributions.md](docs/development/ai-contributions.md).
  Evidence must be real; never invent logs or results.

## Pull requests

- Never open a pull request unless the maintainer explicitly asks.
- Use the Conventional Commit title and the sections in
  `.github/pull_request_template.md`. No working-session history and no
  restated diff in the body.
- Credit substantial agent work with a `Co-Authored-By: <Agent/Model> <noreply@...>`
  commit trailer. Contributor policy: [CONTRIBUTING.md](CONTRIBUTING.md).
- Never put an agent session link (claude.ai session, chat or share URLs, or
  a `Claude-Session:` trailer) in commits, pull requests, issues or comments,
  and no "Generated with" footers. CI fails a pull request that contains one.
- Features listed in [docs/project/non-goals.md](docs/project/non-goals.md) are
  not planned for now. You may build one when your user asks, but tell them a
  pull request for it is likely to be declined and suggest opening an issue or
  discussion first.

## Validation

```bash
./tool/bootstrap.sh
make gen                         # model, JSON, Drift changes
flutter test test/path/to/test.dart
flutter analyze --no-fatal-infos
./tool/check.sh                  # required for implementation work
```

`check.sh` runs formatting, code generation, analysis, migration and critical
reliability tests, then the full test suite. It also treats ad-hoc database
construction and provider mutation during build as hard failures. Use
`docs/development/development-workflow.md` for isolated diagnostics, app API control,
screenshots, and platform-specific validation; use `docs/development/ci-cd.md` for release
and CI-equivalent gates.

The dead-code gate checks public Dart declarations, l10n keys, declared assets
and font families, missing directory-asset loads, and direct dependencies.
New findings (including test-only declarations), stale baseline entries, and
empty reasons fail. Production code used only by tests must be deleted or marked
`@visibleForTesting` as a deliberate test seam; annotated declarations are
excluded from findings. References from release/dev scripts in `tool/` count as
real use, excluding the checker itself. Record other deliberate exceptions with
a factual, non-empty reason in `tool/dead_code_baseline.json`. Use
`dart run tool/dead_code_check.dart --update` to shrink the baseline; new entries
without reasons go to a pending file and the update is refused.

A nested compositor (headless `kwin_wayland`) and the app under test run
together on one private D-Bus session bus (`dbus-daemon --config-file=tool/lib/private-session-bus.conf`); never start
a bare `kwin_wayland` or point one at the real `DBUS_SESSION_BUS_ADDRESS`. A
nested KWin that exits on the real bus switches off the real KWin's global
shortcuts until logout. The private daemon starts with a scrubbed environment
(no real bus address, throwaway HOME and XDG dirs) and a config without the
standard service directories, so no service is ever activated from the real
session; start any session service the test needs (Secret Service, portals,
notifications) by hand inside that bus and never fall back to the real one.
`tool/playback_harness.py` and `tool/replaygain_boost_diagnostics.sh` abort with
an infrastructure error if `journalctl --user` shows `Failed to register service
org.kde.kglobalaccel` after start-up or at teardown (also when the run failed).

Android runtime evidence can use a temporary emulator that you create, use
and delete yourself; see "Temporary Android emulators" in
`docs/development/development-workflow.md`. Never wipe or uninstall from an emulator you
did not start.

For visible Flutter changes, inspect an app-owned screenshot from
`POST /v1/presentation/screenshot`. Use the authenticated Navis diagnostics API
for runtime control; do not substitute AT-SPI, OCR, xdotool, window scraping,
or accessibility services unless an explicitly authorized accessibility bridge
test requires them.

## Documentation ownership

| Change | Update |
|---|---|
| Architecture, routing, providers, playback, adaptive layout | `docs/architecture.md` |
| A new or changed Settings row (it must be searchable) | `docs/architecture.md`, "Adding a setting" under Settings search |
| Schema or migration | relevant architecture detail + migration test |
| Quality gate or `tool/*` behavior | `docs/development/ci-cd.md` and `docs/development/development-workflow.md` |
| User-visible behavior | `changelog_data.dart` (feeds the release notes) |
| Platform support or public capability | `README.md` and relevant docs |
| Material removal/deprecation | `docs/history/removed-features.md` |
| Engineering workflow/policy | `docs/development/agentic-engineering.md` and this entry point if needed |

Keep active docs current; historical docs explain prior behavior and must not
be presented as current implementation. Plans and trackers are internal and not part of this repository.

## Platform notes

- Android Auto is MediaBrowserService projection, not a Flutter head-unit UI.
  Keep the app-owned `com.ryanheise.audioservice.NavisAudioService` subclass and
  the explicit plugin-component redirects.
- Linux uses the app-owned D-Bus MPRIS bridge; Windows uses the tracked
  `third_party/navis_windows_smtc` Rust/WinRT adapter; macOS media controls
  remain incomplete. See architecture and platform testing documents.
- Desktop media-kit initializes on Linux, Windows, and macOS. Debug macOS
  skips it unless `NAVIS_ENABLE_MEDIA_KIT_DEBUG=true` is supplied.

## Repository operations

The public GitHub repository `Porthorion/Navis` is the primary place for work:
every change goes through a topic branch (`<type>/<short-kebab>`) and a GitHub
pull request, so CI runs before merge. The private Forgejo repository is the
owner's backup; the maintainer clone's `origin` has two push URLs so one
`git push origin <branch>` updates both. `main` is exactly what has been
released; `dev` collects the next version; `release/X.Y` is cut from `dev` at
feature freeze and stays as the X.Y.x maintenance line (fixes only, merged back
into `dev`). Pull requests target `dev`, or `release/X.Y` for a fix to a shipped
line, and are squash-merged (back-merges of `release/X.Y` into `dev` use a merge
commit). Never force-push `main`, `dev` or
`release/*`. Full rules: [docs/development/git-workflow.md](docs/development/git-workflow.md).
Never print credential material.

Tool compatibility entry points are `.cursor/rules/navis-agents.mdc`,
`CLAUDE.md`, `GEMINI.md`, and `.github/copilot-instructions.md`. They are
intentional short pointers to this guide and the canonical policy.
