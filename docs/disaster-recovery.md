# Disaster recovery

Eirlo has two different watchdogs. The fan watchdog inside the helper releases
manual control when app updates stop. An independent process watchdog restarts
a helper that cannot make hardware progress. The process starts before the
first manual write and is also used for startup recovery. It exits after the last fan
is confirmed back under System control and its recovery record is cleared.
It waits on its socket until a message arrives or its recovery deadline expires.
Losing an XPC reply is never proof that the fan returned to System control.

## Failure analysis

| Failure | Detection and response | Limit |
| --- | --- | --- |
| Normal app quit or Sparkle restart | Wait for active requests, request System control, and confirm the recovery journal is empty before approving termination. | If handoff is unconfirmed, Eirlo stays open and reports the existing System-control warning. |
| App killed, crashes, or loses XPC | The last connection disappearing triggers restoration of every tracked fan. | A remaining connection can delay immediate restoration; the per-fan watchdog remains active. |
| App freezes or is `SIGSTOP`ped | No more manual updates arrive; the helper attempts System restoration after 12 seconds from the last acknowledged update. | An acquisition already in progress can finish before its heartbeat deadline starts. |
| Helper killed, crashes, or receives `SIGTERM` | launchd restarts the job after an unsuccessful exit. Startup attempts to restore journaled fans before opening XPC. The helper blocks manual requests while any fan is still due for recovery. | The embedded and local jobs use a 10-second launch throttle. Restart scheduling and SMC recovery add latency. |
| Helper frozen with `SIGSTOP` while the guard is active | After 30 seconds without health messages, the guard kills the helper so launchd can restart it. | The guard is absent while the helper is idle. |
| Helper stuck in SMC, journal I/O, or a deadlock while holding its operation lock | While the guard is active, health probes use a nonblocking attempt to acquire that lock. Completed operations also report progress so consecutive slow requests do not look like a hang. | Reading the startup journal and validating the first manual request precede guard startup. Kernel I/O that cannot be interrupted can prevent even `SIGKILL` from completing. |
| Guard crashes, exits, freezes, or loses its socket | The helper requires guard replies within 5 seconds and exits unsuccessfully if they stop. A restarted helper can attempt System restoration with a 30-second in-process deadline if the guard cannot start. A new manual session requires the independent guard. | The fallback deadline needs the helper process to be scheduled. |
| Helper responds to pings but cannot write fans | Health is based on the hardware operation lock. Responsive SMC errors retain the journal and back off between retries from 1 to 15 seconds. | A hung SMC call can cause repeated supervised restarts until the call succeeds or the system can restore control. |
| XPC command times out, disconnects, or is cancelled | The app invalidates the connection, completes outstanding requests, and does not replay fan writes. The helper's disconnect/watchdog recovery and guard remain independent. | A write might already have happened. The app preserves uncertainty until a System command is acknowledged. |
| Crash between manual-mode entry, target write, and reply | Before SMC is changed, the helper writes and syncs a staging file, renames it over the journal, and flushes the directory and file to storage. The next helper uses that record to restore System mode. | Storage or power failure can still defeat recovery. |
| RPM write rejected | Attempt cleanup to System mode; retain the recovery record if cleanup is not confirmed. | Real firmware can reject cleanup too. |
| System-mode write rejected or not confirmed by readback | Keep the fan tracked and journaled. The watchdog retries, including after a helper restart. | A successful transport write alone does not confirm System mode. |
| Recovery record cannot be saved before manual entry | Reject the request before changing SMC. | Disk faults can still prevent recovering an older session. |
| Recovery record corrupt or unreadable on startup | Fail startup and accept no new fan commands. launchd may retry startup. | This intentionally does not guess which fans were controlled. Existing manual control may remain until the record is repaired and recovery succeeds. |
| Sleep and wake | Stop monitoring and pending intent, wait for in-flight work, and attempt System restoration. On wake, retry an unconfirmed handoff and require fresh temperatures before manual control resumes. Manual leases include time asleep, so an expired lease must be restored before it can be renewed. | The sleep notification is asynchronous, so completing a restore before physical sleep is best effort. |
| Long sleep | Process-watchdog health deadlines pause during sleep. Manual fan leases use a continuous monotonic clock. | Controller lifecycle tests do not replace a supervised physical sleep/wake test. |
| Serious or critical system thermal condition | The controller requests System control immediately. | This depends on a functioning helper and SMC. |
| Missing or stale required sensors | Eirlo holds the last acknowledged target for up to 10 seconds after detecting sensor loss, or requests maximum RPM if fresh emergency data is available. If loss persists, it requests System control and can resume the selected profile when fresh readings return. | Physical load testing is required to validate cooling during handoff. |
| Helper registration/signature/authorization failure | Reject or pause fan commands and report unavailable access. | A watchdog cannot repair revoked authorization or a missing executable. |
| Logout, shutdown, uninstall | App connection loss can trigger helper restoration. The local installer blocks new manual commands and checks the journal before and after unloading the job. The release cask checks that Eirlo has quit and that the journal is clear. | Shutdown can stop launchd recovery itself. Power loss, firmware failure, kernel failure, and permanent SMC failure have no unconditional userspace recovery guarantee. |

The independent guard has its own executable. The helper pins the guard's
code-directory hash at launch, including in the ad hoc preview. The guard
only monitors its own parent through an inherited socket.
It does not accept a target PID over XPC or through its arguments. The production
helper retains its existing client-signature checks, fan-index checks, RPM
clamping, serialized SMC writes, and manual/System readback checks.

## Reproduce process failures safely

```sh
make test-disasters
```

This builds the test-only executables `HelperRecoveryFixture` and
`HelperRecoveryWatchdog`. They run the **production helper service and process
watchdog**, substituting file-backed fake SMC keys through `HelperFanHardware`.
It registers uniquely named temporary launchd jobs in the current user's GUI
domain. It never installs or signals the privileged production helper and never
opens physical SMC through the real hardware adapter.

The runner executes `/bin/kill` against recorded fixture PIDs and checks both
simulated fans' mode keys and the persisted recovery record. Cases cover:

- App `SIGKILL`, `SIGTERM`, and `SIGSTOP`.
- Helper `SIGKILL`, `SIGTERM`, `SIGABRT`, and `SIGSTOP`.
- Guard `SIGKILL` and `SIGSTOP`.
- Blocking fake SMC while the production service holds its operation lock.
- Reconnect attempts during rejected startup recovery, repeat startup hangs, and restoration when the watchdog executable is missing.
- Manual-command rejection during local helper maintenance and successful System handoff.
- Rejected RPM writes, unwritable and corrupt recovery records.
- Suspension after manual-mode entry and after the target write, before reply.
- Multiple XPC connections, short suspension followed by `SIGCONT`, and normal
  idle shutdown without a restart loop or leaked guard, even if it was suspended.
- Guard startup on manual control, retention after a failed restore, and
  shutdown after the last confirmed restore, including a suspended guard.
- The actual production 30-second helper deadline, 5-second guard deadline, and
  a healthy 21-second hardware operation that must finish without a restart.
- Consecutive slow operations that keep the lock busy while still making progress.
- Invalid fan indices, non-finite RPMs, range clamping, and rejected signatures.

Most cases shorten only the independent process deadlines to 3 seconds and
1 second. The app-heartbeat watchdog remains at 12 seconds. Four cases retain
the production process deadlines. Test launchd jobs use a 1-second throttle;
production restart latency may be longer. Durations in the results are complete
scenario durations, not guaranteed recovery bounds.

Each run retains `results.json`, fake hardware, recovery records, launchd job
definitions, and helper output under `.test-results/Disasters-*`. Temporary jobs
are booted out and clients are reaped at the end of each case. To rerun a focused
case after building the fixture:

```sh
python3 Scripts/test-helper-disasters.py 'blocked SMC'
```

`make test-unit` separately covers anonymous XPC timeouts, cancellation, late
replies, reconnection without replay, unconfirmed System restoration, controller
sleep/wake ordering, thermal protection, sensor failures, and pure safety policy.

Physical fan response, full-machine sleep/wake, root-domain service registration,
signed distribution, and firmware/driver failure remain supervised release
checks. The code must be rebuilt and the installed helper replaced before these
protections apply to an already-installed Eirlo copy.
