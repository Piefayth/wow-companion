"""Deterministic Lua VM instruction clock and base-vs-head work gate."""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import os
import re
import shutil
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
    """The measured VM's library: verify's prepared one, else wc-dev builds it (clock.rs)."""
    return os.environ.get("WC_WORK_CLOCK") or guard.wc_dev("work-clock", stdout=subprocess.PIPE, text=True).stdout.strip()


@cache
def _heap():
    import ctypes
    lib = ctypes.CDLL(_clock_module())
    lib.wc_heap_begin.argtypes = [ctypes.c_wchar_p]
    return lib


# tostring names a reference by its offset in the VM's heap, never its address.
IDENTITY = """
local module = ...
local raw, offset, kind, meta, get, format = tostring, assert(package.loadlib(module, "offset")),
    type, debug.getmetatable, rawget, string.format
function tostring(...)
    local at = offset(...)
    if at then
        local v = ...
        local mt = meta(v)
        if not (mt and get(mt, "__tostring")) then return format("%s: %.0f", kind(v), at) end
    end
    return raw(...)
end
"""


def runtime(lupa: Any, **kw) -> Any:
    """A Lupa VM made in its own heap (work_clock.rs), so what it does never depends on
    where the process put it."""
    import gc
    heap = _heap()
    # Only the new state allocates while the heap is building: no collector finalizer may run
    # another state's Lua on this thread meanwhile.
    collecting = gc.isenabled()
    gc.disable()
    try:
        if heap.wc_heap_begin(lupa.__file__):
            raise RuntimeError(f"work_clock could not begin a heap for {lupa.__file__}")
        lua = lupa.LuaRuntime(**kw)
        lua.execute("assert(assert(package.loadlib(..., 'adopt'))(), 'the VM was not built in its heap')",
                    _clock_module())
    finally:
        heap.wc_heap_end()
        if collecting:
            gc.enable()
    lua.execute(IDENTITY, _clock_module())
    return lua


# WC_WORK_TRACE=<suite>: every instruction each runtime of that suite's measurement runs, by addon file
# and line, for compare_to_base to set head's beside base's (an increase's cause, traced). The traced
# suite bypasses the base cache and is not judged; the others are measured and shown, not judged.
TRACE = os.environ.get("WC_WORK_TRACE")
_traced: list[Any] | None = None
# The hook's own work is never counted (Lua 5.1 runs no hook inside a hook), so the clock and every
# pace it sets run as untraced. Each call of the work clock (a read) starts an epoch: a line's count
# when its epoch began is kept, so its count at the last read is known without copying at every read.
LINE_COUNTER = r"""
local counts, snap, seen, getinfo = {}, {}, {}, debug.getinfo
local state = { epoch = 0 }
WORK_TRACE = { counts = counts, snap = snap, seen = seen, state = state }
return function(event)
    if event == "call" then
        if state.clock and getinfo(2, "f").func == state.clock then
            if state.epoch == 0 then
                local first = {}
                for k, v in pairs(counts) do first[k] = v end
                state.first = first
            end
            state.epoch = state.epoch + 1
        end
        return
    end
    local i = getinfo(2, "Sl")
    if i then
        local k = i.source .. "|" .. i.linedefined .. "|" .. (i.currentline or 0)
        local e = state.epoch
        if seen[k] ~= e then snap[k], seen[k] = counts[k] or 0, e end
        counts[k] = (counts[k] or 0) + 1
    end
end
"""


def install_clock(lua: Any, poll=None, interval=0) -> None:
    traced = _traced is not None and poll is None
    mask = ""
    if traced:
        poll, interval, mask = lua.execute(LINE_COUNTER), 1, "c"
        _traced.append(lua)
    lua.execute("""
        local module, per_ms, poll, interval, mask = ...
        -- Reset Lua 5.1's process-wide RNG before Harvest generates journal IDs.
        math.randomseed(1)
        local install = assert(package.loadlib(module, "install"))
        local function attach()
            if poll then debug.sethook(poll, mask, interval) end
            assert(install(), "the clock measures only a VM made in its heap (luagame.runtime)")
        end
        attach()
        WORK_INSTRUCTIONS = assert(package.loadlib(module, "read"))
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
    """, _clock_module(), INSTR_PER_MS, poll, interval, mask)
    if traced:
        lua.execute("WORK_TRACE.state.clock = WORK_INSTRUCTIONS")


def git(*args: str, **kwargs) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, **kwargs).decode().strip()


def commit(name: str) -> str:
    return git("rev-parse", "--verify", "--end-of-options", name + "^{commit}")


def _default_base() -> str:
    if git("branch", "--show-current") in ("", "main", SHARED):
        return commit("HEAD^1")
    return git("merge-base", "HEAD", "refs/heads/" + SHARED)


def base_option(parser):
    parser.add_argument("--base", metavar="COMMIT",
                        help=f"compare to this commit instead of the merge base with {SHARED}")


def approval_parser(**kwargs):
    parser = argparse.ArgumentParser(allow_abbrev=False, **kwargs)
    parser.add_argument("--approvals", type=Path, help="merge message to use with git commit -F")
    base_option(parser)
    return parser


def suite_args():
    """Leave suite options and unittest selectors to the test runner."""
    args, rest = approval_parser(add_help=False).parse_known_args()
    return args, [sys.argv[0], *rest]


def comparison(approvals=None, base=None):
    """Only the merge against the measured first parent can approve work."""
    merging = Path(git("rev-parse", "--path-format=absolute", "--git-path", "MERGE_HEAD")).is_file()
    if merging:
        first = commit("HEAD")
        message = approvals and approvals.read_bytes()
    else:
        if approvals:
            raise ValueError("--approvals requires a merge in progress")
        parents, body = git("show", "-s", "--format=%P%x00%B", "HEAD").split("\0", 1)
        first, _, others = parents.partition(" ")
        message = others and body.encode()
    measured = commit(base) if base else first if merging else _default_base()
    if not message or measured != first:
        return measured, ()
    trailers = git("interpret-trailers", "--parse", "--no-divider", input=message)
    return measured, tuple(trailers.split("\n")) if trailers else ()


def review(name, phase, base_id, head_id, increases, trailers) -> str | None:
    """Return the exact line to complete, or show the recorded approval."""
    record = json.dumps([name, phase, base_id, head_id, increases], allow_nan=False)
    request = f"Input-Latency-Approve: {record} reason="
    for line in trailers:
        if line.startswith(request) and line.removeprefix(request).strip():
            print(f"accepted {line}")
            return None
    return request


def assert_no_regression(
    name: str,
    head: Mapping[str, int | float],
    before: Mapping[str, int | float],
    base_tree: str,
    head_tree: str,
    trailers: tuple[str, ...] = (),
) -> None:
    missing = sorted(set(before) - set(head))
    failures = []
    if missing:
        failures.append(f"{name}: missing metrics compared to base: {missing}")
    for metric, value in sorted(head.items()):
        old = before.get(metric, 0)
        if value > old:
            request = review(name, None, base_tree, head_tree, {metric: [old, value]}, trailers)
            cost = f"{name}.{metric}: {old} -> {value}"
            if request:
                failures.extend((cost, request))
            else:
                print(cost)
    if failures:
        raise AssertionError("deterministic work regression:\n" + "\n".join(failures))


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


_COPY = re.compile(r"[0-9a-f]{40}(\.stage)?")
_HELD = {}


def _hold(name):
    """Keep <name>.use open for this process's life. A copy whose use file someone holds is in
    use: Windows refuses to remove a file another handle holds open."""
    use = str(CACHE / f"{name}.use")
    if use not in _HELD:
        _HELD[use] = open(use, "a")


def release(folder):
    """Let go of the copies this process holds in `folder`: for a test that removes a cache
    folder of its own. Copies held elsewhere stay held."""
    inside = os.path.normcase(os.path.abspath(folder)) + os.sep
    for use in [u for u in _HELD if os.path.normcase(os.path.abspath(u)).startswith(inside)]:
        _HELD.pop(use).close()


def _remove(path):
    for file in path.rglob("*"):
        if file.is_file():
            file.chmod(stat.S_IWRITE | stat.S_IREAD)
    shutil.rmtree(path)


def _prune(keep):
    """Remove every copy no process holds but `keep`: copies of trees no longer measured and
    stages a killed run left (an unheld copy kept forever filled 15 GB, 2026-12-17)."""
    for path in CACHE.iterdir():
        if path.name == keep or not path.is_dir() or not _COPY.fullmatch(path.name):
            continue
        with guard.locked(path):
            try:
                os.remove(f"{path}.use")
            except FileNotFoundError:
                pass
            except PermissionError:
                continue
            if path.is_dir():
                _remove(path)


def extract(tree: str) -> Path:
    """The complete read-only addon of this Git tree, shared by every reader in this checkout
    and kept while any holds it. Making a new tree's copy removes the copies nobody holds."""
    addon = CACHE / tree
    CACHE.mkdir(parents=True, exist_ok=True)
    with guard.locked(addon):
        _hold(tree)
        if addon.is_dir():
            return addon
    _prune(tree)
    with guard.locked(addon):
        if addon.is_dir():
            return addon
        stage = CACHE / f"{tree}.stage"
        with guard.locked(stage):
            _hold(stage.name)
            if stage.exists():
                _remove(stage)
            stage.mkdir()
            archive = stage / "addon.tar"
            git("archive", "--format=tar", "--output=" + str(archive), tree)
            subprocess.run(["tar", "-xf", archive, "-C", stage], check=True)
            archive.unlink()
            for path in stage.rglob("*"):
                if path.is_symlink():
                    raise ValueError(f"addon must contain regular files: {path}")
                if path.is_file():
                    path.chmod(stat.S_IRUSR | stat.S_IRGRP | stat.S_IROTH)
            stage.rename(addon)
            _HELD.pop(str(CACHE / f"{stage.name}.use")).close()
            os.remove(f"{stage}.use")
    return addon


def reference(name, commit, measure, files, fixture=None):
    """Return the exact addon tree and its measurements together."""
    tree = git("rev-parse", commit + ":addon")
    # Coverage substitutes checkout-specific bytecode on both sides.
    if "WC_COVERAGE" in os.environ:
        return tree, measure(extract(tree))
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
    return tree, result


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


def _by_text(counts, addon):
    """Instructions keyed by the text of their function's first line and their own, so a line that
    moved between the trees lines up: 'file: function line | line' (a line whose text its function
    holds twice is told by its place among them)."""
    files: dict[str, list[str] | None] = {}

    def lines(source):
        if source not in files:
            name = source.lstrip("@").replace("\\", "/")
            found = [p for p in Path(addon).rglob(Path(name).name) if p.as_posix().endswith(name)]
            files[source] = found[0].read_text(encoding="utf-8", errors="replace").splitlines() if len(found) == 1 else None
        return files[source]

    out: dict[str, int] = {}
    for key, n in counts.items():
        source, defined, line = key.rsplit("|", 2)
        text = lines(source)
        defined, line = int(defined), int(line)
        if text and 0 < defined <= len(text) and 0 < line <= len(text):
            # a function by its name: its parameters may change between the trees
            head, body = re.sub(r"\(.*", "(", text[defined - 1].strip()), text[line - 1].strip()
            if text[defined - 1:].count(text[line - 1]) > 1:
                body += f"  (#{text[defined - 1:line].count(text[line - 1])} in its function)"
            k = f"{source.lstrip('@')}: {head} | {body}"
        else:
            k = key
        out[k] = out.get(k, 0) + n
    return out


def _trace_of(measure, addon):
    """The measurement's result and its runtimes' instructions by line."""
    global _traced
    _traced = []
    try:
        result = measure(addon)
        counts: dict[str, int] = {}
        for lua in _traced:
            t = lua.globals().WORK_TRACE
            state = t.state
            if state.epoch < 2:
                continue  # a runtime that never read the clock twice measured nothing (a fixture's build)
            # from the measurement's first read of the clock to its last
            first, last = state.first, state.epoch
            for k, v in t.counts.items():
                at_last = t.snap[k] if t.seen[k] == last else v
                counts[k] = counts.get(k, 0) + int(at_last) - int(first[k] or 0)
    finally:
        _traced = None
    return result, _by_text(counts, addon)


def show_trace(name, head, base, top=60):
    diff = {k: head.get(k, 0) - base.get(k, 0) for k in set(head) | set(base)}
    print(f"{name}: instructions by line, head - base (total {sum(diff.values()):+d})")
    for k, d in sorted(diff.items(), key=lambda kv: -abs(kv[1]))[:top]:
        if d:
            print(f"  {d:+8d}  {base.get(k, 0):8d} -> {head.get(k, 0):8d}  {k}")


def compare_to_base(name, measure, metrics=dict, *, fixture=None, inputs=lupa_inputs):
    """Run one procedure with today's harness and fixtures. Return its head result."""
    args, _ = suite_args()
    base, trailers = comparison(args.approvals, args.base)
    head_tree = working_tree()
    if TRACE == name:
        head, head_lines = _trace_of(measure, extract(head_tree))
        base_tree = git("rev-parse", base + ":addon")
        _, base_lines = _trace_of(measure, extract(base_tree))
        show_trace(name, head_lines, base_lines)
        return head
    head = measure(extract(head_tree))
    current = metrics(head)
    harness = (p for p in (ROOT / "tools").rglob("*") if p.is_file() and p.suffix != ".pyc")
    base_tree, before = reference(name, base,lambda addon: metrics(measure(addon)),
                                  [*harness, *inputs()], fixture)
    try:
        assert_no_regression(name, current, before, base_tree, head_tree, trailers)
    except AssertionError as e:
        if not TRACE:
            raise
        print(e)  # tracing another suite: this one's verdict is shown, the run goes on to it
    return head
