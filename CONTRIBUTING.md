# Contributing to Eirlo

Install Xcode 26 or newer and XcodeGen (`brew install xcodegen`). Run `make build` and open `.derived/Build/Products/Debug/Eirlo.app` for local monitoring. To explore the controls with simulated data, run this from the checkout after building.

```sh
EIRLO_USE_SIMULATION=1 .derived/Build/Products/Debug/Eirlo.app/Contents/MacOS/Eirlo
```

Click the Eirlo menu-bar item to open the dashboard in simulation. The ad hoc development build supports simulation and monitoring.

The shared app ID is `io.pelagia.eirlo`. Development and CI builds use ad hoc signing and require no Apple Developer account. Keep personal signing settings in the ignored `Debug.local.xcconfig`; the repository does not select a developer team.

## Before opening a pull request

Fork the repository, create a focused branch from main and describe the problem before the implementation. For a new cooling mode, hardware write or privileged operation, discuss the design first. Follow the [code of conduct](CODE_OF_CONDUCT.md) and report vulnerabilities [privately](SECURITY.md).

| Do | Don't |
| --- | --- |
| Test with simulated or fake hardware. Include the command, outcome and any untested cases. | Install a helper or change physical fan speeds just to submit a patch. |
| Keep policy in Controls and exercise failures, timeouts and return to System. | Relax identity checks, RPM bounds, emergency overrides or watchdog deadlines to pass a test. |
| Edit project.yml, run `make generate` and include generated changes. | Hand-edit generated build settings or commit personal signing configuration. |
| Include redacted screenshots for visible changes. Preserve keyboard access and accessibility labels. | Share serial numbers, private file paths or credentials in logs. |

Keep commits focused. Describe user-visible changes in [the changelog](CHANGELOG.md). Link related issues in the PR and explain rollback for helper or persistence changes. Maintainers review green CI and any remaining hardware checks before merging.

## Pre-push checks

Install `brew install actionlint jq shellcheck gitleaks zizmor`, then run `make setup` once per clone. This enables [the hook](.githooks/pre-push) locally without replacing custom hooks. To disable it, run `git config --local --unset core.hooksPath`.

Push from a clean checkout in a logged-in macOS session. Only push the checked-out commit. The hook scans for secrets and workflow issues, runs `make check`, verifies project generation, tests fake-hardware recovery and checks packages and updates. Existing docs-only branches can skip the build. Successful full checks are reused for the same commit; use `EIRLO_FORCE_CHECKS=1 git push` to rerun them. Run relevant UI tests separately. For release tags, wait for hosted CI to pass on that exact main commit first.

## Choosing tests

For documentation, check links and the diff. For code, run `make test-unit` or the affected XCTest cases. For helper recovery changes also run `make test-disasters` in a logged-in macOS session. It uses isolated user launchd jobs and fake SMC data; see [recovery scenarios](docs/disaster-recovery.md). Run UI tests only for changed interactions, using the filters in [AGENTS.md](AGENTS.md).

For one local preflight, install `brew install actionlint jq shellcheck` and run `make check`. The first run downloads the same pinned XcodeGen and SwiftLint versions as GitHub Actions to `.derived-ci-tools`. Each run rechecks the archive hashes. It runs lint, Python checks, local documentation validation, SwiftLint and simulated unit coverage. UI, helper recovery and packaging remain separate. Run `make help` to list the common commands. Use `make test-unit` for the quick simulated suite and `make test` for unit tests, UI tests, and coverage. `make test-real` runs the separate read-only hardware probe on a fan-equipped physical Mac. Share the Mac model and macOS version for hardware findings.

### Localization

Add user-facing text to [the shared string catalog](Eirlo/Resources/Localizable.xcstrings) in English, French and Simplified Chinese. Use SwiftUI literal keys or `String(localized:)` for AppKit and computed strings. Keep stored IDs, hardware matching and user-entered names independent of translations. After `make build`, run `python3 Scripts/check-localizations.py .derived` to compare both targets’ extracted strings with the catalog.

### GitHub Actions

- **lint** runs `make lint` on Linux. To reproduce it on macOS, install `brew install actionlint jq shellcheck`. It checks workflows, shell and Python scripts, localization and production Swift file sizes, then runs the Python checks via unittest discovery.
- **macos** runs `make check-project`, `make test-unit-coverage`, `make test-disasters` and `make dmg` using one Xcode version: the stable default on the macOS 26 runner. Only PRs limited to root Markdown, documentation Markdown and screenshot PNGs skip this job. It applies the pinned SwiftLint rules, checks package licenses against the app notices, and enforces the simulated performance and size budgets. Swift-format diagnostics on PRs are advisory; SwiftLint formatting rules are blocking.
- **security** checks all Git history with redaction and audits workflow security offline. Public PRs also get dependency review. The weekly run reports upstream changes without merging them.
- **pages** validates local Markdown links, issue forms and action pins, then builds Pages without deployment and checks the appcast bytes.
- **Eirlo CI** is the aggregate check to require in branch protection. It requires the preceding jobs and permits a skipped macOS job only for a confirmed docs-only PR.
- **Simulated quality** runs weekly with full coverage and static analysis, and on demand with three UI smoke tests (setup, menu sliders and curve editing) or the full suite. CodeQL runs for public repositories. No physical fan tests run in any workflow.

The macOS job verifies the unpacked ZIP and read-only DMG without launching either. It also checks that the public update verifier rejects modified archives and feeds using a disposable test key. Ordinary pushes to `main` retain the local DMG for seven days. Release staging uses a separate one-day artifact. Compare `shasum -a 256 Eirlo-local-arm64.dmg` with the run summary to check integrity, not developer identity. The DMG has no installer script, no simulation mode and no live updates. It is not a public release. Never run a PR artifact’s installer with administrator privileges.

Pushing a stable version tag on a commit from `main` runs the same checks and prepares an [unpublished release draft](RELEASING.md#draft-a-release-from-a-tag). A push to `main` alone never creates a release.

If the Xcode UI runner hangs at launch with ad hoc signing, regenerate the project and run `./Scripts/run-tests-with-coverage.sh CODE_SIGN_IDENTITY="<Apple Development identity>" DEVELOPMENT_TEAM="<team ID>"`. The UI suite uses simulated hardware with either signature.

## Architecture

See the [testing strategy](TESTING_STRATEGY.md) for boundaries. `FanWatchdog` monitors helper progress independently of the helper’s per-fan deadlines.

`Eirlo/Controls` owns cooling and safety policy. `Eirlo/Boundaries` connects it to macOS and SwiftUI. `FanHelper` checks the XPC peer signature, enforces fan limits, and restores macOS control if the app disconnects or misses its watchdog heartbeat.

Keep production Swift files under 400 lines, including comments and blank lines.
Run `make check-lines` before submitting; CI enforces it. Test files are exempt.
Split by responsibility, keeping policy in Controls and platform I/O in Boundaries.

`DashboardController` is the observable entry point shared by the dashboard and
menu bar. It owns state and publishes changes on the main actor. Its extensions
organize use cases without introducing separate owners for that shared state:

| File suffix | Responsibility |
| --- | --- |
| `+Monitoring` | Polling, refresh serialization, sensor reads, and history retention |
| `+Profiles` | Preset activation and personalised fan settings |
| `+ControlRequests` | Queued user intent and serialized control changes |
| `+FanControl` | Applying policy decisions, retry timing, and fail-safe recovery |
| `+Lifecycle` | Sleep/wake, system thermal protection, and helper access |
| `+Presentation` | Read models, selection summaries, and temperature previews |

Shared implementation members are module-visible because Swift's `private`
access does not span files. Keep local helpers private and state setters private
where possible. UI callers should use the controller's presentation and user
action methods. Extend the existing policy collaborators when adding cooling
rules; keep the extensions focused on orchestration.

AppKit menu ownership stays in `NativeMenuBarController`.
`NativePresetMenuController` owns its submenu, cached rows, selection observation,
and highlighting; `invalidate()` tears down both controllers' observations.

Stream diagnostic events while reproducing an issue.

```sh
log stream --style compact --predicate 'subsystem == "io.pelagia.eirlo"'
```

## Optional: supervised hardware work

Only use a trusted checkout. Monitor temperatures independently and confirm System control before ending the session. These steps are not required for normal development.

To use the installed local fan helper with Debug builds, put `CODE_SIGN_IDENTITY = <certificate SHA-1>` in `Debug.local.xcconfig` using an Apple Development identity from `security find-identity -v -p codesigning`. Build once, quit Eirlo, then run `sudo ./Scripts/install-local-helper.sh --allow-debug .derived/Build/Products/Debug/Eirlo.app`. The helper accepts subsequent Debug builds signed with that certificate. Repeat authorization after replacing the local helper or changing certificates.

### Use fan control without a Developer ID

Build an ad hoc app and install its fan helper with your Mac administrator password:

```sh
make package
sudo ./Scripts/install-local-helper.sh .derived-package/Build/Products/Release/Eirlo.app
open .derived-package/Build/Products/Release/Eirlo.app
```

If macOS asks for approval, the installer opens Login Items & Extensions. Allow
**EirloFanHelper** and press Return in Terminal. If you skip approval, run the
installer with `--approve` to finish setup. Fan controls are available after
Eirlo connects to the approved helper.

For subsequent local preview rebuilds, run `make reinstall`. It rebuilds the
preview, quits the installed app, waits for the helper to finish restoring System
control, and replaces the app and helper at their existing paths to retain macOS
background approval. It checks the installed signature and opens
`/Applications/Eirlo.app`. It asks for your administrator password when needed
and stops if the app or helper cannot shut down safely.
It replaces previews that use the `.local` LaunchDaemon. Use the original
installer to remove any conflicting helper before reinstalling.

The helper checks the account that ran `sudo` and the app's code signature hash. The ad hoc preview runs without hardened runtime, so use this setup only on a Mac and account you trust. To remove it or install a new build, select **System**, quit Eirlo, wait for the helper to exit, and run `sudo ./Scripts/install-local-helper.sh --remove`. If you previously used the signed release helper, disable it in **System Settings → General → Login Items & Extensions** before installing the local helper.

See the [release runbook](RELEASING.md) for signed distribution, Sparkle, and Homebrew.
