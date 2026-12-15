"""Check one simulated XCTest run and report failures and slow cases."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
from xc_inventory import check, expected


def walk(node):
    if node.get("nodeType") == "Test Case":
        yield node
    for child in node.get("children", []):
        yield from walk(child)


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("suite", choices=["unit", "full", "smoke"])
parser.add_argument("bundle", type=Path, nargs="?")
args = parser.parse_args()
bundle = args.bundle
if not bundle:
    pattern = {"unit": "Unit-*", "full": "Eirlo-*", "smoke": "Smoke"}[args.suite]
    matches = list(Path(".test-results").glob(pattern + ".xcresult"))
    if len(matches) != 1:
        sys.exit(f"Expected one fresh {args.suite} result, found {len(matches)}. Pass an explicit bundle.")
    bundle = matches[0]


def get(kind):
    return json.loads(subprocess.check_output(
        ["xcrun", "xcresulttool", "get", "test-results", kind, "--path", bundle]))


summary = get("summary")
print(f"### {bundle.stem}: {summary['passedTests']} passed, {summary['failedTests']} failed, "
      f"{summary['skippedTests']} skipped")
cases = [case for root in get("tests")["testNodes"] for case in walk(root)]
problems = check(expected(args.suite), cases)
for problem in problems:
    print(f"- {problem}")
for case in sorted(cases, key=lambda x: x.get("durationInSeconds", 0), reverse=True)[:3]:
    print(f"- Slow test: {case['name']} ({case.get('duration', '?')})")
if problems or summary['failedTests'] or not summary['passedTests']:
    sys.exit("Unexpected XCTest result")
