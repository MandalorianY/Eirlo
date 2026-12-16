# Eirlo testing strategy

This strategy follows Atlassian's practical testing taxonomy: use many fast
unit tests, targeted integration and functional tests, a small number of
end-to-end and acceptance flows, explicit performance checks, build smoke
tests, and focused exploratory testing.

Reference: [The different types of software testing](https://www.atlassian.com/continuous-delivery/software-testing/types-of-software-testing)

Coverage reference: [Determining how much code your tests cover](https://developer.apple.com/documentation/xcode/determining-how-much-code-your-tests-cover)

## Test layers by ECB component

| ECB component | Unit | Integration | Functional / acceptance | Performance | Smoke / exploratory |
| --- | --- | --- | --- | --- | --- |
| Entities: `Sensor`, `ThermalSource`, `Fan`, `FanCurve`, `Preset`, `ThermalSnapshot` | Formatting, limits, source Codable, stable IDs, safe default profiles | Codable round trips through repositories | A saved preset reproduces all fan profiles | Decode and enumerate large sensor catalogs | Unknown sensor names, missing history, zero fans |
| Controls: resolver, evaluator, validator, safety policy, smart engine | Group aggregation, interpolation, monotonic curves, stale data, emergency override, hysteresis, asymmetric ramps | Controller sends the winning CPU/GPU demand to the gateway and holds the last acknowledged target through sensor outages | Smart mode explains the winning source | 100,000 curve evaluations in XCTest measure block | Invalid sensors, rapid spikes, oscillation and extreme temperatures |
| Control: `DashboardController` | Selection, favorites, errors, preset state | Controller + fake gateway + repository | Bootstrap, apply fixed RPM, apply preset, save preset, restore Auto | Refresh loop stays responsive with many sensors | Sleep/wake, rapid preset switching, app termination |
| Boundary: simulated hardware | Deterministic range invariants | Read snapshot → command → next snapshot | The test fan visibly moves toward the requested target | Polling cadence and history memory cap | Run without helper or physical fan access |
| Boundary: real SMC and privileged helper | Pure fan-index, finite-RPM, range-clamp, and watchdog policies | Opt-in read-only probe checks the physical SMC inventory | A separately supervised write check proves the signed helper changes RPM and restores Auto | Sensor scan and XPC round-trip budgets before release | Physical thermal bench with independent temperature monitor |
| Boundary: preset persistence | Codable formats | Isolated UserDefaults and in-memory repository round trips | Custom preset saves and deletes without affecting built-ins | 500-preset load/save budget before release | Missing and corrupt JSON fail closed to defaults |
| Boundary: SwiftUI dashboard | View state remains in controller tests | UI test launches the full built app | Navigate Overview → Fan curves → Settings → About; edit and apply a fan curve | XCTest calculation benchmark; Instruments before release | Keyboard navigation, VoiceOver, small window, light/dark mode |
| Boundary: menu-bar window | Menu state derives from controller | UI automation opens the actual status item | CPU/GPU temperatures, direct fan slider, and dashboard button exist | Idle CPU and memory sampling before release | Notch/limited menu-bar space, close/reopen dashboard |

## Automated suites

- `EntityTests`: entity invariants and defaults.
- `ControlUnitTests`: curve calculation and hard safety rules.
- `BoundaryIntegrationTests`: simulated hardware and repository interaction.
- `DashboardFunctionalTests`: business outcomes across ECB layers.
- `ControllerFailureTests`: sensor, helper-access, and fan-write failures fail visibly and safely.
- `ControllerPresentationTests`: menu and dashboard presentation state maps to the live controller.
- `HelperSafetyTests`: privileged-helper input validation, clamping, and watchdog expiry.
- `XPCClientIntegrationTests`: anonymous XPC transport checks for cancellation,
  shared-connection loss, disconnects, timeouts, late replies, and reconnection
  without replaying fan writes. The fixture never touches physical fans.
- `make test-disasters`: process-level crash, freeze, blocked-I/O, journal,
  signature, and restoration tests against the production helper service with
  fake SMC hardware. Run separately from UI tests on the same Mac: XCTest can
  attribute deliberate fixture crashes to the app under test.
  See [failure analysis and limits](../disaster-recovery.md).
- `PersistenceIntegrationTests`: isolated UserDefaults round trips and corrupt-data fallback.
- `RealHardwareIntegrationTests`: explicit, read-only physical Apple SMC inventory check.
- `SafetyBranchTests`: invalid, missing, stale, future, and critical temperature branches.
- `PerformanceAndSmokeTests`: wall-clock, CPU, and memory metrics for curve
  interpolation, source resolution, complete decisions, and bootstrap smoke.
- `EnergyPolicyTests`: hidden System mode performs no polling, custom control
  retains safety monitoring, and helper writes are coalesced until heartbeat.
- `EirloUITests`: keep one test per interaction that needs the running app.
  The three smoke tests cover setup approval, shared and individual menu
  sliders, and applying a multi-sensor curve. The full suite adds keyboard
  navigation, pending firmware handoff, the French menu-to-dashboard flow
  and Chinese onboarding and diagnostics. Debug runs use simulated hardware
  and isolated presentation preferences.

Keep policy, bounds and persistence cases in XCTest rather than launching
another app instance for each variation. Check appearance, slider overshoot,
window resizing and preset colors manually before release. For a single
interaction, use the [targeted command](https://github.com/MandalorianY/Eirlo/blob/main/AGENTS.md).

Run all simulated tests and enforce coverage:

```sh
make test
```

The normal scheme sets `EIRLO_USE_SIMULATION=1`. That makes unit, integration,
functional, performance, smoke, acceptance, and UI tests deterministic and
prevents unattended fan writes.

Fast developer loop without UI automation:

```sh
make test-unit
```

GitHub Actions runs `make test-unit-coverage`. This runs the same simulated
tests once and checks every file threshold in `Scripts/coverage-policy.json`
against that run’s `.xcresult`. The unit-only overall percentage is informational:
the whole-app floor requires UI automation and is still enforced by `make test`.
The XCTest reporter requires a matching result bundle and compares test identifiers with the zero-argument XCTest methods declared in the selected suite. Only `RealHardwareIntegrationTests` may skip, and those tests must never run hardware checks in simulation. Keep one XCTestCase class per test file. The focused run and its result checker both use `Scripts/ui-smoke.txt`.

The weekly quality job runs the full simulated suite. The manual quality workflow defaults to the three smoke tests. Failed CI runs retain results, any helper recovery report and allowlisted Eirlo crash metadata for seven days.

`python3 Scripts/check-budgets.py` reads the most recent unit metrics and packaged files. It limits median CPU time, elapsed time and peak process memory for the three synthetic benchmarks, and caps the DMG at 12 MiB and the app at 30 MiB. These conservative ceilings are not measurements of battery use or the physical helper. Review runner variance before adjusting them.

Run the separate physical SMC test (read-only; it never calls the helper):

```sh
make test-real
```

This suite also measures cold and cached real-SMC snapshot latency. For an
end-to-end process benchmark including CPU, RSS, wakeups, physical footprint,
VM regions, memory pressure, and a stack sample, use:

```sh
./Scripts/benchmark-background.sh --pid <pid> --duration 20 --warmup 0
```

## Code coverage policy

Coverage collection is enabled on the shared `Eirlo` scheme. `make test`
writes a persistent `.xcresult`, extracts Apple's line coverage with `xccov`,
and fails if `Scripts/coverage-policy.json` is not satisfied.

The policy has two levels:

1. A 65% floor for the whole app target catches broad regressions while
   allowing declarative SwiftUI, lifecycle glue, and hardware-only branches.
2. Higher file gates (mostly 90–95%) cover entities and controls that decide
   whether a physical fan can be changed. The evaluator's 88% file floor
   accounts for a compiler-emitted defensive fallback; its behavior branches
   are directly tested.

Third-party SMC packages are reported but not counted as Eirlo coverage. The
imperative XPC/SMC adapter is checked by integration, signature, static-analysis,
and supervised hardware gates; its extracted command and watchdog policy is
covered at 95% or higher. This follows Apple's warning that coverage finds
untested code but does not by itself prove test quality.

## Physical fan-control release gate

Normal launches use `SystemHardwareGateway`. The test scheme and UI test
launcher opt into `SimulatedHardwareGateway`. Release validation on additional
Mac model families still requires all of these gates:

1. Verify the selected release path: Developer ID, notarization and `SMAppService`, or the [community signer and user-bound helper](releasing.md#community-releases-without-a-paid-apple-membership).
2. XPC accepts only validated fan IDs, modes, and clamped RPM values.
3. Watchdog restores automatic control after UI crash, helper timeout, logout,
   shutdown, uninstall, and sleep transitions.
4. Emergency policy wins over fixed RPM and user curves.
5. Independent temperature measurement confirms sensor readings and cooling.
6. Automatic Apple control is restored before every test ends.

Never run write tests unattended. Start with read-only enumeration, then a
short bounded RPM test while an operator watches temperatures and fan response.

## Exploratory charter

Keep each manual session under two hours and record model, OS build, power
state, ambient temperature, active preset, and failures. Concentrate on rapid
mode changes, sleep/wake, closing and reopening the dashboard, corrupt preset
data, inaccessible sensors, helper loss, keyboard-only use, VoiceOver, and
window resizing. Every discovered defect receives a lower-level regression
test where possible.
