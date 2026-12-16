import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from xc_inventory import check, expected


class CheckTests(unittest.TestCase):
    def test_inventory(self):
        self.assertTrue(expected("unit") < expected("full"))
        self.assertTrue(expected("smoke") < expected("full"))

    def test_only_hardware_may_skip(self):
        name = "RealHardwareIntegrationTests/testProbe"
        case = {"nodeIdentifier": name + "()", "result": "Skipped"}
        self.assertFalse(check({name}, [case]))
        self.assertTrue(check({name}, [dict(case, result="Passed")]))
        self.assertTrue(check(set(), [dict(case, nodeIdentifier="ControlTests/testSafety()")]))

    def test_partial_run(self):
        cases = [{"nodeIdentifier": "A/testOne()", "result": "Passed"}]
        self.assertTrue(check({"A/testOne", "A/testTwo"}, cases))

    def test_recovery_client_replies(self):
        disaster = runpy.run_path("Scripts/test-helper-disasters.py")["Disaster"]
        fixture = "print(input(), input(), flush=True)"
        with subprocess.Popen([sys.executable, "-c", fixture], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, text=True) as client:
            disaster.send(client, "first")
            self.assertEqual(disaster.command(client, "second"), "first second")

    def test_recovery_refuses_disabled_assertions(self):
        # Load the module without running main or starting any fixture.
        result = subprocess.run(
            [sys.executable, "-O", "-c", "import runpy; runpy.run_path('Scripts/test-helper-disasters.py')"],
            capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("require assertions", result.stderr)

    def test_missing_bundle(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = subprocess.run([sys.executable, Path("Scripts/report-tests.py").resolve(), "unit"],
                                    cwd=tmp, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("found 0", result.stderr)
