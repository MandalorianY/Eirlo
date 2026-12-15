# Releasing Eirlo

GitHub Releases hosts the Apple silicon ZIPs that Homebrew installs. Sparkle verifies the signature of notarized releases against the key embedded in Eirlo.

## Source publication checklist

- Review the full history for credentials and personal information. Run `gitleaks git --log-opts=--all --redact`. Verify license notices and dependency pins in the proposed source snapshot.
- Require a passing CI run on the exact candidate. Check the README setup from a fresh clone without local signing overrides. Update the changelog and record any skipped checks.
- Get explicit approval for public visibility. Once available, enable private vulnerability reporting, verify the form from another account and protect main with pull requests and the CI job named `macos`. Verify Dependabot alerts and review pinned Actions updates.
- Review Swift packages in project.yml and Package.resolved manually, including licenses and changes to hardware access. Rebuild and rerun recovery tests after updating. Do not auto-merge dependency changes.
- Keep source publication separate from shipping binaries. Do not promote a PR artifact. Before distributing any build, verify installation, upgrade or replacement, and removal on a supervised machine with independent monitoring. Stop if returning to System cannot be confirmed.

## Publish a preview without Developer ID

Run `make package` from the commit you plan to release. It prints the preview tag, such as `v0.1.0-preview.1`, and stages the ZIP, SHA-256 checksum, and Homebrew cask in `.derived-package/`. Increase the build number for each new preview.

Create a GitHub prerelease at that tag and attach `Eirlo-preview-arm64.zip` and `Eirlo-preview-arm64.zip.sha256`. Include the corresponding source and verify the ZIP URL works without authentication. For Homebrew, copy the generated `eirlo-preview.rb` into `Casks/` in the tap. Users can install with `brew install --cask mandaloriany/tap/eirlo-preview` or open **Install Eirlo.command** from the ZIP. Both channels use the same installer. Test installation, fan control and return to **System** on a supported Mac before announcing the preview.

For a manual preview upgrade, select **System**, quit Eirlo, then open the new **Install Eirlo.command**. It updates the daemon at its existing path to retain background approval. To remove the app and helper, run `"./Install Eirlo.command" --uninstall` from the installed version's ZIP after quitting.

For a notarized release, use `make package-release` on the signing Mac with the credentials below.

## One-time setup

- Install your own **Developer ID Application** signing identity on the release Mac. Supply its team as `EIRLO_DEVELOPMENT_TEAM`; no personal team is committed to the project. Store notarization credentials using `xcrun notarytool store-credentials`. Keep the Sparkle private key in the Keychain and keep a secure backup. The default Keychain account is `io.pelagia.eirlo`; set `EIRLO_SPARKLE_ACCOUNT` locally to reuse a key stored under another account name. Its public key must match `SUPublicEDKey` in [Eirlo/Info.plist](Eirlo/Info.plist).
- Once public distribution is approved, enable GitHub Pages for this repository with **Deploy from a branch**, **main**, and **/docs**. Enable private vulnerability reporting under the repository security settings.
- Keep the GitHub description, README opening and [project page](docs/index.md) in sync: “Eirlo is a lightweight macOS menu bar temperature monitor and fan controller for Apple silicon Macs, with cooling presets and custom fan curves.” Check that the setup and benchmark links work on the default branch.
- Before the first stable release, replace the pre-release setup notice with verified download instructions, retain the simulation steps for contributors.
- Create the public `MandalorianY/homebrew-tap` repository when the first public release is ready. The generated cask goes in `Casks/eirlo.rb`.

## Prepare a release

1. Set `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in [project.yml](project.yml), run `make generate`, and commit the changes. Every subsequent release needs a new version and a higher build number.
2. Run `make test`, `make test-disasters` and `make test-real`. Build the distributable on the signing Mac.

   ```sh
   EIRLO_DEVELOPER_ID='Developer ID Application: YOUR NAME (YOURTEAMID)' \
     EIRLO_DEVELOPMENT_TEAM=YOURTEAMID \
     EIRLO_NOTARY_PROFILE=eirlo-notary make package-release
   ```

   The script builds the ARM64 app from a clean, committed checkout, checks its embedded helper, and notarizes and staples the app. It stages the ZIP, SHA-256 file, signed Sparkle feed, Homebrew cask, and matching source archive with pinned dependency sources in `release-archives/v<VERSION>/`.

   Keep these values in your shell or an ignored local `.env` file loaded into your shell. The installed helper permits only the Eirlo app signed by the helper's own team. Ad hoc builds use the separate local installer, which pins the app hash and installing user instead.

3. On a clean supported Mac with a fan, move the app to Applications and confirm Gatekeeper accepts it. Check that monitoring works before approval, then enable the helper and verify that one preset changes RPM and **System** restores macOS control. Check sleep/wake and quitting with an active preset. Check monitoring on a fanless Mac if available. Record the Mac models and macOS versions used.
4. For releases after the first, verify a signed Sparkle upgrade from the previous release using a staging feed on a test Mac. Select **System** before testing an upgrade from a version that predates the handoff check. Check that the dashboard opens and the helper can still return control to macOS after upgrade. If the helper executable or daemon plist changed, verify that the `SMAppService` registration works with the updated bundle. For versions with the handoff check, verify that an unconfirmed restore keeps the currently installed app in place. [Apple guidance on daemon re-registration](https://developer.apple.com/forums/thread/783539)

## Publish

1. Create a GitHub release tagged `v<VERSION>` from the exact commit you built. Attach `Eirlo-<VERSION>.zip`, its `.sha256` file, and `Eirlo-<VERSION>-source.tar.gz`. Include user-visible changes and the hardware tested. Keep the source archive available alongside the binary for each release.
2. Confirm the versioned ZIP URL works without authentication. Copy the generated `appcast.xml` to [docs/appcast.xml](docs/appcast.xml), commit it to `main`, and confirm the published feed shows the release. Keep versioned assets available because their URLs are embedded in the feed. If you need to withdraw a build, replace the feed with the previous signed feed and publish a fix under a new version and build number.
3. Copy the generated `eirlo.rb` into the locally checked-out tap. Audit and smoke-test the cask before pushing. Test installation, upgrade, and uninstall on a supported Mac, including refusal while recovery is pending. Select **System** and quit before disabling background permission or uninstalling, then confirm the helper is no longer running.

   ```sh
   brew trust --cask mandaloriany/tap/eirlo
   brew style --cask mandaloriany/tap/eirlo
   brew audit --cask --online mandaloriany/tap/eirlo
   ```

4. After the tap is live, add `brew install --cask mandaloriany/tap/eirlo` to the README. Submit to the official Homebrew cask repository when the project meets its [cask requirements](https://docs.brew.sh/Acceptable-Casks) and [notability criteria](https://docs.brew.sh/Package-Acceptance-Policy#notability). Users can install from the tap while the official listing is pending.

See [Sparkle publishing](https://sparkle-project.org/documentation/publishing/), [Apple notarization](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow), and [Homebrew taps](https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap).
