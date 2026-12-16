# Releasing Eirlo

Each release includes a signed DMG for drag-and-drop installation and a ZIP for Sparkle and Homebrew. Both contain the same app. Never publish the local preview DMG or preview ZIP.

## Community releases without a paid Apple membership

1. List the exact version in [community-versions.txt](../../Scripts/community-versions.txt) in the release PR. Keep old entries for verification. A missing signing identity or failed notarization never selects this mode automatically.
2. Follow the same green-main, rehearsal, immutable tag, clean checkout and hardware checks below. Run `make package-community` instead of `make package-release` on the release Mac. Keep the dedicated Eirlo Community Release identity and Sparkle key in the login Keychain. Do not add a system trust exception. Losing either key can require a manual migration.
3. Before publishing, verify a fresh install and a [unified update](hardware.md#verify-a-unified-community-update) on a supervised Mac. Stop on any failure. Ship one app release even for a helper-only fix. Increment the app build for every release and bump `CFBundleVersion` in `FanHelper/Helper-Info.plist` only when the helper or watchdog needs replacing. Keep the protocol backward compatible. Signer or protocol migrations require separate review and tested rollback.
4. Label the release **Self-signed, not notarized by Apple**. Gatekeeper can block launch. Do not recommend disabling protections. Keep the [source build](../../README.md#quick-start) available. Replace draft assets as described below, also attaching the signed `appcast.xml` for pre-Pages verification. Require both the pinned publisher and Sparkle signatures before updating Pages or the tap.

The first setup asks for administrator approval. The installed helper requires the installing user, Eirlo bundle ID and pinned signing certificate, not a mutable app path or a caller-provided identity. Existing ad hoc previews cannot migrate automatically: select System, confirm restoration and [remove the old helper](hardware.md#remove-the-local-helper) first. Community builds request automatic Sparkle checks and installation; user preferences and macOS authorization still apply.

## Local DMG without a Developer ID

Run `make dmg` on a Mac with Xcode and XcodeGen. It builds the Release app, verifies the internal ZIP, creates the disk image, mounts it read-only, compares the contents with the staged app and ejects it. It does not launch Eirlo or run the helper installer.

```sh
make dmg
(cd .derived-package && shasum -a 256 -c Eirlo-local-arm64.dmg.sha256)
```

The DMG contains the ad hoc signed app, an Applications shortcut and a readme. The app bundles the local helper installer. Quick start requests administrator approval only after the user selects Install Helper. Use a clean test Mac, not an existing helper-managed installation. This build reads real sensors and has no live updates. Use the Debug simulator for hardware-free testing.

A DMG is a container, not proof of publisher identity. A checksum detects changes but does not replace [Developer ID signing and notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). macOS may block a downloaded copy. Do not instruct users to disable security checks. Keep the ad hoc image in the unpublished draft only, out of public releases, Homebrew and Sparkle.

## Draft a release from a tag

The [tag workflow](https://github.com/MandalorianY/Eirlo/blob/main/.github/workflows/release.yml) needs no Apple credentials. Set both version fields in `project.yml` higher than previous stable releases, regenerate the project, and add a nonempty `## MAJOR.MINOR.PATCH` section to the changelog.

**Rehearse first:** Actions → Draft release → Run workflow → main. This exercises the same build and packaging checks, retains the six files for one day, and never creates a tag, attestation or release.

First commit the version, regenerated Xcode project, changelog and workflows to `main`. Wait for CI to pass. From a clean checkout, use the exact `MARKETING_VERSION` in [project.yml](https://github.com/MandalorianY/Eirlo/blob/main/project.yml), for example:

```sh
git fetch origin main --tags
git tag -a v0.1.0 origin/main -m "Eirlo 0.1.0"
git push origin refs/tags/v0.1.0
```

Only new, stable `vMAJOR.MINOR.PATCH` tags on commits reachable from `main` qualify. The workflow reuses CI on the tagged commit, including coverage, fake-hardware recovery and DMG checks. Only the final job has repository contents write access. For public repositories the provenance job separately attests the candidate files, not a future notarized ZIP. It rechecks the remote tag and checksums, then creates a **draft**, not a public release. The automatically generated notes flag the unnotarized build. CI downloads each draft asset again and compares its bytes with the local copy. Review these six attachments:

- `Eirlo-<VERSION>-arm64.dmg` and its `.sha256` file.
- `Eirlo-<VERSION>-source.tar.gz` and its `.sha256` file, including the tagged source and locked dependencies.
- `Eirlo-<VERSION>.cdx.json` (CycloneDX inventory of pinned Swift packages) and its `.sha256` file.

Do not publish this draft as-is. It does not update Pages, Sparkle or Homebrew. If a job fails, inspect the run and any partial draft before retrying. The workflow will not replace an existing release or draft. Remove only an incomplete, unpublished draft before rerunning the workflow. Do not move a tag to new code; use a new version.

## Source publication checklist

- Review the full history for credentials and personal information. Run `gitleaks git --log-opts=--all --redact`. Verify license notices and dependency pins in the proposed source snapshot.
- Require a passing CI run on the exact candidate. Check the README setup from a fresh clone without local signing overrides. Update the changelog and record any skipped checks.
- Get explicit approval for public visibility. Once available, enable private vulnerability reporting, verify the form from another account and require pull requests and the aggregate `Eirlo CI` check on `main`. Restrict creation of `v*` tags to release maintainers; prohibit updates and deletions. Enable required full SHA pinning under Actions settings when available. GitHub rulesets require a supported plan for private repositories. Confirm CODEOWNERS can review before requiring a non-author approval. Verify Dependabot alerts and review pinned Actions updates.
- Review Swift packages in project.yml and Package.resolved manually, including licenses and changes to hardware access. Rebuild and rerun recovery tests after updating. Do not auto-merge dependency changes.
- Keep source publication separate from shipping binaries. Do not promote a PR artifact. Before distributing any build, verify installation, upgrade or replacement, and removal on a supervised machine with independent monitoring. Stop if returning to System cannot be confirmed.

## One release channel

Publish only verified Developer ID or explicitly listed self-signed community builds from `main` as `v<VERSION>`. GitHub Releases hosts both downloads, GitHub Pages serves the single signed Sparkle feed from `docs/appcast.xml`, and the Homebrew cask points to the Sparkle ZIP. Do not tag local builds or publish an additional cask or feed.

`make package` verifies an ad hoc ZIP for internal testing. Its update check is disabled. Only `make package-release` or `make package-community` opts into the live feed. Never distribute the internal ZIP as a release. See [local setup and removal](hardware.md).

## One-time setup

- For notarized builds, install your own **Developer ID Application** signing identity on the release Mac. Supply its team as `EIRLO_DEVELOPMENT_TEAM`; no personal team is committed to the project. Store notarization credentials using `xcrun notarytool store-credentials`. Keep the Sparkle private key in the Keychain and keep a secure backup. The default Keychain account is `io.pelagia.eirlo`; set `EIRLO_SPARKLE_ACCOUNT` locally to reuse a key stored under another account name. Its public key must match `SUPublicEDKey` in [Eirlo/Info.plist](https://github.com/MandalorianY/Eirlo/blob/main/Eirlo/Info.plist).
- The [project website](https://mandaloriany.github.io/Eirlo/) uses GitHub Pages with **Deploy from a branch**, **main**, and **/docs**. Keep the feed empty until the first signed release.
- Keep the GitHub description, README opening and [project page](../index.md) in sync: “Eirlo is a lightweight macOS menu bar temperature monitor and fan controller for Apple silicon Macs, with cooling presets and custom fan curves.” Check that the setup and benchmark links work on the default branch.
- Before the first stable release, replace the pre-release setup notice with verified download instructions, retain the simulation steps for contributors.
- Use the existing [Homebrew tap](https://github.com/MandalorianY/homebrew-tap). Only publish `Casks/eirlo.rb` after the verified release ZIP is available and verified.

## Prepare a release

1. Set `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in [project.yml](https://github.com/MandalorianY/Eirlo/blob/main/project.yml), run `make generate`, and commit the changes. Every subsequent release needs a new version and a higher build number.
2. Verify the release commit with `make test-unit-coverage` and `make test-disasters`. Reuse passing pre-push or CI results for that exact commit. Run `make test-real` separately for the read-only hardware check.

   Packaging, signing, Sparkle and Homebrew changes do not require UI automation. For a changed or explicitly requested interaction, run only the [targeted UI test](../../AGENTS.md#verify-the-change). Diagnose failures before retrying. Run `make test` only when the full UI suite is explicitly requested, and never alongside recovery tests.

   Build the distributable on the signing Mac with the matching stable tag fetched and checked against the current commit on main.

   ```sh
   EIRLO_DEVELOPER_ID='Developer ID Application: YOUR NAME (YOURTEAMID)' \
     EIRLO_DEVELOPMENT_TEAM=YOURTEAMID \
     EIRLO_NOTARY_PROFILE=eirlo-notary make package-release
   ```

   The Developer ID script builds the ARM64 app from a clean, committed checkout, checks its embedded helper, and notarizes and staples the app. It also signs, notarizes and staples the DMG. It stages both downloads, checksums, signed Sparkle feed, Homebrew cask, and matching source archive with pinned dependency sources in `release-archives/v<VERSION>/`.

   Keep these values in your shell or an ignored local `.env` file loaded into your shell. The installed helper permits only the Eirlo app signed by the helper's own team. Ad hoc builds use the separate local installer, which pins the app hash and installing user instead.

3. On a clean supported Mac with a fan, move the app to Applications and confirm Gatekeeper accepts it. Check that monitoring works before approval, then enable the helper and verify that one preset changes RPM and **System** restores macOS control. Check sleep/wake and quitting with an active preset. Check monitoring on a fanless Mac if available. Record the Mac models and macOS versions used.
4. For releases after the first, verify a signed Sparkle upgrade from the previous release using a staging feed on a test Mac. Select **System** before testing an upgrade from a version that predates the handoff check. Check that the dashboard opens and the helper can still return control to macOS after upgrade. If the helper executable or daemon plist changed, verify that the `SMAppService` registration works with the updated bundle. For versions with the handoff check, verify that an unconfirmed restore keeps the currently installed app in place. [Apple guidance on daemon re-registration](https://developer.apple.com/forums/thread/783539)

## Verify public downloads

The read-only **Verify public release** workflow runs for a public repository only. It never uploads files, launches the app or needs release secrets.

- Publishing a stable GitHub release checks the public ZIP and checksum, the selected signing policy (Developer ID plus stapled ticket, or pinned community certificate plus signed appcast), app version, update settings, source revision, SBOM and checksums. Reproduce with `./Scripts/verify-release.sh --assets v<VERSION>`.
- Pushing `docs/appcast.xml` to `main` additionally checks the Pages site, waits for the published feed to match the committed bytes, and verifies both Sparkle signatures, the download URL, size and build number. Run `./Scripts/verify-release.sh` or dispatch the workflow on `main` to repeat this check.
- Wait for both stages before announcing a release. These checks do not replace supervised installation, upgrade and removal tests.

## Publish

1. Confirm the draft tag points to the exact commit built on the signing Mac. Remove the ad hoc DMG, its checksum and the local-testing notice. Replace the draft source archive, SBOM and their checksums with the matching files from the signed build. Attach the signed `Eirlo-<VERSION>-arm64.dmg`, `Eirlo-<VERSION>.zip` and both `.sha256` files from the release directory. The draft preview uses the same DMG filename; verify its replacement by digest. Review the generated notes, add the hardware tested, then publish manually. Keep the source archive available alongside the binary for each release.
2. Confirm the versioned ZIP URL works without authentication. Copy the generated `appcast.xml` to [docs/appcast.xml](../appcast.xml), commit it to `main`, and confirm the published feed shows the release. Before announcing it, compare the response from `https://mandaloriany.github.io/Eirlo/appcast.xml` byte for byte with the signed file and run **Check for Updates** in the release app. Keep versioned assets available because their URLs are embedded in the feed. If you need to withdraw a build, replace the feed with the previous signed feed and publish a fix under a new version and build number.
3. Copy the generated `eirlo.rb` into the locally checked-out tap. Audit and smoke-test the cask before pushing. Test installation, upgrade, and uninstall on a supported Mac, including refusal while recovery is pending. Select **System** and quit before disabling background permission or uninstalling, then confirm the helper is no longer running.

   ```sh
   brew trust --cask mandaloriany/tap/eirlo
   brew style --cask mandaloriany/tap/eirlo
   brew audit --cask --online mandaloriany/tap/eirlo
   ```

4. After the tap is live, add `brew install --cask mandaloriany/tap/eirlo` to the README. Submit to the official Homebrew cask repository when the project meets its [cask requirements](https://docs.brew.sh/Acceptable-Casks) and [notability criteria](https://docs.brew.sh/Package-Acceptance-Policy#notability). Users can install from the tap while the official listing is pending.

See [Sparkle publishing](https://sparkle-project.org/documentation/publishing/), [Apple notarization](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow), and [Homebrew taps](https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap).
