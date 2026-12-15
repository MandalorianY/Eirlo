"""Cross-check Xcode discovery against Eirlo's one-XCTestCase-per-file convention."""
from pathlib import Path
import re


def declared(folder):
    result = set()
    for path in Path(folder).rglob("*.swift"):
        source = path.read_text()
        methods = re.findall(r'^\s*func (test\w+)\(\)', source, re.M)
        if methods:
            classes = re.findall(r'\bclass (\w+)\s*:\s*XCTestCase\b', source)
            if len(classes) != 1:
                raise ValueError(f"Check XCTest inventory for {path}")
            result.update(f"{classes[0]}/{method}" for method in methods)
    if not result:
        raise ValueError(f"No tests declared in {folder}")
    return result


def expected(suite):
    if suite == "smoke":
        names = set(Path("Scripts/ui-smoke.txt").read_text().splitlines())
        if not names or not names <= declared("EirloUITests"):
            raise ValueError("Invalid UI smoke test selection")
        return names
    names = declared("EirloTests")
    if suite == "full":
        names.update(declared("EirloUITests"))
    return names


def check(names, cases):
    problems = []
    observed = set()
    for case in cases:
        name = case["nodeIdentifier"].removesuffix("()")
        observed.add(name)
        required = "Skipped" if name.startswith("RealHardwareIntegrationTests/") else "Passed"
        if case["result"] != required:
            problems.append(f"{name}: {case['result']}, expected {required}")
    problems.extend(f"Missing test: {name}" for name in sorted(names - observed))
    return problems
