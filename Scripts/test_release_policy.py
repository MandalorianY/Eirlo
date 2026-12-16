import re
import unittest
from pathlib import Path
from release_policy import validate


class ReleasePolicyTests(unittest.TestCase):
    project = 'MARKETING_VERSION: "1.2.3"\nCURRENT_PROJECT_VERSION: "10"'
    notes = "## 1.2.3\n- Example"

    def test_stable(self):
        validate("v1.2.3", self.project, self.notes, [("1.2.2", 9)])

    def test_community_signer_is_consistent_across_trust_boundaries(self):
        for path in ("FanHelper/ClientIdentityValidator.swift", "Scripts/install-local-helper.sh",
                     "Scripts/package-release.sh", "Scripts/package-dmg.sh", "Scripts/verify-community.sh"):
            with self.subTest(path=path):
                self.assertEqual(re.findall(r"[0-9a-f]{40}", Path(path).read_text()),
                                 ["a15bdcff6e09d0f7ccf5b1415f1774f7fdf146a0"])

    def test_bad_tags(self):
        for tag in ("v1.2.3-beta", "1.2.3", "v1.2.4", "v01.2.3", "v1.2"):
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                validate(tag, self.project, self.notes, [])

    def test_reused_version_or_build(self):
        for prior in [("1.2.2", 10), ("1.2.3", 9), ("1.2.4", 9), ("1.2.2", 11)]:
            with self.subTest(prior=prior), self.assertRaises(ValueError):
                validate("v1.2.3", self.project, self.notes, [prior])

    def test_missing_notes(self):
        for notes in ("## Unreleased\n- Test", "## 1.2.3\n\n## 1.2.2\n- Previous"):
            with self.assertRaises(ValueError):
                validate("v1.2.3", self.project, notes, [])


if __name__ == "__main__":
    unittest.main()
