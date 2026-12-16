"""Select full-language CodeQL databases from a tested Git diff."""
import json
from pathlib import PurePosixPath
import re
import subprocess
import sys


SCANS = {
    "swift": {"mode": "manual"},
    "c-cpp": {},
    "python": {},
    "ruby": {},
    "actions": {},
    # The JS extractor skips hidden directories unless explicitly included.
    "javascript-typescript": {"config": "paths:\n  - .agents/skills/impeccable/scripts\n  - '**'"},
}
SUFFIXES = {
    "swift": {".swift", ".xcconfig", ".plist", ".entitlements", ".modulemap", ".xcscheme",
              ".pbxproj", ".xcworkspacedata", ".xcstrings", ".h", ".m", ".mm"},
    "c-cpp": {".c", ".h", ".cc", ".cpp", ".cxx", ".hpp", ".hh", ".hxx", ".m", ".mm", ".inc"},
    "python": {".py", ".pyw", ".pyi"},
    "ruby": {".rb", ".rake", ".gemspec", ".erb"},
    "javascript-typescript": {".js", ".jsx", ".mjs", ".cjs", ".ts", ".tsx", ".mts", ".cts", ".vue"},
}


def matrix(paths):
    selected = set(SCANS) if paths is None else set()
    for path in paths or ():
        file = PurePosixPath(path)
        selected.update(lang for lang, suffixes in SUFFIXES.items() if file.suffix.lower() in suffixes)
        if file.name in {"Makefile", "project.yml", "Package.resolved"} or path == "Scripts/install-ci-tools.sh":
            selected.add("swift")
        if file.name in {"Gemfile", "Rakefile"}:
            selected.add("ruby")
        if path.startswith(".github/workflows/") or file.name in {"action.yml", "action.yaml"}:
            selected.add("actions")
    return [dict(language=lang, **options) for lang, options in SCANS.items() if lang in selected]


def changed_paths(base):
    # Missing history, new branches, manual dispatch and schedules get all languages.
    if not re.fullmatch(r"[a-f0-9]{40}", base) or base == "0" * 40:
        return None
    diff = subprocess.run(["git", "diff", "--name-only", "--no-renames", "-z", base, "HEAD", "--"],
                          stdout=subprocess.PIPE)
    if diff.returncode:
        return None
    return diff.stdout.decode("utf-8", "surrogateescape").split("\0")[:-1]


if __name__ == "__main__":
    print(json.dumps(matrix(changed_paths(sys.argv[1] if len(sys.argv) > 1 else ""))))
