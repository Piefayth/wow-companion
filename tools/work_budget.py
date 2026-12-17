"""Deterministic Lua VM instruction clock and base-vs-head work gate."""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import sys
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
        -- Reset Lua 5.1's process-wide RNG before Harvest generates journal IDs.
        math.randomseed(1)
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
        f"{name}.{metric}: {before.get(metric, 0)} -> {value}"
        for metric, value in sorted(head.items())
        if value > before.get(metric, 0)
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


def working_files():
    names = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "addon"],
        cwd=ROOT)
    for name in names.split(b"\0"):
        path = ROOT / os.fsdecode(name)
        if path.is_symlink():
            raise ValueError(f"addon must contain regular files: {path}")
        if path.is_file():
            yield path


@contextmanager
def working_addon():
    """Stage only Git inputs, including edits, deletions and new public files."""
    CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
        for path in working_files():
            dest = Path(tmp) / path.relative_to(ROOT)
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, dest)
        yield Path(tmp) / "addon"


def reference(name, commit, measure, files, fixture=None):
    tree = git("rev-parse", commit + ":addon")
    # Coverage substitutes checkout-specific bytecode on both sides.
    if "WC_COVERAGE" in os.environ:
        with extract(tree) as addon:
            return measure(addon)
    key = hashlib.sha256(json.dumps([name, tree, INSTR_PER_MS, fixture], sort_keys=True).encode())
    for path in sorted({Path(__file__), *files}):
        key.update(path.as_posix().encode() + b"\0")
        key.update(hashlib.sha256(path.read_bytes()).digest())
    path = CACHE / f"{name}-{key.hexdigest()}.json"

    def checksum(result):
        data = json.dumps(result, sort_keys=True, allow_nan=False).encode()
        return hashlib.sha256(key.digest() + data).hexdigest()

    with guard.produce(path) as stage:
        if stage:
            with extract(tree) as addon:
                result = measure(addon)
                stage.write(json.dumps([checksum(result), result], sort_keys=True).encode())
    digest, result = json.loads(path.read_bytes())
    if digest != checksum(result):
        raise ValueError(f"damaged work measurement: {path}")
    return result


def lupa_inputs():
    yield Path(_clock_module())
    yield Path(sys.executable)
    if os.name == "nt":
        import _winapi
        yield Path(_winapi.GetModuleFileName(sys.dllhandle))
    # Head has already run, including lazy imports of Lupa and fixture helpers.
    for module in tuple(sys.modules.values()):
        path = getattr(module, "__file__", None)
        if path and Path(path).is_file():
            yield Path(path)
    yield ROOT / "docs/api-1.60.1-signatures.txt"
    yield from (ROOT / "crates/wowsim-core/src").rglob("*.lua")
    yield from (ROOT / "src").rglob("*.lua")
    # Both sides use checkout helpers extracted from addon sources (luagame,
    # market and the Compendium fixture builders), including uncommitted edits.
    yield from (p for p in working_files() if p.suffix == ".lua")


def compare_to_base(name, measure, metrics=dict, *, fixture=None, inputs=lupa_inputs):
    """Run one procedure with today's harness and fixtures. Return its head result."""
    with working_addon() as addon:
        head = measure(addon)
        current = metrics(head)
    harness = (p for p in (ROOT / "tools").rglob("*") if p.is_file() and p.suffix != ".pyc")
    before = reference(name, base(), lambda addon: metrics(measure(addon)),
                       [*harness, *inputs()], fixture)
    assert_no_regression(name, current, before)
    return head
