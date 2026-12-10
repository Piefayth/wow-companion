"""The agents' evals: real requests run against a frozen copy of the game's data,
each answer checked by code (player/research/reports/Agent harness context engineering.md).

    python -I tools/guard.py tools/eval.py capture <fixture>       freeze the game's data now as <fixture>
    python -I tools/guard.py tools/eval.py run [case ...] [--runs N] [--jobs N] [--at REV]
                                                    run the cases (all by default), N times each

A case is player/evals/cases/<name>.json (the player's data, game.DATA: cases are their real
requests):
    {"request": "what the player said", "fixture": "<fixture>", "why": "the failure it is from",
     "checks": [{"say_has": "regex"}, {"say_lacks": "regex"}, {"lua_has": "regex"}, {"lua_lacks": "regex"},
                {"tool_used": "regex"}, {"tool_unused": "regex"}, {"used_before_say": "regex"}]}
`tool_*` match each tool call as "<Name> <its input as JSON>"; regexes are case-insensitive.
A case passes a run only if every check holds, and passes only if every run passed (pass^N):
an agent right three times in four is wrong in a row of three more often than not.

Each run is the production agent (`wow-companion think`, the same flags as play) in a copy of
the repo at REV (default HEAD; `git worktree`) with the player's data as it is now beside it, its
evals/ left out so no agent reads the checks, and
LOCALAPPDATA a folder of its own: the fixture's scan archive, no companion, so nothing reaches the
game (strip asks fail at once, src/strip.rs). Edits an agent makes land in that copy and go with it.
A fixture lives in %LOCALAPPDATA%\\wow-companion\\evals\\fixtures\\<name>: the client's WTF and
Logs and AddOns copied, the scans and the game-data cache hard-linked.
Results go to player/evals/results/<when>-<rev>.json, committed with the player's data: each later
change is read against them.
"""
import concurrent.futures
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CASES = os.path.join(game.DATA, "evals", "cases")
RESULTS = os.path.join(game.DATA, "evals", "results")
HOME = os.path.join(os.environ["LOCALAPPDATA"], "wow-companion")
FIXTURES = os.path.join(HOME, "evals", "fixtures")
EXE = os.path.join(REPO, "target", "debug", "wow-companion.exe")
NO_WINDOW = 0x08000000
TIMEOUT = 900  # seconds a run may take; the slowest answer so far took 404
# what tools/ read from the companion's folder: the scan archive, and the caches of what
# they fetched (the game's tables, the Classic database), hard-linked into each run
FOLDERS = ("market", "gamedata", "farm")


def capture(name):
    client = game.need()
    out = os.path.join(FIXTURES, name)
    if os.path.exists(out):
        sys.exit(f"{out} exists: a fixture is never overwritten (cases are read against it)")
    os.makedirs(os.path.join(out, "client", "Interface"))
    shutil.copytree(os.path.join(client, "WTF", "Account"), os.path.join(out, "client", "WTF", "Account"))
    os.makedirs(os.path.join(out, "client", "Logs"))
    log = os.path.join(client, "Logs", "General.log")
    if os.path.exists(log):
        shutil.copy2(log, os.path.join(out, "client", "Logs"))
    # a copy, never a link: an agent that installs during a run writes here, not into the game
    shutil.copytree(game.addons(), os.path.join(out, "client", "Interface", "AddOns"))
    for folder in FOLDERS:
        shutil.copytree(os.path.join(HOME, folder), os.path.join(out, folder), copy_function=os.link)
    for f in ("addons.json",):
        if os.path.exists(os.path.join(HOME, f)):
            shutil.copy2(os.path.join(HOME, f), out)
    print(f"captured {out}")


def worktree(rev):
    root = tempfile.mkdtemp(prefix="wc-eval-")
    tree = os.path.join(root, "repo")
    subprocess.run(["git", "-C", REPO, "worktree", "add", "--detach", tree, rev], check=True, capture_output=True)
    shutil.copytree(game.DATA, os.path.join(tree, game.FOLDER), ignore=shutil.ignore_patterns(".git", "evals"))
    return root, tree


def local_for(root, fixture, label):
    """A LOCALAPPDATA of the run's own: the fixture's scans and files, no companion."""
    local = os.path.join(root, label)
    home = os.path.join(local, "wow-companion")
    src = os.path.join(FIXTURES, fixture)
    os.makedirs(home)
    for folder in FOLDERS:
        shutil.copytree(os.path.join(src, folder), os.path.join(home, folder), copy_function=os.link)
    for f in os.listdir(src):
        if os.path.isfile(os.path.join(src, f)):
            shutil.copy2(os.path.join(src, f), home)
    return local


def tool_calls(keep):
    calls = []
    for name in sorted(os.listdir(keep)):
        if not name.endswith(".jsonl"):
            continue
        for line in open(os.path.join(keep, name), encoding="utf-8", errors="replace"):
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if event.get("type") == "assistant":
                if not any(isinstance(c, tuple) and c[0] == "first" for c in calls):
                    calls.append(("first", event.get("message", {}).get("usage", {})))
                for part in event.get("message", {}).get("content", []):
                    if part.get("type") == "tool_use" and part.get("name") != "StructuredOutput":
                        calls.append(f"{part.get('name')} {json.dumps(part.get('input'), ensure_ascii=False)}")
            elif event.get("type") == "result":
                calls.append(("result", event))
    return calls


def grade(checks, answer, calls):
    say, lua = answer.get("say") or "", answer.get("lua") or ""
    tools = [c for c in calls if isinstance(c, str)]
    failed = []
    for check in checks:
        (kind, pattern), = check.items()
        hit = lambda text: re.search(pattern, text, re.I | re.S) is not None
        ok = {
            "say_has": lambda: hit(say), "say_lacks": lambda: not hit(say),
            "lua_has": lambda: hit(lua), "lua_lacks": lambda: not hit(lua),
            "tool_used": lambda: any(map(hit, tools)), "tool_unused": lambda: not any(map(hit, tools)),
            # the agent's answer is its last act, so any call matching came before it
            "used_before_say": lambda: any(map(hit, tools)),
        }[kind]()
        if not ok:
            failed.append(check)
    return failed


def one(case, n, root, tree, addons_of):
    label = f"{case['name']}-{n}"
    local = local_for(root, case["fixture"], label)
    keep = os.path.join(root, "keep", label)
    env = dict(os.environ, LOCALAPPDATA=local, WOW_COMPANION_SOURCE_EXE=os.path.join(tree, "wow-companion.exe"))
    started = time.time()
    # its output to a file, never a pipe: a process the agent started inherits the pipe
    # and held a run open three hours after its answer, until it ended
    # (bear-shoulders-gearquest's `find /`, 2026-11-29); the run is over when think exits
    log = os.path.join(root, f"{label}.out")
    with open(log, "w", encoding="utf-8") as sink:
        proc = subprocess.Popen([EXE, "think", addons_of(case["fixture"]), case["request"], keep], env=env,
                                stdout=sink, stderr=subprocess.STDOUT, creationflags=NO_WINDOW)
        try:
            proc.wait(timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            subprocess.run(["taskkill", "/T", "/F", "/PID", str(proc.pid)], capture_output=True)
            proc.wait()
    seconds = time.time() - started
    out = open(log, encoding="utf-8", errors="replace").read()
    try:
        answer = json.load(open(os.path.join(keep, "answer.json"), encoding="utf-8"))
    except (OSError, ValueError):
        return {"run": n, "passed": False, "error": out[-800:], "seconds": round(seconds)}
    calls = tool_calls(keep)
    result = next((c[1] for c in calls if isinstance(c, tuple) and c[0] == "result"), {})
    failed = grade(case["checks"], answer, calls)
    # what the first turn starts with: the rules, files and tools every request carries
    usage = next((c[1] for c in calls if isinstance(c, tuple) and c[0] == "first"), {})
    return {"run": n, "passed": not failed, "failed": failed, "say": answer.get("say", "")[:600],
            "tools": [c[:200] for c in calls if isinstance(c, str)], "seconds": round(seconds),
            "turns": result.get("num_turns"),
            "prefix_tokens": (usage.get("input_tokens") or 0) + (usage.get("cache_read_input_tokens") or 0)
            + (usage.get("cache_creation_input_tokens") or 0),
            "context": answer.get("tokens"), "keep": keep}


def run(names, runs, jobs, rev):
    cases = []
    for f in sorted(os.listdir(CASES)):
        if f.endswith(".json") and (not names or f[:-5] in names):
            case = json.load(open(os.path.join(CASES, f), encoding="utf-8"))
            case["name"] = f[:-5]
            cases.append(case)
    if not cases:
        sys.exit("no cases")
    sha = subprocess.run(["git", "-C", REPO, "rev-parse", "--short", rev], capture_output=True, text=True).stdout.strip()
    root, tree = worktree(rev)
    addons_of = lambda fixture: os.path.join(FIXTURES, fixture, "client", "Interface", "AddOns")
    print(f"{len(cases)} cases x {runs} at {sha}, {jobs} at once, in {root}", flush=True)
    out = {c["name"]: [] for c in cases}
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        futures = {pool.submit(one, c, n, root, tree, addons_of): c["name"] for c in cases for n in range(1, runs + 1)}
        for future in concurrent.futures.as_completed(futures):
            name = futures[future]
            r = future.result()
            out[name].append(r)
            print(f"  {name} run {r['run']}: {'pass' if r['passed'] else 'FAIL'} ({r['seconds']} s)", flush=True)
    subprocess.run(["git", "-C", REPO, "worktree", "remove", "--force", tree], capture_output=True)
    summary = {name: {"passed": all(r["passed"] for r in rs), "runs_passed": sum(r["passed"] for r in rs),
                      "runs": len(rs), "runs_detail": sorted(rs, key=lambda r: r["run"])} for name, rs in out.items()}
    record = {"rev": sha, "when": time.strftime("%Y-%m-%d %H:%M"), "runs": runs, "cases": summary}
    os.makedirs(RESULTS, exist_ok=True)
    path = os.path.join(RESULTS, f"{time.strftime('%Y%m%d-%H%M')}-{sha}.json")
    json.dump(record, open(path, "w", encoding="utf-8"), indent=1, ensure_ascii=False)
    print()
    for name, s in summary.items():
        tokens = [r.get("prefix_tokens") for r in s["runs_detail"] if r.get("prefix_tokens")]
        print(f"{'pass' if s['passed'] else 'FAIL'}  {s['runs_passed']}/{s['runs']}  {name}"
              + (f"  (~{min(tokens)} tokens in)" if tokens else ""))
    print(f"\n{sum(s['passed'] for s in summary.values())}/{len(summary)} cases pass^{runs}; {path}")
    print(f"each run's stream is kept in {root}\\keep")


def main(argv):
    if argv[:1] == ["capture"] and len(argv) == 2:
        return capture(argv[1])
    if argv[:1] == ["run"]:
        args, names, runs, jobs, rev = argv[1:], [], 3, 3, "HEAD"
        while args:
            a = args.pop(0)
            if a == "--runs":
                runs = int(args.pop(0))
            elif a == "--jobs":
                jobs = int(args.pop(0))
            elif a == "--at":
                rev = args.pop(0)
            else:
                names.append(a)
        return run(names, runs, jobs, rev)
    sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
