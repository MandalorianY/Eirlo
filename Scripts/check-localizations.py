"""Check the shared string catalog, and optionally Swift's extracted strings after a build."""

import json
import re
import sys
from pathlib import Path

catalog = Path("Eirlo/Resources/Localizable.xcstrings")
entries = json.loads(catalog.read_text(encoding="utf-8"))["strings"]
errors = []


def arguments(value):
    """Match Swift's object and integer placeholders, allowing positional reordering."""
    tokens = re.findall(r"%(?:(\d+)\$)?(@|lld|llu|ld|lu|d|u|f|%)", value)
    return sorted((int(position or index), kind) for index, (position, kind)
                  in enumerate(tokens, 1) if kind != "%")


if not entries:
    errors.append("Empty catalog")
for key, entry in entries.items():
    for locale in ("en", "fr", "zh-Hans"):
        unit = entry.get("localizations", {}).get(locale, {}).get("stringUnit", {})
        value = unit.get("value", "")
        if unit.get("state") != "translated" or not value.strip():
            errors.append(f"{locale}: missing translation for {key!r}")
        elif arguments(key) != arguments(value):
            errors.append(f"{locale}: format arguments differ for {key!r}")

# Catch literal UI text that Swift's string extraction intentionally ignores.
for path in Path("Eirlo/Boundaries/UI").rglob("*.swift"):
    for number, line in enumerate(path.read_text().splitlines(), 1):
        for literal in re.findall(r'(?:Text\(verbatim:\s*|\.(?:stringValue|messageText|toolTip|title)\s*=\s*)"([^"]+)"', line):
            if literal != "Eirlo" and re.search(r'[a-zA-Z]{2,}', literal):
                errors.append(f"{path}:{number}: review unlocalized UI literal: {literal}")

if len(sys.argv) > 1:
    extracted = set()
    root = Path(sys.argv[1]) / "Build/Intermediates.noindex/Eirlo.build/Debug"
    for target in ("Eirlo", "EirloDashboard"):
        keys = set()
        for path in (root / f"{target}.build/Objects-normal").glob("*/*.stringsdata"):
            data = json.loads(path.read_text(encoding="utf-8"))
            if not Path(data["source"]).exists():
                continue
            keys.update(item["key"] for item in data["tables"].get("Localizable", []) if item["key"])
        extracted.update(keys)
        if not keys:
            errors.append(f"{target}: missing Swift localization data under {root}")
        for key in sorted(keys - entries.keys()):
            errors.append(f"{target}: missing catalog key {key!r}")

    for key in sorted(entries.keys() - extracted):
        errors.append(f"Unused localization: {key!r}")

if errors:
    sys.exit("\n".join(errors))
print(f"Verified {len(entries)} strings in English, French and Simplified Chinese.")
