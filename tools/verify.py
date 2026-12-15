"""Plan and run the repository checks under guard.py. Suite IDs are relative to tools/."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

import guard
import inputs
import timing

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
CACHE = ROOT / "target" / "verify"
WORKERS = int(os.environ.get("WC_TEST_WORKERS", "3"))
TIMEOUT_S = 900
DEFAULT_BUDGET_S = 10
BUDGETS = {
    "test_checklist_window": 325,
    "test_checklist": 135,
    "test_walkmaps": 22,
    "test_walk": 55,
    "test_nav_stability": 55,
    "test_arrow": 35,
    "test_auction_counter": 50,
    "test_data_coverage": 45,
    "test_checkpoint": 20,
    "test_harvest": 15,
    "test_jobs": 15,
    "test_book": 15,
    "test_compendium_cow_cache": 15,
    "test_presence_batch": 15,
    "test_profession_spells": 20,
    "test_offline_ui": 110,
    "test_wowsim": 20,
    "test_wowsim_e2e": 30,
    "test_wowsim_stability": 30,
    "test_wowsim_fidelity": 20,
    "test_wowsim_thirdparty": 45,
    "test_wowsim_storyboard": 90,
    "test_fullstack_sim": 30,
    "test_ui_design": 45,
}


def suites(stems):
    ids = []
    for stem in stems.split():
        prefix, _, name = stem.rpartition("/")
        ids.append((prefix + "/" if prefix else "") + "test_" + name + ".py")
    if len(ids) != len(set(ids)):
        raise ValueError(f"duplicate suites: {ids}")
    return set(ids)


COMMON = suites("""
        agent_ergonomics api_surface claude_index game_data guard inputs load_all luagame requirements
        shipped_no_fund verify
    """)
COMPANION_BOOT = {name + ".py" for name in (HERE / "companion_boot.txt").read_text().split()}
BASE = {
    "common": set(),
    "compendium": suites("""
        book chart checklist checklist_window checkpoint claim_zones combatlog compendium_chart_mouse
        compendium_cow_cache compendium_dev_load compendium_find_input compendium_foundations
        compendium_layout compendium_models compendium_mouse_commands compendium_mouse_map
        compendium_pad_read compendium_pad_sections compendium_passive_facts compendium_precompute
        compendium_priority_live compendium_providers compendium_quotes compendium_recent
        compendium_row_input compendium_spells compendium_trail compendium_wave3 creature_map
        data_coverage drop_geography eglink_gaps eglink_pack harvest harvest_archive harvest_mode loot lootdata map_look
        map_overlays npc_identity pack_publish places_fusion places_pack places_truth plates
        presence_batch profession_spells record_off sim_places soft_cone spells_pack terrain_publish
    """),
    "agent": COMPANION_BOOT | suites("""
        agent_panel agent_usage bar_step combat_window conversation_mouse_focus dynamic_tabs export impact
        jobs link_receipts preview preview_lock preview_session providers sandbox saveguard startup_clock
        stream_channel transcript_live triage usage_hover window_frames wowsim_fidelity wowsim_thirdparty
    """),
    "nav": suites("""
        approach arrow arrow_display arrow_incidents crown fieldlap nav/itineraries nav/terrain
        nav_corpse nav_stability npc_guides passages plan route service_approach thunder_bluff travel walk walkmaps
    """),
    "market": suites("""
        auction_catalogue auction_counter auction_house auction_plan auction_safety auctions
        bags_evaluate bags_full bags_swap counter_buy_mouse crafts errand_kinds errands_house errands_route
        errands_row_input farm houselog item_asks item_card items mail_places mailbox market_pages
        market_planner market_price market_scan money_words post purchase reads saves scans
        selection_leaves stats tool_page_waits
    """),
    "motion": suites("""
        background bars_layout chat_motion controller_mouse_parity input_parity lamp_scale motion_core
        mouse_buttons mouse_controls nav offline_ui page_chrome return_focus sc_collections simplecontroller tabs
        window_cross
    """),
    "mcp": set(),
}
EXTRA = {
    "common": set(),
    "compendium": suites("""
        agent_panel combat_window startup_clock items nav window_cross page_chrome npc_guides crown
    """),
    "agent": suites("""
        chat_motion controller_mouse_parity mouse_controls tabs return_focus page_chrome window_cross
        compendium_providers compendium_quotes
    """),
    "nav": suites("""
        nav terrain_publish checklist creature_map compendium_precompute compendium_providers
        errands_route agent_panel
    """),
    "market": suites("""
        chart compendium_quotes compendium_providers presence_batch agent_panel input_parity
        mouse_buttons page_chrome window_cross
    """),
    "motion": suites("""
        agent_panel combat_window window_frames transcript_live dynamic_tabs checklist_window
        auction_counter bags_full errands_route mail_places arrow_display
    """),
    "mcp": suites("""
        agent_panel link_receipts sandbox export jobs stream_channel compendium_providers
        compendium_precompute presence_batch items harvest combatlog crafts farm market_price
        market_scan auctions scans money_words saves errand_kinds errands_route arrow
    """),
}

PRIVATE = {"test_arrow_incidents.py": "ArrowIncidents.lua", "test_fieldlap.py": "FieldLap.lua"}
WC_DEV = ROOT / "crates/wc-dev/target/release" / ("wc-dev.exe" if os.name == "nt" else "wc-dev")
DEV_BUILD = "cargo.py build --manifest-path crates/wc-dev/Cargo.toml -j 2 --locked --release"
LINT = ("wc-dev lint",)
RUST = {
    "workspace": "cargo.py test -j 2 --no-default-features --workspace --locked --quiet",
    "wc-dev tests": "cargo.py test --manifest-path crates/wc-dev/Cargo.toml -j 2 --release --locked --quiet",
    "setup": "cargo.py test --manifest-path crates/setup/Cargo.toml -j 2 --locked --quiet",
}
PREPARE = {
    "wc-dev lint": DEV_BUILD,
    "test_impact.py": DEV_BUILD,
    "test_travel.py": "data/eglink_pack.py combined",
    "test_fullstack_sim.py": "cargo.py build -j 2 --locked --bin wow-companion --no-default-features",
}
UNCACHED = RUST.keys() | set(PREPARE.values()) | set(LINT) | {"test_impact.py"}
# The direct entry points also support random exploration. Fix the schedule for reuse here.
SEEDS = {name: [str(count), "71346"] for count, stems in [
    (300, "book chart checklist market_price nav purchase reads"), (400, "post"),
    (40, "checklist_window"), (6, "checkpoint"),
] for name in suites(stems)}
SEEDS["test_saveguard.py"] = ["71346"]


def discover(folder=HERE):
    return sorted(p.relative_to(folder).as_posix() for p in folder.rglob("*.py")
                  if p.is_file() and p.name.startswith("test_") and p.suffix == ".py")


def validate(files):
    owned = list(COMMON) + [name for group in BASE.values() for name in group]
    if (len(owned) != len(set(owned)) or len(files) != len(set(files))
            or any(EXTRA[a] & (BASE[a] | COMMON) for a in BASE)):
        raise ValueError("duplicate suite ID")
    missing = (set(owned) | set.union(*EXTRA.values()) | (PREPARE.keys() - set(LINT)) | PRIVATE.keys() | SEEDS.keys()) - set(files)
    unknown = set(files) - set(owned)
    if missing or unknown:
        raise ValueError(f"missing {sorted(missing)}, unmapped {sorted(unknown)}")


def plan(areas, files, private=(), dependents=()):
    validate(files)
    if not areas or len(areas) != len(set(areas)) or set(areas) - (BASE.keys() | {"all"}):
        raise ValueError(f"empty, duplicate or unknown areas: {areas}")
    selected = set(files) if "all" in areas else COMMON.union(*(BASE[a] | EXTRA[a] for a in areas))
    if len(dependents) != len(set(dependents)):
        raise ValueError("duplicate dependent suite")
    selected.update(dependents)
    if not selected or selected - set(files):
        raise ValueError("empty plan or unknown suite")
    excluded = (selected & PRIVATE.keys()) - set(private)
    checks = sorted(selected - excluded) + list(LINT) + ["workspace"]
    if "all" in areas:
        checks.extend(["wc-dev tests", "setup"])
    prep = dict.fromkeys(cmd for name, cmd in PREPARE.items() if name in checks)
    return [*prep, *checks], sorted(excluded)


C, A, N, M, O, P = "compendium", "agent", "nav", "market", "motion", "mcp"
ALL = {"all"}


def areas_for(path):
    path = path.replace("\\", "/")
    root, _, tail = path.partition("/")
    folder, _, file = tail.partition("/")
    if root == "tools":
        if folder == "nav":
            return {N, C}
        if folder == "wowsim":
            if file == "compendium.py":
                return {C}
            if file == "market.py":
                return {M, P, O}
            if file == "window.py":
                return {A, P, O}
            return {A, P, M, O, C}
        if Path(tail).name.startswith("test_") and tail.endswith(".py"):
            return {a for a in BASE if tail in BASE[a] | EXTRA[a]} or ALL
        if folder == "data" or tail in {"harvest.py", "combatlog.py"} or (
                not file and tail.startswith("places_") and tail.endswith(".py")):
            return {C, M, P, N}
        if tail in {"spells_pack.py", "pack_publish.py"}:
            return {C}
        if tail in {"panel_contract.txt", "preview.py", "agent_usage.py", "shot.ps1"}:
            return {A, P}
        if tail in {"harness_arrow.py", "harness_walk.py", "arrow_follow.py", "plan_replay.py",
                    "audit_npc_guides.py", "audit_service_approach.py"}:
            return {N}
        if tail in {"items.py", "itemdb.py", "item_availability.py"}:
            return {M, P, C}
        if tail in {"market.py", "auctions.py", "auction_catalogue.py", "scan_math.py", "scans.py",
                    "farm.py", "crafts.py", "recipes.py", "plan.py", "journal.py", "saves.py"}:
            return {M, P}
        if folder == "art" or tail == "window_cross.py":
            return {O}
    if root == "addon":
        if folder.startswith("Harvest"):
            return {C, N}
        if folder.startswith("Compendium_"):
            return {C, N, M, P}
        if folder.startswith("SimpleController"):
            return {O}
        if folder.startswith("WowCompanion_Walk"):
            return {N, C}
        if folder == "WowCompanion" and file in {
                "Motion.lua", "Nav.lua", "Row.lua", "Rows.lua", "PageChrome.lua", "ScrollBar.lua",
                "Style.lua", "Tap.lua", "ToolMouse.lua", "ToolPage.lua", "Typing.lua"}:
            return {O, C, A, M}
        return {
            "WowCompanion_Loot": {C}, "WowCompanion_Agent": {A, P, O}, "WowCompanion_Link": {A, P},
            "WowCompanion_Mailbox": {A, P}, "WowCompanion_Nav": {N}, "WowCompanion_Pins": {N},
            "WowCompanion_Travel": {N, M}, "WowCompanion_Market": {M, P}, "WowCompanion_Bags": {M, P, O},
            "WowCompanion_Errands": {M, P, O, N}, "WowCompanion_Items": {M, P, C},
        }.get(folder, ALL)
    if root in {"agent", "tests"}:
        return {A, P}
    if root == "src":
        if tail == "mcp/live.rs" or tail.startswith("mcp/live/"):
            return {A, P, N, M}
        if tail == "mcp/python.rs":
            return {A, P, M, C}
        if tail == "compendium.rs":
            return {A, P, C}
        if folder in {"mcp", "agent", "stream"} or tail in {"agent.rs", "context.rs", "mcp.rs"}:
            return {A, P}
    return ALL


def changed(paths):
    areas = set().union(*(areas_for(path) for path in paths))
    return ALL if "all" in areas else areas


def changed_paths(base):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=ROOT).decode("utf-8", "surrogateescape")
    # Showing deletes and adds also covers both sides of every rename.
    ref = git("merge-base", "HEAD", base).strip() if base else "HEAD"
    paths = git("diff", "--no-renames", "--name-only", "-z", "--cached", ref, "--")
    paths += git("diff", "--no-renames", "--name-only", "-z", "--")
    paths += git("ls-files", "--others", "--exclude-standard", "-z")
    return set(paths.split("\0")) - {""}


def command(name):
    if name in LINT:
        return [str(WC_DEV), "lint"]
    script, *args = RUST.get(name, name).split()
    return guard.child() + [str(HERE / script), *args, *SEEDS.get(name, ())]


def check_env():
    """The environment every check is given."""
    env = dict(os.environ)
    env.pop("WOW_COMPANION_SOURCE_EXE", None)
    env.pop("WOW_COMPANION_WATCH_SOURCE", None)
    env.pop(inputs.ENV, None)
    env["WC_TEST_WORKERS"] = "1"
    return env


def environment():
    """(the folders of the interpreter and its packages, one fingerprint of them): a read under those is
    this fingerprint's, not hashed file by file (an extension module's load is no read Python records)."""
    import importlib.metadata
    dists = list(importlib.metadata.distributions())
    roots = {os.path.normcase(os.path.abspath(p)) for p in (sys.prefix, sys.base_prefix, sys.exec_prefix)}
    roots |= {os.path.normcase(os.path.abspath(str(d.locate_file("")))) for d in dists}
    said = repr((sys.version, sys.executable, sorted((d.metadata["Name"] or "", d.version) for d in dists)))
    return sorted(roots), hashlib.sha1(said.encode()).hexdigest()


def unchanged(entry, argv, fingerprint, env, memo):
    """Whether a check's last run passed and every input it read is as it was then."""
    return bool(entry and entry.get("state") == "ok" and entry.get("inputs") and entry["argv"] == argv
                and entry["environment"] == fingerprint and inputs.changed(entry["inputs"], env, memo) is None)


def scratch():
    CACHE.mkdir(parents=True, exist_ok=True)
    return tempfile.TemporaryDirectory(dir=CACHE, prefix="run-")


def run(name, argv, roots, folder):
    env = check_env()
    record = name not in UNCACHED
    if record:
        records = Path(folder) / name
        records.mkdir(parents=True)
        env[inputs.ENV] = str(records)
        argv = inputs.python_child(argv)
    code, text, wall, cpu, peak, processes = guard.measured(argv, cwd=ROOT, env=env, timeout=TIMEOUT_S)
    if code is None:
        text += f"\ntimed out after {TIMEOUT_S} s"
    read, why = inputs.fingerprints(records, processes, roots, {}) if record and code == 0 else (None, None)
    return code == 0, wall, cpu, peak, text, read, why


def cache_path(name, argv, fingerprint):
    key = json.dumps([name, argv, fingerprint, os.getenv("WC_TIMING")]).encode()
    return CACHE / (hashlib.sha256(key).hexdigest() + ".json")


def cached(path):
    if not path.exists():
        return None
    try:
        with guard.locked(path):
            return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def publish(path, folder, result):
    stage = Path(folder) / path.name
    stage.write_text(json.dumps(result), encoding="utf-8")
    with guard.locked(path):
        os.replace(stage, path)


def schedule(checks, one):
    """Run shared preparation once. Independent failures never suppress other results."""
    results = {}
    jobs = [name for name in checks if name not in RUST and name not in PREPARE.values()]
    for name, prep in PREPARE.items():
        if name in jobs:
            if prep not in results:
                results[prep] = one(prep)
            if results[prep] == "FAIL":
                jobs.remove(name)
                results[name] = "blocked"
    with ThreadPoolExecutor(WORKERS) as pool:
        jobs.sort(key=lambda name: -budget(name))
        futures = {name: pool.submit(one, name) for name in jobs}
        for name, future in futures.items():
            results[name] = future.result()
    for name in RUST:
        if name in checks:
            results[name] = one(name)
    return results


def budget(name):
    return BUDGETS.get(Path(name.split()[0]).stem, DEFAULT_BUDGET_S)


def execute(checks, strict):
    import game
    import luagame
    if not shutil.which("cargo"):
        sys.exit("Cargo is required")
    if not game.UI_SOURCE:
        sys.exit(game.UI_SOURCE_MISSING)
    if luagame._source_commit() != "733304ddcbc8d5253be566457fd2e95f59985d76":
        sys.exit("Expected the pinned UI source revision from .github/workflows/ci.yml")
    missing = game.lacking() + [p for p in ("numpy", "scipy") if not importlib.util.find_spec(p)]
    if missing:
        sys.exit(f"Install tools/requirements-dev.txt, missing {missing}")
    roots, fingerprint = environment()
    env = check_env()

    def one(name):
        argv = command(name)
        path = cache_path(name, argv, fingerprint)
        entry = None if strict or name in UNCACHED else cached(path)
        if unchanged(entry, argv, fingerprint, env, {}):
            print(f"same {name} passed at {entry['when']} ({entry['wall']:.2f}s wall, "
                  f"{entry['cpu']}s CPU, {entry['peak']} MB)", flush=True)
            return "same"
        ok, wall, cpu, peak, text, read, why = run(name, argv, roots, folder)
        held = None if name in UNCACHED else budget(name)
        if ok and held and cpu is not None and cpu > held:
            ok = not timing.over(f"{name} {cpu:.2f}s CPU exceeds {held}s")
        state = "ok" if ok else "FAIL"
        if read and ok:
            publish(path, folder, dict(argv=argv, environment=fingerprint, state=state, inputs=read,
                                       wall=wall, cpu=cpu, peak=peak, when=time.strftime("%Y-%m-%d %H:%M")))
        elif name not in UNCACHED:
            with guard.locked(path):
                path.unlink(missing_ok=True)
        print(f"{state:4} {name} {wall:.2f}s wall, {cpu or 0:.2f}s CPU, "
              f"{held or '-'}s budget, {peak or 0:.0f} MB peak" + (f" (uncached: {why})" if why else ""), flush=True)
        if not ok or env.get("WC_TIMING") == "report":
            print(text.rstrip(), flush=True)
        return state

    with scratch() as folder:
        return schedule(checks, one)


def main():
    import game
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("areas", nargs="*", help=" | ".join([*BASE, "all"]))
    parser.add_argument("--changed", action="store_true")
    parser.add_argument("--base", help="compare with the merge base of this ref and HEAD")
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--strict", action="store_true", help="force fresh results")
    args = parser.parse_args()
    if args.changed and args.areas or args.base and not args.changed:
        parser.error("choose areas or --changed [--base REF]")
    files = discover()
    private = {name for name, filename in PRIVATE.items()
               if (Path(game.DATA) / "addons/WowCompanion_Preferences" / filename).is_file()}
    areas = args.areas
    reason = "requested"
    dependents = set()
    if args.changed:
        base = args.base
        if not base and os.getenv("GITHUB_BASE_REF"):
            base = "origin/" + os.environ["GITHUB_BASE_REF"]
        try:
            paths = changed_paths(base)
            areas = changed(paths)
            reason = f"{len(paths)} changed paths"
        except subprocess.CalledProcessError:
            areas, reason = ALL, "invalid comparison base"
        if areas and areas != ALL:
            _, fingerprint = environment()
            env, memo = check_env(), {}
            for name in files:
                entry = cached(cache_path(name, command(name), fingerprint))
                if entry and inputs.changed(entry["inputs"], env, memo):
                    dependents.add(name)
    try:
        checks, excluded = plan(areas, files, private, dependents)
    except ValueError as error:
        parser.error(str(error))
    print(f"{reason}: {', '.join(sorted(areas))}, {len(files)} discovered, "
          f"{len(checks)} eligible, {len(excluded)} excluded")
    for name in excluded:
        print(f"{name}: out of public scope")
    for name in checks:
        print(" ", RUST.get(name, name), *SEEDS.get(name, ()))
    if args.plan:
        return 0
    guard.contain(total_gb=8)
    start = time.perf_counter()
    results = execute(checks, args.strict)
    for name, state in results.items():
        if state == "blocked":
            print(f"blocked {name} by {PREPARE[name]}")
    counts = list(results.values())
    print(", ".join(f"{counts.count(state)} {state}" for state in ("ok", "same", "FAIL", "blocked"))
          + f", {len(excluded)} out of public scope, {time.perf_counter()-start:.1f}s wall")
    return int(any(state not in {"ok", "same"} for state in counts))


if __name__ == "__main__":
    sys.exit(main())
