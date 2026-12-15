"""Retain only allowlisted crash metadata; never attach raw macOS diagnostic reports."""
import json
import re
from pathlib import Path

reports = []
for app in ("Eirlo", "EirloDashboard", "EirloFanHelper", "EirloWatchdog"):
    for path in (Path.home() / "Library/Logs/DiagnosticReports").glob(app + "-*.ips"):
        try:
            data = json.loads(path.read_text().split("\n", 1)[1])
            exception = data.get("exception", {})
            fields = {k: v for k, v in exception.items() if k in ("type", "signal")
                      and isinstance(v, str) and re.fullmatch("[A-Z_0-9]{1,60}", v)}
            reports.append(dict(process=app, **fields))
        except (OSError, ValueError, IndexError):
            continue
Path(".test-results").mkdir(exist_ok=True)
Path(".test-results/diagnostics.json").write_text(json.dumps(reports, indent=2))
