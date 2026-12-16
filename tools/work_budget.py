"""Deterministic Lua VM instruction clock and cached base-vs-head work gate."""
from __future__ import annotations

import hashlib
import json
import os
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Callable, Mapping, Sequence

import guard

TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parent
SHARED = "probe-windows-findings"
CACHE = ROOT / "target" / "work-budget"

# 6ad33332 recorded P.Rate() in tools/input_latency_baseline.json. The native Lua 5.1
# benchmark counted instructions with a hook and timed the same work without it.
# Choose the nearest power of two so WC.Perf.Call subtracts equal spans exactly
# at every clock offset. Both native WoWSim and Lupa use this frozen calibration.
_MEASURED = 127_809
_LOWER = 1 << (_MEASURED.bit_length() - 1)
INSTR_PER_MS = min(_LOWER, 2 * _LOWER, key=lambda rate: abs(rate - _MEASURED))
DEFAULT_STEP = 1 << 10

_CLOCK_LUA = r"""
local step, per_ms = ...
local ticks = 0
local function hook() ticks = ticks + step end
local raw_create = coroutine.create
coroutine.create = function(f)
    local co = raw_create(f)
    debug.sethook(co, hook, "", step)
    return co
end
debug.sethook(hook, "", step)
function WORK_INSTRUCTIONS() return ticks end
function WORK_CLOCK_MS() return ticks / per_ms end
function debugprofilestop() return ticks / per_ms end
"""


def install_clock(lua: Any, step: int = DEFAULT_STEP) -> None:
    """Install a deterministic instruction-count clock and debugprofilestop() on a Lua 5.1 VM."""
    lua.execute("return function(...) " + _CLOCK_LUA + " end")(step, INSTR_PER_MS)


def git(*args: str, root: Path = ROOT) -> str:
    return subprocess.check_output(["git", *args], cwd=root, text=True).strip()


def base(root: Path = ROOT) -> str:
    override = os.environ.get("WC_WORK_BASE_COMMIT")
    if override:
        return override
    if git("branch", "--show-current", root=root) == SHARED:
        return git("rev-parse", "HEAD^1", root=root)
    return git("merge-base", "HEAD", "refs/heads/" + SHARED, root=root)


def _same_as_base(root: Path, commit: str, paths: Sequence[str]) -> bool:
    diff = subprocess.run(["git", "diff", "--quiet", commit, "--", *paths], cwd=root)
    if diff.returncode != 0:
        return False
    untracked = subprocess.check_output(
        ["git", "ls-files", "--others", "--exclude-standard", "--", *paths],
        cwd=root,
        text=True,
    ).strip()
    return not untracked


def _cache_key(
    name: str,
    root: Path,
    commit: str,
    paths: Sequence[str],
    key_files: Sequence[Path],
) -> str:
    h = hashlib.sha256(name.encode())
    for p in paths:
        tree = git("rev-parse", f"{commit}:{p}", root=root)
        h.update(p.encode() + b"\0" + tree.encode() + b"\0")
    for kf in (Path(__file__), *key_files):
        h.update(kf.resolve().as_posix().encode() + b"\0")
        h.update(hashlib.sha256(kf.read_bytes()).digest())
    return h.hexdigest()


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


def compare_to_base(
    name: str,
    watch_paths: Sequence[str],
    measure: Callable[[Path], Mapping[str, int | float]],
    *,
    head: Mapping[str, int | float] | None = None,
    key_files: Sequence[Path] = (),
    root: Path = ROOT,
) -> tuple[dict[str, int | float], dict[str, int | float]]:
    """Compare deterministic work metrics on head against base, caching base per tree hash."""
    head_metrics = dict(measure(root) if head is None else head)
    override_dir = os.environ.get("WC_WORK_BASE")
    if override_dir:
        before_metrics = dict(measure(Path(override_dir)))
        assert_no_regression(name, head_metrics, before_metrics)
        return head_metrics, before_metrics

    commit = base(root)
    digest = _cache_key(name, root, commit, watch_paths, key_files)
    cache_dir = root / "target" / "work-budget"
    cache_path = cache_dir / f"{name}-{digest[:24]}.json"

    if cache_path.is_file():
        before_metrics = json.loads(cache_path.read_bytes())
    elif _same_as_base(root, commit, watch_paths):
        with guard.produce(cache_path) as stage:
            if stage:
                stage.write(json.dumps(head_metrics, sort_keys=True).encode())
        before_metrics = head_metrics
    else:
        with guard.produce(cache_path) as stage:
            if stage:
                cache_dir.mkdir(parents=True, exist_ok=True)
                with tempfile.TemporaryDirectory(dir=cache_dir) as tmp:
                    archive = Path(tmp) / "base.tar"
                    subprocess.run(
                        ["git", "archive", "--format=tar", "--output=" + str(archive), commit, *watch_paths],
                        cwd=root,
                        check=True,
                    )
                    subprocess.run(["tar", "-xf", str(archive), "-C", tmp], check=True)
                    stage.write(json.dumps(dict(measure(Path(tmp))), sort_keys=True).encode())
        before_metrics = json.loads(cache_path.read_bytes())

    assert_no_regression(name, head_metrics, before_metrics)
    return head_metrics, before_metrics
