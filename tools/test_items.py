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
    itemdb.every = lambda: rows
    itemdb._BY_NAME = None
    check(itemdb.named("linen cloth") == [1] and itemdb.resolve("Name") == [2] and itemdb.resolve("12") == [12], "lookups")
    check(itemdb.name(9) is None and itemdb.state(9) == "unknown", "an item no source names")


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


def pack_reads():
    import luagame
    root = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Items")
    source = open(os.path.join(root, "Items.lua"), encoding="utf-8").read()
    for ids in ([7], [3, 9], [1, 2, 3, 40, 41, 1000, 99999], list(range(5, 400, 7))):
        lua = luagame.runtime()
        lua.execute(source)
        lines = ["%d\tItem %d\t%s\t%d" % (i, i, "" if i % 2 else str(i % 5), i % 60) for i in ids]
        lua.globals().WowCompanionItems.data = "\n" + "\n".join(lines) + "\n"
        get = lua.globals().WowCompanionItems.Get
        for i in ids:
            got = get(i)
            want = ("Item %d" % i, None if i % 2 else i % 5, i % 60)
            check(tuple(got) == want, "Get(%d) of %r: %r" % (i, ids, got))
        for i in set(range(0, max(ids) + 3)) - set(ids):
            check(get(i) is None, "Get(%d) of %r: %r, want nothing" % (i, ids, get(i)))
    # the real pack, every item it holds found as written
    lua = luagame.runtime()
    lua.execute(source)
    data = open(os.path.join(root, "Data.lua"), encoding="utf-8").read()
    lua.execute(data)
    get = lua.globals().WowCompanionItems.Get
    rows = re.findall(r"^(\d+)\t([^\t\n]*)\t", data, re.M)
    check(len(rows) > 20000, "the real pack holds %d items" % len(rows))
    wrong = [(i, n, get(int(i))) for i, n in rows if (get(int(i)) or (None,))[0] != n]
    check(not wrong, "%d of the real pack's items read another name: %r" % (len(wrong), wrong[:3]))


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
item_tables()
pack_reads()
no_other_source()
real()
for p in problems:
    print("FAIL", p)
print("items: %d problems" % len(problems))
sys.exit(1 if problems else 0)
