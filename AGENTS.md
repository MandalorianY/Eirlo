# Working on Eirlo

Eirlo is a Swift 6 menu bar app with a separate dashboard process for macOS 26. Start with [setup](CONTRIBUTING.md) and run `make setup` once per clone. Never bypass the [pre-push checks](CONTRIBUTING.md#pre-push-checks).

## Start with the behavior

- **Fix:** reproduce the failure in simulation. Add a regression test at the lowest layer that exposes it, then make the smallest change that passes. If reproduction fails, report what you observed rather than guessing.
- **Feature:** describe the expected result and one failure case. Follow a similar feature from input to state to UI. Discuss new cooling modes, hardware writes or privileged operations before implementing them.
- Respect unrelated work in the checkout. Keep refactors separate. Follow nearby Swift naming and isolation patterns; production Swift files must stay under 400 lines.

## Where changes belong

| Change | Start here |
| --- | --- |
| Domain values and cooling decisions | [Entities](Eirlo/Entities) for values; [Controls](Eirlo/Controls) for policy. Keep decisions independent of views, persistence and device I/O. |
| App state and hardware | Extend the matching `DashboardController+…` responsibility. Keep observable state on `@MainActor`, blocking work off it, and preserve cancellation and XPC timeouts. Inject hardware and persistence through existing interfaces. |
| Menu bar or dashboard | Reuse [UI components and theme](Eirlo/Boundaries/UI). For shared behavior, check both processes and [dashboard messages](Eirlo/Boundaries/Dashboard/DashboardMessages.swift). Don't duplicate controller state in views. |
| Targets, schemes or build settings | Edit [project.yml](project.yml), run `make generate`, review and include the generated Xcode project changes. |

Keep view-local state private, use stable IDs and preserve keyboard navigation, accessibility labels and test identifiers. Localize new copy in the [shared catalog](Eirlo/Resources/Localizable.xcstrings) using natural English, French and Simplified Chinese. Never translate stored IDs or user-entered names.

## Hardware boundaries

Use simulation or fake SMC for automation. Never install a privileged helper or write to physical fans for routine testing. `make test-real` is a separate read-only probe. Physical writes require a supervising operator monitoring temperatures and confirming return to System control.

For cooling, helper or watchdog changes, follow [eirlo-fan-control](.agents/skills/eirlo-fan-control/SKILL.md). Preserve XPC client validation, RPM limits, emergency overrides and System restoration on disconnect or watchdog expiry.

## Verify the change

Choose the smallest relevant check from [the testing strategy](docs/development/testing.md):

- **Docs:** review the diff and run `ruby Scripts/check-docs.rb`. **Scripts or workflows:** run `make lint` and exercise the changed path.
- **Swift:** `make build` for compilation; `make test-unit` for simulated XCTest. **Localized UI:** after building, run `python3 Scripts/check-localizations.py .derived`.
- **UI interaction:** only test the changed interaction or one explicitly requested. Substitute a method from [EirloUITests](EirloUITests/EirloUITests.swift) in `xcodebuild test -scheme Eirlo -destination 'platform=macOS' -only-testing:EirloUITests/EirloUITests/METHOD`. Diagnose failures before relaunching. Do not run UI tests just because you are preparing a release. Run `make test` or unfiltered Xcode tests only when the full UI suite is explicitly requested. Never overlap UI tests with `make test-disasters`.
- **Recovery:** run `make test-disasters` with fake SMC in a logged-in macOS session. See [recovery scenarios](docs/disaster-recovery.md).

## Maintenance and handoff

Load only the [bundled skills](.agents/skills/SOURCES.md) relevant to the task. Eirlo's policies override generic examples. Do not download tools, record traces or start live browser sessions without approval.

- `$open-source-maintainer`: triage, reviews, CI, dependencies and releases.
- `$swiftui-expert-skill`: SwiftUI implementation and performance. `$impeccable`: visual design and interaction reviews; prefer native macOS guidance.

Update the [changelog](CHANGELOG.md) for user-visible changes. Follow the [PR checklist](.github/pull_request_template.md): report checks, results and gaps; use redacted simulated screenshots for UI changes. Handle vulnerabilities [privately](SECURITY.md). Follow [the release guide](docs/development/releasing.md) for releases: tag only an exact green `main` commit. Keep ad hoc DMGs in unpublished drafts.
