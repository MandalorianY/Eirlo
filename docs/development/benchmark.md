# Eirlo background energy benchmark

## Goal

Eirlo is an always-running menu-bar utility. Its primary performance goal is
not peak throughput: a user should be unable to distinguish the Mac's battery
life, temperature, or sleep behavior with Eirlo running in System mode from
the same Mac without Eirlo.

Apple's Mac energy guidance sets the behavioral standard:

- An inactive app should be absolutely idle and return to idle immediately
  after completing work.
- Prefer events to polling, cancel unused timers, and give required timers
  scheduling tolerance.
- Stop UI updates when content is not visible.
- Batch CPU and I/O work so hardware can return to low-power states.
- Do not rely on App Nap to correct avoidable background work.
- Do not prevent sleep without a narrowly scoped, user-visible reason.

References:

- [Energy Efficiency Guide for Mac Apps](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/)
- [Best Practices](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/BestPractices.html)
- [Minimize Timer Usage](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/Timers.html)
- [Monitor Usage Regularly](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/MonitoringEnergyUsage.html)
- [Reducing your app's battery use](https://developer.apple.com/documentation/xcode/reducing-your-app-s-battery-use)

Apple does not publish universal CPU-ms/minute or wakeups/minute limits. The
numeric limits below are Eirlo regression budgets that operationalize Apple's
zero-idle objective on the reference Mac. Keep model-specific baselines when
testing other hardware.

## Measurement design

`Scripts/benchmark-background.sh` samples the target process with
`proc_pid_rusage`. The kernel supplies cumulative Mach absolute-time CPU
counters, which the snapshot helper converts with `mach_timebase_info`; this
avoids both unit errors and the low-resolution moving-average behavior of
`ps %CPU`.

Primary metrics:

| Metric | Calculation | Why it matters |
| --- | --- | --- |
| CPU ms/min | delta(user + system CPU ns) normalized to 60 s | Direct background computation cost |
| Package-idle wakeups/min | delta(package-idle wakeups) normalized to 60 s | Work that pulls the Apple silicon package from idle |
| Interrupt wakeups/min | delta(interrupt wakeups) normalized to 60 s | Diagnostic context; reported but not initially gated |
| Disk bytes | delta(read/write counters) | Detects recurring persistence, logs, or cache churn |
| Resident set (RSS) | resident pages mapped by the process | Cross-checks process UIs; includes clean/shared pages and is not additive across processes |
| Physical footprint | current process physical footprint | Captures the always-resident memory cost |
| Energy estimate | delta(kernel energy nJ), when supported | Informational within one Mac; not portable across models |

One-second snapshots are also aggregated into minute buckets. The overall rate
detects sustained cost; p95 catches periodic bursts hidden by an average.

Pass `--related-pid <helper-pid>` during custom-control runs to include the
privileged fan helper. Because the helper runs as root, the harness records its
cumulative `ps` CPU time and RSS separately; the app still uses the more precise
kernel rusage and footprint ledgers. RSS and footprint are deliberately labeled
as different metrics and must not be compared as if they were the same counter.

## Scenarios and budgets

The machine-readable source of truth is
`Scripts/background-benchmark-policy.json`.

### System control, UI hidden

Preparation: choose System control, close the menu and dashboard, then leave
Eirlo untouched.

| Gate | Budget |
| --- | ---: |
| CPU | <= 30 ms/min overall; <= 60 ms/min p95 |
| Package-idle wakeups | <= 1/min overall; <= 2/min p95 |
| Disk reads and writes | 0 bytes after warm-up |
| Maximum physical footprint | <= 50 MiB |
| Eirlo power assertions | 0 at both endpoints |

Architectural invariant: no monitoring timer and no SMC snapshots or fan
writes. `EnergyPolicyTests.testHiddenSystemModeStopsPolling` guards this at the
controller boundary; the process benchmark guards the real app's observable
cost.

### Custom control, UI hidden

Preparation: select Fixed or Smart control, close the menu and dashboard, and
leave the chosen control mode active.

| Gate | Budget |
| --- | ---: |
| CPU | <= 150 ms/min overall; <= 250 ms/min p95 |
| Package-idle wakeups | <= 25/min overall; <= 40/min p95 |
| Disk reads and writes | 0 bytes after warm-up |
| Maximum physical footprint | <= 30 MiB |
| Eirlo power assertions | 0 at both endpoints |

The approximately three-second wake is intentional safety work for both fixed
targets and temperature-driven curves. Hidden reads are scoped to the active
curve source; Fixed mode reads CPU/GPU safety sensors. A complete inventory is
read immediately when macOS reports a Fair thermal state and whenever UI becomes
visible; there is no periodic hidden full-inventory read. Serious or Critical
thermal state restores Apple System control. Sensor reads, control decisions,
and any required helper heartbeat should be completed in the same wake. Hidden
custom control must not publish snapshots to SwiftUI or grow chart histories.

The physical-hardware scope regression test currently measures 46.9 ms per
full-inventory read versus 4.3 ms per CPU/GPU-only hidden read (10.9x faster).

### Return to idle after UI close

Preparation: open the complete dashboard, visit the chart-heavy sections,
close the dashboard, confirm System control, and start the benchmark.

| Gate | Budget |
| --- | ---: |
| CPU | <= 45 ms/min overall; <= 90 ms/min p95 |
| Package-idle wakeups | <= 2/min overall; <= 4/min p95 |
| Disk reads and writes | 0 bytes |
| Maximum physical footprint | <= 50 MiB |

This scenario uses a five-second settling period and verifies that retained
SwiftUI or Canvas allocations do not leave active work behind.

## Official protocol

An official result must satisfy all of these conditions:

1. Build and run the Release configuration on the physical reference Mac.
2. Disconnect external power and keep the screen brightness and ambient load
   stable.
3. Prepare exactly one scenario and close all Eirlo UI unless the scenario
   says otherwise.
4. Allow the policy warm-up period.
5. Measure for the full policy duration.
6. Repeat each scenario three times. All three runs must pass; report the
   median of the three overall rates and the worst p95 bucket.
7. Keep artifacts with the app version, commit or source snapshot, Mac model,
   macOS build, and scenario name.

Build example:

```sh
xcodebuild -project Eirlo.xcodeproj -scheme Eirlo \
  -configuration Release -derivedDataPath .derived-energy build
open .derived-energy/Build/Products/Release/Eirlo.app
```

After preparing the state, resolve the exact PID and run:

```sh
./Scripts/benchmark-background.sh \
  --pid <pid> \
  --scenario system-hidden
```

For Fixed or Smart control, include the helper as a second process:

```sh
./Scripts/benchmark-background.sh \
  --pid <pid> \
  --related-pid <helper-pid> \
  --scenario custom-hidden
```

Defaults are 120 seconds of warm-up, 900 seconds of measurement, and one-second
snapshots. A short harness check is deliberately marked informational:

```sh
./Scripts/benchmark-background.sh \
  --pid <pid> \
  --scenario system-hidden \
  --warmup 0 \
  --duration 10 \
  --allow-non-release
```

## Result validity

The summary has two independent dimensions:

- `result.status`: whether the measured counters passed the scenario budgets.
- `validity.classification`: `official` only when Release, duration, warm-up,
  and battery-power requirements are satisfied; otherwise `informational`.

An informational pass is useful for testing the harness but is not release
evidence. A policy failure makes the script exit nonzero, which allows the
benchmark to be used as a local release gate.

## Artifacts

Each run creates a new directory under `.performance-results/` containing:

- `samples.csv`: raw cumulative kernel counters.
- `related-process-samples.csv`: optional helper CPU-time and RSS samples.
- `minute-buckets.csv`: normalized per-minute CPU and wakeup rates.
- `summary.json`: machine-readable metrics, checks, and validity.
- `summary.md`: human-readable result.
- `power-assertions-before.txt` and `power-assertions-after.txt`.
- Endpoint network snapshots from `nettop`.
- `footprint`, `vmmap`, `memory_pressure`, `top`, and a post-measurement stack
  sample for diagnosis.

Expensive diagnostic commands run after the measured window so they cannot
inflate the primary counters.

## Separate diagnostics

The process counters answer how much work occurred, not which timer caused it.
If the wakeup budget fails, run a separate privileged timer diagnosis rather
than perturbing the acceptance run:

```sh
sudo timerfires -g -s -t 60 -p <pid>
```

Use Instruments System Trace or Time Profiler to attribute CPU or wake bursts.
Use the SwiftUI template for visible dashboard regressions, not for the
long-running hidden-state acceptance measurement.

Activity Monitor remains the user-facing cross-check:

- CPU should display 0.0 in hidden System mode.
- Energy Impact should settle to 0.
- Eirlo must not show as Preventing Sleep.
- Check App Nap eligibility, while remembering that Eirlo must proactively
  stop work rather than depending on App Nap throttling.

## Long-duration user-impact check

At release milestones, supplement the process benchmark with three paired
eight-hour battery runs on the same Mac and workload: Eirlo absent versus
Eirlo running in hidden System mode. Compare the paired battery-percentage
drop and Activity Monitor's eight-hour average Energy Impact. The median added
drain should be below one battery percentage point over eight hours. Because
battery percentage is coarse and system workload is noisy, this is a product
sanity check rather than a per-commit gate.

## Review and calibration

The initial custom-control limits are provisional until three valid Release
runs establish a baseline. Tighten limits when stable evidence supports it.
Never loosen a limit solely to make a regression pass; document the product or
safety requirement that justifies additional work.
