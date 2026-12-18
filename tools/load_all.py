"""Time a /reload of our loadable addons on this PC's real saves (for developers only).
Lua 5.1 as the client's (luagame), on a broad
stand-in of the game: every function and frame method the client has answers (nothing, unless this
stand-in keeps it), so what runs is our code as it runs at a reload, not the game's answers. The maps
answer from the client's own tables (UiMap and UiMapAssignment: every map's name,
parent, type, size and place in the world), so what waits on the game's maps (other players' records
put on their zones, the walking maps) runs as in the game.

    python -I tools/guard.py tools/load_all.py [--open [nearby]] [--search WORDS] [--thing KEY [--heat]] [--repo] [--frames N] [--character Name-Realm] [--all] [--keep ADDON] [--again [Addon/File.lua ...]]

WoWSim checks each eager addon's required chain before running any files. Required addons load
first. Optional dependencies order addons already selected. Each addon runs its files, restores
account and character saves from WTF and receives ADDON_LOADED. Then PLAYER_LOGIN, PLAYER_ENTERING_WORLD as a reload (Harvest's calendar known),
and N frames (default 3600, a minute at 60 a second) of every shown frame's OnUpdate and the timers
due, the game's clock 1/60 s a frame. --repo (implicit with --again) loads this checkout's addons over the installed copies
(a change measured before it is installed). --open opens the Companion window on the Compendium tab after
the first frame (--open nearby on its Nearby; --search WORDS on Home, those words asked; --thing KEY on that
thing's page, "npc:11737", its map watched each frame: what it draws, in the look picked or another, the stars,
the heat map with --heat on, what it says it still works out, the frames to each; --keep Harvest_Checklist
twice in a row is two reloads. After the frames, --again requests our on-demand addons through the
same loader and runs each loaded file of ours (or those named) a second time as
`wow-companion dev-load` does, through Link.lua's own dev_load, and says what each one's
second run raised, then a second of frames, and what the window is after: what a builder's preview of that
file meets). CPU timings are diagnostic. An instruction watchdog reports hangs.
The gate compares each load, event and handler, plus frame totals and peaks on fixed saves. Errors are counted per
addon and the first few said: the stand-in answers nothing, so a nil the game would have answered
is expected; what this looks for is time and memory.

By default request the Companion, Simple Controller, Harvest and data packs. --all includes
other authors' addons. Required dependencies of either selection may load too.
"""
import gc
import glob
from functools import cache
import os
from pathlib import Path
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import luagame  # noqa: E402

import work_budget  # noqa: E402

# Preserve the original 3 s per-call hang guard at the gate's frozen Lua 5.1 rate.
WATCHDOG = 3 * 1000 * work_budget.INSTR_PER_MS
SAMPLE_INTERVAL = 20000
# the Lua heap it may hold, MB: past it the run stops (a runaway once took the PC's memory, and the game's with it)
HEAP_LIMIT_MB = 2500
# where --keep keeps an addon's saves between runs (this checkout's, never the game's)
KEPT = os.path.join(luagame.ROOT, "target", "load_all")
OURS = re.compile(r"^(WowCompanion|Harvest|SimpleController|Compendium_)")

STAND_IN = (Path(luagame.ROOT) / "crates/wowsim-core/tests/addons/load_all/stand_in.lua").read_text(encoding="utf8")


def client_maps(lua):
    """The game's maps from the client's tables (UiMap and UiMapAssignment): each
    map's name, parent and type, and the region its whole lies on (its one assignment spanning the
    map, UiMin 0,0 to UiMax 1,1); none when the tables cannot be had."""
    out = {}
    try:
        maps, whole = game.db2_table("UiMap"), game.db2_table("UiMapAssignment")
    except (OSError, RuntimeError, SystemExit) as e:
        print(f"the client's map tables could not be had ({e}): no map but the one stood on answers")
        return lua.table()
    for r in maps:
        out[int(r["ID"])] = {"name": r["Name_lang"], "parent": int(r["ParentUiMapID"]), "type": int(r["Type"])}
    spans = {}
    for a in whole:
        if [float(a[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")] == [0, 0, 1, 1]:
            spans.setdefault(int(a["UiMapID"]), []).append(a)
    for m, rows in spans.items():
        # a map with floors has an assignment a floor: the first in the client's order stands for it
        a = min(rows, key=lambda r: int(r["OrderIndex"]))
        if m in out:
            out[m].update(inst=int(a["MapID"]), bottom=float(a["Region_0"]), right=float(a["Region_1"]),
                          top=float(a["Region_3"]), left=float(a["Region_4"]))
    return lua.table_from({m: lua.table_from(u) for m, u in out.items()})


def page_faults():
    """A function giving this process's page faults so far (Windows; 0 elsewhere): a call's time
    spent having its new memory mapped is the system's, not its Lua's."""
    if os.name != "nt":
        return lambda: 0
    import ctypes
    from ctypes import wintypes

    class Counters(ctypes.Structure):
        _fields_ = [("cb", wintypes.DWORD), ("PageFaultCount", wintypes.DWORD)] + [
            (n, ctypes.c_size_t) for n in ("PeakWorkingSetSize", "WorkingSetSize", "QuotaPeakPagedPoolUsage",
                                          "QuotaPagedPoolUsage", "QuotaPeakNonPagedPoolUsage", "QuotaNonPagedPoolUsage",
                                          "PagefileUsage", "PeakPagefileUsage")]
    c = Counters()
    c.cb = ctypes.sizeof(c)
    get = ctypes.windll.psapi.GetProcessMemoryInfo
    me = ctypes.windll.kernel32.GetCurrentProcess()

    def faults():
        get(me, ctypes.byref(c), c.cb)
        return c.PageFaultCount
    return faults


@cache
def blizzard_globals():
    """{name: "function" | "table"}: the globals Blizzard's own Lua defines (its UI source)."""
    out = {}
    if not game.UI_SOURCE:
        sys.exit(game.UI_SOURCE_MISSING)
    fn = re.compile(r"^function\s+([A-Za-z_]\w*)\s*\(", re.M)
    tab = re.compile(r"^([A-Za-z_]\w*)\s*=\s*(\{|CreateFromMixins|Mixin\(|CreateAndInitFromMixin)", re.M)
    for path in glob.glob(os.path.join(game.UI_SOURCE, "Interface", "**", "*.lua"), recursive=True):
        text = open(path, encoding="utf-8", errors="replace").read()
        for m in tab.finditer(text):
            out.setdefault(m.group(1), "table")
        for m in fn.finditer(text):
            out[m.group(1)] = "function"
    return out


def tocs(folder):
    """Read the installed TOCs, preserving dependency declarations in file order."""
    def names(value):
        return [n.strip() for n in value.split(",") if n.strip()]

    out = {}
    for d in sorted(os.listdir(folder)):
        toc = os.path.join(folder, d, d + ".toc")
        if not os.path.isfile(toc):
            continue
        meta, files, required, optional = {}, [], [], []
        for line in open(toc, encoding="utf-8-sig", errors="replace"):
            line = line.strip()
            m = re.match(r"^##\s*([\w-]+)\s*:\s*(.*)$", line)
            if m:
                key, value = m.group(1), m.group(2).strip()
                meta[key] = value
                if key == "RequiredDeps" or key.startswith("Dep"):
                    required.extend(names(value))
                elif key == "OptionalDeps":
                    optional.extend(names(value))
            elif line and not line.startswith("#"):
                files.append(line.replace("\\", os.sep))

        out[d] = {"path": os.path.join(folder, d), "meta": meta, "files": files,
                  "requires": required, "optional": optional, "saved": names(meta.get("SavedVariables", "")),
                  "perChar": names(meta.get("SavedVariablesPerCharacter", ""))}
    return out


def enabled(addons, character_dir):
    states = {}
    path = os.path.join(character_dir, "AddOns.txt")
    if os.path.exists(path):
        for line in open(path, encoding="utf-8", errors="replace"):
            m = re.match(r"^([^:]+):\s*(\w+)", line.strip())
            if m:
                states[m.group(1)] = m.group(2) == "enabled"
    for name, a in addons.items():
        a["enabled"] = states.get(name)


def addon_loader(lua, addons, files, event):
    """Install WoWSim's C_AddOns. A reload skips refused roots and runs the rest in order."""
    specs = {name: {k: a.get(k) for k in ("meta", "requires", "optional", "enabled")}
             for name, a in addons.items()}
    plan = luagame.addon_loader(lua, specs, files, event)

    def load(roots, demand=False):
        step, problem = plan(lua.table_from(roots), demand)
        if problem:
            print("Unavailable addon:", problem)
        return iter(step, None)
    return load


DRIVE = (Path(luagame.ROOT) / "crates/wowsim-core/tests/addons/load_all/drive.lua").read_text(encoding="utf8")


def install_driver(lua):
    work_budget.install_clock(lua, lua.execute(DRIVE), SAMPLE_INTERVAL)


# What the session holds, asked through our own functions: what a file run a second time must leave as it
# was. Its listeners (frames' events with a handler, OnUpdates running, hooks, the bus's listeners), the
# Companion window (the same frame, its tabs, each chosen by ShowTab, a tab added again kept one tab), and
# the registries (Link's handlers and slash words, the modules, the capabilities, the tabs' openers, the
# export's sections, the saves the guard counts), each reached through a probe put in once.
DEVCHECK = (Path(luagame.ROOT) / "crates/wowsim-core/tests/addons/load_all/devcheck.lua").read_text(encoding="utf8")
# Where dev-load reads what it refuses (src/dev_load.rs): written by a whole --again run, never by hand.
REFUSED = os.path.join(luagame.ROOT, "tools", "dev_load_refused.txt")
PRIVATE = "its addon's private table"

# Capture the game's globals before the addons load. Snapshot the contents of the tables they
# publish immediately around each rerun, before a timer or a probe can change them. Compare
# fields, so rebuilding identical constants or refreshing a file's functions is fine. A frame
# is a handle; its simulated internals belong to the stand-in.
PUBLISHED = (Path(luagame.ROOT) / "crates/wowsim-core/tests/addons/load_all/published.lua").read_text(encoding="utf8")


def again(lua, addons, load, tick, only, snapshot):
    """--again: every loaded file of ours (or only those named, "Addon/File.lua") run a second time, in
    load order, as `wow-companion dev-load` runs it (Link.lua's dev_load block, the real one), each
    followed by a few frames and the session asked again (DEVCHECK): a file whose second run raised an
    error or left anything other than it was is broken. A file that uses its addon's private table is not
    sendable (the game hands that table only to the addon's own load). A whole run writes both lists to
    REFUSED, which dev-load refuses; any broken file fails the run. -> the number of broken files."""
    ours = {n for n in addons if os.path.isdir(os.path.join(luagame.ROOT, "addon", n))}
    names = [n for n in load(sorted(ours), demand=True) if n in ours]
    link = open(os.path.join(luagame.ROOT, "addon", "WowCompanion_Link", "Link.lua"), encoding="utf-8").read()
    lua.execute("local handlers={}\n" + re.search(r"(?s)-- dev_load >>>.*?\n(.*?)-- <<< dev_load", link).group(1) + "\nDEV_LOAD_AGAIN = runFile")
    again_ = lua.eval(r"""function(path, text)
        local fn, problem = loadstring(text, "@Interface\\AddOns\\" .. path:gsub("/", "\\"))
        if not fn then return "x1 " .. tostring(problem) end
        local errors = ScriptErrorsFrame and ScriptErrorsFrame.errorData or {}
        local from = #errors
        -- The calls made by this check are not gameplay timing samples. Leave the accumulated
        -- measurements in place so losing them is still observable.
        local perf = WC.Perf
        local measure = perf and perf.Call
        local function call(_, fn, ...) return pcall(fn, ...) end
        if measure then perf.Call = call end
        local ok, err = pcall(DEV_LOAD_AGAIN, fn, path:match("^[^/]+"))
        if measure and perf.Call == call then perf.Call = measure end
        if not ok then return "x1 " .. tostring(err) end
        if #errors > from then return "x1 " .. tostring(errors[from+1].message) end
    end
""")
    lua.execute(DEVCHECK)
    for _ in range(2):
        tick(1 / 60)
    sig = lambda: list(lua.eval("DEVCHECK_SIG()").values())  # noqa: E731
    was = sig()
    if only:
        print("the session asked before: " + " | ".join(was)[:3000])
    print("every file of ours run again (wow-companion dev-load), the session asked after each:")
    ran, refused, broken = 0, [], []
    missing = set(only)
    for name in names:
        a = addons[name]
        for rel in a["files"]:
            path = os.path.join(a["path"], rel)
            file = name + "/" + rel.replace("\\", "/")
            if not rel.endswith(".lua") or not os.path.exists(path) or (only and file not in only):
                continue
            missing.discard(file)
            text = open(path, encoding="utf-8", errors="replace").read()
            never = re.search(r"^-- dev-load: never \((.+)\)$", text, re.M)
            if never:
                refused.append((file, never.group(1)))
                continue
            lua.execute("collectgarbage('collect'); BORN = BORN + 1")
            compare = snapshot(file)
            said = str(again_(file, text) or "")
            check_loss = compare()
            del compare
            ran += 1
            # the listeners as the run left them, before time moves anything; the rest a few frames
            # on (a module enables on the next frame)
            right = sig()
            for _ in range(3):
                tick(1 / 60)
            lost = check_loss()
            del check_loss
            later = sig()
            # what changed, each line as it can be told from time passing: a listener count both at once
            # and a few frames on (a module re-registered is off until its next frame), what a tab draws at
            # once (the Compendium's reading goes on with the frames), the registries a few frames on
            def kind(line):
                head = line.split(" ")[0]
                return "count" if head in ("events", "updates", "hooks") else "drawn" if head == "drawn" else "later"
            now = [b if (kind(b) == "count" and (r == b or l == b)) else r if kind(b) == "drawn" else l
                   for b, r, l in zip(was, right, later)]
            errors = [line for line in said.split("\n") if line.startswith("x")]
            if errors and PRIVATE in errors[0]:
                refused.append((file, "it uses " + PRIVATE + ", which the game hands only to the addon's own load"))
            elif errors or lost or now != was:
                changed = [f"{b} -> {c}" for b, c in zip(was, now) if b != c]
                if lost:
                    changed.append("changed published state at " + lost)
                why = "; ".join(([errors[0][:200]] if errors else []) + changed)
                broken.append((file, "its second run left the session broken: " + why))
                print(f"  BROKEN {file}: {why}", flush=True)
            was = later
    print(f"{ran} files run again: {len(broken)} broken, {len(refused)} not sendable")
    if not only:
        with open(REFUSED, "w", encoding="utf-8", newline="\n") as f:
            f.write("# What wow-companion dev-load refuses (src/dev_load.rs), each with why. Written by\n"
                    "# python -I tools/guard.py tools/load_all.py --again (a whole run), never by hand.\n")
            for file, why in sorted(refused + broken):
                f.write(f"{file}: {why}\n")
        print(f"written: {os.path.relpath(REFUSED, luagame.ROOT)}")
    for file in sorted(missing):
        print(f"  NOT CHECKED {file}: no such file in the loaded addons")
    return len(broken) + len(missing)


def installed_session(args):
    folder = game.addons()
    client = game.need()
    # the account's folder: the one holding characters (WTF/Account/<account>/<realm>/<character>)
    account = next(a for a in glob.glob(os.path.join(client, "WTF", "Account", "*"))
                   if glob.glob(os.path.join(a, "*", "*", "SavedVariables")))
    if "--character" in args:
        who = args[args.index("--character") + 1]
    else:
        # the character played last: the newest per-character saves
        dirs = glob.glob(os.path.join(account, "*", "*", "SavedVariables", "*.lua"))
        who = os.path.basename(os.path.dirname(os.path.dirname(max(dirs, key=os.path.getmtime))))
    chardir = glob.glob(os.path.join(account, "*", who))[0]
    addons = tocs(folder)
    if "--repo" in args or "--again" in args:
        # this checkout's addons in place of the installed copies of them (a change measured before
        # it is installed); what only the AddOns folder holds (the player's own, generated files,
        # other authors') stays the installed one
        for name, a in tocs(os.path.join(luagame.ROOT, "addon")).items():
            if name in addons:
                installed = addons[name]["path"]
                for rel in addons[name]["files"]:
                    if not os.path.exists(os.path.join(a["path"], rel)) and os.path.exists(os.path.join(installed, rel)):
                        a.setdefault("generated", {})[rel] = installed
                addons[name] = a
            elif a["meta"].get("Group") == "WowCompanion":
                addons[name] = a
    enabled(addons, chardir)
    return reload(args, addons, who, account, chardir)


def reload(args, addons, who, account=None, chardir=None):
    # --keep ADDON (again for more): that addon's saves as a logout at the end leaves them, kept in
    # KEPT and read from there at the next run with it (a fold kept at logout read back, measured)
    keep = [args[i + 1] for i, a in enumerate(args) if a == "--keep"]
    want_open = "--open" in args
    # --open nearby: on the Compendium's Nearby (the player's map's things), not Home
    nearby = want_open and args[args.index("--open") + 1:args.index("--open") + 2] == ["nearby"]
    # --search WORDS: those words asked in Home's search as the window opens
    words = args[args.index("--search") + 1] if "--search" in args else None
    # --thing KEY: on that thing's page ("npc:11737"), its map watched each frame (the map's watch, below);
    # --heat with the heat map on, as the player turns it on
    thing = args[args.index("--thing") + 1] if "--thing" in args else None
    heat_on = "--heat" in args
    want_open = want_open or words is not None or thing is not None
    everything = "--all" in args
    nframes = int(args[args.index("--frames") + 1]) if "--frames" in args else 3600
    player, realm = who.split("-", 1)
    roots = [name for name in addons if everything or OURS.match(name)]
    print(f"Reload for {who} (Harvest's calendar known)")

    lua = luagame.runtime()
    luagame.strict(lua)
    g = lua.globals()
    # in the signatures' order, then luagame's: the same order into Lua in every process
    api, known = {}, {}
    for line in open(os.path.join(luagame.ROOT, "docs", "api-1.60.1-signatures.txt"), encoding="utf-8", errors="replace"):
        m = re.match(r"([A-Za-z_]\w*)(?:\.([A-Za-z_]\w*))?\(", line)
        if not m:
            continue
        if m.group(2):
            api.setdefault(m.group(1), {})[m.group(2)] = True
        else:
            api[m.group(1)] = True
        known[m.group(2) or m.group(1)] = True
    known.update(dict.fromkeys(luagame.known(), True))
    lapi = lua.table_from({k: (True if v is True else lua.table_from(v)) for k, v in api.items()})
    g.PLAYER, g.REALM = player, realm
    g.MAP, g.PX, g.PY = 1454, 0.793, 0.310
    g.UIMAPS = client_maps(lua) if account else lua.table()
    g.SEARCH = words
    g.THING, g.HEAT = thing, heat_on
    build = game.db2_build() if account else "1.60.1.0"
    g.CLIENT_VERSION, _, g.CLIENT_BUILD = build.rpartition(".")
    g.WATCHDOG, g.HEAPLIMIT = WATCHDOG, HEAP_LIMIT_MB * 1024
    g.FAULTS = page_faults()
    g.HUNG, g.FIRSTERR, g.GREW, g.WORK, g.BGMS = (lua.table() for _ in range(5))
    lua.execute("return function(...) " + STAND_IN + " end")(lapi, lua.table_from(known),
                                                            lua.table_from(blizzard_globals()))
    install_driver(lua)
    lua.execute(luagame.ENCODING)
    lua.execute("TRACK_ENCODING_MS = true local raw = CPU_MS CPU_MS = function() return raw() - ENCODING_MS end")
    run = g.RUN
    # a chunk and its error: (fn, None) or (None, error)
    compile_ = lua.eval("function(text, name) local f, e = loadstring(text, name) return { f or false, e or false } end")

    def compile_text(text, name):
        """The chunk, its error, and the ms its compiling took (the game's parse of a save is most of
        loading it)."""
        t = luagame.cpu_ms()
        r = compile_(text, name)
        return r[1] or None, r[2] or None, luagame.cpu_ms() - t
    times = []  # (ms, what)

    def heap():
        """The Lua heap's live MB: collected first (between collections it holds garbage too)."""
        lua.execute("collectgarbage('collect')")
        return lua.eval("collectgarbage('count')") / 1024

    def restore(name, scope, path):
        text = Path(path).read_text(encoding="utf-8-sig", errors="replace")
        fn, err, parse = compile_text(text, f"@{scope}/{name}.lua")
        label = f"saved {scope}/{name}"
        ms, ok, _ = run(label, name, fn or err)
        if not ok and account is None:
            raise RuntimeError(f"{label}: {err or g.FIRSTERR[name][1]}")
        times.append((parse + ms, f"{label} ({len(text) / 1e6:.1f} MB)"))

    def saved(name, a):
        if account is None:
            if name == "Harvest":
                restore(name, "fixtures", Path(luagame.ROOT, "crates/wowsim-core/src/fixtures.lua"))
            return
        for scope, base, vars_ in (("account", account, a["saved"]), ("character", chardir, a["perChar"])):
            path = os.path.join(base, "SavedVariables", name + ".lua")
            if name in keep and os.path.exists(os.path.join(KEPT, name + ".lua")):
                path = os.path.join(KEPT, name + ".lua")
            if vars_ and os.path.exists(path):
                restore(name, scope, path)

    metrics = {"peak_event": 0, "peak_frame": 0, "frames": 0}

    def fire(event, *a):
        dispatch = f"{event} {a[0]}" if event == "ADDON_LOADED" else event
        metrics[dispatch] = 0
        total = 0
        listeners = g.EVENTS[event]
        for f in list(listeners.values()) if listeners else ():
            onevent = f.scripts.OnEvent
            if onevent:
                who = f.addon or "?"
                label = f"{dispatch} on {g.HandlerLabel(f, onevent)} ({who})"
                ms, _, instructions = run(label, who, onevent, f, event, *a)
                metrics[dispatch] += instructions
                metrics["peak_event"] = max(metrics["peak_event"], instructions)
                times.append((ms, label))
                total += ms
        return total

    background = None
    per = {}

    def files(name):
        nonlocal background
        a = addons[name]
        t = 0.0
        ns = lua.table()
        for rel in a["files"]:
            path = os.path.join(a.get("generated", {}).get(rel, a["path"]), rel)
            if not path.endswith(".lua") or not os.path.exists(path):
                continue
            text = open(path, encoding="utf-8", errors="replace").read()
            fn, err, parse = compile_text(text, "@Interface\\AddOns\\" + name + "\\" + rel.replace("/", "\\"))
            ms, _, _ = run(f"load {name}/{rel}", name, fn or err, name, ns)
            times.append((parse + ms, f"file {name}/{rel}"))
            t += parse + ms
        saved(name, a)
        per[name] = t
        if name == "WowCompanion":
            # Attribute cumulative work to individual jobs within the shared runner.
            background = g.WC.Background
            lua.execute("""
                local add, wrapped = WC.Background, {}
                WC.Background = function(job, ...)
                    local w = wrapped[job]
                    if not w then
                        local at = debug.getinfo(job, "S")
                        local where = (at.short_src or "?"):match("[^/\\]+$") .. ":" .. tostring(at.linedefined)
                        w = function(stop)
                            local t = CPU_MS()
                            local done = job(stop)
                            BGMS[where] = (BGMS[where] or 0) + CPU_MS() - t
                            if done then wrapped[job] = nil end
                            return done
                        end
                        wrapped[job] = w
                    end
                    return add(w, ...)
                end
""")

    def loaded(event, name):
        per[name] += fire(event, name)
        if g.FRAMENO is not None:
            size = sum(os.path.getsize(os.path.join(addons[name]["path"], f)) for f in addons[name]["files"]
                       if os.path.exists(os.path.join(addons[name]["path"], f)))
            print(f"  loaded on demand at frame {g.FRAMENO}: {name} ({size / 1e6:.1f} MB) in {per[name]:.1f} ms")

    # every frame made remembers the addon whose code made it (its events said by addon)
    lua.execute("""local cf = CreateFrame
        CreateFrame = function(...)
            local f = cf(...)
            rawset(f, "addon", CURRENT)
            return f
        end
""")
    load = addon_loader(lua, addons, files, loaded)
    snapshot = lua.execute(PUBLISHED) if "--again" in args else None
    began = time.perf_counter()
    for name in load(roots):
        if g.OVER:
            print(f"STOPPED loading {name}: the Lua heap passed {HEAP_LIMIT_MB} MB in {g.OVER}")
            raise RuntimeError(g.OVER)
    print(f"{len(per)} addons, files, saves and ADDON_LOADED: {sum(per.values()):.0f} ms; heap {heap():.0f} MB")
    for name, ms in sorted(per.items(), key=lambda kv: -kv[1])[:8]:
        print(f"  {ms:8.1f} ms  {name}")
    lua.execute("for _, k in ipairs({ 'HarvestDB' }) do if _G[k] then _G[k].calendarKnown = true end end")
    print(f"PLAYER_LOGIN {fire('PLAYER_LOGIN'):.0f} ms; PLAYER_ENTERING_WORLD {fire('PLAYER_ENTERING_WORLD', False, True):.0f} ms; "
          f"heap {heap():.0f} MB")
    fire("SPELLS_CHANGED")
    fire("BAG_UPDATE_DELAYED")
    fire("ZONE_CHANGED_NEW_AREA")

    tick = lua.execute((Path(luagame.ROOT) / "crates/wowsim-core/tests/addons/load_all/tick.lua").read_text(encoding="utf8"))
    work, mark = 0.0, heap()
    lua.execute("COUNTING = true")
    # the collector between frames, timed apart: a collection runs inside whatever call allocates when
    # it is due, which charged one frame of the journal's reading with 15 ms of it; here it runs after
    # the frame's work, a whole collection each time the heap doubles (Lua's own pause), and is said
    # as its own
    collect = lua.eval("""function()
        local t = CPU_MS()
        collectgarbage("collect")
        return CPU_MS() - t, collectgarbage("count")
    end
""")
    lua.execute("collectgarbage('stop')")
    gc.disable()
    live = lua.eval("collectgarbage('count')")
    gc_ms, gc_most, gc_runs = 0.0, 0.0, 0
    # the shown thing's map, a frame at a time: the shapes drawn (in the look picked, else another), the
    # stars (pins of others' records and kills), the heat map, and what the map says it still works out
    watch = lua.eval("""function()
        local W = WowCompanionCompendium
        local E, laid = W.BookMap.E, W.BookMap.laid
        local mine, other, heat = 0, 0, 0
        -- every shape the look picked has drawn for it (a shape laid while a newer one of the same look is made stays shown)
        ONES = ONES or setmetatable({}, { __mode = "k" })
        if E.one then ONES[E.one.shape] = true end
        for _, l in ipairs(laid.pool) do
            if l.on and l.kind == "fill" then
                if ONES[l.key] then mine = mine + l.nt else other = other + l.nt end
            elseif l.on and l.kind == "heat" then heat = heat + l.nt end
        end
        local stars = 0
        for _, k in ipairs(E.marks or {}) do if k.other then stars = stars + 1 end end
        local w = W.BookUI.working and W.BookUI.working:IsShown() and E.work and E.work.words or nil
        return (mine > 0 and "the shape" or "no shape") .. (other > 0 and ", ANOTHER LOOK" or "") .. ", "
            .. stars .. " stars, " .. (heat > 0 and "heat drawn" or "no heat") .. (w and (", says: " .. w) or "")
    end
""") if thing else None
    # the map's jobs waiting (* the one running)
    jobs = lua.eval("""function() local out = {} for slot, j in pairs(HarvestChecklist.BookStore.jobs) do out[#out+1] = slot .. (j.run and "*" or "") end
        table.sort(out) return table.concat(out, " ") end
""")
    last_seen, first = None, {}
    for i in range(1, nframes + 1):
        if want_open and i == 2:
            # the game shows the window by its state driver (secure code), which the stand-in does not run
            ms, ok, _ = run("the Companion window opened on the Compendium", "open", lua.eval(
                "function() WC.Tap.Fire() WC.Companion.ShowTab('Compendium') if WowCompanionLog then WowCompanionLog:Show() end "
                + ("local C, W = HarvestChecklist, WowCompanionCompendium W.BookNav:Push(C.BookPlaces.list('nearby', nil, 'Nearby')) " if nearby else "")
                + ("HarvestChecklist.BookIndex.search(SEARCH) " if words else "")
                # (the stand-in lays out no anchors: the preview's map given its size in the window)
                + ("local C, W = HarvestChecklist, WowCompanionCompendium W.BookMap.mini:SetSize(360, 240) W.BookMap.view:SetSize(360, 240) "
                   "W.BookMap.setHeat(HEAT) W.BookNav:Push(C.BookPlaces.thing(THING)) " if thing else "")
                + "end"))
            shown = lua.eval("(function() local u = WowCompanionCompendium and WowCompanionCompendium.BookUI return u and u.page and u.page:IsVisible() end)()")
            print(f"the window opened on the Compendium: {ms:.0f} ms{'' if ok else ' (failed: see errors)'}"
                  f"{'' if shown else ', its page not shown'}")
        g.FRAMENO = i
        total, ticks = tick(1 / 60)
        metrics["peak_frame"] = max(metrics["peak_frame"], ticks)
        metrics["frames"] += ticks
        if i == 1:
            print(f"frame 1: {total:.1f} ms, {int(ticks):,} instructions")
        if thing and i >= 2:
            seen = watch()
            said = f"{seen}; jobs: {jobs() or 'none'}"
            if said != last_seen:
                print(f"  the map at frame {i} ({(i - 2) / 60:.2f} s after the open): {said}")
                last_seen = said
            for what in ("the shape", "heat drawn", "ANOTHER LOOK"):
                if what in seen and what not in first:
                    first[what] = i
        if lua.eval("collectgarbage('count')") > 2 * live:
            ms, live = collect()
            gc_ms, gc_most, gc_runs = gc_ms + ms, max(gc_most, ms), gc_runs + 1
        if g.OVER:
            print(f"STOPPED at frame {i}: the Lua heap passed {HEAP_LIMIT_MB} MB in {g.OVER}")
            break
        work += total
        if i % 300 == 0:
            h = heap()
            print(f"  frame {i}: {work:.0f} ms of work so far, heap {h:.0f} MB ({h - mark:+.0f}), "
                  f"{lua.eval('#FRAMES')} frames and regions")
            mark = h
    if thing:
        for what in ("the shape", "heat drawn", "ANOTHER LOOK"):
            at = first.get(what)
            print(f"{thing}'s map: {what} " + (f"first at frame {at} ({(at - 2) / 60:.2f} s after the open)" if at else "never"))
    lua.execute("COUNTING = false; collectgarbage('restart')")
    gc.enable()
    broken = 0
    if "--again" in args:
        g.WC.Background = background
        only = []
        for arg in args[args.index("--again") + 1:]:
            if arg.startswith("--"):
                break
            only.append(arg.replace("\\", "/").removeprefix("addon/"))
        broken = again(lua, addons, load, tick, only, snapshot)
        del snapshot
    print(f"the collector between frames: {gc_runs} collections, {gc_ms:.0f} ms in all, the longest {gc_most:.1f} ms")
    metrics.update({f"peak {key}": c.ticks for key, c in g.LONGEST.items()})
    metrics["peak_handler"] = max((c.ticks for c in g.LONGEST.values()), default=0)
    print(f"{nframes} frames: {work:.0f} ms of work, peak {metrics['peak_frame']:,} instr/frame, "
          f"{metrics['peak_handler']:,} instr/handler, heap {heap():.0f} MB, {time.perf_counter() - began:.0f} s here")
    print("each frame's OnUpdate in all: its work, and what the heap grew while it ran (less what was collected)")
    grew = dict(g.GREW.items())
    for label, ms in sorted(g.WORK.items(), key=lambda kv: -kv[1])[:8]:
        print(f"  {ms:8.0f} ms  {grew.get(label, 0) / 1024:+7.0f} MB  {label}")
    made = sorted(lua.eval("MADE").items(), key=lambda kv: -kv[1])
    if made:
        print(f"frames, textures and font strings made while it ran ({nframes} frames), by the line that made them:")
        for where, n in made[:10]:
            print(f"  {n:8d}  {where}")
    prof = sorted(lua.eval("PROFILE").items(), key=lambda kv: -kv[1])
    if prof:
        n = sum(v for _, v in prof)
        print("where the frames' code was sampled:")
        for where, k in prof[:15]:
            print(f"  {100 * k / n:5.1f}%  {where}")
    calls = sorted(g.LONGEST.values(), key=lambda c: (-c.ticks, c.what))
    if calls:
        print("longest calls by handler and sampled stacks:")
        for c in calls[:5]:
            top = list(c.top.values())
            n = sum(x[2] for x in top) or 1
            print(f"  {int(c.ticks):,} instr  {c.ms:7.1f} ms  frame {c.frame}  {c.what}" + (f"  ({c.faults} page faults: memory first touched)" if c.faults else ""))
            for x in top[:8]:
                print(f"           {100 * x[2] / n:5.1f}%  {x[1]}")
    # the milestones on the game's clock (1/60 s a frame here), and the journal's read: its CPU and the
    # frames it was spread over
    print(lua.eval("WC and WC.StartupText and WC.StartupText() or 'no startup milestones'"))
    print(lua.eval("""(function() local r = HarvestChecklist and HarvestChecklist.LoadLog and HarvestChecklist.LoadLog.read
        if not r then return 'the journal was not read' end
        local out = { ('the journal read: %s chunks, %.0f ms of work over %d frames, the longest %.1f ms'):format(
            tostring(r.chunks), r.work or 0, r.frames or 0, r.maxMS or 0) }
        for name, p in pairs(r.phases or {}) do out[#out + 1] = ('  %-16s %8.0f ms, its longest slice %.1f ms'):format(name, p.ms, p.maxSliceMS) end
        if r.restored then out[#out + 1] = ('  restored from the checkpoint: %d chunks'):format(r.restored) end
        if HarvestChecklist.LoadLog.checkpointError then out[#out + 1] = '  the checkpoint refused: ' .. HarvestChecklist.LoadLog.checkpointError end
        if r.kept then out[#out + 1] = ('  checkpoint cut %d, %d dirty blocks, ended %s s'):format(r.kept.cut, r.kept.blocks, tostring(r.kept.ended)) end
        return table.concat(out, '\\n') end)()"""))
    print(lua.eval("""(function() local s = HarvestChecklist and HarvestChecklist.LoadLog and HarvestChecklist.LoadLog.solves
        if not s then return 'the places: none solved' end
        local out = {}
        for tier, name in ipairs({ 'shown', 'likely next', 'the rest' }) do
            local t = s[tier]
            if t then out[#out + 1] = ('%s %d in %.0f ms'):format(name, t.n, t.ms) end
        end
        return 'the places solved: ' .. table.concat(out, ', ') .. ('; solving %.0f ms, preparing %.0f'):format(s.solve or 0, s.prepare or 0) .. (s.most and ('; the longest turn %.1f ms (%s)'):format(s.most.ms, s.most.key) or '')
    end)()"""))
    print(lua.eval("""(function() local l = HarvestChecklist and HarvestChecklist.LoadLog
        if not l then return '' end
        return ('the Compendium\\'s work: claims %.0f ms, the item and recipe names %.0f ms, the entries indexed %.0f ms'):format(
            l.claimsMS or 0, l.namesMS or 0, l.entriesMS or 0) end)()"""))
    print("the background's jobs, their work in all, by where each was made:")
    for where, ms in sorted(g.BGMS.items(), key=lambda kv: -kv[1])[:8]:
        print(f"  {ms:8.0f} ms  {where}")
    print(f"the client's encoding and decoding, all the run (here in Lua, not ours): {g.ENCODING_MS:.0f} ms")
    print("the longest single steps:")
    for ms, what in sorted(times, reverse=True)[:12]:
        print(f"  {ms:8.1f} ms  {what}")
    # the session's end, as a logout: every handler of it timed, then the kept addons' saves written
    print(f"PLAYER_LOGOUT {fire('PLAYER_LOGOUT'):.0f} ms")
    for name in keep:
        a = addons.get(name)
        if not a:
            continue
        os.makedirs(KEPT, exist_ok=True)
        with open(os.path.join(KEPT, name + ".lua"), "w", encoding="utf-8", newline="\n") as f:
            for var in a["saved"] + a["perChar"]:
                v = g[var]
                if v is not None:
                    f.write(f"{var} = {g.SAVE_LITERAL(v)}\n")
        print(f"kept {name}'s saves: {os.path.getsize(os.path.join(KEPT, name + '.lua')) / 1e6:.1f} MB")
    hung = list(g.HUNG.values())
    for h in hung:
        print("STOPPED past %d instructions: %s" % (WATCHDOG, h))
    errs = {k: list(v.values()) for k, v in g.FIRSTERR.items()}
    if errs:
        print("errors (the stand-in answers nothing; these are expected where the game would have answered):")
        for who, es in sorted(errs.items()):
            print(f"  {who}: {es[0].splitlines()[0][:200]}")
    if broken:
        print(f"FAIL {broken} files whose second run left the session broken")
    if hung or g.OVER or broken:
        raise RuntimeError("reload failed")
    metrics.update(g.INSTRUCTIONS.items())
    return metrics


def repo_work(addon):
    return reload(["--open"], tocs(addon), "Kaelor-Nightslayer")


if __name__ == "__main__":
    installed_session(sys.argv[1:])
