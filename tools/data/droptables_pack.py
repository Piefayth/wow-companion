"""Forever Drop Tables' shared drop counts reduced into the Compendium's data addon,
addon/Compendium_DropTables.

    python -I tools/data/droptables_pack.py          fetch (cached), reduce, write the addon's data files
    python -I tools/data/droptables_pack.py stats    what the reduction holds, written nowhere

Source: valcheffnet/DropTables on GitHub, data/shared.json at a pinned commit (CC BY-SA 4.0; credit
"Forever Drop Tables contributors, https://github.com/valcheffnet/DropTables"). Its counts are
players' own `/dt export`s, Everloot's public corpus (CC BY-SA 4.0) and EG Link's solo corpses
(CC BY 4.0), all from Forever's live servers, and Blackthornes Farmer's harvest (MIT), counted on the
Forever beta: the merge sums them into one set of counts a mob, so a mob's counts say how many of its
corpses came from the beta import (`from`), never which of its drops did.

Kept: each mob's levels, its kills, lootable and opened corpses (its solo kills' apart too) and what they held (the group sizes
added, as Drop Tables' README says to), its coin, what skinning gave, the cells of the map it was killed
in (Drop Tables' 50 x 50 grid, kills a cell) and the kills a map. Positionless map totals
from the pinned beta import are source details, not locations in this client. Never its names: a mob no player
named takes the name QuestieDB has for it, and nothing in the file says which those are, so none is
taken; the Compendium names a creature from the game's own cache, else EG Link's records.

The addon's files are Lua: each record one string of tab-separated fields (lists ';', parts ','), parsed
when the Compendium first asks for it (Claims.lua in Harvest_Checklist). The addon is in the
WowCompanion group and loads at login: about 670 KB of Lua (at 651 KB it was read in 9 ms in Lua
5.1). Licence: CC BY-SA 4.0 (the
pack is adapted from their data), with their credit and the notices of what they import in the addon's
LICENSE-DATA.txt.
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch  # noqa: E402
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

REPO = "valcheffnet/DropTables"
COMMIT = "1ff0c57f709fecb7d167042684f79f0aa5727738"
RAW = "https://raw.githubusercontent.com/%s/%s/" % (REPO, COMMIT)
CREDIT = ("Forever Drop Tables contributors, https://github.com/valcheffnet/DropTables; CC BY-SA 4.0 "
          "(https://creativecommons.org/licenses/by-sa/4.0/); reduced and reshaped for the Compendium.")
BETA = "blackthornes-mit"  # the one import counted on the Forever beta (data/README.md)

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "addon", "Compendium_DropTables")
PER_FILE = 12000  # records a data file: two constants each, far under Lua 5.1's 262,143


def get(path):
    return fetch.cached("droptables", COMMIT, path, RAW + path)


def corpses(v):
    """An install's kills of a mob in `from`: a number, or kills by group size."""
    return v if isinstance(v, (int, float)) else sum(v.values())


def counted(items):
    return ";".join("%d,%d,%d" % (int(i), round(v.get("drops", 0)), round(v.get("qty", 0)))
                    for i, v in sorted(items.items(), key=lambda kv: int(kv[0])))


def beta_geography(archive, resets):
    # build_data.py:after_reset skips pre-hotfix imports; 'from' can still
    # include their old kills to prevent re-import. Those are not map evidence.
    until = archive["source"]["collectedUntil"]
    return {i: m for i, m in archive["result"]["sources"][BETA]["mobs"].items()
            if i not in resets or until >= resets[i]["since"]}


def reduce(shared, beta_mobs):
    """{ npc: record string }, { item: record string }"""
    mobs, dropped, skinned = {}, {}, {}
    for i, m in sorted(shared["mobs"].items(), key=lambda kv: int(kv[0])):
        npc = int(i)
        kills = lootable = opened = copper = coin = 0
        items = {}
        # the solo bucket apart too, its counts and what its corpses held (a group's corpse meant for
        # another member is not lootable to the one counting: its share is the solo kills' alone)
        solo = (m.get("buckets") or {}).get("1") or {}
        smo = solo.get("money") or {}
        for b in (m.get("buckets") or {}).values():
            kills += b.get("kills", 0)
            lootable += b.get("lootable", 0)
            opened += b.get("opened", 0)
            mo = b.get("money") or {}
            copper += mo.get("copper", 0)
            coin += mo.get("drops", 0)
            for it, v in (b.get("items") or {}).items():
                got = items.setdefault(it, {"drops": 0, "qty": 0})
                got["drops"] += v.get("drops", 0)
                got["qty"] += v.get("qty", 0)
        sk = m.get("skins") or {}
        spots = ";".join("%d,%d,%d" % (int(mp), int(c), round(n))
                         for mp, cells in sorted((m.get("spots") or {}).items(), key=lambda kv: int(kv[0]))
                         for c, n in sorted(cells.items(), key=lambda kv: int(kv[0])))
        frm = m.get("from") or {}
        # The upstream merge sums maps, but a beta map count with no position
        # is a source report, not a location on today's map with the same number.
        # Subtract only that contributor: live evidence on that map stays live.
        source = beta_mobs.get(i, {}) if BETA in frm else {}
        maps = dict(m.get("maps") or {})
        unplaced = {}
        for mp, n in (source.get("maps") or {}).items():
            if not (source.get("cells") or {}).get(mp):
                if n <= 0 or maps.get(mp, 0) + 1e-6 < n:
                    raise ValueError(f"{npc}: beta map {mp} count inconsistent with pinned aggregate")
                unplaced[mp] = n
                rem = maps[mp] - n
                if rem <= 1e-6:
                    del maps[mp]
                else:
                    maps[mp] = rem
        beta = round(corpses(frm[BETA])) if BETA in frm else 0
        total = round(sum(corpses(v) for v in frm.values()))
        mobs[npc] = "\t".join([str(m.get("minLevel", "")), str(m.get("maxLevel", "")),
                               "%d,%d,%d,%d,%d,%d,%d,%d,%d,%d" % (round(kills), round(lootable), round(opened), round(copper), round(coin),
                                                                   round(solo.get("kills", 0)), round(solo.get("lootable", 0)),
                                                                   round(solo.get("opened", 0)), round(smo.get("copper", 0)), round(smo.get("drops", 0))),
                               counted(items), str(round(sk.get("skinned", 0))) if sk else "", counted(sk.get("items") or {}),
                               spots, map_counts(maps), "%d,%d" % (beta, total), counted(solo.get("items") or {})])
        if unplaced:
            mobs[npc] += "\t" + map_counts(unplaced)
        for it in items:
            dropped.setdefault(int(it), []).append(npc)
        for it in (sk.get("items") or {}):
            skinned.setdefault(int(it), []).append(npc)
    index = {}
    for it in sorted(set(dropped) | set(skinned)):
        index[it] = "%s\t%s" % (";".join(map(str, dropped.get(it, []))), ";".join(map(str, skinned.get(it, []))))
    return mobs, index


def map_counts(counts):
    return ";".join("%d,%d" % (int(mp), round(n)) for mp, n in sorted(counts.items(), key=lambda kv: int(kv[0])))


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\t", "\\t").replace("\n", "\\n") + '"'


def write(shared, mobs, index):
    os.makedirs(OUT, exist_ok=True)
    for f in os.listdir(OUT):
        if f.startswith("Data") and f.endswith(".lua"):
            os.remove(os.path.join(OUT, f))
    files, sizes = [], {}
    for kind, rows in (("mob", sorted(mobs.items())), ("item", sorted(index.items()))):
        for n in range(0, max(1, len(rows)), PER_FILE):
            name = "Data_%s%d.lua" % (kind, n // PER_FILE + 1)
            lines = ["-- generated by tools/data/droptables_pack.py: Forever Drop Tables' counts, CC BY-SA 4.0 (LICENSE-DATA.txt)",
                     "local d = CompendiumDropTables.%s" % kind]
            lines += ["d[%d]=%s" % (k, lua_str(s)) for k, s in rows[n:n + PER_FILE]]
            body = "\n".join(lines) + "\n"
            with open(os.path.join(OUT, name), "w", encoding="utf-8", newline="\n") as f:
                f.write(body)
            files.append(name)
            sizes[kind] = sizes.get(kind, 0) + len(body.encode("utf-8"))
    imports = ", ".join("{ id = %s, name = %s, licence = %s }" % (lua_str(i["id"]), lua_str(i["name"]), lua_str(i["license"]))
                        for i in shared.get("imports") or [])
    head = "\n".join([
        "-- generated by tools/data/droptables_pack.py: Forever Drop Tables' counts, CC BY-SA 4.0 (LICENSE-DATA.txt)",
        "CompendiumDropTables = { mob = {}, item = {},",
        "\trepo = %s, commit = %s, built = %d, submissions = %d," % (lua_str(REPO), lua_str(COMMIT), shared.get("built", 0),
                                                                    shared.get("submissions", 0)),
        "\timports = { %s }," % imports,
        "\tcredit = %s }" % lua_str(CREDIT), ""])
    with open(os.path.join(OUT, "Data.lua"), "w", encoding="utf-8", newline="\n") as f:
        f.write(head)
    toc = "\n".join([
        "## Interface: 16001",
        "## Title: Compendium: Forever Drop Tables' data",
        "## Notes: What Forever Drop Tables' players' corpses held on World of Warcraft: Forever (drops, coin, skinning, where they were killed), for the Compendium. Data from Forever Drop Tables contributors (https://github.com/valcheffnet/DropTables), CC BY-SA 4.0.",
        "## Group: WowCompanion",
        "## Author: data: Forever Drop Tables contributors (CC BY-SA 4.0); packed by WoW Companion",
        "",
        "Data.lua"] + files) + "\n"
    with open(os.path.join(OUT, "Compendium_DropTables.toc"), "w", encoding="utf-8", newline="\n") as f:
        f.write(toc)
    notices = "\n\n".join("%s (%s), %s\n%s\n\n%s" % (i["name"], i["license"], i.get("url", ""), i.get("copyright", ""), i.get("notice", ""))
                          for i in shared.get("imports") or [])
    lic = "\n".join([
        "Compendium: Forever Drop Tables' data",
        "",
        "The data files of this addon are adapted from Forever Drop Tables' shared database,",
        "data/shared.json of https://github.com/%s at commit %s." % (REPO, COMMIT),
        "",
        "Credit: Forever Drop Tables contributors, https://github.com/valcheffnet/DropTables",
        "",
        "Licence: Creative Commons Attribution-ShareAlike 4.0 International (CC BY-SA 4.0),",
        "https://creativecommons.org/licenses/by-sa/4.0/. These data files are shared under the same licence.",
        "",
        "Changes: the counts of each mob's group sizes added together (its solo kills' kept apart too); its levels, kills, corpses, coin,",
        "drops, skinning and kill cells kept; its names and its installs' ids left out; reshaped into Lua",
        "strings, one a mob, and an index of the mobs each item came from.",
        "",
        "Drop Tables' data imports these sources, whose credit and notices follow:",
        "",
        notices, ""])
    with open(os.path.join(OUT, "LICENSE-DATA.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write(lic)
    return sizes


def main(argv):
    shared = json.loads(get("data/shared.json"))
    beta = beta_geography(json.loads(get("data/imports/blackthornes-mit.json")), json.loads(get("data/loot-resets.json"))["mobs"])
    mobs, index = reduce(shared, beta)
    if argv[:1] == ["stats"]:
        print("mobs %d, items %d" % (len(mobs), len(index)))
        return
    sizes = write(shared, mobs, index)
    for k, n in (("mob", len(mobs)), ("item", len(index))):
        print("%-5s %6d records %8.0f KB" % (k, n, sizes.get(k, 0) / 1024))
    print("total %.0f KB in %s" % (sum(sizes.values()) / 1024, OUT))


if __name__ == "__main__":
    main(sys.argv[1:])
