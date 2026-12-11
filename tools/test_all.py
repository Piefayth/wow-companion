"""Every check of the repository: each tools/test_*.py, the three Lua checkers, the dependency
checker and `cargo test` (through tools/cargo.py), SIDE_BY_SIDE at a time, each timed. All of them
run inside this process's job (tools/guard.py): below-normal priority, PROCESS_GB a process and
TOTAL_GB together, so a check that leaks stops alone with its memory limit said.

    python -I tools/guard.py tools/test_all.py            everything
    python -I tools/guard.py tools/test_all.py --no-cargo the Python and Lua checks only (seconds, not a build)
    python -I tools/guard.py tools/test_all.py --cargo-cpu cargo test without the default (GPU) features: CI
    python -I tools/guard.py tools/test_all.py --all      every check run, none taken as unchanged
    python -I tools/guard.py tools/test_all.py --strict   fail (exit 1) when any check is skipped, and run all: CI
    python -I tools/guard.py tools/test_all.py name ...   only the checks whose names contain a word given

A check whose inputs are all as they were when it last passed is not run again: it is said
"unchanged, passed at <time>" with that run's figures. Its inputs are what it read, recorded while it
ran (tools/inputs.py: every file, folder listing, stat, import lookup, environment variable and
registry value of every process it started), never a list written by hand; kept in the checkout's own
target/test_all/cache.json with the interpreter and its packages. A check that failed or was SLOW,
or one whose reads were not all recorded (a process not ours: cargo, git, powershell), always runs.

A check that cannot run here is skipped with its reason said (a missing package, Blizzard's
UI source not cloned, no cargo), never silently; a skip is not a pass and the line says so.
Each line says the check's wall time, its CPU (its own and every process it started), its budget
and its largest process's peak memory; the longest start first. A check whose CPU passes its budget
(BUDGETS) is SLOW, a failure: none grows slower unseen. The exit code is 1 when any check failed (or
was skipped under --strict). The release workflow runs this with --cargo-cpu --strict before it builds.
"""
import ast
import concurrent.futures
import glob
import importlib.util
import os
import re
import shutil
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import game  # noqa: E402 (Blizzard's UI source, the main checkout's from a worktree)
import guard  # noqa: E402

SIDE_BY_SIDE = int(os.environ.get("WC_TEST_WORKERS", "3"))
TOTAL_GB = 8  # every check together (each at most guard.PROCESS_GB)
TIMEOUT_S = 900
# Each check's CPU seconds at most (its own and every process it starts), DEFAULT_BUDGET_S for one not
# named: twice what it took on the budgets' PC (an i9-12900KF, 2026-12-09, other agents' checks running
# beside it) and at least DEFAULT_BUDGET_S, so a check cannot quietly grow slower. A machine slower at
# reference() than REFERENCE_S has its budgets scaled up by as much. A check that needs more says why here.
REFERENCE_S = 0.145
DEFAULT_BUDGET_S = 10
BUDGETS = {
    "test_checklist_window": 325,  # 46 random worlds, 24 loading orders, 4 workers
    "test_checklist": 135,  # 300 random runs of the grid, the records and the places' solver
    "test_walkmaps": 16,  # 20 scenes baked by rcbake and packed (8x2 avoid landmarks: tools/nav/bound.py), read under Lua; the shipped maps' ADTs at random read (13.8 s measured 2026-12-10; was 17, 15.6 s in round 5)
    "test_walk": 55,  # 30 scenes baked and walked under Lua against Dijkstra's, the arrow followed, the 41 walks on Kalimdor (41.9 s CPU measured 2026-12-10, the 41 walks 30.3 s of it; was 95, 91.5 s in round 5)
    "test_arrow": 21,  # the arrow on the shipped maps; 18's three mounted trips under a starved slice, a Compendium's kind of job reading ground beside it, 19's corners cut to Gadgetzan and Cenarion Hold, and 20's two live Silithus rides with their challenges (18.2 s CPU measured 2026-12-10; 16.3 before 20)
    "test_auction_counter": 50,
    "test_data_coverage": 45,
    "luarules": 20,
    "test_checkpoint": 20,
    "luaglobals": 15,
    "test_harvest": 15,
    "test_jobs": 15,
    "test_book": 15,
    "test_presence_batch": 15,
    "test_profession_spells": 15,
}


def budget(name):
    return BUDGETS.get(name, DEFAULT_BUDGET_S)
# what a suite imports that may be missing (pip): the suite is skipped without it
NEEDS = {"lupa": "lupa", "PIL": "Pillow", "numpy": "numpy", "scipy": "scipy"}
KNOWN_FLAGS = {"--no-cargo", "--cargo-cpu", "--strict", "--all"}
CACHE = os.path.join(ROOT, "target", "test_all")  # this checkout's own: a worktree keeps its own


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
    py = guard.child()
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


# a fixed piece of Python work: prints the least wall time of three runs of it
REFERENCE_WORK = """import time
def work():
    t = time.perf_counter()
    d = {}
    for i in range(300000):
        d["k%d" % (i % 5000)] = d.get("k%d" % (i % 5000), 0) + i
    return time.perf_counter() - t
print(min(work() for _ in range(3)))"""


def reference():
    """This machine's speed as its checks find it, in seconds: REFERENCE_WORK in SIDE_BY_SIDE processes
    at once, as the checks run, the slowest of them (a machine of few cores shares them: CI's four vCPUs
    ran the checks 1.1 to 1.7 times their time here while one process alone measured no slower than
    here, 2026-12-09). Wall time: Windows counts CPU time in 15.6 ms ticks, a ninth of the work."""
    import subprocess
    procs = [subprocess.Popen([sys.executable, "-I", "-c", REFERENCE_WORK], stdout=subprocess.PIPE, text=True)
             for _ in range(SIDE_BY_SIDE)]
    return max(float(p.communicate()[0]) for p in procs)


def check_env():
    """The environment every check is given."""
    env = dict(os.environ)
    env.pop("WOW_COMPANION_SOURCE_EXE", None)
    env.pop("WOW_COMPANION_WATCH_SOURCE", None)
    return env


def environment():
    """(the folders of the interpreter and its packages, one fingerprint of them): a read under those is
    this fingerprint's, not hashed file by file (an extension module's load is no read Python records)."""
    import hashlib
    import importlib.metadata
    dists = list(importlib.metadata.distributions())
    roots = {os.path.normcase(os.path.abspath(p)) for p in (sys.prefix, sys.base_prefix, sys.exec_prefix)}
    roots |= {os.path.normcase(os.path.abspath(str(d.locate_file("")))) for d in dists}
    said = repr((sys.version, sys.executable, sorted((d.metadata["Name"] or "", d.version) for d in dists)))
    return sorted(roots), hashlib.sha1(said.encode()).hexdigest()


def folder_of(name):
    return os.path.join(CACHE, "inputs", re.sub(r"[^A-Za-z0-9_.-]+", "_", name))


def run(name, argv, roots):
    """(ok, wall s, CPU s or None, peak MB or None, what it said, {input: fingerprint} or None, why none)"""
    import inputs
    folder = folder_of(name)
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder)
    env = dict(check_env(), **{inputs.ENV: folder})
    argv = inputs.python_child(argv)  # recorded from its first line
    code, text, wall, cpu, peak, processes = guard.measured(argv, cwd=ROOT, env=env, timeout=TIMEOUT_S)
    if code is None:
        text += "\ntimed out after %d s" % TIMEOUT_S
    read, why = inputs.fingerprints(folder, processes, roots, {})
    return code == 0, wall, cpu, peak, text, read, why


def load_cache():
    import json
    try:
        with open(os.path.join(CACHE, "cache.json"), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def save_cache(cache):
    import json
    os.makedirs(CACHE, exist_ok=True)
    path = os.path.join(CACHE, "cache.json")
    with open(path + ".%d" % os.getpid(), "w", encoding="utf-8") as f:
        json.dump(cache, f)
    os.replace(path + ".%d" % os.getpid(), path)


def unchanged(entry, argv, fingerprint, env, memo):
    """Whether a check's last run passed and every input it read is as it was then."""
    import inputs
    return bool(entry and entry.get("state") == "ok" and entry.get("inputs") is not None and entry["argv"] == argv
                and entry["environment"] == fingerprint and inputs.changed(entry["inputs"], env, memo) is None)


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
    # EG Link's builds, fetched and combined once a pinned commit (tools/data/eglink_pack.py), made before
    # any check so no check's budget pays for a download (test_travel on a fresh runner: 19.9 s of CPU,
    # 0.8 s with them made); when it fails, the checks that read them say so
    code, text = guard.measured(guard.child() + [os.path.join(HERE, "data", "eglink_pack.py"), "combined"],
                                cwd=ROOT, env=check_env(), timeout=TIMEOUT_S)[:2]
    if code != 0:
        print("EG Link's builds not made:\n" + text)
    # this machine against the one the budgets were measured on (never below it: a faster one keeps them)
    measured = reference()
    scale = max(1.0, measured / REFERENCE_S)
    roots, fingerprint = environment()
    cache = load_cache()
    results = {}
    for name, argv, why in todo:
        if why:
            results[name] = ("skip", 0.0, None, None, why)
    every = "--all" in flags or "--strict" in flags
    memo, env = {}, check_env()
    same = {name for name, argv, why in todo
            if not why and not every and unchanged(cache.get(name), argv, fingerprint, env, memo)}
    for name in same:
        e = cache[name]
        results[name] = ("same", e["wall"], e["cpu"], e["peak"], "unchanged, passed at " + e["when"])
    ran = {}

    def one(name, argv):
        ok, wall, cpu, peak, text, read, why = run(name, argv, roots)
        ran[name] = (argv, read, why)
        return ok, wall, cpu, peak, text

    # the cargo builds one after the other, never side by side: both build the voice crate, whose build
    # fetches the speech libraries, and two at once lost one (the release's machine, 2026-12-09:
    # "cannot open input file 'sherpa-onnx-c-api.lib'")
    def builds_in_turn(cargo):
        return [(name, one(name, argv)) for name, argv in cargo]

    with concurrent.futures.ThreadPoolExecutor(SIDE_BY_SIDE) as pool:
        cargo = [(name, argv) for name, argv, why in todo if not why and name not in same and name.startswith("cargo test")]
        futures = {pool.submit(builds_in_turn, cargo): None} if cargo else {}
        # the longest first (by their budgets), so the last to finish is a short one
        for name, argv, why in sorted(todo, key=lambda c: -budget(c[0])):
            if not why and name not in same and not name.startswith("cargo test"):
                futures[pool.submit(one, name, argv)] = name
        for future in concurrent.futures.as_completed(futures):
            for name, (ok, wall, cpu, peak, text) in (future.result() if futures[future] is None else [(futures[future], future.result())]):
                results[name] = ("ok" if ok else "FAIL", wall, cpu, peak, text)
    failed = 0
    unknowable = []
    print(f"{'':>6}  {'wall':>7}  {'cpu':>7}  {'budget':>7}  {'peak':>7}")
    for name, (state, wall, cpu, peak, text) in sorted(results.items(), key=lambda kv: -(kv[1][2] or kv[1][1])):
        if state == "skip":
            print(f"  skip  {name}: {text}")
            continue
        # a check's CPU (its own and all it started: tools/guard.py's measured) held to its budget, so
        # none grows slower unseen; cargo's is the compiler's on what changed, held by nothing here
        held = None if name.startswith("cargo test") or cpu is None else budget(name) * scale
        if state in ("ok", "same") and held is not None and cpu > held:
            state = "SLOW"
            text = (f"over its budget: {cpu:.1f} s of CPU, its budget {held:.1f} s ({budget(name):.0f} s on the "
                    f"budgets' PC, this machine {scale:.2f} times its time): make it faster, or say in BUDGETS why it "
                    f"needs more\n") + text
        print(f"{state:>6}  {wall:6.1f}s  {cpu if cpu is not None else 0:6.1f}s  "
              f"{held if held is not None else 0:6.0f}s  {peak if peak is not None else 0:5.0f}MB  {name}"
              + (f"  ({text})" if state == "same" else ""))
        if name in ran:
            argv, read, why = ran[name]
            if why:
                unknowable.append(f"{name} ({why})")
            cache[name] = {"argv": argv, "environment": fingerprint, "state": state, "wall": wall, "cpu": cpu,
                           "peak": peak, "when": time.strftime("%Y-%m-%d %H:%M"), "inputs": read}
        if state not in ("ok", "same"):
            failed += 1
            # the whole of what it said: a machine we cannot reach (the release's) says why only here
            print("\n".join("        " + line for line in text.strip().splitlines()))
    save_cache(cache)
    skipped = sum(1 for r in results.values() if r[0] == "skip")
    if unknowable:
        print("always run, their reads not all recorded: " + "; ".join(sorted(unknowable)))
    print(f"{len(results) - failed - skipped - len(same)} passed, {len(same)} unchanged, {failed} failed, "
          f"{skipped} skipped, {time.perf_counter() - start:.1f} s wall; reference {measured:.3f} s ({REFERENCE_S} s on the budgets' PC)")
    if failed or ("--strict" in flags and skipped):
        sys.exit(1)
    sys.exit(0)


if __name__ == "__main__":
    main()
