"""Run only installer functions against temporary files and a fake launchd."""
import subprocess
import tempfile
import unittest
from pathlib import Path


class HelperUpgradeTests(unittest.TestCase):
    def run_upgrade(self, scenario):
        script = Path("Scripts/install-local-helper.sh").read_text()
        functions = script[script.index("verify_community_app()"):script.index("[[ ! -e $conflicting_plist")]
        functions = functions.replace("/usr/libexec/PlistBuddy", "fake_plist")
        with tempfile.TemporaryDirectory() as directory:
            result = subprocess.run(["/bin/bash", "-eu", "-c", functions + r'''
scenario=$1
lock=$PWD/stage
helper_directory=$PWD/helper
helper=$helper_directory/EirloFanHelper
installed_app=$PWD/installed
plist=$PWD/daemon.plist
service=test
mkdir -p "$lock" "$helper_directory" "$installed_app" source
echo old > "$helper"
echo old > "$helper_directory/EirloWatchdog"
echo unchanged > "$installed_app/app"
echo original > "$plist"
fail() { echo "$*"; exit 1; }
verify_local_job() { :; }
verify_local_operator() { [[ $scenario != operator ]]; }
fake_plist() { echo --community-client; }
EIRLO_UPDATE_FROM=2
EIRLO_UPDATE_TO=3
case $scenario in
    downgrade) EIRLO_UPDATE_TO=1 ;;
    same) EIRLO_UPDATE_TO=2 ;;
esac
codesign() {
    [[ $scenario != unsigned ]] || return 1
    if [[ ${!#} == "$helper" ]]; then
        [[ $scenario != stale && $* == *'info[CFBundleVersion] = "2"'* ]]
    elif [[ ${!#} == "$lock/bin/EirloFanHelper" ]]; then
        [[ $scenario != mismatch && $* == *'info[CFBundleVersion] = "3"'* &&
            $* == *'info[EirloHelperProtocol]'* && $* == *'info[EirloWatchdogCDHash]'* ]]
    fi
}
plutil() {
    case $2 in
        EirloCommunityBuild) echo true ;;
        EirloHelperProtocol) if [[ $scenario == incompatible ]]; then echo 2; else echo 1; fi ;;
    esac
}
stage_helper() {
    mkdir "$lock/bin"
    echo new > "$lock/bin/EirloFanHelper"
    echo new > "$lock/bin/EirloWatchdog"
}
code_hash() {
    if [[ $scenario == changed && $1 == "$installed_app" ]]; then printf '%040d' 2
    else printf '%040d' 1; fi
}
probe_updated_helper() { touch probed; [[ $scenario != failed_ping ]]; }
stop_idle_job() { [[ $scenario != busy ]] || fail busy; touch stopped; }
launchctl() {
    [[ $1 == bootstrap ]] || return 1
    cat "$helper" >> attempts
    [[ $scenario != rollback || $(cat "$helper") == old ]]
}
upgrade_community_helper "$PWD/source"
''', "test", scenario], cwd=directory, text=True, capture_output=True, check=False)
            root = Path(directory)
            success = scenario == "upgrade"
            self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
            for binary in ("EirloFanHelper", "EirloWatchdog"):
                self.assertEqual((root / "helper" / binary).read_text(), "new\n" if success else "old\n")
            self.assertEqual((root / "installed/app").read_text(), "unchanged\n")
            self.assertEqual((root / "daemon.plist").read_text(), "original\n")
            self.assertEqual((root / "stopped").exists(), success or scenario in ("rollback", "failed_ping"))
            self.assertEqual((root / "probed").exists(), success or scenario == "failed_ping")
            if scenario in ("rollback", "failed_ping"):
                self.assertEqual((root / "attempts").read_text(), "new\nold\n")

    def test_bundled_update(self):
        for scenario in ("upgrade", "stale", "changed", "failed_ping", "downgrade", "same", "operator", "unsigned",
                         "incompatible", "mismatch", "busy", "rollback"):
            with self.subTest(scenario=scenario):
                self.run_upgrade(scenario)
