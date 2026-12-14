#!/usr/bin/env python3
"""Prepare a stable release locally or validate its metadata in CI."""
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

PLIST = Path("Resources/Info.plist")
CHANGELOG = Path("CHANGELOG.md")


def version_tuple(text):
    if not re.fullmatch(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)", text):
        raise ValueError(f"Invalid stable version {text!r}")
    return tuple(map(int, text.split(".")))


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def validate(tag):
    version = plistlib.loads(PLIST.read_bytes())["CFBundleShortVersionString"]
    version_tuple(version)
    if tag != "v" + version:
        raise ValueError(f"Tag {tag!r} does not match bundle version {version}")
    if f"## {version}\n" not in CHANGELOG.read_text() or not Path(f"docs/releases/{tag}.md").read_text().strip():
        raise ValueError("Missing changelog entry or release notes")


def release():
    if git("branch", "--show-current") != "main" or git("status", "--porcelain"):
        raise ValueError("Release from a clean main branch")
    info = plistlib.loads(PLIST.read_bytes())
    current = info["CFBundleShortVersionString"]
    major, minor, patch = version_tuple(current)
    version = os.environ.get("VERSION") or f"{major}.{minor}.{patch + 1}"
    if version_tuple(version) <= (major, minor, patch):
        raise ValueError("Version must increase")
    tag = "v" + version
    git("fetch", "origin", "+refs/heads/main:refs/remotes/origin/main", "--tags")
    if git("rev-list", "--count", "HEAD..origin/main") != "0":
        raise ValueError("Fetch and merge upstream main before releasing")
    if git("tag", "--list", tag) or git("ls-remote", "origin", "refs/tags/" + tag):
        raise ValueError(f"{tag} already exists")
    previous = "v" + current
    revision = previous + "..HEAD" if git("tag", "--list", previous) else "HEAD"
    changes = git("log", "--no-merges", "--format=- %s (%h)", revision)
    if not changes:
        raise ValueError("No new commits to release")
    info["CFBundleShortVersionString"] = version
    info["CFBundleVersion"] = str(int(info["CFBundleVersion"]) + 1)
    PLIST.write_bytes(plistlib.dumps(info, sort_keys=False))
    notes = Path(f"docs/releases/{tag}.md")
    notes.parent.mkdir(parents=True, exist_ok=True)
    if not notes.exists():
        notes.write_text(f"# DisplayDrift {version}\n\n{changes}\n")
    changelog = CHANGELOG.read_text()
    if f"## {version}\n" not in changelog:
        heading, body = changelog.split("\n", 1)
        CHANGELOG.write_text(f"{heading}\n\n## {version}\n\n{changes}\n" + body)
    validate(tag)
    git("add", "--", str(PLIST), str(notes), str(CHANGELOG))
    git("commit", "-m", "Release " + tag)
    git("tag", "-a", tag, "-m", "DisplayDrift " + version)
    command = ["git", "push", "--atomic", "origin", "HEAD:refs/heads/main", "refs/tags/" + tag]
    if subprocess.run(command).returncode:
        raise ValueError("Release commit and tag retained. Retry with " + " ".join(command))
    print("https://github.com/laixintao/displaydrift/actions/workflows/release.yml")


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parent.parent)
    try:
        if sys.argv[1:] == ["validate"]:
            validate(os.environ.get("RELEASE_TAG", ""))
        else:
            release()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
