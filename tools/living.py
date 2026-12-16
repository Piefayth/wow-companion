"""Tracked files whose examples must stay current. Historical records retain their original references."""
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
RECORDS = ("docs/history.md", "docs/looks.md", "docs/proposals", "docs/releases", "docs/reviews")


def git_paths(*args, data=None):
    result = subprocess.run(["git", *args], cwd=ROOT, input=data, stdout=subprocess.PIPE)
    if result.returncode != 1 or args[0] not in ("grep", "check-ignore"):
        result.check_returncode()
    return set(filter(None, result.stdout.decode().split("\0")))


def living(*command):
    return git_paths(*command, *(f":(exclude){record}" for record in RECORDS))
