#!/usr/bin/env python3
"""Signal the real helper service using file-backed SMC, in an isolated user launchd job."""
import json
import os
from pathlib import Path
import plistlib
import select
import shutil
import struct
import subprocess
import sys
import time
import traceback
import uuid

if not __debug__:
    sys.exit("Recovery checks require assertions. Disable Python optimization before running.")

ROOT = Path(__file__).resolve().parent.parent
BUILT_FIXTURE = ROOT / ".derived/Build/Products/Debug/HelperRecoveryFixture"
BUILT_WATCHDOG = BUILT_FIXTURE.with_name("HelperRecoveryWatchdog")
OUTPUT = ROOT / ".test-results" / time.strftime("Disasters-%Y%m%d-%H%M%S")
BINARY = OUTPUT / "EirloFanHelper"
WATCHDOG = OUTPUT / "EirloWatchdog"
DOMAIN = f"gui/{os.getuid()}"


def run(*args, check=True):
    return subprocess.run(args, check=check, text=True, capture_output=True)


def wait_for(predicate, description, timeout=10):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.05)
    raise AssertionError(f"Timed out: {description}")


def read_plist(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def code_hash(binary):
    signature = run("/usr/bin/codesign", "-d", "--verbose=4", str(binary)).stderr
    return next(line.removeprefix("CDHash=") for line in signature.splitlines() if line.startswith("CDHash="))


class Disaster:
    def __init__(self, name, production=False, reject_client=False, has_ftst=False):
        self.directory = OUTPUT / name
        self.directory.mkdir(parents=True)
        self.label = f"io.pelagia.eirlo.recovery-test.{uuid.uuid4().hex}"
        self.job = f"{DOMAIN}/{self.label}"
        self.clients = []
        self.signalled = []
        keys = {"FNum": [2]}
        if has_ftst:
            keys["Ftst"] = [0]
        for index in range(2):
            keys[f"F{index}md"] = [0]
            for suffix, value in [("Mn", 1200), ("Mx", 6500), ("Ac", 2800), ("Tg", 2800)]:
                keys[f"F{index}{suffix}"] = list(struct.pack("f", value))
        (self.directory / "hardware.plist").write_bytes(plistlib.dumps(keys))
        cdhash = "0" * 40 if reject_client else code_hash(BINARY)
        plist = {
            "Label": self.label,
            "ProgramArguments": [str(BINARY), "serve", self.label, str(self.directory), f'cdhash H"{cdhash}"',
                                 "production" if production else "fast", code_hash(BUILT_WATCHDOG)],
            "MachServices": {self.label: True},
            "KeepAlive": {"SuccessfulExit": False},
            "ThrottleInterval": 1,
            "StandardErrorPath": str(self.directory / "helper.log"),
            "StandardOutPath": str(self.directory / "helper.log"),
        }
        self.plist_path = self.directory / "launchd.plist"
        self.plist_path.write_bytes(plistlib.dumps(plist))

    def __enter__(self):
        run("/bin/launchctl", "bootstrap", DOMAIN, str(self.plist_path))
        return self

    def __exit__(self, *_):
        for pid, signal in self.signalled:
            if signal == "STOP":
                # Only resume a fixture that still has the recorded PID.
                command = run("/bin/ps", "-p", str(pid), "-o", "command=", check=False).stdout
                if command.startswith((f"{BINARY} ", f"{WATCHDOG} ")):
                    run("/bin/kill", "-CONT", str(pid), check=False)
        for client in self.clients:
            if client.poll() is None:
                client.kill()
            client.wait(timeout=3)
        run("/bin/launchctl", "bootout", self.job, check=False)

    def client(self):
        client = subprocess.Popen(
            [str(BINARY), "client", self.label], stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1,
        )
        self.clients.append(client)
        assert self.command(client, "ping") == "OK"
        return client

    @staticmethod
    def send(client: subprocess.Popen[str], command: str) -> None:
        assert client.stdin is not None
        client.stdin.write(command + "\n")
        client.stdin.flush()

    @classmethod
    def command(cls, client: subprocess.Popen[str], command: str) -> str:
        cls.send(client, command)
        assert client.stdout is not None
        assert select.select([client.stdout], [], [], 10)[0], "Client failed to reply"
        return client.stdout.readline().strip()

    @property
    def pid(self):
        return int((self.directory / "helper.pid").read_text())

    def guard_pids(self):
        result = run("/usr/bin/pgrep", "-P", str(self.pid), check=False)
        assert result.returncode in (0, 1), result.stderr
        return [int(pid) for pid in result.stdout.split()]

    def guard_pid(self):
        pid, = self.guard_pids()
        return pid

    def signal(self, pid, signal):
        self.signalled.append((pid, signal))
        print(f"  /bin/kill -{signal} {pid}", flush=True)
        run("/bin/kill", f"-{signal}", str(pid))

    def arm(self, name):
        (self.directory / name).touch()

    def disarm(self, name):
        (self.directory / name).unlink(missing_ok=True)

    def manual(self, client, index=0):
        assert self.command(client, f"manual {index} 4200") == "OK"
        assert self.mode(index) == 1
        assert index in self.journal()

    def mode(self, index=0):
        return read_plist(self.directory / "hardware.plist")[f"F{index}md"][0]

    def journal(self):
        path = self.directory / "journal.plist"
        return read_plist(path) if path.exists() else []

    def restored(self):
        return self.mode(0) == self.mode(1) == 0 and self.journal() == []


def app_loss(signal):
    with Disaster(f"app-{signal.lower()}") as test:
        client = test.client()
        test.manual(client, 0)
        test.manual(client, 1)
        test.signal(client.pid, signal)
        wait_for(test.restored, "both fans restored after client loss", timeout=15)


def helper_loss(signal):
    with Disaster(f"helper-{signal.lower()}") as test:
        client = test.client()
        test.manual(client, 0)
        test.manual(client, 1)
        pid = test.pid
        test.signal(pid, signal)
        wait_for(lambda: test.pid != pid and test.restored(), "restart restored both journaled fans")


def guard_loss(signal):
    with Disaster(f"guard-{signal.lower()}") as test:
        client = test.client()
        test.manual(client)
        pid = test.pid
        test.signal(test.guard_pid(), signal)
        wait_for(lambda: test.pid != pid and test.restored(), "lost guard forced safe helper restart")


def blocked_io():
    with Disaster("blocked-smc") as test:
        client = test.client()
        test.manual(client)
        pid = test.pid
        test.arm("hang")
        test.send(client, "manual 0 4500")
        wait_for(lambda: (test.directory / "blocked").exists(), "SMC blocked while holding operation lock")
        test.disarm("hang")
        wait_for(lambda: test.pid != pid and test.restored(), "guard recovered hung SMC call")


def rejected_restore():
    with Disaster("rejected-restore") as test:
        client = test.client()
        test.manual(client)
        test.arm("reject-restore")
        assert test.command(client, "automatic 0").startswith("FAIL")
        assert test.mode() == 1 and test.journal() == [0], "Failed recovery must remain journaled"
        test.disarm("reject-restore")
        wait_for(test.restored, "watchdog retried rejected System restoration", timeout=15)


def journal_write_failure():
    with Disaster("journal-write-failure") as test:
        client = test.client()
        (test.directory / "journal.plist").mkdir()
        assert test.command(client, "manual 0 4200").startswith("FAIL")
        assert test.mode() == 0, "No manual write is allowed without a durable recovery record"


def corrupt_journal():
    with Disaster("corrupt-journal") as test:
        client = test.client()
        test.manual(client)
        test.arm("reject-restore")
        (test.directory / "journal.plist").write_text("broken journal")
        pid = test.pid
        test.signal(pid, "KILL")
        wait_for(lambda: test.pid != pid, "helper attempted startup")
        # Startup must fail closed rather than accept new manual writes.
        wait_for(lambda: "last exit code = 1" in run("/bin/launchctl", "print", test.job).stdout,
                 "corruption caused startup failure")
        assert test.mode() == 1, "A corrupt record cannot prove restoration"
        (test.directory / "journal.plist").write_bytes(plistlib.dumps([0]))
        test.disarm("reject-restore")
        wait_for(test.restored, "repaired recovery record was restored")


def rejected_target():
    with Disaster("rejected-target") as test:
        client = test.client()
        test.arm("reject-target")
        assert test.command(client, "manual 0 4200").startswith("FAIL")
        assert test.restored(), "Failed RPM write must release manual control"


def normal_idle(guard_stopped=False):
    name = "idle-with-suspended-guard" if guard_stopped else "normal-idle"
    with Disaster(name, production=guard_stopped) as test:
        client = test.client()
        test.manual(client)
        pid, guard_pid = test.pid, test.guard_pid()
        if guard_stopped:
            test.signal(guard_pid, "STOP")
        else:
            assert test.command(client, "automatic 0") == "OK"
        assert client.stdin is not None
        client.stdin.close()
        client.wait(timeout=3)
        wait_for(test.restored, "idle shutdown restored System control")
        wait_for(lambda: not run("/bin/ps", "-p", str(pid), "-o", "pid=", check=False).stdout.strip(),
                 "idle helper exited normally")
        time.sleep(1.2)
        assert test.pid == pid, "Normal idle exit must not cause a crash restart loop"
        assert not run("/bin/ps", "-p", str(guard_pid), "-o", "pid=", check=False).stdout.strip(), "Guard leaked"


def guard_lifecycle():
    with Disaster("guard-lifecycle") as test:
        client = test.client()
        pid = test.pid
        assert test.guard_pids() == []
        test.manual(client, 0)
        guard_pid = test.guard_pid()
        assert run("/bin/ps", "-p", str(pid), "-o", "ucomm=").stdout.strip() == BINARY.name
        assert run("/bin/ps", "-p", str(guard_pid), "-o", "ucomm=").stdout.strip() == WATCHDOG.name
        test.manual(client, 1)
        assert test.command(client, "automatic 0") == "OK"
        assert test.guard_pid() == guard_pid

        test.arm("reject-restore")
        assert test.command(client, "automatic 1").startswith("FAIL")
        assert test.guard_pid() == guard_pid
        test.disarm("reject-restore")
        assert test.command(client, "automatic 1") == "OK"
        wait_for(lambda: not test.guard_pids(), "last confirmed restore stopped the guard")
        assert test.pid == pid and test.restored()

        test.manual(client)
        test.signal(test.guard_pid(), "STOP")
        assert test.command(client, "automatic 0") == "OK"
        wait_for(lambda: not test.guard_pids(), "disarm reaped the suspended guard")
        assert test.pid == pid and test.restored()


def transient_stop():
    with Disaster("transient-stop") as test:
        client = test.client()
        test.manual(client)
        pid = test.pid
        test.signal(pid, "STOP")
        time.sleep(0.5)
        test.signal(pid, "CONT")
        assert test.command(client, "manual 0 4500") == "OK"
        assert test.pid == pid and test.mode() == 1


def multiple_connections():
    with Disaster("multiple-connections") as test:
        first, second = test.client(), test.client()
        test.manual(first)
        test.signal(first.pid, "KILL")
        time.sleep(0.3)
        assert test.mode() == 1, "A separate probe disconnect must not release another client's control"
        test.signal(second.pid, "KILL")
        wait_for(test.restored, "last client disconnect restored System control")


def ftst_handback():
    with Disaster("ftst-handback", has_ftst=True) as test:
        client = test.client()
        test.manual(client, 0)
        test.manual(client, 1)
        hardware = test.directory / "hardware.plist"

        assert test.command(client, "automatic 0") == "OK"
        assert test.mode(0) == 0 and test.mode(1) == 1
        assert read_plist(hardware)["Ftst"] == [1]

        assert test.command(client, "automatic 1") == "OK"
        assert test.restored()
        keys = read_plist(hardware)
        assert keys["Ftst"] == [0]
        assert struct.unpack("f", bytes(keys["F1Tg"]))[0] == 4200

        test.manual(client, 1)
        test.signal(client.pid, "KILL")
        wait_for(test.restored, "disconnect handed the last fan back to System")
        keys = read_plist(hardware)
        assert keys["Ftst"] == [0]
        assert struct.unpack("f", bytes(keys["F1Tg"]))[0] == 4200


def startup_rejected_restore():
    with Disaster("startup-rejected-restore") as test:
        client = test.client()
        test.manual(client)
        test.arm("reject-restore")
        pid = test.pid
        test.signal(pid, "KILL")
        wait_for(lambda: test.pid != pid, "helper restarted")
        restarted_pid = test.pid
        time.sleep(2.3)
        assert test.mode() == 1 and test.journal() == [0]
        test.guard_pid()
        reconnected = test.client()
        assert test.command(reconnected, "manual 0 2500").startswith("FAIL")
        assert test.pid == restarted_pid and test.mode() == 1 and test.journal() == [0]
        test.disarm("reject-restore")
        wait_for(test.restored, "startup recovery retained and retried a failed restore")
        test.manual(reconnected)


def startup_missing_watchdog():
    with Disaster("startup-missing-watchdog") as test:
        client = test.client()
        test.manual(client)
        pid = test.pid
        backup = WATCHDOG.with_suffix(".missing")
        WATCHDOG.rename(backup)
        try:
            test.signal(pid, "KILL")
            wait_for(lambda: test.pid != pid and test.restored(), "startup restored without watchdog executable")
            assert test.command(test.client(), "manual 0 2500").startswith("FAIL")
            assert test.restored()
        finally:
            backup.replace(WATCHDOG)


def persistent_startup_hang():
    with Disaster("persistent-startup-hang") as test:
        client = test.client()
        test.manual(client)
        test.arm("hang")
        test.send(client, "manual 0 4500")
        for _ in range(2):
            pid = test.pid
            wait_for(lambda: test.pid != pid, "hung helper restarted")
            assert test.mode() == 1 and test.journal() == [0]
        test.disarm("hang")
        wait_for(test.restored, "recovery succeeded after a persistent hang cleared", timeout=15)


def maintenance_allows_handoff():
    with Disaster("maintenance-handoff") as test:
        client = test.client()
        test.manual(client)
        test.arm("maintenance")
        assert test.command(client, "manual 0 2500").startswith("FAIL")
        assert test.command(client, "automatic 0") == "OK"
        assert test.restored()
        assert test.command(client, "manual 0 2500").startswith("FAIL")
        test.disarm("maintenance")
        test.manual(client)


def mid_write_stop(flag):
    with Disaster(flag) as test:
        client = test.client()
        pid = test.pid
        test.arm(flag)
        test.send(client, "manual 0 4200")
        wait_for(lambda: test.mode() == 1 and test.journal() == [0], "manual write journaled before reply")
        wait_for(lambda: test.pid != pid and test.restored(), "recovered an interrupted write without a reply")


def production_stop(guard=False):
    with Disaster("production-guard-stop" if guard else "production-helper-stop", production=True) as test:
        client = test.client()
        test.manual(client)
        pid = test.pid
        start = time.monotonic()
        test.signal(test.guard_pid() if guard else pid, "STOP")
        wait_for(lambda: test.pid != pid and test.restored(), "recovery at production watchdog timing", timeout=40)
        assert time.monotonic() - start >= (4 if guard else 29), "Production timing was bypassed"


def healthy_slow_io():
    with Disaster("healthy-slow-io", production=True) as test:
        client = test.client()
        pid = test.pid
        test.arm("delay")
        test.send(client, "manual 0 4200")
        wait_for(lambda: (test.directory / "blocked").exists(), "simulated slow hardware call")
        wait_for(lambda: test.mode() == 1 and test.journal() == [0], "slow operation completed", timeout=25)
        assert test.pid == pid, "A bounded slow operation must not be killed as a hang"


def invalid_commands():
    with Disaster("invalid-commands") as test:
        client = test.client()
        for command in ("manual -1 4200", "manual 2 4200", "manual 0 nan", "manual 0 inf"):
            assert test.command(client, command).startswith("FAIL"), command
            assert test.restored(), "Invalid input changed fan control"
        for requested, expected in ((900, 1200), (9000, 6500)):
            assert test.command(client, f"manual 0 {requested}") == "OK"
            keys = read_plist(test.directory / "hardware.plist")
            actual = struct.unpack("f", bytes(keys["F0Tg"]))[0]
            assert actual == expected, "Out-of-range target was not clamped"


def rejected_identity():
    with Disaster("rejected-client-identity", reject_client=True) as test:
        client = subprocess.Popen(
            [str(BINARY), "client", test.label], stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1,
        )
        test.clients.append(client)
        response = test.command(client, "manual 0 4200")
        if response == "":
            assert client.wait(timeout=3) != 0, "An unauthorized client exited successfully"
            assert client.stderr is not None
            (test.directory / "rejection.txt").write_text(client.stderr.read())
        else:
            assert response.startswith("FAIL"), f"Untrusted client response: {response}"
        assert test.restored(), "An untrusted client changed fan control"


def rejected_watchdog_signature():
    original_watchdog = WATCHDOG.with_suffix(".original")
    WATCHDOG.rename(original_watchdog)
    try:
        shutil.copy2(original_watchdog, WATCHDOG)
        run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier",
            "io.pelagia.eirlo.recovery-test.wrong-watchdog", str(WATCHDOG))
        assert code_hash(WATCHDOG) != code_hash(BUILT_WATCHDOG), "Test watchdog still has the trusted hash"
        with Disaster("rejected-watchdog-signature") as test:
            client = test.client()
            before = read_plist(test.directory / "hardware.plist")
            response = test.command(client, "manual 0 4200")
            assert test.restored(), f"Untrusted watchdog allowed manual control: {response!r}"
            assert read_plist(test.directory / "hardware.plist") == before, "Unexpected hardware changes"
            assert response.startswith("FAIL "), f"Expected explicit watchdog rejection, got {response!r}"
            assert test.command(client, "ping") == "OK", "Helper disconnected instead of rejecting watchdog"
    finally:
        original_watchdog.replace(WATCHDOG)


def consecutive_slow_operations():
    with Disaster("consecutive-slow-operations") as test:
        first, second = test.client(), test.client()
        pid = test.pid
        test.arm("delay-F0")
        test.arm("delay-F1")
        test.send(first, "manual 0 4200")
        test.send(second, "manual 1 4200")
        wait_for(lambda: test.mode(0) == test.mode(1) == 1, "both bounded slow operations completed")
        assert test.pid == pid, "Completed operations must renew health even when the lock stays busy"


def main():
    OUTPUT.mkdir(parents=True)
    shutil.copy2(BUILT_FIXTURE, BINARY)
    shutil.copy2(BUILT_WATCHDOG, WATCHDOG)
    results = []
    cases = [(f"app {sig}", lambda sig=sig: app_loss(sig)) for sig in ("KILL", "TERM", "STOP")]
    cases += [(f"helper {sig}", lambda sig=sig: helper_loss(sig)) for sig in ("KILL", "TERM", "ABRT", "STOP")]
    cases += [(f"guard {sig}", lambda sig=sig: guard_loss(sig)) for sig in ("KILL", "STOP")]
    cases += [(name, case) for name, case in [
        ("blocked SMC", blocked_io), ("rejected System restoration", rejected_restore),
        ("recovery record write failure", journal_write_failure), ("corrupt recovery record", corrupt_journal),
        ("rejected RPM target", rejected_target), ("normal idle shutdown", normal_idle),
        ("guard lifecycle", guard_lifecycle),
        ("idle exit with suspended guard", lambda: normal_idle(guard_stopped=True)),
        ("brief helper suspension", transient_stop), ("multiple connections", multiple_connections),
        ("Ftst handback", ftst_handback),
        ("startup restore rejection", startup_rejected_restore),
        ("startup without watchdog executable", startup_missing_watchdog),
        ("persistent startup hang", persistent_startup_hang),
        ("maintenance allows handoff", maintenance_allows_handoff),
        ("stopped after manual mode write", lambda: mid_write_stop("pause-after-manual")),
        ("stopped after RPM target write", lambda: mid_write_stop("pause-after-target")),
        ("production helper hang deadline", production_stop),
        ("production guard loss deadline", lambda: production_stop(guard=True)),
        ("healthy slow hardware call", healthy_slow_io),
        ("invalid fan commands and RPM limits", invalid_commands),
        ("rejected client signature", rejected_identity),
        ("rejected watchdog signature", rejected_watchdog_signature),
        ("consecutive slow operations", consecutive_slow_operations),
    ]]
    if len(sys.argv) > 1:
        cases = [(name, case) for name, case in cases if any(part in name for part in sys.argv[1:])]
        if not cases:
            raise SystemExit("No disaster cases match the supplied filters")
    for name, case in cases:
        start = time.monotonic()
        print(name, flush=True)
        try:
            case()
            result = {"case": name, "passed": True}
        except Exception as error:
            result = {"case": name, "passed": False, "error": str(error), "traceback": traceback.format_exc()}
        result["seconds"] = round(time.monotonic() - start, 2)
        results.append(result)
        print(json.dumps(result), flush=True)
        (OUTPUT / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    print(f"Results: {OUTPUT}")
    return int(any(not result["passed"] for result in results))


if __name__ == "__main__":
    sys.exit(main())
