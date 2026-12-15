"""Run the workflow's draft step against an offline fake GitHub API, with no token."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest

step = textwrap.dedent(Path(".github/workflows/release.yml").read_text().rsplit("        run: |\n", 1)[1])
fake = """
gh() {
    case "$1 $2" in
      'api --paginate')
        if [[ "$*" == *--jq* ]]; then echo "$EXISTING"; else echo '[{"draft":true,"tag_name":"v1.0.0","id":9}]'; fi ;;
      'api repos/test/app/commits/'*) echo "$REMOTE" ;;
      'api repos/test/app/releases/9/assets') cat manifest ;;
      'api repos/test/app/releases/assets/'*) cat "remote/${2##*/}" ;;
      'release create') printf '%s\\n' "$@" > recorded ;;
      *) return 97 ;;
    esac
}
"""


class DraftTests(unittest.TestCase):
    def exercise(self, scenario):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "remote").mkdir()
            files = {}
            for suffix in ("-arm64.dmg", "-source.tar.gz", ".cdx.json"):
                name = "Eirlo-1.0.0" + suffix
                files[name] = b"fixture"
                files[name + ".sha256"] = (hashlib.sha256(files[name]).hexdigest() + "  " + name + "\n").encode()
            manifest = []
            for index, (name, data) in enumerate(files.items(), 1):
                (root / name).write_bytes(data)
                (root / "remote" / str(index)).write_bytes(data)
                manifest.append(dict(id=index, name=name, state="uploaded"))
            if scenario == "missing":
                manifest.pop()
            if scenario == "corrupt":
                (root / "remote/1").write_bytes(b"modified")
            if scenario == "checksum":
                (root / next(iter(files))).write_bytes(b"modified")
            (root / "manifest").write_text(json.dumps(manifest))
            result = subprocess.run(["bash", "-eo", "pipefail", "-c", fake + step], cwd=root,
                                    env=dict(PATH=os.environ["PATH"], GH_REPO="test/app",
                                             GITHUB_REF_NAME="v1.0.0", VALIDATED_COMMIT="abc",
                                             REMOTE="def" if scenario == "moved" else "abc",
                                             EXISTING="v1.0.0" if scenario == "duplicate" else ""),
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode == 0, scenario == "ok", result.stdout + result.stderr)
            recorded = root / "recorded"
            if scenario in ("moved", "duplicate", "checksum"):
                self.assertFalse(recorded.exists())
            else:
                args = recorded.read_text().splitlines()
                self.assertTrue({"--draft", "--generate-notes", "--verify-tag", *files} <= set(args))

    def test_release(self):
        for scenario in ("ok", "moved", "duplicate", "missing", "corrupt", "checksum"):
            with self.subTest(scenario=scenario):
                self.exercise(scenario)


if __name__ == "__main__":
    unittest.main()
