"""Launch `wow-companion mcp --dev` from a copy outside `target/` so Cargo builds
and tests never hit Windows file-lock errors while an editor/agent holds the MCP
server open.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent


def find_exe():
    candidates = [
        ROOT / "target" / "debug" / "wow-companion.exe",
        ROOT / "target" / "release" / "wow-companion.exe",
    ]
    existing = [p for p in candidates if p.is_file()]
    if not existing:
        sys.stderr.write("wow-companion.exe not built yet; run `python -I tools/guard.py tools/cargo.py build --no-default-features`\n")
        sys.exit(1)
    return max(existing, key=lambda p: p.stat().st_mtime)


def stage(src: Path) -> Path:
    base = Path(os.environ.get("LOCALAPPDATA") or Path.home()) / "wow-companion" / "bin"
    base.mkdir(parents=True, exist_ok=True)
    # Prune dead mcp-dev-* copies from earlier sessions.
    for old in base.glob("mcp-dev-*"):
        if old.is_dir():
            shutil.rmtree(old, ignore_errors=True)
    dst_dir = base / f"mcp-dev-{os.getpid()}"
    dst_dir.mkdir(parents=True, exist_ok=True)
    dst = dst_dir / src.name
    shutil.copy2(src, dst)
    for dll in src.parent.glob("*.dll"):
        shutil.copy2(dll, dst_dir / dll.name)
    return dst


def main():
    src = find_exe()
    exe = stage(src)
    env = os.environ.copy()
    env["WOW_COMPANION_SOURCE_EXE"] = str(src)
    try:
        proc = subprocess.run([str(exe), "mcp", "--dev"], cwd=str(ROOT), env=env)
        sys.exit(proc.returncode)
    finally:
        shutil.rmtree(exe.parent, ignore_errors=True)


if __name__ == "__main__":
    main()
