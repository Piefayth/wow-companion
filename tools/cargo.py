"""cargo, contained: python -I tools/guard.py tools/cargo.py <cargo arguments>

Every build and `cargo test` of ours goes through this (test_all.py does): cargo and every compiler
it starts inside this process's job (tools/guard.py: below-normal priority, and at most TOTAL_GB
together), at JOBS jobs unless CARGO_BUILD_JOBS says otherwise, so a build never takes the
machine from the player's game (three builds at every core once made the PC unusable mid-game).
"""
import os
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402

JOBS = "2"
TOTAL_GB = 8  # cargo and its compilers together (a CUDA build's nvcc runs take a few GB)


def main():
    guard.contain(total_gb=TOTAL_GB)
    cargo = shutil.which("cargo")
    if not cargo:
        print("cargo is not installed")
        return 1
    env = dict(os.environ)
    env.setdefault("CARGO_BUILD_JOBS", JOBS)
    return subprocess.call([cargo] + sys.argv[1:], env=env)


if __name__ == "__main__":
    sys.exit(main())
