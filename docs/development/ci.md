# Continuous integration

- **lint** runs `make lint` on Linux. To reproduce it on macOS, install `brew install actionlint jq shellcheck`. It checks workflows, shell and Python scripts, localization and production Swift file sizes, then runs the Python checks via unittest discovery.
- **macos** runs `make check-project`, `make test-unit-coverage`, `make test-disasters` and `make dmg` using one Xcode version: the stable default on the macOS 26 runner. Only PRs limited to root Markdown, documentation Markdown and screenshot PNGs skip this job. It applies the pinned SwiftLint rules, checks package licenses against the app notices, and enforces the simulated performance and size budgets. Swift-format diagnostics on PRs are advisory; SwiftLint formatting rules are blocking.
- **security** checks all Git history with redaction and audits workflow security offline. Public PRs also get dependency review. The weekly run reports upstream changes without merging them.
- **pages** validates local Markdown links, issue forms and action pins, then builds Pages without deployment and checks the appcast bytes.
- **Eirlo CI** is the aggregate check to require in branch protection. It requires the preceding jobs and permits a skipped macOS job only for a confirmed docs-only PR.
- **Simulated quality** runs weekly with full coverage and static analysis, and on demand with three UI smoke tests (setup, menu sliders and curve editing) or the full suite. No physical fan tests run in any workflow.
- **CodeQL analysis** runs on public pull requests to `main`, pushes to `main`, merge groups, weekly and on demand. Keep GitHub default setup off: the advanced workflow uses `make build` for Swift and scans the bundled JavaScript from its own directory. C/C++, Python, Ruby and Actions run separately. Check each language job, not just the alert count.

The macOS job verifies the unpacked ZIP and read-only DMG without launching either. With a disposable key and an isolated copy of the app, it creates a signed Sparkle feed, verifies the ZIP and rejects tampering. It also checks the generated Homebrew cask’s syntax, version and checksum. Ordinary pushes to `main` retain the local DMG and checksum in a ZIP for seven days. In an empty directory, run `gh run download RUN_ID -R MandalorianY/Eirlo -n Eirlo-local-arm64` and then `shasum -a 256 -c Eirlo-local-arm64.dmg.sha256`. Release staging uses a separate one-day artifact. Compare `shasum -a 256 Eirlo-local-arm64.dmg` with the run summary to check integrity, not developer identity. The DMG has no installer script, no simulation mode and no live updates. It is not a public release. Never run a PR artifact’s installer with administrator privileges.

Pushing a stable version tag on a commit from `main` runs the same checks and prepares an [unpublished release draft](releasing.md#draft-a-release-from-a-tag). A push to `main` alone never creates a release.

If the Xcode UI runner hangs at launch with ad hoc signing, regenerate the project and run `./Scripts/run-tests-with-coverage.sh CODE_SIGN_IDENTITY="<Apple Development identity>" DEVELOPMENT_TEAM="<team ID>"`. The UI suite uses simulated hardware with either signature.

## Local checks and packaging

| Command | When to use it |
| --- | --- |
| `make build` | Generate the project and compile the Debug app. |
| `make test-unit` | Run simulated unit tests without launching UI tests. |
| `make test-disasters` | Exercise helper recovery with fake hardware in a logged-in macOS session. |
| `make check-project` | Regenerate the project and check for uncommitted project differences. |
| `make check-lines` | Check the production Swift file length limit. |
| `make package` | Build and verify an ad hoc ARM64 preview ZIP without installing it. |
| `make dmg` | Build and verify a local disk image at `.derived-package/Eirlo-local-arm64.dmg` without a Developer ID. |

The local DMG contains an ad hoc signed monitoring build, not a simulator or a notarized download. It does not install a helper or receive updates. Don’t replace an existing helper-managed installation with it. For a first look without accessing hardware, use the [simulator](https://github.com/MandalorianY/Eirlo#quick-start).
