"""Inventory locked Git dependencies, verify their notices and emit a CycloneDX SBOM."""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

lock = Path("Eirlo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
pins = json.loads(lock.read_text())["pins"]
checkout = Path(os.environ.get("EIRLO_SPM_DIR", ".derived-package/SourcePackages")) / "checkouts"
notices = " ".join(Path("Eirlo/Resources/ThirdPartyNotices.txt").read_text().split())
components = []
for pin in pins:
    url = pin["location"].removesuffix(".git")
    name = url.split("/")[-1]
    revision = pin["state"]["revision"]
    if not re.fullmatch(r"https://github.com/[\w.-]+/[\w.-]+", url) or not re.fullmatch("[a-f0-9]{40}", revision):
        sys.exit("Unexpected package URL or revision")
    if name.lower() != pin["identity"] or name in (".", ".."):
        sys.exit("Package identity mismatch")
    repo = checkout / name
    head = subprocess.check_output(["git", "-C", repo, "rev-parse", "HEAD"], text=True).strip()
    licenses = list(repo.glob("LICENSE*"))
    if head != revision or not licenses or any(not f.read_text().strip() or
            " ".join(f.read_text().split()) not in notices for f in licenses):
        sys.exit(f"Review locked revision and bundled license for {name}")
    components.append({"type": "library", "name": name, "version": pin["state"].get("version", revision),
                       "purl": "pkg:github/" + url.split("github.com/")[1].lower() + "@" + revision,
                       "externalReferences": [{"type": "vcs", "url": url + "/tree/" + revision}]})
if not components:
    sys.exit("Empty package inventory")
if len(sys.argv) == 3:
    bom = {"bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1,
           "metadata": {"component": {"type": "application", "name": "Eirlo", "version": sys.argv[1]}},
           "components": components}
    Path(sys.argv[2]).write_text(json.dumps(bom, indent=2) + "\n")
print(f"Verified {len(components)} pinned dependencies and bundled licenses.")
