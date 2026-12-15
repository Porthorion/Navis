# Navis documentation map

This directory separates current operating documentation from
historical evidence. Current implementation and tests take precedence if a
document conflicts with code. Do not treat roadmap or audit records as current
product contracts.

## Start by task

| Need | Read |
|---|---|
| Project overview, support, quick start | [../README.md](../README.md) |
| Platform status, media integrations, tech stack | [development/technical-overview.md](development/technical-overview.md) |
| Online services, scrobbling and what each one sends | [features/integrations.md](features/integrations.md) |
| Agent workflow and documentation rules | [development/agentic-engineering.md](development/agentic-engineering.md) and [../AGENTS.md](../AGENTS.md) |
| Contributing, AI disclosure rules and what is not planned for now | [../CONTRIBUTING.md](../CONTRIBUTING.md), [development/ai-contributions.md](development/ai-contributions.md) and [project/non-goals.md](project/non-goals.md) |
| Architecture, providers, data flows, routing, platform integration | [architecture.md](architecture.md) |
| Branches, commits, pull requests, release branches | [development/git-workflow.md](development/git-workflow.md) |
| Bootstrap, local validation, diagnostics API, runtime evidence | [development/development-workflow.md](development/development-workflow.md) |
| Dependency audits, upgrade batches, replacement decisions, regression gates | [development/dependency-upgrades.md](development/dependency-upgrades.md) |
| Quality gates, releases, signing, CI-equivalent workflow | [development/ci-cd.md](development/ci-cd.md), [release/release-secrets.md](release/release-secrets.md) and [release/release-r2.md](release/release-r2.md) (update channel) |
| Side-by-side/dev builds | [development/dev-testing-builds.md](development/dev-testing-builds.md) |
| Production symptom recovery | [development/troubleshooting.md](development/troubleshooting.md) |
| Playback validation coverage map (2026-10-26 inventory) | [development/playback-validation-coverage.md](development/playback-validation-coverage.md) |
| iOS TestFlight and App Store releases | [release/release-ios.md](release/release-ios.md) |
| App Store listing text, privacy and age answers, review notes | [release/app-store-listing.md](release/app-store-listing.md) |
| Linux, macOS, Windows, or multi-host releases | [release/release-from-linux.md](release/release-from-linux.md), [release/release-linux.md](release/release-linux.md), [release/release-macos.md](release/release-macos.md), [release/release-windows.md](release/release-windows.md), [release/multi-os-build-from-mac.md](release/multi-os-build-from-mac.md) |
| Android Auto | [platforms/android-auto-testing.md](platforms/android-auto-testing.md) and [platforms/android-auto-real-car-testing.md](platforms/android-auto-real-car-testing.md) |
| Platform certification and readiness | [platforms/android-certification-checklist.md](platforms/android-certification-checklist.md), [platforms/flathub-readiness.md](platforms/flathub-readiness.md), [platforms/google-play-readiness.md](platforms/google-play-readiness.md), [platforms/macos-testing-playbook.md](platforms/macos-testing-playbook.md) and [platforms/ios-testing-playbook.md](platforms/ios-testing-playbook.md) |
| Equalizer, AutoEQ, presets, DSP, and platform limits | [features/equalizer.md](features/equalizer.md) and [features/equalizer-phone-checklist.md](features/equalizer-phone-checklist.md) |
| Linux Navis Dev (side-by-side identity, dev channel self-update) | [platforms/linux-navis-dev.md](platforms/linux-navis-dev.md) |
| Casting contract, the `NAVIS_CASTING` flag and casting platform notes | [features/casting.md](features/casting.md) and [platforms/casting-platform-notes.md](platforms/casting-platform-notes.md) |
| Sync stability validation and Android background sync | [features/sync-stability-validation.md](features/sync-stability-validation.md) and [features/android-background-sync-recovery-plan.md](features/android-background-sync-recovery-plan.md) |

## Document status

### Active reference

`architecture.md` and the guides under `development/`, `release/`, `platforms/`
and `features/` describe maintained workflows or explicit current gaps.
Android background sync remains an active rollout, rollback and deferred-device
certification reference.

### Plans, hand-offs and audits

Implementation plans, hand-offs, progress trackers, notes and dated audits are
internal. They live in a gitignored `ops/` folder outside version control, and
this repository keeps contributor docs only. Open work is tracked in the
[1.6 milestone](https://github.com/Porthorion/Navis/milestone/1) and in
[GitHub issues](https://github.com/Porthorion/Navis/issues).

### History and decisions

[history/README.md](history/README.md) indexes removed features, completed
plans, superseded execution records and design specifications.
[decisions/README.md](decisions/README.md) indexes architectural decisions and
explains how to record new ones. Git history remains the authoritative
line-level history; these records preserve context that is easy to lose when
a feature disappears.

## Maintenance

A documentation change is part of the implementation change. Follow the
documentation lifecycle and Definition of Done in
[development/agentic-engineering.md](development/agentic-engineering.md).
Avoid duplicate summaries: extend the owning document and add a map entry only
when it improves discovery.

## Assets

`assets/readme/` holds the README logo, hero and screenshot images. Keep each image under 400 KB and export it from the marketing kit rather than re-capturing it.
