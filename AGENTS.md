# Eirlo repository instructions

Eirlo is a macOS menu bar app and dashboard for thermal monitoring and fan control. The Xcode project uses Swift 6 language mode and targets macOS 26.

## Choose the smallest relevant check

- For non-UI code changes, use `make test-unit` or filter to specific `EirloTests` cases. Test policy and controller behavior with XCTest and the existing simulated or fake hardware. Review the diff and links for documentation-only changes.
- Run UI tests only when they directly exercise the interaction being changed or the user explicitly requests them. Use `-only-testing:EirloUITests/EirloUITests/<testMethod>` for the relevant case. UI tests launch Eirlo for each case, so diagnose a failure before rerunning it.
- `make test`, `Scripts/run-tests-with-coverage.sh` without a test filter, and unfiltered `xcodebuild test -scheme Eirlo` all run the UI suite. Use them only when full-suite validation is needed and UI testing is in scope.
- Keep automated testing in simulation. `make test-real` is a separate read-only probe for a fan-equipped Mac. Physical fan writes require an operator monitoring temperatures and verifying the return to System control.

## Swift and SwiftUI

- Follow the [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/) and nearby code conventions. Choose names and argument labels that make the call site clear.
- Follow the existing `@MainActor` isolation for observable UI state. Keep blocking I/O off the main actor and use `async`/`await` where supported. Preserve cancellation and timeout behavior at hardware and XPC boundaries.
- Keep view-owned state private and pass shared state through the existing observable controller. Use stable IDs in `ForEach`. Preserve keyboard interaction, accessibility labels, and existing test identifiers when changing controls. Use SwiftUI controls where they fit and keep AppKit integration at the platform boundary.

## Architecture and build

- `Eirlo/Entities` holds domain values and `Eirlo/Controls` owns cooling decisions and controller state. `Eirlo/Boundaries` handles SwiftUI, AppKit, persistence, and hardware I/O. Keep policy testable through the existing `HardwareGateway` and `PresetRepository` interfaces.
- `FanWatchdog` monitors the helper process. For recovery changes, run `make test-disasters` with fake SMC in a logged-in macOS session; see [recovery scenarios](docs/disaster-recovery.md).
- `FanHelper` owns privileged writes and XPC client validation. `SharedSMC` holds shared command and safety policy. Preserve input validation, RPM limits, emergency overrides, and restoration of System control after disconnects or watchdog expiry.
- Run `make build` to check compilation. Change targets, schemes, or build settings in `project.yml` and regenerate with `make generate`. Include the corresponding generated Xcode project changes.
- See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, [TESTING_STRATEGY.md](TESTING_STRATEGY.md) for test boundaries, and [RELEASING.md](RELEASING.md) for signed distribution.
