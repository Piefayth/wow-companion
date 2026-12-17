"""Deterministic Lua VM instruction clock and base-vs-head work gate."""
from __future__ import annotations

import os
import subprocess
import tempfile
from contextlib import contextmanager
from functools import cache
from pathlib import Path
from typing import Any, Mapping

import guard

ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT / "target" / "work-budget"
SHARED = "probe-windows-findings"
# 6ad33332 recorded P.Rate() in tools/input_latency_baseline.json. The measured rate
# was 127,809 VM instructions/ms.
# Choose the nearest power of two so WC.Perf.Call subtracts equal spans exactly
# at every clock offset. Both native WoWSim and Lupa use this frozen calibration.
INSTR_PER_MS = 1 << 17


@cache
def _clock_module():
    crate = ROOT / "crates" / "wc-dev"
    guard.build_release(crate, "--example", "work_clock")
    name = "work_clock.dll" if os.name == "nt" else "libwork_clock.so"
    return str(crate / "target" / "release" / "examples" / name)


def install_clock(lua: Any, poll=None, interval=0) -> None:
    lua.execute("""
        local module, per_ms, poll, interval = ...
        local install = assert(package.loadlib(module, "install"))
        local function attach()
            if poll then debug.sethook(poll, "", interval) end
            return install()
        end
        WORK_INSTRUCTIONS = attach()
        -- Lua 5.1 inherits the native hook but stores the Lua callback per thread.
        if poll then
            for _, key in ipairs({"create", "wrap"}) do
                local make = coroutine[key]
                coroutine[key] = function(fn)
                    return make(function(...)
                        attach()
                        return fn(...)
                    end)
                end
            end
        end
        function debugprofilestop() return WORK_INSTRUCTIONS() / per_ms end
    """, _clock_module(), INSTR_PER_MS, poll, interval)


def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def base() -> str:
    override = os.environ.get("WC_WORK_BASE_COMMIT")
    if override:
        return override
    if git("branch", "--show-current") == SHARED:
        return git("rev-parse", "HEAD^1")
    return git("merge-base", "HEAD", "refs/heads/" + SHARED)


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


@contextmanager
def extract(tree):
    CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
        archive = Path(tmp) / "addon.tar"
        git("archive", "--format=tar", "--output=" + str(archive), tree)
        addon = Path(tmp) / "addon"
        addon.mkdir()
        subprocess.run(["tar", "-xf", archive, "-C", addon], check=True)
        yield addon


def compare_to_base(name, measure, metrics=dict):
    """Run one procedure with today's harness and fixtures. Return its head result."""
    head = measure(ROOT / "addon")
    current = metrics(head)
    override = os.environ.get("WC_WORK_BASE")
    if override:
        before = metrics(measure(Path(override) / "addon"))
    else:
        with extract(git("rev-parse", base() + ":addon")) as addon:
            before = metrics(measure(addon))
    assert_no_regression(name, current, before)
    return head
