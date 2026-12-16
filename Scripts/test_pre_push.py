"""Exercise the tracked hook without network, Xcode or hardware."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class PrePushTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        self.git("init", "-q")
        self.git("config", "user.name", "Fixture")
        self.git("config", "user.email", "fixture@example.org")
        source = Path(__file__).resolve().parents[1]
        shutil.copytree(source / ".githooks", self.root / ".githooks")
        shutil.copy(source / "Makefile", self.root)
        (self.root / "Scripts").mkdir()
        binary = self.root / ".git/bin"
        binary.mkdir()
        self.env["PATH"] = str(binary) + ":" + self.env["PATH"]
        for name in ("make", "gitleaks", "zizmor", "ruby", "python3", "shasum",
                     "Scripts/test-update-verification.sh"):
            path = (self.root if "/" in name else binary) / name
            path.write_text('#!/bin/sh\necho "$0 $*" >> .git/log\n'
                            'if [ "$1" = "dmg" ]; then mkdir -p .derived-package; fi\n'
                            'test "$1" != "$FAIL_AT" || test -z "$FAIL_AT"\n')
            path.chmod(0o755)
        self.base = self.commit("code")
        self.git("update-ref", "refs/remotes/origin/main", self.base)
        self.head = self.commit("README.md")

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, env=self.env,
                                       text=True).strip()

    def commit(self, file):
        (self.root / file).write_text("fixture")
        self.git("add", ".")
        self.git("commit", "-qm", "test")
        return self.git("rev-parse", "HEAD")

    def push(self, ref="heads/main", oid=None, success=True, **env):
        log = self.root / ".git/log"
        log.write_text("")
        result = subprocess.run([".githooks/pre-push", "origin", "unused"],
                                input=f"HEAD {oid or self.head} refs/{ref} {self.base}\n",
                                cwd=self.root, env=dict(self.env, **env),
                                text=True, capture_output=True)
        self.assertEqual(result.returncode == 0, success, result.stderr)
        return log.read_text()

    def test_cache_only_after_success(self):
        self.push(success=False, FAIL_AT="check")
        self.assertIn("make dmg", self.push())
        self.assertNotIn("make check", self.push())
        self.assertIn("make check", self.push(EIRLO_FORCE_CHECKS="1"))
        self.head = self.commit("more")
        self.assertIn("make check", self.push())

    def test_docs_do_not_cache_full_checks(self):
        self.assertIn("make lint", self.push("heads/docs"))
        self.git("tag", "-a", "v1.0.0", "-m", "test")
        log = self.push("tags/v1.0.0", self.git("rev-parse", "v1.0.0"))
        self.assertIn("release_policy.py v1.0.0", log)
        self.assertIn("make check", log)

    def test_ref_and_checkout(self):
        self.assertEqual("", self.push(oid=self.base, success=False))
        (self.root / "dirty").touch()
        self.assertEqual("", self.push(success=False))
        self.assertEqual("", self.push(oid="0" * 40))
