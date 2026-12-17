"""Deterministic Lua VM instruction clock and base-vs-head work gate."""
from __future__ import annotations

import hashlib
import json
import os
import stat
import subprocess
import sys
import tempfile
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


def git(*args: str, **kwargs) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, **kwargs).decode().strip()


def base() -> str:
    override = os.environ.get("WC_WORK_BASE_COMMIT")
    if override:
        return git("rev-parse", "--verify", "--end-of-options", override + "^{commit}")
    if git("branch", "--show-current") in ("", "main", SHARED):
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


def working_files():
    names = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "addon"],
        cwd=ROOT)
    for name in names.split(b"\0")[:-1]:
        path = ROOT / os.fsdecode(name)
        if path.is_symlink():
            raise ValueError(f"addon must contain regular files: {path}")
        if path.is_file():
            yield path


def working_tree() -> str:
    """Use the real index only to enumerate names. Hash every working file afresh."""
    names = b"".join(os.fsencode(p.relative_to(ROOT).as_posix()) + b"\0" for p in working_files())
    CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(tmp) / "index"))
        git("--literal-pathspecs", "add", "-f", "--pathspec-from-file=-", "--pathspec-file-nul",
            input=names, env=env)
        return git("write-tree", "--prefix=addon/", env=env)


def extract(tree: str) -> Path:
    """Publish a complete read-only addon for all readers of this Git tree."""
    addon = CACHE / tree
    with guard.locked(addon):
        if addon.is_dir():
            return addon
        with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
            archive = Path(tmp) / "addon.tar"
            git("archive", "--format=tar", "--output=" + str(archive), tree)
            stage = Path(tmp) / "addon"
            stage.mkdir()
            subprocess.run(["tar", "-xf", archive, "-C", stage], check=True)
            for path in stage.rglob("*"):
                if path.is_symlink():
                    raise ValueError(f"addon must contain regular files: {path}")
                if path.is_file():
                    path.chmod(stat.S_IRUSR | stat.S_IRGRP | stat.S_IROTH)
            stage.rename(addon)
    return addon


def reference(name, commit, measure, files, fixture=None):
    tree = git("rev-parse", commit + ":addon")
    # Coverage substitutes checkout-specific bytecode on both sides.
    if "WC_COVERAGE" in os.environ:
        return measure(extract(tree))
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
            result = measure(extract(tree))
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
    head = measure(extract(working_tree()))
    current = metrics(head)
    harness = (p for p in (ROOT / "tools").rglob("*") if p.is_file() and p.suffix != ".pyc")
    before = reference(name, base(), lambda addon: metrics(measure(addon)),
                       [*harness, *inputs()], fixture)
    assert_no_regression(name, current, before)
    return head
