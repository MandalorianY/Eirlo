# Changelog

## Unreleased

## 0.1.0

### Added

- A self-signed community DMG and ZIP for Apple silicon Macs. Apple has not notarized this build and macOS may block it.
- Automatic Sparkle updates and a Homebrew cask that uses the same ZIP. The first helper installation needs administrator approval. App updates reuse the installed helper unless a newer build is bundled. Eirlo requests administrator approval before replacing the helper and watchdog together.
- Skip the Quick Start tutorial with Skip or Escape once required helper setup is complete.
- English, French and Simplified Chinese in the dashboard, setup guide and menu bar. Change the language in Settings and restart Eirlo.
- A diagnostics preview in About with manual copying and no automatic upload.
- Localization checks for both app bundles. Local test builds no longer offer live updates.
- Menu bar monitoring and a dashboard for Apple silicon Macs running macOS 26 or later.
- Cooling profiles, custom fan curves and fixed speeds on supported models.
- A privileged helper and separate watchdog for recovery after interrupted fan control.
- Simulated hardware, process recovery fixtures and ARM64 preview packaging.
- Local disk image packaging with a SHA-256 checksum and read-only verification.
- Automated checks of public release downloads, the published update feed and Sparkle signatures.
- Stable version tags now prepare an unpublished GitHub release draft with a verified local DMG, matching source, a CycloneDX SBOM, checksums and generated notes.
- Manual release rehearsals, scheduled simulated quality checks, dependency and workflow audits, and a single required CI check.

### Changed

- Renamed cooling presets to profiles and removed the “Target” label above fan speed sliders. The menu now shows live RPM beside the fan icon, with Left and Right labels for individual fans.
- Quick start opens on first launch and returns if setup is unfinished. On Macs with fans, local builds now offer helper installation directly in the guide.
- CI previews now download as a ZIP containing the local disk image and its SHA-256 checksum.
- The helper checks the watchdog signature before starting it and again at launch, before allowing manual control.
- Quick start now confirms when fan control is available and shows profiles in a separate step. The practice curve uses a smooth slider that rounds to whole degrees.
