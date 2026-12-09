"""Every check of the repository: each tools/test_*.py, the three Lua checkers, the dependency
checker and `cargo test` (through tools/cargo.py), SIDE_BY_SIDE at a time, each timed. All of them
run inside this process's job (tools/guard.py): below-normal priority, PROCESS_GB a process and
TOTAL_GB together, so a check that leaks stops alone with its memory limit said.

    python -I tools/test_all.py            everything
    python -I tools/test_all.py --no-cargo the Python and Lua checks only (seconds, not a build)
    python -I tools/test_all.py --cargo-cpu cargo test without the default (GPU) features: CI
    python -I tools/test_all.py --strict   fail (exit 1) when any check is skipped: CI
    python -I tools/test_all.py name ...   only the checks whose names contain a word given

A check that cannot run here is skipped with its reason said (a missing package, Blizzard's
UI source not cloned, no cargo), never silently; a skip is not a pass and the line says so.
The exit code is 1 when any check failed (or was skipped under --strict). The release workflow
runs this with --cargo-cpu --strict before it builds.
"""
import ast
import concurrent.futures
import glob
import importlib.util
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import game  # noqa: E402 (Blizzard's UI source, the main checkout's from a worktree)
import guard  # noqa: E402

SIDE_BY_SIDE = 3  # checks at once: the player's game keeps the rest of the machine
TOTAL_GB = 8  # every check together (each at most guard.PROCESS_GB)
# what a suite imports that may be missing (pip): the suite is skipped without it
NEEDS = {"lupa": "lupa", "PIL": "Pillow", "numpy": "numpy", "scipy": "scipy"}
KNOWN_FLAGS = {"--no-cargo", "--cargo-cpu", "--strict"}


_IMPORTS = {}


def _local_deps(path):
    """Transitive (external_modules, needs_ui_source, private_addons) for a tools/*.py file."""
    path = os.path.abspath(path)
    if path in _IMPORTS:
        return _IMPORTS[path]
    seen = set()
    ext = set()
    ui_source = False
    private = []

    def walk(p):
        nonlocal ui_source
        p = os.path.abspath(p)
        if p in seen or not os.path.isfile(p):
            return
        seen.add(p)
        text = open(p, encoding="utf-8", errors="replace").read()
        for m in re.findall(r'Path\(game\.DATA\)\s*/\s*"addons"\s*/\s*"([^"]+)"\s*/\s*"([^"]+)"', text):
            private.append(os.path.join(game.DATA, "addons", m[0], m[1]))
        if re.search(r"\bluagame\.(strict|known|widget)\b", text):
            ui_source = True
        try:
            tree = ast.parse(text)
        except SyntaxError:
            return
        mods = set()
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for a in node.names:
                    mods.add(a.name.split(".")[0])
            elif isinstance(node, ast.ImportFrom) and node.module and not node.level:
                mods.add(node.module.split(".")[0])
        for mod in mods:
            if mod in NEEDS:
                ext.add(mod)
            local = os.path.join(HERE, mod + ".py")
            if os.path.isfile(local):
                walk(local)

    walk(path)
    _IMPORTS[path] = (ext, ui_source, private)
    return _IMPORTS[path]


def missing(path):
    """The packages a Python file (or its local tools/ imports) needs that this Python lacks."""
    ext, _, _ = _local_deps(path)
    return [NEEDS[m] for m in NEEDS if m in ext and importlib.util.find_spec(m) is None]


def checks(cargo_cpu=False):
    """[(name, argv, why it is skipped or None)]"""
    py = [sys.executable, "-I"]
    out = []
    for path in sorted(glob.glob(os.path.join(HERE, "test_*.py"))):
        name = os.path.basename(path)[:-3]
        if name == "test_all":  # this runner itself
            continue
        lacks = missing(path)
        why = lacks and "needs " + ", ".join(lacks)
        _, needs_ui, private = _local_deps(path)
        if not why and needs_ui and not game.UI_SOURCE:
            why = game.UI_SOURCE_MISSING
        # a test of the player's own addons (player/, never in the public repository) is no check of a
        # checkout without them: left out, never a skip (--strict on CI failed on exactly these two)
        if private and any(not os.path.isfile(p) for p in private):
            continue
        out.append((name, py + [path], why))
    luacheck_path = os.path.join(HERE, "luacheck.py")
    luacheck_lacks = missing(luacheck_path)
    out.append(("luacheck", py + [luacheck_path], luacheck_lacks and "needs " + ", ".join(luacheck_lacks)))
    for name in ("luaglobals", "luarules"):
        why = None if game.UI_SOURCE else game.UI_SOURCE_MISSING
        out.append((name, py + [os.path.join(HERE, name + ".py")], why))
    out.append(("luarules self-test", py + [os.path.join(HERE, "luarules.py"), "--self-test"],
                None if game.UI_SOURCE else game.UI_SOURCE_MISSING))
    out.append(("deps", py + [os.path.join(HERE, "check_deps.py")], None))
    cargo = shutil.which("cargo")
    argv = py + [os.path.join(HERE, "cargo.py"), "test", "--workspace", "--locked", "--quiet"] + (
        ["--no-default-features"] if cargo_cpu else []
    )
    out.append(("cargo test", argv, None if cargo else "cargo is not installed"))
    setup_argv = py + [os.path.join(HERE, "cargo.py"), "test", "--manifest-path",
                       os.path.join(ROOT, "crates", "setup", "Cargo.toml"), "--locked", "--quiet"]
    out.append(("cargo test (setup)", setup_argv, None if cargo else "cargo is not installed"))
    return out


def run(argv):
    start = time.perf_counter()
    env = dict(os.environ)
    env.pop("WOW_COMPANION_SOURCE_EXE", None)
    env.pop("WOW_COMPANION_WATCH_SOURCE", None)
    try:
        p = subprocess.run(argv, cwd=ROOT, env=env, capture_output=True, text=True, encoding="utf-8", errors="replace",
                           timeout=900)
        ok, text = p.returncode == 0, (p.stdout + p.stderr)
    except subprocess.TimeoutExpired:
        ok, text = False, "timed out after 900 s"
    return ok, time.perf_counter() - start, text


def main():
    flags = {a for a in sys.argv[1:] if a.startswith("--")}
    unknown = sorted(flags - KNOWN_FLAGS)
    if unknown:
        sys.exit(f"unknown option(s): {', '.join(unknown)} (known: {', '.join(sorted(KNOWN_FLAGS))})")
    guard.contain(total_gb=TOTAL_GB)
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    todo = [c for c in checks(cargo_cpu="--cargo-cpu" in flags) if not args or any(a in c[0] for a in args)]
    if "--no-cargo" in flags:
        todo = [c for c in todo if not c[0].startswith("cargo test")]
    start = time.perf_counter()
    results = {}
    # the cargo builds one after the other, never side by side: both build the voice crate, whose build
    # fetches the speech libraries, and two at once lost one (the release's machine, 2026-12-09:
    # "cannot open input file 'sherpa-onnx-c-api.lib'")
    def builds_in_turn(cargo):
        out = []
        for name, argv in cargo:
            out.append((name, run(argv)))
        return out

    with concurrent.futures.ThreadPoolExecutor(SIDE_BY_SIDE) as pool:
        cargo = [(name, argv) for name, argv, why in todo if not why and name.startswith("cargo test")]
        futures = {pool.submit(run, argv): name for name, argv, why in todo if not why and not name.startswith("cargo test")}
        if cargo:
            futures[pool.submit(builds_in_turn, cargo)] = None
        for name, argv, why in todo:
            if why:
                results[name] = ("skip", 0.0, why)
        for future in concurrent.futures.as_completed(futures):
            for name, (ok, took, text) in (future.result() if futures[future] is None else [(futures[future], future.result())]):
                results[name] = ("ok" if ok else "FAIL", took, text)
    failed = 0
    for name, (state, took, text) in sorted(results.items(), key=lambda kv: -kv[1][1]):
        if state == "skip":
            print(f"  skip  {name}: {text}")
        else:
            print(f"{state:>6}  {took:6.1f} s  {name}")
            if state == "FAIL":
                failed += 1
                # the whole of what it said: a machine we cannot reach (the release's) says why only here
                print("\n".join("        " + line for line in text.strip().splitlines()))
    skipped = sum(1 for s, _, _ in results.values() if s == "skip")
    print(f"{len(results) - failed - skipped} passed, {failed} failed, {skipped} skipped, "
          f"{time.perf_counter() - start:.1f} s wall")
    if failed or ("--strict" in flags and skipped):
        sys.exit(1)
    sys.exit(0)


if __name__ == "__main__":
    main()
