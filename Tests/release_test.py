"""Run the real release entry point against a disposable remote."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.work = self.root / "work"
        self.work.mkdir()
        for name in ("Makefile", "CHANGELOG.md", "scripts/release.py", "Resources/Info.plist"):
            dest = self.work / name
            dest.parent.mkdir(exist_ok=True)
            shutil.copy2(ROOT / name, dest)
        self.env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1", VERSION="")
        self.cmd("git", "init", "-b", "main")
        self.cmd("git", "config", "user.name", "Test")
        self.cmd("git", "config", "user.email", "test@example.invalid")
        self.cmd("git", "add", ".")
        self.cmd("git", "commit", "-m", "Initial app")
        self.cmd("git", "init", "--bare", str(self.root / "remote"))
        self.cmd("git", "remote", "add", "origin", str(self.root / "remote"))
        self.cmd("git", "push", "origin", "main")
        self.initial = self.cmd("git", "rev-parse", "HEAD").stdout
        current = plistlib.loads((self.work / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]
        major, minor, patch = map(int, current.split("."))
        self.tag = f"v{major}.{minor}.{patch+1}"

    def cmd(self, *args, check=True):
        return subprocess.run(args, cwd=self.work, env=self.env, capture_output=True, text=True, check=check)

    def test_release(self):
        self.cmd("make", "release")
        self.assertEqual(self.cmd("git", "cat-file", "-t", self.tag).stdout.strip(), "tag")
        head = self.cmd("git", "rev-parse", "HEAD").stdout.strip()
        self.assertIn(head, self.cmd("git", "ls-remote", "origin", "refs/heads/main").stdout)
        self.assertIn(head, self.cmd("git", "ls-remote", "origin", self.tag + "^{}").stdout)

    def test_conflicts(self):
        for invalid in ("bad", "0.0.1"):
            self.assertNotEqual(self.cmd("make", "release", "VERSION="+invalid, check=False).returncode, 0)
        dirty = self.work / "dirty"
        dirty.touch()
        self.assertNotEqual(self.cmd("make", "release", check=False).returncode, 0)
        dirty.unlink()
        self.cmd("git", "tag", self.tag)
        self.cmd("git", "push", "origin", self.tag)
        self.cmd("git", "tag", "-d", self.tag)
        self.assertNotEqual(self.cmd("make", "release", check=False).returncode, 0)
        self.assertEqual(self.cmd("git", "rev-parse", "HEAD").stdout, self.initial)
        self.assertEqual(self.cmd("git", "status", "--porcelain").stdout, "")

    def test_rejected_push_preserves_tag(self):
        hook = self.root / "remote/hooks/pre-receive"
        hook.write_text("#!/bin/sh\nexit 1\n")
        hook.chmod(0o755)
        result = self.cmd("make", "release", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("git push --atomic origin HEAD:refs/heads/main refs/tags/"+self.tag, result.stderr)
        self.assertEqual(self.cmd("git", "rev-parse", self.tag+"^{}").stdout, self.cmd("git", "rev-parse", "HEAD").stdout)
        self.assertIn(self.initial.strip(), self.cmd("git", "ls-remote", "origin", "refs/heads/main").stdout)


if __name__ == "__main__":
    unittest.main()
