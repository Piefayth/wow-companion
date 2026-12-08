"""Every check of the repository: each tools/test_*.py, the three Lua checkers, the dependency
checker and `cargo test` (through tools/cargo.py), SIDE_BY_SIDE at a time, each timed. All of them
run inside this process's job (tools/guard.py): below-normal priority, PROCESS_GB a process and
TOTAL_GB together, so a check that leaks stops alone with its memory limit said.

    python -I tools/test_all.py            everything
    python -I tools/test_all.py --no-cargo the Python and Lua checks only (seconds, not a build)
    python -I tools/test_all.py --cargo-cpu cargo test without the default (GPU) features: CI
    python -I tools/test_all.py name ...   only the checks whose names contain a word given

A check that cannot run here is skipped with its reason said (a missing package, Blizzard's
UI source not cloned, no cargo), never silently; a skip is not a pass and the line says so.
The exit code is 1 when any check failed. The release workflow runs this before it builds.
"""
import ast
import concurrent.futures
import glob
import importlib.util
import os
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
NEEDS = {"lupa": "lupa", "numpy": "numpy", "scipy": "scipy"}


def _module_imports(path, cache={}):
    if path not in cache:
        names = set()
        try:
            tree = ast.parse(open(path, encoding="utf-8-sig", errors="replace").read())
            for node in ast.walk(tree):
                if isinstance(node, ast.Import):
                    for a in node.names:
                        names.add(a.name.split(".")[0])
                        if "." in a.name:
                            names.add(a.name)
                elif isinstance(node, ast.ImportFrom) and node.module:
                    names.add(node.module.split(".")[0])
                    names.add(node.module)
        except (OSError, SyntaxError):
            pass
        cache[path] = names
    return cache[path]


def transitive_imports(path):
    """All module names transitively imported by a Python file across local tools/ modules."""
    seen, seen_paths, queue = set(), set(), [os.path.abspath(path)]
    while queue:
        cur = queue.pop()
        if cur in seen_paths:
            continue
        seen_paths.add(cur)
        for name in _module_imports(cur):
            seen.add(name)
            rel = name.replace(".", os.sep) + ".py"
            for base in (HERE, os.path.join(HERE, "data"), os.path.join(HERE, "nav")):
                cand = os.path.join(base, rel)
                if os.path.isfile(cand) and cand not in seen_paths:
                    queue.append(cand)
    return seen


def missing(path, imports=None):
    """The packages a Python file transitively imports that this Python lacks."""
    imps = transitive_imports(path) if imports is None else imports
    return [NEEDS[m] for m in NEEDS if m in imps and importlib.util.find_spec(m) is None]


def checks():
    """[(name, argv, why it is skipped or None)]"""
    py = [sys.executable, "-I"]
    out = []
    for path in sorted(glob.glob(os.path.join(HERE, "test_*.py"))):
        name = os.path.basename(path)[:-3]
        if name == "test_all":  # this runner itself
            continue
        imps = transitive_imports(path)
        lacks = missing(path, imps)
        why = lacks and "needs " + ", ".join(lacks)
        # the game's stand-ins know its frames' methods from Blizzard's UI source
        if not why and not game.UI_SOURCE and "luagame" in imps:
            why = game.UI_SOURCE_MISSING
        out.append((name, py + [path], why))
    out.append(("luacheck", py + [os.path.join(HERE, "luacheck.py")], None))
    for name in ("luaglobals", "luarules"):
        why = None if game.UI_SOURCE else game.UI_SOURCE_MISSING
        out.append((name, py + [os.path.join(HERE, name + ".py")], why))
    out.append(("luarules self-test", py + [os.path.join(HERE, "luarules.py"), "--self-test"],
                None if game.UI_SOURCE else game.UI_SOURCE_MISSING))
    out.append(("deps", py + [os.path.join(HERE, "check_deps.py")], None))
    cargo = shutil.which("cargo")
    argv = py + [os.path.join(HERE, "cargo.py"), "test", "--workspace", "--quiet"] + (["--no-default-features"] if "--cargo-cpu" in sys.argv else [])
    out.append(("cargo test", argv, None if cargo else "cargo is not installed"))
    return out


def run(argv):
    start = time.perf_counter()
    try:
        p = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace",
                           timeout=900)
        ok, text = p.returncode == 0, (p.stdout + p.stderr)
    except subprocess.TimeoutExpired:
        ok, text = False, "timed out after 900 s"
    return ok, time.perf_counter() - start, text


def main():
    guard.contain(total_gb=TOTAL_GB)
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    todo = [c for c in checks() if not args or any(a in c[0] for a in args)]
    if "--no-cargo" in sys.argv:
        todo = [c for c in todo if c[0] != "cargo test"]
    start = time.perf_counter()
    results = {}
    with concurrent.futures.ThreadPoolExecutor(SIDE_BY_SIDE) as pool:
        futures = {pool.submit(run, argv): name for name, argv, why in todo if not why}
        for name, argv, why in todo:
            if why:
                results[name] = ("skip", 0.0, why)
        for future in concurrent.futures.as_completed(futures):
            ok, took, text = future.result()
            results[futures[future]] = ("ok" if ok else "FAIL", took, text)
    failed = 0
    for name, (state, took, text) in sorted(results.items(), key=lambda kv: -kv[1][1]):
        if state == "skip":
            print(f"  skip  {name}: {text}")
        else:
            print(f"{state:>6}  {took:6.1f} s  {name}")
            if state == "FAIL":
                failed += 1
                tail = text.strip().splitlines()[-12:]
                print("\n".join("        " + line for line in tail))
    skipped = sum(1 for s, _, _ in results.values() if s == "skip")
    print(f"{len(results) - failed - skipped} passed, {failed} failed, {skipped} skipped, "
          f"{time.perf_counter() - start:.1f} s wall")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
