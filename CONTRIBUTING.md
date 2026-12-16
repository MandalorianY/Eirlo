# Contributing to Eirlo

Fork the repository and create a focused branch from `main`. Discuss new cooling modes, hardware writes or privileged operations before implementing them. Follow the [code of conduct](docs/CODE_OF_CONDUCT.md) and report vulnerabilities [privately](SECURITY.md).

## Setup

Follow the [quick start](README.md#quick-start) for Xcode, XcodeGen and simulation. Debug builds use ad hoc signing and need no developer account. Keep personal signing overrides in the ignored `Debug.local.xcconfig`. The app ID is `io.pelagia.eirlo`.

Install the check tools and enable the [pre-push hook](.githooks/pre-push) once per clone:

```sh
brew install actionlint jq shellcheck gitleaks zizmor
make setup
```

## Making changes

- Follow the [architecture](docs/development/architecture.md). Keep cooling policy in Controls and production Swift files under 400 lines. Run `make check-lines`.
- Edit [project.yml](project.yml), run `make generate` and include the generated project. Don’t commit personal signing settings.
- Use simulation or fake hardware. Don’t relax identity checks, RPM limits, emergency overrides or watchdog deadlines. [Supervised hardware work](docs/development/hardware.md) is separate and optional.
- Preserve keyboard access and accessibility labels. Include redacted screenshots for visible changes and update the [changelog](CHANGELOG.md).

### Localization

Add user-facing text to [the shared string catalog](Eirlo/Resources/Localizable.xcstrings) in English, French and Simplified Chinese. Use SwiftUI literal keys or `String(localized:)` for AppKit and computed strings. Keep stored IDs, hardware matching and user-entered names independent of translations. After `make build`, run `python3 Scripts/check-localizations.py .derived` to compare both targets’ extracted strings with the catalog.

## Choosing tests

- Documentation: review the diff and run `ruby Scripts/check-docs.rb`.
- Swift: run `make test-unit` or the affected XCTest cases. For UI changes, use the [targeted commands](AGENTS.md).
- Helper recovery: run `make test-disasters` in a logged-in macOS session with [fake hardware](docs/disaster-recovery.md).

Run `make check` for lint, documentation checks and simulated unit coverage. The first run downloads pinned XcodeGen and SwiftLint tools to `.derived-ci-tools` and verifies their hashes. See the [testing strategy](docs/development/testing.md) and [CI jobs](docs/development/ci.md) for additional checks.

## Pre-push checks

Push from a clean checkout in a logged-in macOS session. Only push the checked-out commit. The hook scans for secrets and workflow issues, runs `make check`, verifies project generation, tests fake-hardware recovery and checks packages and updates. Existing docs-only branches can skip the build. Successful full checks are reused for the same commit; use `EIRLO_FORCE_CHECKS=1 git push` to rerun them. Run relevant UI tests separately. For release tags, wait for hosted CI to pass on that exact main commit first.

## Pull requests

Link the issue, explain the problem and list the checks you ran, results and remaining gaps. Remove private paths, serial numbers and credentials. Describe rollback for helper or persistence changes. Maintainers review CI and outstanding hardware checks before merging. See the [release guide](docs/development/releasing.md) for distribution.
