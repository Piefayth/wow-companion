"""Deterministic Lua VM instruction clock and base-vs-head work gate."""
from __future__ import annotations

import os
import subprocess
import tempfile
from functools import cache
from pathlib import Path
from typing import Any, Mapping

ROOT = Path(__file__).resolve().parents[1]
SHARED = "probe-windows-findings"
# 6ad33332 recorded P.Rate() in tools/input_latency_baseline.json. The measured rate
# was 127,809 VM instructions/ms.
# Choose the nearest power of two so WC.Perf.Call subtracts equal spans exactly
# at every clock offset. Both native WoWSim and Lupa use this frozen calibration.
INSTR_PER_MS = 1 << 17


@cache
def _clock_module():
    crate = ROOT / "crates" / "wc-dev"
    subprocess.run(["cargo", "build", "--quiet", "--locked", "--release", "--manifest-path",
                    str(crate / "Cargo.toml"), "--example", "work_clock"], check=True)
    name = "work_clock.dll" if os.name == "nt" else "libwork_clock.so"
    return str(crate / "target" / "release" / "examples" / name)


def install_clock(lua: Any) -> None:
    lua.execute("""
        local module, per_ms = ...
        WORK_INSTRUCTIONS = assert(package.loadlib(module, "install"))()
        function debugprofilestop() return WORK_INSTRUCTIONS() / per_ms end
    """, _clock_module(), INSTR_PER_MS)


def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def base() -> str:
    override = os.environ.get("WC_WORK_BASE_COMMIT")
    if override:
        return override
    if git("branch", "--show-current") == SHARED:
        return git("rev-parse", "HEAD^1")
    return git("merge-base", "HEAD", "refs/heads/" + SHARED)


def _same_as_base(commit: str) -> bool:
    diff = subprocess.run(["git", "diff", "--quiet", commit, "--", "addon"], cwd=ROOT)
    if diff.returncode != 0:
        return False
    return not git("ls-files", "--others", "--exclude-standard", "--", "addon")


def assert_no_regression(
    name: str,
    head: Mapping[str, int | float],
    before: Mapping[str, int | float],
) -> None:
    missing = sorted(set(before) - set(head))
    if missing:
        raise AssertionError(f"{name}: missing metrics compared to base: {missing}")
    regressions = [
        f"{name}.{metric}: {before[metric]} -> {value}"
        for metric, value in sorted(head.items())
        if metric in before and value > before[metric]
    ]
    if regressions:
        raise AssertionError("deterministic work regression:\n" + "\n".join(regressions))


def compare_to_base(name, measure, metrics=dict):
    """Run one procedure with today's harness and fixtures. Return its head result."""
    head = measure(ROOT / "addon")
    current = metrics(head)
    override = os.environ.get("WC_WORK_BASE")
    if override:
        before = metrics(measure(Path(override) / "addon"))
    else:
        commit = base()
        if _same_as_base(commit):
            return head
        with tempfile.TemporaryDirectory() as tmp:
            archive = Path(tmp) / "base.tar"
            git("archive", "--format=tar", "--output=" + str(archive), commit, "addon")
            subprocess.run(["tar", "-xf", archive, "-C", tmp], check=True)
            before = metrics(measure(Path(tmp) / "addon"))
    assert_no_regression(name, current, before)
    return head
