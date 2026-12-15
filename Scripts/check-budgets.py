"""Conservative simulated Debug budgets, not a physical fan or energy benchmark."""
import json
import statistics
import subprocess
from pathlib import Path

bundle = max(Path(".test-results").glob("Unit-*.xcresult"), key=lambda p: p.stat().st_mtime)
metrics = json.loads(subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "metrics", "--path", bundle]))
seconds = {"testControlDecisionPerformance": 3, "testCurveEvaluationPerformance": 0.6,
           "testThermalSourceResolutionPerformance": 1.5}
for test, limit in seconds.items():
    record = next(row for row in metrics if test in row["testIdentifier"])
    for kind, unit, cap in [("CPU.time", "s", limit), ("Clock.time.monotonic", "s", limit * 2),
                            ("Memory.physical_peak", "kB", 200000)]:
        metric = next(m for m in record["testRuns"][0]["metrics"] if m["identifier"].endswith(kind))
        median = statistics.median(metric["measurements"])
        print(f"{test}: {kind} {median:.3f} {unit} (budget {cap})")
        if metric["unitOfMeasurement"] != unit or not 0 <= median <= cap:
            raise SystemExit("Check metric units or investigate performance regression")
base = Path(".derived-package")
for name, cap in [("Eirlo-local-arm64.dmg", 12), ("Build/Products/Release/Eirlo.app", 30)]:
    path = base / name
    size = path.stat().st_size if path.is_file() else sum(f.stat().st_size for f in path.rglob("*")
                                                         if f.is_file() and not f.is_symlink())
    print(f"{name}: {size} bytes, budget {cap} MiB")
    if not 0 < size <= cap * 1024**2:
        raise SystemExit("Missing or oversized distribution")
