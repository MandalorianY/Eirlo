# Eirlo performance policy

Eirlo optimizes for the state users spend most time in: System control with
the menu and dashboard closed. In that state there is no product requirement
to poll—the Apple SMC already controls the fan—so the target is zero periodic
wakeups from Eirlo rather than merely making a one-second timer cheaper.

## Balanced in the background

On December 15, 2026, we sampled an installed copy of Eirlo 0.1.0 (build 1)
on a Mac16,1 running macOS 27.3. The app had been running for about 2½ hours.
Balanced was selected, the dashboard and menu were closed, and live menu bar
temperatures were off. Unlike idle System mode, Balanced still checks temperatures.

| Menu bar process | Measured over 61.2 seconds |
| --- | ---: |
| Physical memory footprint, average / maximum | 28.25 / 28.25 MiB |
| Average CPU time | 49.27 ms/min (0.082% of one core) |
| Disk reads / writes | 0 / 0 bytes |
| Average resident set (RSS) | 34.59 MiB |

[Download the 61 samples](docs/balanced-background.csv). Time, CPU and disk
counters are relative to the first sample. Divide the mean footprint in bytes
by 1,048,576 to get MiB. For CPU percentage, add the final user and system
CPU times, divide by elapsed time and multiply by 100.

The helper averaged another 0.016% of one core and 7.59 MiB **RSS**. RSS is
not physical footprint; do not add those memory numbers. The watchdog was
not measured. These figures are not a total for all Eirlo processes.

This was a short **informational** check on AC power, not a battery-life test
or a release certification. The installed build was not verified against this
branch. The harness used no extra warm-up. For the full 120-second warm-up
and 900-second battery run, see the [benchmark protocol](BACKGROUND_BENCHMARK.md).

To repeat the short check with Balanced already running in the same state:

```sh
./Scripts/benchmark-background.sh --pid <app-pid> --related-pid <helper-pid> \
  --scenario custom-hidden --duration 60 --warmup 0 --allow-non-release
```

## Historical measured result on MacBookPro21,1

Both process runs used the real Apple SMC and a Debug build on macOS 26. The
same 20 one-second `ps` sampling window was used before and after the change.

| Metric | Before | After | Change |
| --- | ---: | ---: | ---: |
| Hidden/System average CPU | 1.255% | 0.000% | polling eliminated |
| Hidden/System maximum CPU | 2.800% | 0.000% | polling eliminated |
| Physical footprint | 95 MB | 14 MB | -85% |
| Average RSS | 112.20 MiB | 57.38 MiB | -49% |
| Time Profiler, 15.8 s | repeated SMC + SwiftUI work | one 1 ms sample | effectively idle |
| Potential hangs | not measured | 0 | pass |

The machine-wide `memory_pressure` check reported 50% free memory during the
post-change run. Its compressor and swap totals are system-wide lifetime
counters, not memory attributed to Eirlo; the process-specific footprint is
the relevant pressure input.

The read-only physical integration benchmark measured a 12.9 ms first Apple
SMC snapshot, then 4.4 ms average / 5.1 ms maximum for ten cached snapshots.
Sensor discovery and SMC key descriptors are cached; values are always live.

Rendering the complete dashboard reached a 93 MB physical footprint in the
Computer Use check. Three seconds after closing its native window, it measured
39 MB with 0.0% CPU and 0.0 power. macOS/SwiftUI retains some allocator pages,
but the chart backing surfaces and active view graph are released; additional
free pages are returned on warning or critical memory pressure.

## Component benchmarks

XCTest records wall time, CPU time/cycles/instructions, current physical memory,
and peak physical memory for the pure controls. Measurements are intentionally
large loops so signal dominates XCTest overhead.

| Component | Work per iteration | Before | After |
| --- | --- | ---: | ---: |
| Curve interpolation | 100,000 targets | 0.086 s | 0.085 s |
| Thermal-source resolution | 100,000 Smart + Hottest pairs | 0.308 s | 0.171 s |
| Complete fan-control decision | 50,000 decisions | 0.348 s | 0.266 s |

The resolver improvement comes from single-pass scans instead of allocating
multiple filtered arrays. The control decision benefits from the same change.
No forced-inline or specialization attributes were added: the profiler did not
identify dispatch or generic specialization as a bottleneck.

## Runtime design

- System mode with the UI hidden and live menu-bar temperature off stops periodic
  monitoring.
- The visible menu and Overview request the complete sensor inventory. Fan
  Curves requests temperatures for the edited source. Periodic UI publication
  runs every two seconds, with intermediate reads for active custom control.
- Hidden custom control refreshes temperatures every three seconds with live
  menu-bar temperature off. Smart and Fixed use CPU/GPU readings. The Hottest
  source uses the full inventory, as does an immediate refresh on a Fair thermal
  state event.
- A macOS Serious or Critical thermal-state event restores System control and
  persists that safe selection. Launching while already Serious/Critical never
  applies a persisted custom profile.
- SMC I/O runs in an actor rather than blocking the main actor.
- Hardware inventory, sensor availability, connection, and key metadata are
  cached; temperatures and fan RPM are never cached.
- Repeated targets are coalesced. The app can resend an unchanged target after
  five seconds, and the helper's per-fan watchdog expires after twelve seconds.
- Emergency hysteresis is evaluated against each current control read, so a
  hidden scoped read can both engage and safely release maximum-fan protection.
- The dashboard and Settings share a window process that starts on demand and
  exits when the last window closes. The menu bar process keeps the controller
  and hardware connection, and continues any active custom fan control.
- Window views receive display state over a private connection. Closing or
  losing the window process removes its telemetry demand. Warning and critical
  memory-pressure events still trim history and relieve allocator pressure in
  the menu bar process.
- Sensor histories are capped at 36 samples and grow only when UI data is
  published; hidden safety polls do not allocate chart samples.

On the development Apple Silicon Mac, the read-only physical-hardware test
measured a 46.9 ms average full-inventory read and a 4.3 ms average hidden
CPU/GPU safety read (24 matching sensors), a 10.9x reduction in sensor-read
latency. Full polling resumes whenever either app interface is visible or macOS
reports a Fair thermal state.

## Reproduce

The current Apple-aligned protocol, scenario budgets, validity rules, and
artifact definitions are documented in `BACKGROUND_BENCHMARK.md`.

Build and launch a Release configuration, prepare the requested state, close
Eirlo's menu and dashboard, find its PID, then run:

```sh
./Scripts/benchmark-background.sh --pid <pid> --scenario system-hidden
```

The benchmark converts cumulative kernel Mach absolute-time CPU counters to nanoseconds,
package-idle and interrupt wakeups, disk I/O, physical footprint, QoS time, and
the energy counter when supported. It emits raw samples, minute buckets, a
machine-readable policy result, power-assertion snapshots, and post-measurement
diagnostics under `.performance-results/`.

The table above is retained as historical evidence, but its Debug-build
`ps %CPU` values do not satisfy the new official protocol. Use Instruments Time
Profiler and SwiftUI templates for investigations; XCTest performance numbers
remain regression signals rather than substitutes for process-level profiling.
