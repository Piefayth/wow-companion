"""What Harvest's journal says: this player's rates, the stage-0 measurements, the path.

    python -I tools/harvest.py            everything below
    python -I tools/harvest.py rates [npc id]
                                          per source, each rate with its 95% Wilson interval
    python -I tools/harvest.py measure    the measurements built into the collector
    python -I tools/harvest.py path       the ground walked, per map
    python -I tools/harvest.py compare    its kills beside WowCompanion_Loot's kill log, and its
                                          creature rates beside Loot's tallies
                                          (what tools/farm.py reads) for the same creatures
    python -I tools/harvest.py vendors [id]   what each vendor opened sells (id: an npc or an item)
    python -I tools/harvest.py stock [id]     each limited item's stock at every visit, and what that
                                          bounds its restock to (id: an npc or an item)
    python -I tools/harvest.py trainers [id]  what each trainer opened teaches (id: an npc or a spell)
    python -I tools/harvest.py handins [item] what each hand-in of one kind of item gives
    python -I tools/harvest.py vignettes [id] each vignette seen and where (id: a vignette, npc or object)
    python -I tools/harvest.py questgivers [id]  the quests each map offers, where their givers stand
                                          (id: a map or a quest)
    python -I tools/harvest.py taxis [id]     the flight masters on each map (id: a map or a node)
    python -I tools/harvest.py pois [id]      the points of interest on each map (id: a map or a POI)
    python -I tools/harvest.py checklist  the cells of each map the path has seen, written as
                                          Harvest_Tasks\\Tasks.lua into the game's AddOns for
                                          Harvest_Checklist (every other cell is a Walk task)

It reads HarvestDB from the newest SavedVariables (written at a reload or logout), every
chunk kept there. IDs only: the journal holds no names (docs/research/data-harvest/plan.md).

A creature's rate per kill is two steps (plan.md, 3.2), solo kills only:

    P(item per kill) = lootable / (lootable + empty)  x  corpses with the item / corpses opened

so a corpse left unopened is neutral and an empty one counts. The first step is over the
kills whose corpse the game answered for and whose tap was read (not another player's): a
corpse with loot is known without its tap and an empty one is not, so kills with the tap
unread would lean to "lootable". Its interval is the product of the two steps' Wilson
intervals, each at 97.5%, which holds 95% between them. In a group an unlootable corpse may
be another player's, so a group's rate is per opened corpse only, and reads high.

Not yet told apart: a quest item drops only while its objective is open, and which item an
objective asks for is in the quest data the cache reader will bring (stage 4); until then a
quest item's rate here is over every corpse, and reads low.
"""
import collections
import math
import os
import re
import sys
import time
from collections import Counter, defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import market  # noqa: E402

# a record's fields in its line, as addon/Harvest/Model.lua's FIELDS (the test compares them),
# in the schema Journal.lua writes now
SCHEMA = 3
FIELDS = {
    "kill": ["k", "npc", "group", "map", "x", "y"],
    "corpse": ["k", "npc", "result", "by", "tap"],
    "loot": ["window", "source", "k", "group", "map", "x", "y", "copper", "items", "rank", "hid"],
    "container": ["id", "copper", "items", "mixed"],
    "at": ["map", "x", "y", "as"],
    "unit": ["via", "npc", "level", "class", "reaction", "map", "x", "y"],
    "dialog": ["what", "source", "map", "x", "y"],
    "quest": ["open"],
    "vendor": ["npc", "map", "x", "y", "hid", "rows"],
    "trainer": ["npc", "map", "x", "y", "filtered", "hid", "rows"],
    "handin": ["quest", "source", "items", "currencies"],
    "vignette": ["vignette", "source", "type", "quest", "map", "x", "y"],
    "questline": ["map", "rows"],
    "taxi": ["map", "rows"],
    "poi": ["map", "rows"],
}
# a list's row values, as Model.lua's ROWS
ROWS = {
    "vendor": ["item", "price", "stack", "stock", "usable", "items", "currencies"],
    "trainer": ["spell", "cost", "level", "rank", "state"],
    "questline": ["quest", "line", "x", "y"],
    "taxi": ["node", "x", "y", "faction", "known"],
    "poi": ["poi", "x", "y", "texture", "faction", "link"],
}
# An older schema's fields where they differ from FIELDS: the chunks copied off the save are
# kept forever, and each chunk is read by the schema its session header names (none: 1). A
# kind no longer written (schema 1's "can", the m5 measurement's) reads as its kind alone.
BEFORE = {
    1: {"unit": ["via", "npc", "level", "class", "reaction", "health", "map", "x", "y"],
        "vendor": ["npc", "map", "x", "y", "filtered", "hid", "rows"]},
    2: {"vendor": ["npc", "map", "x", "y", "filtered", "hid", "rows"]},
}
HEADERS = {"session", "count"}  # key=value lines
WORDS = {"result", "by", "window", "via", "class", "what", "as", "open", "state"}  # kept as text
FLAGS = {"tap", "mixed", "filtered", "usable", "known"}
TABLES = {"items", "currencies"}  # {id: n}, empty for "-"
SOURCES = {"n": "npc", "o": "object", "i": "item"}
Z95, Z975 = 1.959964, 2.241403


def number(text):
    try:
        return int(text)
    except ValueError:
        try:
            return float(text)
        except ValueError:
            return text


def value(name, word, pair=":", sep=","):
    """One field's word as its value; None for "-" (a table: empty)."""
    if name in TABLES:
        return {} if word == "-" else {int(i): int(n) for i, n in (p.split(pair) for p in word.split(sep))}
    if word == "-":
        return None
    if name in FLAGS:
        return word == "1"
    if name in WORDS:
        return word
    return number(word)


def parse_line(line, schema=SCHEMA):
    """One journal line of a chunk in `schema` as a record: its `dt`, `kind` and fields; None
    for an unknown value."""
    dt, kind, *words = line.split(" ")
    rec = {"dt": number(dt), "kind": kind}
    if kind in HEADERS:
        for word in words:
            key, _, v = word.partition("=")
            rec[key] = None if v == "-" else int(v) if v.lstrip("-").isdigit() else v
        return rec
    fields = BEFORE.get(schema, {}).get(kind) or FIELDS.get(kind, [])
    for name, word in zip(fields, words):
        if name == "source":
            rec["src"], rec["id"] = (None, None) if word == "-" else (SOURCES[word[0]], int(word[1:]))
        elif name == "rows":
            rec[name] = [] if word == "-" else [
                {n: value(n, w, "*", "+") for n, w in zip(ROWS[kind], row.split("/"))} for row in word.split(",")]
        else:
            rec[name] = value(name, word)
    return rec


def records(chunks):
    """Every record of the chunks, in order, each with `at` (the server's time) when its
    chunk's header gives one."""
    out = []
    for text in chunks:
        began, schema = None, 1
        for line in text.split("\n"):
            if not line:
                continue
            rec = parse_line(line, schema)
            if rec["kind"] == "session":
                began, schema = rec.get("time"), rec.get("schema") or 1
            rec["at"] = began + rec["dt"] if began is not None else None
            out.append(rec)
    return out


def store(db):
    """The folder the companion copies the journal's chunks into (src/harvest.rs)."""
    return os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "harvest", str(db.get("install")))


def journal():
    """(HarvestDB as Python, {chunk number: text} in order) from the newest save: the chunks
    the companion copied (src/harvest.rs, %LOCALAPPDATA%\\wow-companion\\harvest\\<install>),
    and the save's own not copied yet; (None, {}) without a save."""
    text = market.saved("Harvest")
    at = text.find("HarvestDB = {") if text else -1
    if at < 0:
        return None, {}
    db = market.lua_table(text, text.index("{", at))
    chunks = db.get("chunks") or {}
    if isinstance(chunks, list):
        chunks = dict(enumerate(chunks, 1))
    folder = store(db)
    for name in os.listdir(folder) if os.path.isdir(folder) else []:
        if name.endswith(".txt") and name[:-4].isdigit():
            chunks.setdefault(int(name[:-4]), open(os.path.join(folder, name), encoding="utf-8", newline="").read())
    return db, {k: chunks[k] for k in sorted(chunks)}


def read():
    """Every record of the journal, in order ([] without one)."""
    return records(journal()[1].values())


def lists(recs, kind, key):
    """Each NPC's vendor or trainer list by its records: {npc: {row[key]: row}}, each row
    with `at`, when it was last seen. A list with nothing left out (and, for a trainer, no
    filter on) is the whole list and replaces what the NPC had; any other only adds and
    updates rows, since what it lacks proves nothing (Errands' Sellers.lua keeps its index
    by the same rule). A vendor's old `filtered` flag is ignored: Forever's merchant window
    has none, and the API's answer marked every list (2026-12-02)."""
    out = {}
    for rec in recs:
        if rec["kind"] != kind:
            continue
        whole = rec["hid"] is None and (kind == "vendor" or rec["filtered"] is False)
        rows = {} if whole else out.get(rec["npc"], {})
        for row in rec["rows"]:
            rows[row[key]] = dict(row, at=rec["at"])
        out[rec["npc"]] = rows
    return out


def vendors(recs):
    """What each vendor sells: {npc: {item: row}}, a row's price in copper for its stack,
    stock -1 for unlimited, and its extended cost (items, currencies: {id: n})."""
    return lists(recs, "vendor", "item")


def trainers(recs):
    """What each trainer teaches: {npc: {spell: row}}, a row's cost in copper, the level and
    skill rank it needs and its state (available, unavailable). Rows of services already
    known ("used") are wrong in this game (docs/research/data-harvest/fields.md) and left out."""
    return {npc: {s: r for s, r in rows.items() if r["state"] != "used"}
            for npc, rows in lists(recs, "trainer", "spell").items()}


def handins(recs):
    """What a hand-in of one kind of item gives: {item: {"n": how many it asks, "currencies":
    {id: n}, "quest", "at"}}, the newest offer for each item."""
    out = {}
    for rec in recs:
        if rec["kind"] == "handin" and len(rec["items"]) == 1:
            (item, n), = rec["items"].items()
            out[item] = {"n": n, "currencies": rec["currencies"], "quest": rec["quest"], "at": rec["at"]}
    return out


def maps(recs, kind, key):
    """A per-map list's rows ever seen: {map: {row[key]: row}}, each row as last seen, with
    `at`. Rows only add: what a list lacks is what this character was offered then (quests
    done, a node unknown), not what the map holds."""
    out = defaultdict(dict)
    for rec in recs:
        if rec["kind"] == kind:
            for row in rec["rows"]:
                out[rec["map"]][row[key]] = dict(row, at=rec["at"])
    return dict(out)


def vignettes(recs):
    """Each vignette ID seen: {vignette: {"src", "id", "type", "quest", "places": [(map, x, y, at)]}},
    one place per instance the game listed in a session."""
    out = {}
    for rec in recs:
        if rec["kind"] == "vignette":
            v = out.setdefault(rec["vignette"], {"places": []})
            v.update(src=rec["src"], id=rec["id"], type=rec["type"], quest=rec["quest"])
            v["places"].append((rec["map"], rec["x"], rec["y"], rec["at"]))
    return out


def wilson(k, n, z=Z95):
    """The Wilson score interval of k hits in n trials, or None with no trial."""
    if n == 0:
        return None
    centre = (k + z * z / 2) / (n + z * z)
    half = z * math.sqrt(k * (n - k) / n + z * z / 4) / (n + z * z)
    return max(0.0, centre - half), min(1.0, centre + half)


def pct(k, n, z=Z95):
    lo, hi = wilson(k, n, z)
    return "%d/%d = %.1f%% [%.1f-%.1f%%]" % (k, n, 100 * k / n, 100 * lo, 100 * hi)


class Tally:
    """Windows of one source: how many, their coin, and per item the windows it was in, the
    total and the stacks."""

    def __init__(self):
        self.n = self.copper = self.mixed = 0
        self.items = defaultdict(lambda: [0, 0, Counter()])

    def add(self, rec, items=True):
        self.n += 1
        self.copper += rec.get("copper") or 0
        for item, q in (rec["items"] if items else {}).items():
            r = self.items[item]
            r[0], r[1] = r[0] + 1, r[1] + q
            r[2][q] += 1


class Creature:
    def __init__(self):
        self.kills = 0
        self.results = Counter()  # the corpses' last word, and "unsaid"
        self.had, self.none = 0, 0  # the first step's lootable and empty: tap read, not denied
        self.opened = Tally()


def facts(recs):
    """The journal's counts: creatures per bucket ("solo", "group"), every other kind of
    window per source, and how many windows were left out for a hidden slot."""
    kills, last = {}, {}
    for rec in recs:
        if rec["kind"] == "kill":
            kills[rec["k"]] = rec
        elif rec["kind"] == "corpse":
            last[rec["k"]] = rec
    creatures = {"solo": defaultdict(Creature), "group": defaultdict(Creature)}
    for k, kill in kills.items():
        c = creatures["solo" if kill["group"] == 0 else "group"][kill["npc"]]
        c.kills += 1
        corpse = last.get(k)
        c.results[corpse["result"] if corpse else "unsaid"] += 1
        if corpse and corpse["tap"] is False:
            c.had += corpse["result"] == "lootable"
            c.none += corpse["result"] == "empty"
    other, hidden = defaultdict(Tally), 0
    for rec in recs:
        if rec["kind"] == "container":
            # several opened at once: the coin is each one's own, the items nobody's
            t = other[("container", "item", rec["id"])]
            t.add(rec, items=not rec["mixed"])
            t.mixed += bool(rec["mixed"])
        elif rec["kind"] == "loot":
            if rec["hid"]:
                hidden += 1
            elif rec["window"] == "kill" and rec["src"] == "npc":
                creatures["solo" if rec["group"] == 0 else "group"][rec["id"]].opened.add(rec)
            elif rec["window"] == "fish":
                other[("fish", "map", rec["map"])].add(rec)
            elif rec["src"]:
                other[(rec["window"], rec["src"], rec["id"])].add(rec)
            else:
                other[(rec["window"], "unnamed", None)].add(rec)
    return creatures, other, hidden


def item_lines(tally, first=None):
    """One line per item of a tally, most windows first; `first` is the first step's (had, of)."""
    out = []
    for item, (n, q, stacks) in sorted(tally.items.items(), key=lambda e: (-e[1][0], e[0])):
        line = "    item %d: %s of its windows" % (item, pct(n, tally.n))
        if first and sum(first):
            a, b = wilson(first[0], sum(first), Z975), wilson(n, tally.n, Z975)
            line += "; per kill %.1f%% [%.1f-%.1f%%]" % (100 * first[0] / sum(first) * n / tally.n, 100 * a[0] * b[0], 100 * a[1] * b[1])
        out.append(line + "; %d in all (%s)" % (q, " ".join("%dx%d" % (s, t) for s, t in sorted(stacks.items()))))
    return out


def print_rates(recs, only=None):
    creatures, other, hidden = facts(recs)
    for bucket in ("solo", "group"):
        for npc, c in sorted(creatures[bucket].items(), key=lambda e: (-e[1].kills, e[0])):
            if only and npc != only:
                continue
            r = c.results
            print("npc %d %s: kills %d | corpses lootable %d empty %d tagged %d unknown %d not said yet %d | opened %d" % (
                npc, bucket, c.kills, r["lootable"], r["empty"], r["tagged"], r["unknown"], r["unsaid"], c.opened.n))
            first = None
            if bucket == "solo":
                first = (c.had, c.none)
                print("    held loot: %s" % (pct(c.had, c.had + c.none) if sum(first) else "no corpse answered for with its tap read"))
            if c.opened.n:
                print("    copper %.1f a corpse opened" % (c.opened.copper / c.opened.n))
                for line in item_lines(c.opened, first):
                    print(line)
    for (window, src, ident), t in sorted(other.items(), key=lambda e: (e[0][0], -e[1].n, str(e[0][2]))):
        if only:
            continue
        mixed = ", %d with their items mixed (coin only)" % t.mixed if t.mixed else ""
        print("%s %s %s: %d windows%s, copper %.1f each" % (window, src, ident, t.n, mixed, t.copper / t.n))
        of = Tally()
        of.n, of.items = t.n - t.mixed, t.items
        for line in item_lines(of):
            print(line)
    if hidden and not only:
        print("left out: %d window sources with a slot the game hid" % hidden)


def counts(recs):
    total = Counter()
    for rec in recs:
        if rec["kind"] == "count":
            for key, n in rec.items():
                if key not in ("dt", "kind", "at") and isinstance(n, int):
                    total[key] += n
    return total


def print_measure(recs):
    total = counts(recs)

    plates, dialogs = defaultdict(list), defaultdict(list)
    for rec in recs:
        if rec["kind"] == "unit" and rec["via"] == "plate" and rec["x"] is not None:
            plates[(rec["npc"], rec["map"])].append((rec["x"], rec["y"]))
        elif rec["kind"] == "dialog" and rec["src"] == "npc" and rec["x"] is not None:
            dialogs[(rec["id"], rec["map"])].append((rec["x"], rec["y"]))
    print("m10 a creature's nameplate first shown, against where its dialog opened (in yards, by the map's")
    print("    size, m13; only a creature standing alone counts):")
    pairs = sorted(set(plates) & set(dialogs))
    size = map_yards() if pairs else {}
    for npc, where in pairs:
        dx, dy = dialogs[(npc, where)][0]
        w, h = size.get(where, (None, None))
        away = ", ".join("%.0f yd" % math.hypot((x - dx) * w / 1000, (y - dy) * h / 1000) if w else
                         "%.1f thousandths" % math.hypot(x - dx, y - dy) for x, y in plates[(npc, where)])
        print("      npc %d map %d: dialog at %d,%d; plates first shown %s away%s" % (
            npc, where, dx, dy, away, "" if w else " (the map's size is not in UiMapAssignment)"))
    if not pairs:
        print("      no creature with both yet")
    print("    the player's nameplate settings, read at each session:")
    for name in ("nameplateMaxDistance", "nameplateShowAll", "nameplateShowEnemies", "nameplateShowFriendlyNpcs"):
        values = sorted({str(rec.get(name)) for rec in recs if rec["kind"] == "session" and rec.get("start") != "carried"})
        print("      %s: %s" % (name, ", ".join(values) or "no session yet"))
    for m, what in ((15, "vignette lists"), (16, "available quest lines"), (17, "flight master lists"), (18, "area POI lists")):
        print("m%d %s: %d read, %d holding any" % (m, what, total["m%d.calls" % m], total["m%d.some" % m]))
        if m == 17:
            print("      looks at a map said to show none: %d" % total["m17.unshown"])
    print("read sites (reads, hidden by the game):")
    # a measurement's counts are "mNN.<...>", answered ones' too in older chunks
    for key in sorted(k for k in total if not k.endswith("!") and not re.match(r"m\d+\.", k)):
        print("      %-18s %8d %8d" % (key, total[key], total[key + "!"]))


def map_yards():
    """{uiMapID: (width, height) in yards} for each map drawn whole from one world region
    (UiMapAssignment, UiMin 0,0 to UiMax 1,1: every zone, city and battleground of
    Forever's; Azeroth is drawn from two). The map's x runs along world Y (Region_1 to
    Region_4), its y along world X (Region_0 to Region_3)."""
    import gamedata
    rows = gamedata.by(gamedata.table("UiMapAssignment"), "UiMapID")
    out = {}
    for ui, assigned in rows.items():
        a = assigned[0]
        whole = [float(a[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")] == [0, 0, 1, 1]
        if len(assigned) == 1 and whole:
            r = [float(a["Region_%d" % i]) for i in range(6)]
            out[int(ui)] = (r[4] - r[1], r[3] - r[0])
    return out


# The checklist's Walk tasks (plan.md 6.1): each map cut into square cells, and the cells
# this install's path has seen. Harvest_Checklist's Grid.lua applies the same rule live
# (tools/test_checklist.py holds the two to each other).
#
# RADIUS: the yards round the player in which the server sends what stands there (m10).
# Measured only as a lower bound: 45 yd. A lone creature's nameplate first showed 40 to 51
# yd from where its dialog later opened (npcs 2137, 4731, 4773, 10468, 10837, 10839,
# 11057, 11184, 12740, 256222, 276793 among 40, 2026-11-30 to 12-02), never further, and
# this player's nameplateMaxDistance is 45: a plate shows the creature was sent, and
# cannot show one sent from further. The true radius is unmeasured above 45; a cell sized
# from a bound below it is smaller than it need be, never called seen when it was not.
# The player's number to set once measured (a plate distance raised by the player, or the
# cache files' new rows after a walk, plan.md m10).
RADIUS = 45.0
# A cell's side, so that from anywhere in a cell the whole cell lies within RADIUS
CELL = RADIUS / math.sqrt(2)
# The path's points that see the ground: on foot or as a ghost. Not on a taxi: how far
# the ground lies below a flight is unmeasured.
WALKING = (None, "ghost")


def grid_maps():
    """{uiMapID: (width, height) in yards} of the maps cut into cells: every map drawn whole
    from one region (map_yards) but the continents (UiMap Type 2), whose ground is their
    zones'."""
    import gamedata
    kinds = {int(r["ID"]): int(r["Type"]) for r in gamedata.table("UiMap")}
    return {m: size for m, size in map_yards().items() if kinds.get(m) != 2}


def grid(w, h):
    """A map's (columns, rows) of cells; the last of each may run past its edge."""
    return math.ceil(w / CELL), math.ceil(h / CELL)


def seen_from(x, y, w, h):
    """The cells (row * columns + column) a path point at x, y (thousandths of the map) sees:
    each lying wholly within RADIUS of it, the cell cut at the map's edge. The point is the
    player's place rounded to a thousandth, so up to half a thousandth each way off: the
    reach is RADIUS less that."""
    cols, rows = grid(w, h)
    reach = RADIUS - math.sqrt(w * w + h * h) / 2000
    px, py = x * w / 1000, y * h / 1000
    out = []
    for row in range(max(0, math.floor((py - reach) / CELL)), min(rows - 1, math.floor((py + reach) / CELL)) + 1):
        far_y = max(abs(row * CELL - py), abs(min((row + 1) * CELL, h) - py))
        for col in range(max(0, math.floor((px - reach) / CELL)), min(cols - 1, math.floor((px + reach) / CELL)) + 1):
            far_x = max(abs(col * CELL - px), abs(min((col + 1) * CELL, w) - px))
            if far_x * far_x + far_y * far_y <= reach * reach:
                out.append(row * cols + col)
    return out


def seen_cells(recs, maps):
    """{uiMapID: set of cells} the path's walking points have seen, on the gridded maps."""
    out = defaultdict(set)
    for rec in recs:
        if rec["kind"] == "at" and rec["as"] in WALKING and rec["x"] is not None and rec["map"] in maps:
            w, h = maps[rec["map"]]
            out[rec["map"]].update(seen_from(rec["x"], rec["y"], w, h))
    return out


def runs(cells):
    """Sorted cells as [first, count, first, count, ...]"""
    out = []
    for c in sorted(cells):
        if out and out[-2] + out[-1] == c:
            out[-1] += 1
        else:
            out += [c, 1]
    return out


def tasks_lua(install, seq, maps, seen, now=None):
    """Harvest_Tasks\\Tasks.lua: every gridded map's size and the cells seen, as runs; every
    other cell is a Walk task. `seq` is the newest chunk read: the checklist reads the
    journal's later chunks, and the session's own path, itself."""
    out = ["-- written by tools/harvest.py checklist from Harvest's journal and the client's map tables;",
           "-- never edited by hand. The cell's side is radius / sqrt(2); radius is harvest.py's RADIUS (m10).",
           "HarvestTasks = { made = %d, install = \"%s\", seq = %d, radius = %r, maps = {" % (
               int(now or time.time()), install, seq, RADIUS)]
    for m in sorted(maps):
        w, h = maps[m]
        cols, rows = grid(w, h)
        out.append("[%d] = { w = %r, h = %r, cols = %d, rows = %d, seen = { %s } }," % (
            m, w, h, cols, rows, ", ".join(map(str, runs(seen.get(m, ()))))))
    out.append("} }")
    return "\n".join(out) + "\n"


def print_checklist(db, chunks):
    """Writes Tasks.lua into the game's Harvest_Tasks and says, per map walked, what it holds."""
    import game
    maps = grid_maps()
    seen = seen_cells(records(chunks.values()), maps)
    text = tasks_lua(db.get("install"), max(chunks, default=0), maps, seen)
    folder = game.addons()
    where = folder and os.path.join(folder, "Harvest_Tasks")
    if where and os.path.isdir(where):
        path = os.path.join(where, "Tasks.lua")
        with open(path + ".part", "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        os.replace(path + ".part", path)
        print("wrote %s (%d KB); the game reads it at the next reload" % (path, len(text) // 1024))
    else:
        print("Harvest_Tasks is not in the game's AddOns (%s): nothing written" % folder)
    print("cells %.1f yd a side (RADIUS %.0f yd, a lower bound: harvest.py), on %d maps; seen of each walked:" % (
        CELL, RADIUS, len(maps)))
    for m, cells in sorted(seen.items(), key=lambda e: -len(e[1])):
        cols, rows = grid(*maps[m])
        print("  map %d: %d of %d cells (%.1f%%)" % (m, len(cells), cols * rows, 100 * len(cells) / (cols * rows)))


def print_path(recs):
    maps = defaultdict(lambda: {"n": 0, "xs": [], "ys": [], "walked": 0.0, "as": Counter()})
    before = None
    for rec in recs:
        if rec["kind"] == "session":
            before = None  # a new session: no step from the last one's end
        if rec["kind"] != "at":
            continue
        m = maps[rec["map"]]
        m["n"] += 1
        m["as"][rec["as"] or "on foot"] += 1
        if rec["x"] is not None:
            m["xs"].append(rec["x"])
            m["ys"].append(rec["y"])
            if before and before["map"] == rec["map"] and before["x"] is not None:
                m["walked"] += math.hypot(rec["x"] - before["x"], rec["y"] - before["y"])
        before = rec
    if not maps:
        print("no ground walked yet")
    for where, m in sorted(maps.items(), key=lambda e: -e[1]["n"]):
        extent = "x %.1f-%.1f%%, y %.1f-%.1f%%" % (min(m["xs"]) / 10, max(m["xs"]) / 10, min(m["ys"]) / 10, max(m["ys"]) / 10) if m["xs"] else "no position given there"
        print("map %s: %d breadcrumbs (%s), %s, path %.1f%% of the map's width" % (
            where, m["n"], ", ".join("%s %d" % e for e in sorted(m["as"].items())), extent, m["walked"] / 10))


def print_compare(recs):
    """Loot's kills since the journal's first record, from its kill log, beside the
    journal's (equal while Loot is fed by Harvest alone); and each item's share of the
    corpses opened, the journal's beside Loot's over all its time (its item tallies
    carry no times), quest items from its quest tally."""
    text = market.saved("WowCompanion_Loot")
    at = text.find("WowCompanionLootDB = {") if text else -1
    if at < 0:
        print("no WowCompanion_Loot save to compare with")
        return
    db = market.lua_table(text, text.index("{", at))
    mobs = db.get("mobs") or {}
    since = min((r["at"] for r in recs if r["at"] is not None), default=None)
    logged = Counter()
    for line in (db.get("log") or {}).values() if isinstance(db.get("log"), dict) else db.get("log") or []:
        t, npc, _ = line.split(" ")
        if since is not None and int(t) >= since:
            logged[int(npc)] += 1
    creatures, _, _ = facts(recs)
    journal_kills = {npc: c.kills for npc, c in creatures["solo"].items()}
    for npc, c in creatures.get("group", {}).items():
        journal_kills[npc] = journal_kills.get(npc, 0) + c.kills
    differ = {npc for npc in set(journal_kills) | set(logged) if journal_kills.get(npc, 0) != logged[npc]}
    print("kills since the journal began: journal %d, Loot's log %d; %s" % (
        sum(journal_kills.values()), sum(logged.values()),
        "every creature the same" if not differ else "differ for " + ", ".join(
            "npc %d (%d against %d)" % (n, journal_kills.get(n, 0), logged[n]) for n in sorted(differ))))
    shown = 0
    for npc, c in sorted(creatures["solo"].items(), key=lambda e: (-e[1].opened.n, e[0])):
        m = mobs.get(npc)
        if not m or not c.opened.n:
            continue
        shown += 1
        corpses = m.get("n", 0) + m.get("e", 0)
        theirs = {r["id"]: r.get("n", 0) for r in (m.get("q") or {}).values() if isinstance(r, dict) and "id" in r}
        theirs.update({item: r["n"] for item, r in (m.get("i") or {}).items()})
        print("npc %d: journal %d corpses opened | Loot, all its time, %d opened + %d empty" % (
            npc, c.opened.n, m.get("n", 0), m.get("e", 0)))
        for item, (n, _, _) in sorted(c.opened.items.items(), key=lambda e: (-e[1][0], e[0])):
            lo, hi = wilson(n, c.opened.n)
            r = theirs.get(item)
            print("    item %d: journal %d/%d opened [%.1f-%.1f%%] | Loot %s" % (
                item, n, c.opened.n, 100 * lo, 100 * hi,
                "%d/%d, %.1f%%" % (r, corpses, 100 * r / corpses) if r and corpses else "never"))
    if not shown:
        print("no creature in both yet")


def when(at):
    return time.strftime("%Y-%m-%d", time.localtime(at)) if at else "?"


def costs(row):
    parts = ["item %d x%d" % e for e in sorted(row["items"].items())]
    parts += ["currency %d x%d" % e for e in sorted(row["currencies"].items())]
    return " + " + ", ".join(parts) if parts else ""


def print_vendors(recs, only=None):
    shown = False
    for npc, rows in sorted(vendors(recs).items()):
        rows = rows if only in (None, npc) else {i: r for i, r in rows.items() if i == only}
        if not rows:
            continue
        shown = True
        print("npc %d:" % npc)
        for item, r in sorted(rows.items()):
            print("    item %d: %dc for %d%s%s (seen %s)" % (item, r["price"], r["stack"], costs(r),
                  "" if r["stock"] == -1 else ", stock %d" % r["stock"], when(r["at"])))
    if not shown:
        print("no vendor list holds it yet")


def stock_seen(recs):
    """{(npc, item): [(time, stock), ...]} for each limited row (stock not -1), one entry per
    sighting (a change of stock, or the same stock over 10 minutes later), oldest first. A list with rows left out
    (hid) still counts for the rows it holds."""
    out = collections.defaultdict(list)
    for rec in recs:
        if rec["kind"] != "vendor":
            continue
        for row in rec["rows"]:
            if row["stock"] != -1:
                seen = out[(rec["npc"], row["item"])]
                # the same stock again within one stop is the same sighting
                if not seen or seen[-1][1] != row["stock"] or rec["at"] - seen[-1][0] > 600:
                    seen.append((rec["at"], row["stock"]))
    return out


def restocks(seen):
    """What the visits bound a restock to: each rise in stock between two visits says one
    came in that gap ((before, after) seconds); a fall is a purchase, ours or another's."""
    return [(a[0], b[0]) for a, b in zip(seen, seen[1:]) if b[1] > a[1]]


def print_stock(recs, only=None):
    shown = False
    for (npc, item), seen in sorted(stock_seen(recs).items()):
        if only not in (None, npc, item):
            continue
        shown = True
        print("npc %d item %d: %s" % (npc, item, ", ".join(
            "%s %d" % (time.strftime("%m-%d %H:%M", time.localtime(t)), n) for t, n in seen)))
        for a, b in restocks(seen):
            print("    restocked between %s and %s (within %.1f h)" % (
                time.strftime("%m-%d %H:%M", time.localtime(a)), time.strftime("%m-%d %H:%M", time.localtime(b)), (b - a) / 3600))
    if not shown:
        print("no limited stock seen yet" + ("" if only is None else " for %d" % only))


def print_trainers(recs, only=None):
    shown = False
    for npc, rows in sorted(trainers(recs).items()):
        rows = rows if only in (None, npc) else {s: r for s, r in rows.items() if s == only}
        if not rows:
            continue
        shown = True
        print("npc %d:" % npc)
        for spell, r in sorted(rows.items()):
            need = ", ".join(p for p in ("level %s" % r["level"] if r["level"] else "",
                                         "skill %s" % r["rank"] if r["rank"] else "") if p)
            cost = "?" if r["cost"] is None else "%dc" % r["cost"]
            print("    spell %d: %s, %s%s (seen %s)" % (spell, cost, r["state"], ", needs " + need if need else "", when(r["at"])))
    if not shown:
        print("no trainer list holds it yet")


def print_handins(recs, only=None):
    for item, h in sorted(handins(recs).items()):
        if only not in (None, item):
            continue
        gives = ", ".join("currency %d x%d" % e for e in sorted(h["currencies"].items())) or "no currency"
        print("item %d x%d: %s (quest %s, seen %s)" % (item, h["n"], gives, h["quest"], when(h["at"])))


def spot(x, y):
    return "?" if x is None else "%.1f,%.1f" % (x / 10, y / 10)


def print_vignettes(recs, only=None):
    shown = False
    for vid, v in sorted(vignettes(recs).items()):
        if only not in (None, vid, v["id"]):
            continue
        shown = True
        places = sorted({(m, spot(x, y)) for m, x, y, _ in v["places"]}, key=str)
        print("vignette %d: %s, type %s%s; seen %d times, last %s; at %s" % (
            vid, "%s %d" % (v["src"], v["id"]) if v["src"] else "no creature or object", v["type"],
            ", rewards quest %d" % v["quest"] if v["quest"] else "", len(v["places"]), when(v["places"][-1][3]),
            ", ".join("map %s %s" % p for p in places)))
    if not shown:
        print("no vignette seen yet")


def print_maps(recs, kind, key, only, line):
    shown = False
    for where, rows in sorted(maps(recs, kind, key).items()):
        rows = rows if only in (None, where) else {k: r for k, r in rows.items() if k == only}
        if not rows:
            continue
        shown = True
        print("map %d:" % where)
        for k, r in sorted(rows.items()):
            print("    %s %d at %s%s (seen %s)" % (key, k, spot(r["x"], r["y"]), line(r), when(r["at"])))
    if not shown:
        print("no %s list holds it yet" % kind)


def print_questgivers(recs, only=None):
    print_maps(recs, "questline", "quest", only, lambda r: ", quest line %d" % r["line"] if r["line"] else "")


def print_taxis(recs, only=None):
    print_maps(recs, "taxi", "node", only, lambda r: ", faction %s, %s" % (
        r["faction"], {True: "known", False: "unknown", None: "known?"}[r["known"]]))


def print_pois(recs, only=None):
    print_maps(recs, "poi", "poi", only, lambda r: "".join(
        ", %s %s" % (name, r[name]) for name in ("texture", "faction", "link") if r[name] is not None))


def main():
    what = sys.argv[1] if len(sys.argv) > 1 else "all"
    db, chunks = journal()
    if db is None:
        print("no journal yet: Harvest writes HarvestDB at the first reload or logout after it is installed")
        return
    if what == "checklist":
        print_checklist(db, chunks)
        return
    recs = records(chunks.values())
    only = int(sys.argv[2]) if len(sys.argv) > 2 else None
    readers = {"vendors": print_vendors, "stock": print_stock, "trainers": print_trainers, "handins": print_handins, "vignettes": print_vignettes,
               "questgivers": print_questgivers, "taxis": print_taxis, "pois": print_pois}
    if what in readers:
        readers[what](recs, only)
        return
    sessions = [r for r in recs if r["kind"] == "session"]
    print("install %s, schema %s: %d chunks kept (%d KB), %d records, recording %s" % (
        db.get("install"), db.get("schema"), len(chunks), sum(len(c) for c in chunks.values()) // 1024, len(recs),
        "on" if db.get("on") else "off"))
    if sessions:
        print("builds %s; %d kills" % (", ".join(sorted({str(s.get("build")) for s in sessions if s.get("build")})), sum(r["kind"] == "kill" for r in recs)))
    if what in ("all", "rates"):
        print("\n-- rates")
        print_rates(recs, only)
    if what in ("all", "measure"):
        print("\n-- measurements")
        print_measure(recs)
    if what in ("all", "path"):
        print("\n-- path")
        print_path(recs)
    if what == "compare":
        print("\n-- beside WowCompanion_Loot's tallies")
        print_compare(recs)


if __name__ == "__main__":
    main()
