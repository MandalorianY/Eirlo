---
name: eirlo-fan-control
metadata:
  version: "1.0.0"
description: Use when adding, debugging or reviewing Eirlo cooling decisions, fan commands, helper access, telemetry loss or recovery after a disconnect, sleep or crash.
---

# Change fan control safely

Work from the repository root. Use fakes, not a live fan. Start with the row matching the symptom; don't change every layer.

| Symptom | Inspect | Regression tests in EirloTests |
| --- | --- | --- |
| Wrong target or unsafe response to sensor loss | `Eirlo/Controls/FanControlEngine.swift`, `FanSafetyPolicy.swift` and `ThermalSourceResolver.swift` | `ControlUnitTests`, `ControlRecoveryTests` |
| Selection changes but the fan doesn't follow | `DashboardController+ControlRequests.swift`, `DashboardController+FanControl.swift` and `FanControlRequestQueue.swift` | `ControllerFailureTests`, `ControllerPresentationTests` |
| Command rejected or firmware doesn't confirm it | `SharedSMC/FanCommandPolicy.swift` and `FanHelper/EirloFanControlService.swift` | `HelperSafetyTests`, `ClientIdentityValidatorTests` |
| Helper disappears or control isn't restored | `FanHelper/HelperProcessWatchdog.swift`, `FanWatchdog` and `docs/disaster-recovery.md` | `LifecycleReliabilityTests`, `ControlRecoveryTests` |

1. **Separate intent from evidence.** Record the requested profile, the command sent and the mode observed in telemetry. A successful transport call alone does not confirm firmware state. Don't display a failed restoration as confirmed System control.
2. **Reproduce one transition.** For controller tests, inject `TestHardwareGateway` and `InMemoryPresetRepository`. Set the relevant error or delay, trigger the request and assert both the recorded commands and observable state. For policy tests, supply a fixed snapshot and time instead of waiting for a real sensor.
3. **Prove recovery.** Remove the fault and verify the next valid transition. For example, distinguish a brief stale reading from persistent temperature loss. Follow `ControlRecoveryTests` for the expected hold, fallback and fresh-reading behavior. Reference policy constants rather than copying thresholds into views.
4. **Verify and report.** Run `make test-unit`. For recovery changes also run `make test-disasters` in a logged-in macOS session. If unavailable, identify the untested scenario. Describe failure handling, how System control is restored, and how to roll back the change. Never claim simulation verifies a physical Mac.
