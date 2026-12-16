"""Run this checkout's debug dev server through guard.py.

Each client owns a private copy so Windows leaves Cargo's build outputs unlocked.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent


def main():
    src = ROOT / "target" / "debug" / "wow-companion.exe"
    if not src.is_file():
        sys.exit("Build the dev server with `wc-dev cargo build -j 2 --no-default-features`")
    with tempfile.TemporaryDirectory(dir=ROOT / "target", prefix="mcp-dev-") as folder:
        exe = shutil.copy2(src, folder)
        for dll in src.parent.glob("*.dll"):
            shutil.copy2(dll, folder)
        env = dict(os.environ, WOW_COMPANION_SOURCE_EXE=str(src))
        return subprocess.call([exe, "mcp", "--dev"], cwd=ROOT, env=env)


if __name__ == "__main__":
    sys.exit(main())
