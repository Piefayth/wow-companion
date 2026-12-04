"""The Forever TrinityCore world's spawns and relations packed into addon/Compendium_TrinityCore.

    python -I tools/data/trinity_pack.py          replay (cached), reduce, write the addon's files
    python -I tools/data/trinity_pack.py stats    counts by origin, written nowhere

What the server's database says the world holds: every creature's spawn points, the world objects
players open (chests and gathering nodes, mailboxes, fishing holes, quest objects), who sells
what, who teaches what (and what kind of trainer), who gives and takes which quest. Never its
text (names, gossip, quest text: Blizzard's), never its loot chances.

Each row keeps where its values came from: the sql/custom/world file that last wrote it and the
statement's line (trinity_replay.py), named by an origin read from the file's name (ORIGINS).
A row any file naming Wowhead or Questie in its name or its header (the comment lines before its
first statement) ever wrote is left out whole: those numbers came from Wowhead's pages or the
Questie project, neither ours to pass on. The rule is by the file's own words, so it leaves out
more than the rows actually taken from them, never less.

Places are written as the game's maps place them: the client's UiMapAssignment table (gamedata.py)
turns a world position into thousandths of its continent (maps(): the game itself then says which
zone shows that point); a spawn no assignment holds (inside instances the table has no row for)
is counted, not written.

The addon's files are Lua, a record one string as Compendium_EGLink's (tab-separated fields, lists
';', parts ','). It is LoadOnDemand: nothing reads it yet (the Compendium's reading of it waits on
drawing a world of spawn points within the frame budget: a first fold of it made the map's frames
100 ms), so it costs nothing at login until something loads it.
Licence: GPL-2.0-or-later as TrinityCore's, shipped under GPL-3.0-or-later with this repository.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import trinity  # noqa: E402
import trinity_replay  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "addon", "Compendium_TrinityCore")
PER_FILE = 12000

# origin by the file's name, first match wins (the file's link says more)
ORIGINS = [
    ("baseline", re.compile(r"_world_forever_baseline_")),
    ("live", re.compile(r"live_sniff")),
    ("sniff", re.compile(r"sniff")),
    ("anocore", re.compile(r"anocore")),
    ("vmangos", re.compile(r"vmangos")),
    ("inferred", re.compile(r"guess|infer|nosniff")),
]
OTHER = "fix"
# words the Compendium shows for each origin
WORDS = {
    "baseline": "the server's base world (converted from VMaNGOS, Classic 1.12), 2026-09-27",
    "live": "recorded on the live servers",
    "sniff": "recorded on the official beta",
    "anocore": "from another Forever server project (AnoCore)",
    "vmangos": "from VMaNGOS (Classic 1.12)",
    "inferred": "inferred by the server's authors",
    "fix": "a fix by the server's authors",
    "release": "in the server's 2026-10-14 release (the file that wrote it not known exactly)",
}
TAINT = re.compile(r"wowhead|questie", re.I)

# gameobject_template types kept: chest (nodes, containers), mailbox, fishing hole, quest giver
GO_TYPES = {3, 19, 25, 2}


def origin(name):
    for key, rx in ORIGINS:
        if rx.search(name):
            return key
    return OTHER


def header(text):
    """The comment lines before a file's first statement."""
    out = []
    for line in text.split("\n"):
        s = line.strip()
        if not s:
            continue
        if s.startswith("--") or s.startswith("#") or s.startswith("/*"):
            out.append(s)
            continue
        break
    return "\n".join(out)


def tainted_files(files):
    return {n for n in files if TAINT.search(n) or TAINT.search(header(trinity.custom_text(n)))}


def maps():
    """world (map, x, y) -> (uiMap, x, y in thousandths of it): on the continent whose region holds
    the point, to two decimals (a hundredth of a thousandth, under half a yard on Kalimdor), so the
    game itself puts it on the zone it shows there (the Compendium's onZone: GetMapInfoAtPosition,
    the same as other players' points on a continent); where no continent holds it (Zephras Isle),
    on the smallest map that does, a map with a place in the world map's tree before an orphan of
    the same region (Zephras Isle has two, the game showing the one under Azeroth)."""
    import gamedata
    uimaps = {r["ID"]: r for r in gamedata.table("UiMap")}
    by = {}
    for r in gamedata.table("UiMapAssignment"):
        f = {k: float(v) for k, v in r.items() if k.startswith(("UiMin", "UiMax", "Region"))}
        area = (f["Region_3"] - f["Region_0"]) * (f["Region_4"] - f["Region_1"])
        um = uimaps.get(r["UiMapID"])
        continent = 0 if um and um["Type"] == "2" else 1
        orphan = 0 if um and um["ParentUiMapID"] not in ("", "0") else 1
        by.setdefault(int(r["MapID"]), []).append(((continent, orphan, area, -int(r["OrderIndex"])), int(r["UiMapID"]), f))
    for v in by.values():
        v.sort(key=lambda t: t[0])

    def place(mapid, x, y):
        for order, ui, f in by.get(mapid, ()):
            if f["Region_0"] <= x <= f["Region_3"] and f["Region_1"] <= y <= f["Region_4"]:
                u = f["UiMin_0"] + (f["Region_4"] - y) / (f["Region_4"] - f["Region_1"]) * (f["UiMax_0"] - f["UiMin_0"])
                v = f["UiMin_1"] + (f["Region_3"] - x) / (f["Region_3"] - f["Region_0"]) * (f["UiMax_1"] - f["UiMin_1"])
                return ui, "%.2f" % (u * 1000), "%.2f" % (v * 1000)
        return None
    return place


class Files:
    """The files rows cite, numbered: index -> (name, origin)."""

    def __init__(self):
        self.names, self.index = [], {}

    def of(self, name):
        if name not in self.index:
            self.names.append(name)
            self.index[name] = len(self.names)
        return self.index[name]


def build(result):
    """The addon's records from a replay (trinity_replay.run): (records, files cited, counts by
    table and origin, rows left out by table, spawns no map holds)."""
    place = maps()
    fl = Files()
    counts, left_out = {}, {}
    unplaced = {"creature": 0, "gameobject": 0}

    def rows(tab):
        """(column index, row, citation) of a tracked table's rows not left out."""
        cols, key, rs = result["tables"][tab]
        c = {n.lower(): i for i, n in enumerate(cols)}
        for row, writer, marked in rs:
            if marked:
                left_out[tab] = left_out.get(tab, 0) + 1
                continue
            if writer == "release":
                o, src = "release", "0:0"
            else:
                name, line = writer.rsplit(":", 1)
                o, src = origin(name), "%d:%s" % (fl.of(name), line)
            counts.setdefault(tab, {}).setdefault(o, 0)
            counts[tab][o] += 1
            yield c, row, src

    out = {"npc": {}, "object": {}, "vendor": {}, "trainer": {}, "lessons": {}, "qstart": {}, "qend": {}}
    for c, row, src in rows("creature"):
        p = place(row[c["map"]], row[c["position_x"]], row[c["position_y"]])
        if p is None:
            unplaced["creature"] += 1
            continue
        out["npc"].setdefault(row[c["id"]], []).append("%d,%s,%s,%s" % (p + (src,)))
    gcols, _, grows = result["tables"]["gameobject_template"]
    gi, ti = gcols.index("entry"), gcols.index("type")
    gtypes = {r[gi]: r[ti] for r, _, _ in grows}
    quest_objects = {r[0] for r, _, _ in result["tables"]["gameobject_queststarter"][2]} |         {r[0] for r, _, _ in result["tables"]["gameobject_questender"][2]}
    for c, row, src in rows("gameobject"):
        entry = row[c["id"]]
        if gtypes.get(entry) not in GO_TYPES and entry not in quest_objects:
            continue
        p = place(row[c["map"]], row[c["position_x"]], row[c["position_y"]])
        if p is None:
            unplaced["gameobject"] += 1
            continue
        out["object"].setdefault(entry, []).append("%d,%s,%s,%s" % (p + (src,)))
    # vendors: item, max count, restock seconds, extended cost; a negative item is TrinityCore's
    # reference to another vendor's whole list (its rows sold here too, each with its own citation)
    lists = {}
    for c, row, src in rows("npc_vendor"):
        if row[c["type"]] != 1:          # 1: an item (2: a currency)
            continue
        lists.setdefault(row[c["entry"]], []).append((row[c["item"]], "%d,%d,%d,%s" % (
            row[c["maxcount"]] or 0, row[c["incrtime"]] or 0, row[c["extendedcost"]] or 0, src)))

    def wares(entry, seen):
        for item, rest in lists.get(entry, ()):
            if item < 0:
                if -item not in seen:
                    yield from wares(-item, seen | {-item})
            else:
                yield "%d,%s" % (item, rest)
    for entry in lists:
        got = sorted(set(wares(entry, {entry})))
        if got:
            out["vendor"][entry] = got
    # trainers: the creature's trainer, its kind, each lesson's spell, cost, skill line and rank, level
    kinds = {row[c["id"]]: row[c["type"]] for c, row, _ in rows("trainer")}
    lessons = {}
    for c, row, src in rows("trainer_spell"):
        lessons.setdefault(row[c["trainerid"]], []).append("%d,%d,%d,%d,%d,%s" % (
            row[c["spellid"]], row[c["moneycost"]] or 0, row[c["reqskillline"]] or 0,
            row[c["reqskillrank"]] or 0, row[c["reqlevel"]] or 0, src))
    # a trainer's lessons once (many creatures share a trainer list), each creature naming its list
    for c, row, src in rows("creature_trainer"):
        tid, npc = row[c["trainerid"]], row[c["creatureid"]]
        if tid in lessons and npc not in out["trainer"]:
            out["trainer"][npc] = "%d\t%d\t%s" % (tid, kinds.get(tid, -1), src)
            out["lessons"][tid] = lessons[tid]
    # quest relations: n<creature> or o<object> -> quest, citation
    for tab, kind, prefix in (("creature_queststarter", "qstart", "n"), ("creature_questender", "qend", "n"),
                              ("gameobject_queststarter", "qstart", "o"), ("gameobject_questender", "qend", "o")):
        for c, row, src in rows(tab):
            out[kind].setdefault("%s%d" % (prefix, row[c["id"]]), []).append("%d,%s" % (row[c["quest"]], src))
    return out, fl, counts, left_out, unplaced


NOTICE = """Compendium: the server's database
=================================

The data in this folder was generated by WoW Companion's tools/data/trinity_pack.py from the
Forever TrinityCore world database:

  https://github.com/%(repo)s/tree/forever
  the release %(release)s and every sql/custom/world file at commit %(rev)s

It holds facts only: creature and world-object spawn points (as the game's map positions), what
vendors sell, what trainers teach and their kind, which creatures and objects start and end which
quests. Each record names the file that last wrote it (CompendiumTrinityCore.files) and the line of
that statement, so it can be read at
https://github.com/%(repo)s/blob/%(rev)s/sql/custom/world/<file>#L<line>.

Rows that any file naming Wowhead or Questie (in its name or its opening comment) ever wrote were
left out: those values came from Wowhead's pages or the Questie project.

Licence: the TrinityCore project's database is licensed under the GNU General Public License,
version 2 or (at your option) any later version; this derived data is distributed under the GNU
General Public License version 3 or later, as WoW Companion is (its LICENSE file holds the text).
Credit: the TrinityCore project (https://www.trinitycore.org) and the advocaite/TrinityCore
"forever" branch's authors.
"""


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\t", "\\t").replace("\n", "\\n") + '"'


def write(out, fl):
    os.makedirs(OUT, exist_ok=True)
    for f in os.listdir(OUT):
        if f.startswith("Data") and f.endswith(".lua"):
            os.remove(os.path.join(OUT, f))
    files, sizes = [], {}
    for kind, recs in out.items():
        rows = sorted(recs.items())
        for n in range(0, max(1, len(rows)), PER_FILE):
            part = rows[n:n + PER_FILE]
            name = "Data_%s%d.lua" % (kind, n // PER_FILE + 1)
            lines = ["-- generated by tools/data/trinity_pack.py: the Forever TrinityCore world, GPL-2.0-or-later (LICENSE)",
                     "local d = CompendiumTrinityCore.%s" % kind]
            for key, val in part:
                k = lua_str(key) if isinstance(key, str) else str(key)
                s = val if isinstance(val, str) else ";".join(sorted(val))
                lines.append("d[%s]=%s" % (k, lua_str(s)))
            body = "\n".join(lines) + "\n"
            with open(os.path.join(OUT, name), "w", encoding="utf-8", newline="\n") as f:
                f.write(body)
            files.append(name)
            sizes[kind] = sizes.get(kind, 0) + len(body.encode("utf-8"))
    fnames = ", ".join(lua_str(n) for n in fl.names)
    forigins = ", ".join(lua_str(origin(n)) for n in fl.names)
    words = ", ".join("%s = %s" % (k, lua_str(v)) for k, v in sorted(WORDS.items()))
    head = "\n".join([
        "-- generated by tools/data/trinity_pack.py: the Forever TrinityCore world, GPL-2.0-or-later (LICENSE)",
        "CompendiumTrinityCore = { npc = {}, object = {}, vendor = {}, trainer = {}, lessons = {}, qstart = {}, qend = {},",
        "\trepo = %s, commit = %s, release = %s, dir = %s," % (lua_str(trinity.REPO), lua_str(trinity.REV),
                                                               lua_str(trinity.RELEASE), lua_str(trinity.CUSTOM)),
        "\tfiles = { %s }," % fnames,
        "\torigins = { %s }," % forigins,
        "\twords = { %s, base = %s }," % (words, lua_str("TrinityCore's base data under the server's release")),
        "\tcredit = %s }" % lua_str(
            "Forever TrinityCore world database (https://github.com/advocaite/TrinityCore/tree/forever), "
            "GPL-2.0-or-later; spawns, vendors, trainers and quest relations, each with the file that wrote it."), ""])
    with open(os.path.join(OUT, "Data.lua"), "w", encoding="utf-8", newline="\n") as f:
        f.write(head)
    toc = "\n".join([
        "## Interface: 16001",
        "## Title: Compendium: the server's database",
        "## Notes: The Forever TrinityCore world database's spawns, vendors, trainers and quest givers, each with the file that wrote it, for the Compendium. GPL-2.0-or-later.",
        "## Group: WowCompanion",
        "## LoadOnDemand: 1",
        "## Author: data: the Forever TrinityCore project (GPL-2.0-or-later); packed by WoW Companion",
        "",
        "Data.lua"] + files) + "\n"
    with open(os.path.join(OUT, "Compendium_TrinityCore.toc"), "w", encoding="utf-8", newline="\n") as f:
        f.write(toc)
    return files, sizes


def main(argv):
    result = trinity_replay.run(quiet=True)
    out, fl, counts, left_out, unplaced = build(result)
    print("files naming Wowhead or Questie: %d; rows they ever wrote, left out: %s" % (len(result["marked"]), left_out))
    for tab, by in sorted(counts.items()):
        print("  %-24s %s" % (tab, ", ".join("%s %d" % kv for kv in sorted(by.items(), key=lambda kv: -kv[1]))))
    print("unplaced spawns (no UiMapAssignment holds them): %s" % unplaced)
    if argv[:1] == ["stats"]:
        return
    files, sizes = write(out, fl)
    total = 0
    for k, v in sorted(sizes.items()):
        print("%-8s %6d records %8.0f KB" % (k, len(out[k]), v / 1024))
        total += v
    print("total %.0f KB in %s" % (total / 1024, OUT))


if __name__ == "__main__":
    main(sys.argv[1:])
