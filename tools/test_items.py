"""tools/items.py, the one item source (python -I tools/guard.py tools/test_items.py):

- a record of the server's is read by its table's layout (gamedata.parse_layout, gamedata.record):
  the layout naming the whole version (a build number shared by another product's version is not
  it), strings in order, numbers at their widths, and bytes that are not exactly one record refused;
- the census: a row the server served stands over the shipped one, a hotfix item (no shipped
  ItemSparse row) takes its name and fields from the server's row, a refused item keeps its shipped
  name, the probe's quality fills a row none holds, and a field no source says is None, never 0;
  each name says whether it is the server's row's or the client's table's;
- on this PC, when the game's cache is here: every row both the cache and the shipped table hold
  reads the same name (the layout read right);
- the in-game pack (addon/WowCompanion_Items): Get finds every item of a made-up pack by halving its
  long string, first, last and lone ones too, and nothing for an ID between or past them; and finds
  every item of the real pack as items.py named it;
- no other tool answers an item question itself: gamedata.table refuses an item table (Item,
  ItemSparse, ItemSearchName, any Item*) to any caller but itemdb.py, and a file under tools/, src/ or
  crates/ other than items.py and gamedata.py that names the game's cache or the probe's save fails.
"""
import os
import re
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gamedata  # noqa: E402
import itemdb  # noqa: E402

problems = []


def check(ok, what):
    if not ok:
        problems.append(what)


DBD = """COLUMNS
int ID
locstring Description_lang
locstring Display_lang
float Weight
int Price
int Quality
int Race

LAYOUT 1
BUILD 1.0.0.5-1.0.0.9, 1.60.1.71309
BUILD 12.0.0.71310
$noninline,id$ID<32>
Description_lang
Display_lang
Weight
Price<u32>
Race<16>[2]
Quality<8>

LAYOUT 2
BUILD 1.0.0.1
$id$ID<32>
Display_lang
"""


def layouts():
    fields = gamedata.parse_layout(DBD, "1.60.1.71309")
    check([f[0] for f in fields] == ["Description_lang", "Display_lang", "Weight", "Price", "Race", "Quality"],
          "the layout naming 1.60.1.71309, the non-inline ID left out: %r" % fields)
    check(gamedata.parse_layout(DBD, "1.0.0.7") == fields, "a version within a range")
    check([f[0] for f in gamedata.parse_layout(DBD, "1.0.0.1")] == ["ID", "Display_lang"], "an inline ID is a column")
    check(gamedata.parse_layout(DBD, "1.0.0.4") is None, "no layout names 1.0.0.4")
    check(gamedata.parse_layout(DBD, "12.0.0.71309") is None, "71309 of another version is not 1.60.1.71309's")
    check(gamedata.parse_layout(DBD, "1.60.1.71310") is None, "12.0.0.71310's build number names no 1.60.1 layout")
    data = b"Sealed\0Twig of the World Tree\0" + struct.pack("<fIhhb", 1.5, 56588, -1, 2, 3)
    row = gamedata.record(fields, data)
    check(row == {"Description_lang": "Sealed", "Display_lang": "Twig of the World Tree", "Weight": 1.5, "Price": 56588,
                  "Race_0": -1, "Race_1": 2, "Quality": 3}, "a record read: %r" % row)
    for bad in (data + b"\0", data[:-1]):
        try:
            gamedata.record(fields, bad)
            problems.append("a record of %d bytes read as one of %d" % (len(bad), len(data)))
        except (ValueError, struct.error):
            pass


def sparse(name, quality=1, sell=10):
    return {"Display_lang": name, "OverallQualityID": quality, "ItemLevel": 5, "RequiredLevel": 0, "InventoryType": 0,
            "SellPrice": sell, "BuyPrice": sell * 4, "Stackable": 1, "Bonding": 0, "RequiredSkill": 0, "RequiredSkillRank": 0}


def census():
    shipped = {1: sparse("Linen Cloth"), 2: sparse("Old Name"), 3: sparse("Withheld", 4), 4: sparse("Unasked")}
    item = {1: {"ClassID": 7, "SubclassID": 5, "IconFileDataID": 100}, 5: {"ClassID": 2, "SubclassID": 5, "IconFileDataID": 200},
            6: {"ClassID": 15, "SubclassID": 0, "IconFileDataID": 300}}
    cache = {1: (gamedata.SERVED, sparse("Linen Cloth")), 2: (gamedata.SERVED, sparse("New Name", sell=99)),
             3: (gamedata.REFUSED, None), 5: (gamedata.SERVED, sparse("Twig of the World Tree", 3, 56588))}
    cache_item = {6: (gamedata.SERVED, {"ClassID": 12, "SubclassID": 0, "IconFileDataID": 301})}
    probe = {1: 1, 3: -1, 6: 2, 7: -2}
    rows = itemdb.census(shipped, item, cache, cache_item, probe)
    check(rows[1].state == "live" and rows[1].name == "Linen Cloth" and (rows[1].cls, rows[1].icon) == (7, 100), "live: %r" % (rows[1],))
    check(rows[2].name == "New Name" and rows[2].sell == 99, "the server's row over the shipped one: %r" % (rows[2],))
    check([rows[i].name_from for i in (2, 3, 5, 6)] == ["server", "client", "server", None], "where each name came from")
    check(rows[3].state == "refused" and rows[3].name == "Withheld", "refused, its shipped name kept: %r" % (rows[3],))
    check(rows[4].state == "shipped-unasked", "shipped, never asked: %r" % (rows[4],))
    t = rows[5]
    check(t.state == "live" and t.name == "Twig of the World Tree" and t.sell == 56588 and t.quality == 3 and t.cls == 2,
          "a hotfix item from the server's row: %r" % (t,))
    t = rows[6]
    check(t.state == "live" and t.name is None and t.quality == 2 and t.sell is None and t.cls == 12,
          "an Item row alone: the probe's quality, the server's class, its price unknown (None): %r" % (t,))
    check(rows[7].state == "silent" and rows[7].name is None and rows[7].quality is None, "silent: %r" % (rows[7],))
    orig_every = itemdb.every
    try:
        itemdb.every = lambda: rows
        itemdb._BY_NAME = None
        check(itemdb.named("linen cloth") == [1] and itemdb.resolve("Name") == [2] and itemdb.resolve("12") == [12], "lookups")
        check(itemdb.name(9) is None and itemdb.state(9) == "unknown", "an item no source names")
    finally:
        itemdb.every = orig_every
        itemdb._BY_NAME = None


def real():
    """The layout read right on this PC's cache: every row it and the shipped table hold, the same name."""
    if not gamedata.cache_path():
        print("items: no game cache here, the real rows unchecked")
        return
    cache, _, unread = itemdb.served(itemdb.ITEMSPARSE, "ItemSparse", gamedata.game_build())
    if unread:
        print("items: " + unread + ", the real rows unchecked")
        return
    shipped = itemdb.shipped("ItemSparse", itemdb.SPARSE_COLS)
    both = [i for i, (_, row) in cache.items() if row and i in shipped]
    wrong = [(i, cache[i][1]["Display_lang"], shipped[i]["Display_lang"]) for i in both
             if cache[i][1]["Display_lang"] != shipped[i]["Display_lang"]]
    check(both and not wrong, "%d of %d rows both hold read another name: %r" % (len(wrong), len(both), wrong[:5]))


def gear_stats_and_compare():
    """Offline gear stats, armor, weapon damage/speed, resistances, sets and multi-piece deltas."""
    fake_tables = {
        "armor_location": {3: (0.12, 0.12, 0.12, 0.12)},
        "armor_quality": {47: (0.9, 0.95, 1.0, 1.1, 1.2, 1.2, 1.2)},
        "armor_total": {47: (384.33, 789.22, 1615.24, 2837.87)},
        "armor_shield": {60: (100.0, 200.0, 300.0, 2000.0, 2500.0, 2500.0, 2500.0)},
        "damage": {
            "1h": {63: (22.6, 36.5, 37.7, 41.4963, 45.7761, 45.7761, 45.7761)},
            "1hc": {63: (22.6, 36.5, 37.7, 41.4963, 45.7761, 45.7761, 45.7761)},
        },
        "rand_prop_points": {
            47: ((35.0, 26.0, 20.0, 15.0, 11.0), (27.0, 20.0, 15.0, 11.0, 8.0), (20.0, 15.0, 11.0, 8.0, 6.0)),
            63: ((46.0, 34.0, 26.0, 19.0, 14.0), (36.0, 27.0, 20.0, 15.0, 11.0), (28.0, 21.0, 15.0, 12.0, 9.0)),
        },
        "item_sets": {41: ("Dal'Rend's Arms", (101, 102), ((2, 14056),))},
    }
    fake_src = {"casc_version": "1.60.1.71346", "item_set_hotfixes": 0, "item_set_spell_hotfixes": 0}
    old_every, old_effects, old_snames = itemdb.every, itemdb._EFFECTS_BY_ITEM, itemdb._SPELL_NAMES
    try:
        sh1 = itemdb.Item(100, "live", "Prowler", 3, 47, 42, 3, 0, 0, 1, 1, 0, 0, 4, 2, 0, "shipped", "client",
                          0, 0.0, 0, 0, 0, -1, 0, 0, 0, 0, 0, 0, None,
                          ((3, 4291, 0.0), (5, 3236, 0.0), (7, 3622, 0.0), (4, 5435, 0.0)), (), (0, 0, 0, 0, 0))
        sh2 = itemdb.Item(103, "live", "Warden", 3, 47, 42, 3, 0, 0, 1, 1, 0, 0, 4, 2, 0, "shipped", "client",
                          0, 0.0, 0, 0, 0, -1, 0, 0, 0, 0, 0, 0, None,
                          ((3, 3622, 0.0), (50, 32360, 0.0), (7, 5435, 0.0), (4, 4291, 0.0), (51, 5000, 0.0)), (), (0, 0, 0, 0, 0))
        mh = itemdb.Item(101, "live", "Sacred Charge", 3, 63, 58, 21, 0, 0, 1, 1, 0, 0, 2, 7, 0, "cache", "server",
                         2800, 0.6, 0, 41, 0, -1, 0, 0, 0, 0, 0, 0, None,
                         ((4, 2667, 0.0), (32, 9333, 0.0)), (), (0, 0, 0, 0, 0))
        oh = itemdb.Item(102, "live", "Tribal Guardian", 3, 63, 58, 22, 0, 0, 1, 1, 0, 0, 2, 7, 0, "cache", "server",
                         1800, 0.6, 0, 41, 0, -1, 0, 0, 0, 0, 0, 0, None,
                         ((12, 4667, 0.0), (50, 66666, 0.0)), (), (0, 0, 0, 0, 0x100))
        fake_rows = {100: sh1, 103: sh2, 101: mh, 102: oh}
        itemdb.every = lambda: fake_rows
        itemdb._EFFECTS_BY_ITEM = {}
        itemdb._SPELL_NAMES = {"14056": "Attack Power 50"}

        s1, s2 = itemdb.stats(100, tbls=fake_tables, src=fake_src), itemdb.stats(103, tbls=fake_tables, src=fake_src)
        check(s1["armor"] == 104 and s2["armor"] == 169 and s2["base_armor"] == 104 and s2["bonus_armor"] == 65,
              "armor resolution: %r vs %r" % (s1, s2))
        check(s2["resistances"].get("Fire Resistance") == 10, "resistance resolution: %r" % (s2["resistances"],))
        cmp_sh = itemdb.compare([100], [103], tbls=fake_tables, src=fake_src)
        check(cmp_sh["deltas"]["armor"] == 65 and cmp_sh["deltas"]["stats"]["Stamina"] == 4
              and cmp_sh["deltas"]["stats"]["Agility"] == -2 and cmp_sh["deltas"]["resistances"]["Fire Resistance"] == 10,
              "shoulder swap deltas: %r" % (cmp_sh["deltas"],))

        mhs = itemdb.stats(101, tbls=fake_tables, src=fake_src)
        ohs = itemdb.stats(102, tbls=fake_tables, src=fake_src)
        check(mhs["damage"] and (mhs["damage"]["min"], mhs["damage"]["max"], mhs["damage"]["speed"]) == (81, 151, 2.8),
              "weapon damage/speed: %r" % (mhs["damage"],))
        check(ohs["damage"] and ohs["damage"]["caster_flagged"] and any("caster-flagged" in l for l in ohs["limits"]),
              "caster weapon limit note: %r" % (ohs["limits"],))
        cmp_pair = itemdb.compare([100], [101, 102], tbls=fake_tables, src=fake_src)
        gained = cmp_pair["deltas"]["set_bonuses_gained"]
        check(len(gained) == 1 and gained[0]["spell_id"] == 14056 and gained[0]["threshold"] == 2,
              "pair swap gained set bonus: %r" % (gained,))
    finally:
        itemdb.every, itemdb._EFFECTS_BY_ITEM, itemdb._SPELL_NAMES = old_every, old_effects, old_snames

    # Production CASC regression checks on real Forever items when local client storage is present
    itemdb._CENSUS = None
    if itemdb.tables():
        c18 = itemdb.compare([252534], [252536])
        check(c18["deltas"]["armor"] == 65 and c18["deltas"]["stats"].get("Stamina") == 4
              and c18["deltas"]["stats"].get("Agility") == -2 and c18["deltas"]["stats"].get("Intellect") == -6,
              "real Round 18 compare: %r" % (c18["deltas"],))
        c2 = itemdb.compare([2244, 15806], [12940, 12939])
        gained = c2["deltas"]["set_bonuses_gained"]
        check(c2["deltas"]["armor"] == 100 and any(b["spell_id"] == 14056 for b in gained),
              "real Round 2 pair compare: %r" % (c2["deltas"],))
        dev = itemdb.stats(15062)
        check(dev and dev["set"] and dev["set"]["id"] == 143 and any(b["spell_id"] == 460230 for b in dev["set"]["bonuses"]),
              "real Devilsaur set: %r" % (dev and dev["set"],))


def pack_reads():
    import luagame
    root = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Items")
    source = open(os.path.join(root, "Items.lua"), encoding="utf-8").read()
    for ids in ([7], [3, 9], [1, 2, 3, 40, 41, 1000, 99999], list(range(5, 400, 7))):
        lua = luagame.runtime()
        lua.execute(source)
        lines = ["%d\tItem %d\t%s\t%d\t%d" % (i, i, "" if i % 2 else str(i % 5), i % 60, 0 if i % 3 else i) for i in ids]
        lua.globals().WowCompanionItems.data = "\n" + "\n".join(lines) + "\n"
        get = lua.globals().WowCompanionItems.Get
        for i in ids:
            got = get(i)
            want = ("Item %d" % i, None if i % 2 else i % 5, i % 60, None if i % 3 else i)
            check(tuple(got) == want, "Get(%d) of %r: %r" % (i, ids, got))
        for i in set(range(0, max(ids) + 3)) - set(ids):
            check(get(i) is None, "Get(%d) of %r: %r, want nothing" % (i, ids, get(i)))
    # Read every packed field, including the zero sentinel for absent icons.
    lua = luagame.runtime()
    lua.execute(source)
    data = open(os.path.join(root, "Data.lua"), encoding="utf-8").read()
    lua.execute(data)
    get = lua.globals().WowCompanionItems.Get
    rows = [line.split("\t") for line in data.splitlines() if "\t" in line]
    check(len(rows) > 20000, "the real pack holds %d items" % len(rows))
    for i, name, quality, level, icon in rows:
        want = (name, int(quality) if quality else None, int(level) if level else None, int(icon) or None)
        check(get(int(i)) == want, "wrong packed fields for item " + i)


def item_tables():
    """gamedata.table refuses an item table to any caller but itemdb.py (this file is one)."""
    for name in ("ItemSparse", "Item", "ItemSearchName", "ItemEffect"):
        try:
            gamedata.table(name)
            problems.append("gamedata.table(%r) answered a caller other than itemdb.py" % name)
        except PermissionError:
            pass


# the game's cache and the probe's save: read by itemdb.py (through gamedata's cache reader) alone
OWN = re.compile(r"DBCache|ItemProbe|hotfixes\(")
ALLOWED = {os.path.join("tools", f) for f in ("itemdb.py", "gamedata.py", "test_items.py")}


def no_other_source():
    root = os.path.dirname(HERE)
    for top in ("tools", "src", "crates"):
        for base, dirs, files in os.walk(os.path.join(root, top)):
            dirs[:] = [d for d in dirs if d not in ("__pycache__", "target")]
            for f in files:
                path = os.path.join(base, f)
                if not f.endswith((".py", ".rs", ".lua")) or os.path.relpath(path, root) in ALLOWED:
                    continue
                for n, line in enumerate(open(path, encoding="utf-8", errors="replace"), 1):
                    if OWN.search(line):
                        problems.append("%s:%d reads the game's item cache or the probe's save (ask tools/items.py): %s"
                                        % (os.path.relpath(path, root), n, line.strip()[:120]))


def availability():
    from item_availability import derive
    r = derive({10: {"observed:ah": "listing"}}, {1: {"spell": 22, "makes": [(11, 2)]}})
    check(r[10] == {"observed:ah": "listing"}, "market record is not a crafting witness")
    check(set(r[11]) == {"defined:recipe"}, "recipe is not a live observation")
    check(21409 not in r, "no item-specific phase verdict without evidence")


availability()
layouts()
census()
gear_stats_and_compare()
item_tables()
pack_reads()
no_other_source()
real()
for p in problems:
    print("FAIL", p)
print("items: %d problems" % len(problems))
sys.exit(1 if problems else 0)
