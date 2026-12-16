import unittest

from codeql_scope import changed_paths, matrix


def languages(paths):
    return {entry["language"] for entry in matrix(paths)}


class CodeQLScopeTests(unittest.TestCase):
    def test_docs_and_shell_do_not_build_swift(self):
        self.assertEqual(languages(["README.md", "docs/screenshots/menu.png"]), set())
        self.assertEqual(languages(["Scripts/render-cask.sh"]), set())
        self.assertEqual(languages(["Scripts/check-docs.rb", ".github/workflows/ci.yml"]),
                         {"ruby", "actions"})

    def test_build_inputs(self):
        for path in ["App.swift", "project.yml", "Makefile", "Config/Debug.xcconfig",
                     "App.xcodeproj/project.pbxproj", "App/Package.resolved", "App/Info.plist",
                     "Scripts/install-ci-tools.sh"]:
            with self.subTest(path=path):
                self.assertEqual(languages([path]), {"swift"})
        self.assertEqual(languages(["Eirlo/Eirlo-Bridging-Header.h"]), {"swift", "c-cpp"})
        self.assertEqual(languages(["Scripts/process-resource-snapshot.c"]), {"c-cpp"})

    def test_mixed_changes(self):
        self.assertEqual(languages(["a.py", "b.py", ".agents/skills/impeccable/scripts/live-browser.js",
                                    "Eirlo.swift", ".github/actions/check/action.yml"]),
                         {"python", "javascript-typescript", "swift", "actions"})

    def test_full_scan_and_empty_diff_are_distinct(self):
        self.assertEqual(languages(None), {"actions", "swift", "python", "ruby", "c-cpp", "javascript-typescript"})
        self.assertEqual(matrix([]), [])
        for base in ("", "0" * 40, "invalid"):
            self.assertIsNone(changed_paths(base))
