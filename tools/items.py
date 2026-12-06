"""Every item of Forever, in one place: the one answer to "does this item exist?" and to its name,
quality, level, class, prices and icon. Every tool asks here; none reads the item tables itself
(tools/test_items.py fails one that does).

    python -I tools/items.py <item id | name> ...   each item's state, fields and where they came from
    python -I tools/items.py summary                counts per state
    python -I tools/items.py list <state>           every item ID in a state, one per line
    python -I tools/items.py pack                   the game's answer packed: addon/WowCompanion_Items,
                                                    every named item's name, quality and the level it
                                                    needs (WowCompanionItems.Get), so our addons name
                                                    an item at once instead of asking the server

    import items
    items.get(i)        its Item (below), None when nothing names it
    items.state(i)      live, refused, silent, shipped-unasked or unknown
    items.name(i)       its name, None when none is known
    items.named(text)   the IDs named exactly that, any case
    items.resolve(text) an ID's digits, else named(), else the first 10 whose name holds it
    items.every()       {id: Item}
    items.source()      what the census was made from: the client's version, the cache's build and
                        time (or why it was not read), when the probe finished
    items.effects()     [(item id or None, ItemEffect row)]: what using or reading an item casts

Three sources, best last:
  shipped   the client's ItemSparse and Item tables (tools/gamedata.py)
  cache     the game's own record of what the server sent (gamedata.hotfixes: DBCache.bin, as of
            the game's last write of it): a row served there is the server's and stands over the
            shipped one, read by the table's layout; it also holds rows the client never shipped
            (Bracers of the Eclipse, Twig of the World Tree: hotfix items) and the rows the
            server refused
  probe     the ItemProbe module (player/modules/ItemProbe.lua): asked the server for every item ID
            the client has; saved in the Agent's save at a reload; its answer is the item's quality
States: live (the server served its data), refused (asked; the server would not), silent (asked;
no answer), shipped-unasked (only in the client's files), unknown (nowhere). Only live is "in the
game" for this client; a refused item can still be one other players hold (a quest's, hidden from
the character that asked), so a name is a name whatever the state.

An Item's fields are None when no source says them (never 0 for unknown): name, quality, level
(item level), required_level, inventory (InventoryType), sell and buy (copper), stack, bonding,
skill and skill_rank (the profession it needs), cls and sub (ClassID, SubclassID), icon (its
IconFileDataID), why (where its state came from), name_from ("server": the cache's row, "client": the
shipped table, None: no name).

The whole census is kept in %LOCALAPPDATA%\\wow-companion\\items\\<build>.pickle and made again when
the build, the client's DBCache.bin or the probe's save changes (their sizes and times: a stat each).
"""
import collections
import glob
import hashlib
import os
import pickle
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gamedata  # noqa: E402
import game  # noqa: E402

ITEMSPARSE, ITEM = 0x919BE54E, 0x50238EC2  # the tables' DB2 hashes, as DBCache.bin names them
SPARSE_COLS = (("name", "Display_lang"), ("quality", "OverallQualityID"), ("level", "ItemLevel"),
               ("required_level", "RequiredLevel"), ("inventory", "InventoryType"), ("sell", "SellPrice"),
               ("buy", "BuyPrice"), ("stack", "Stackable"), ("bonding", "Bonding"), ("skill", "RequiredSkill"),
               ("skill_rank", "RequiredSkillRank"))
ITEM_COLS = (("cls", "ClassID"), ("sub", "SubclassID"), ("icon", "IconFileDataID"))
Item = collections.namedtuple("Item", ("id", "state") + tuple(f for f, _ in SPARSE_COLS + ITEM_COLS) + ("why", "name_from"),
                              defaults=(None,))
SCHEMA = 2  # the kept census's shape; a change to it or to how it is made goes up by one


def probe_files():
    # modules save in the Agent's save since 2026-12-04 (WowCompanionModulesDB); Core's held them before
    game_dir = game.client() or ""
    return sorted(glob.glob(os.path.join(game_dir, "WTF", "Account", "*", "SavedVariables", "WowCompanion_Agent.lua"))
                  + glob.glob(os.path.join(game_dir, "WTF", "Account", "*", "SavedVariables", "WowCompanion.lua")))


def read_probe(files=None):
    """({item id: quality, -1 refused, -2 silent}, when it finished) from the ItemProbe module's
    saved table, the newest save holding one."""
    found = []
    for f in probe_files() if files is None else files:
        text = open(f, encoding="utf-8", errors="replace").read()
        if '["ItemProbe"]' in text:
            found.append((os.path.getmtime(f), text))
    if not found:
        return {}, None
    text = max(found)[1]
    i = text.find('["ItemProbe"]')
    s = re.search(r'\["s"\] = "([^"]*)"', text[i:i + 4000000])
    done = re.search(r'\["done"\] = "([^"]+)"', text[i:i + 4000000])
    pairs = re.findall(r"(\d+)=(-?\d+)", s.group(1)) if s else []
    return {int(a): int(b) for a, b in pairs}, done and done.group(1)


def served(table, name, client):
    """({id: (status, row or None)}, the cache's build, why it was not read or None) of a table's rows
    in the client's cache, each served row read by the table's layout for the client's version: a
    cache of another build (written by a client since updated) is not read, its layout unknown."""
    rows, build = gamedata.hotfixes(table)
    if build is not None and build != gamedata.version(client)[-1]:
        return {}, build, "the cache is of build %d, the client %s: not read until the game writes it again" % (build, client)
    fields = gamedata.layout(name, client) if any(s == gamedata.SERVED for s, _ in rows.values()) else None
    return {i: (s, gamedata.record(fields, data) if s == gamedata.SERVED else None) for i, (s, data) in rows.items()}, build, None


def effects():
    """[(item id, its ItemEffect row)]: every effect of using, reading or equipping an item (TriggerType:
    0 use, 6 learn...; SpellID, Charges, CoolDownMSec, CategoryCoolDownMSec, SpellCategoryID), in the
    client's ItemXItemEffect order, then the effects no item names (item None); the client's shipped
    rows, their values as the table gives them (strings)."""
    rows = {r["ID"]: r for r in gamedata.table("ItemEffect")}
    out, named = [], set()
    for r in gamedata.table("ItemXItemEffect"):
        if r["ItemEffectID"] in rows:
            out.append((int(r["ItemID"]), rows[r["ItemEffectID"]]))
            named.add(r["ItemEffectID"])
    return out + [(None, r) for i, r in rows.items() if i not in named]


def shipped(name, cols):
    """{id: row} of a shipped table, the census's columns only, its numbers as numbers."""
    cols = [c for _, c in cols]
    return {int(r["ID"]): {c: (r[c] if c.endswith("_lang") else int(r[c]) if r[c] else None) for c in cols}
            for r in gamedata.table(name)}


def fields(row, cols):
    return tuple((row.get(c) or None) if f == "name" else row.get(c) for f, c in cols) if row else (None,) * len(cols)


def census(sparse, item, cache_sparse, cache_item, probe):
    """{id: Item} from the shipped tables, the cache's rows of each ({id: (status, row)}) and the probe."""
    out = {}
    for i in set(sparse) | set(item) | set(cache_sparse) | set(probe):
        st, why = "unknown", []
        cs, crow = cache_sparse.get(i, (None, None))
        if i in sparse:
            st = "shipped-unasked"
            why.append("shipped")
        elif i in item:
            why.append("Item row only")
        if cs is not None:
            why.append("cache " + {1: "served", 2: "removed", 3: "refused"}.get(cs, "status %d" % cs))
            st = {gamedata.SERVED: "live", gamedata.REMOVED: "refused", gamedata.REFUSED: "refused"}.get(cs, st)
        if i in probe:
            v = probe[i]
            why.append("probe " + ("q%d" % v if v >= 0 else {-1: "refused", -2: "silent"}.get(v, str(v))))
            st = "live" if v >= 0 else ("refused" if v == -1 else ("silent" if st != "live" else st))
        own = fields(crow or sparse.get(i), SPARSE_COLS)
        if own[1] is None and probe.get(i, -1) >= 0:
            own = own[:1] + (probe[i],) + own[2:]
        ci = cache_item.get(i, (None, None))[1]
        name_from = None if not own[0] else "server" if crow and crow.get("Display_lang") else "client"
        out[i] = Item(i, st, *own, *fields(ci or item.get(i), ITEM_COLS), ", ".join(why) or "nowhere", name_from)
    return out


def _make(key):
    probe, done = read_probe()
    client = key[1]
    cache_sparse, build, unread = served(ITEMSPARSE, "ItemSparse", client)
    cache_item, _, _ = served(ITEM, "Item", client)
    rows = census(shipped("ItemSparse", SPARSE_COLS), shipped("Item", ITEM_COLS), cache_sparse, cache_item, probe)
    cache_time = key[2][2] and time.strftime("%Y-%m-%d %H:%M", time.localtime(key[2][2] / 1e9))
    return {"rows": rows, "source": {"client": client, "cache_build": build, "cache_time": cache_time, "cache_unread": unread,
                                     "probe_done": done}}


def _key():
    def stat(p):
        try:
            s = os.stat(p)
            return (p, s.st_size, s.st_mtime_ns)
        except (OSError, TypeError):
            return (p, None, None)
    layouts = hashlib.sha256("".join(gamedata.dbd(t) for t in ("ItemSparse", "Item")).encode()).hexdigest()
    return (SCHEMA, gamedata.BUILD or gamedata.game_build(), stat(gamedata.cache_path()), tuple(stat(p) for p in probe_files()),
            layouts)


_CENSUS = None


def _load():
    global _CENSUS
    if _CENSUS is None:
        key = _key()
        path = os.path.join(gamedata.HOME, "items", "%s.pickle" % key[1])
        # kept as plain tuples: a class pickles by its module's name, which is __main__ when items.py runs
        try:
            with open(path, "rb") as f:
                kept = pickle.load(f)
            if kept["key"] != key:
                kept = None
        except (OSError, EOFError, pickle.UnpicklingError, KeyError, AttributeError):
            kept = None
        if kept is None:
            kept = _make(key)
            kept["key"] = key
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path + ".part", "wb") as f:
                pickle.dump(dict(kept, rows={i: tuple(it) for i, it in kept["rows"].items()}), f,
                            protocol=pickle.HIGHEST_PROTOCOL)
            os.replace(path + ".part", path)
        else:
            kept["rows"] = {i: Item._make(t) for i, t in kept["rows"].items()}
        _CENSUS = kept
    return _CENSUS


def every():
    return _load()["rows"]


def source():
    return _load()["source"]


def described(src=None):
    """The census's sources in words: "client 1.60.1.71309, its cache of build 71309 as of ..."."""
    src = src or source()
    if src["cache_unread"]:
        return "client %s; %s" % (src["client"], src["cache_unread"])
    if src["cache_build"] is None:
        return "client %s; no cache of the server's rows" % src["client"]
    return "client %s, its cache of the server's rows (build %d) as of %s" % (src["client"], src["cache_build"], src["cache_time"])


def get(i):
    return every().get(int(i))


def state(i):
    it = get(i)
    return it.state if it else "unknown"


def name(i):
    it = get(i)
    return it.name if it else None


_BY_NAME = None


def named(text):
    global _BY_NAME
    if _BY_NAME is None:
        _BY_NAME = {}
        for i, it in every().items():
            if it.name:
                _BY_NAME.setdefault(it.name.lower(), []).append(i)
    return sorted(_BY_NAME.get(text.strip().lower(), []), key=lambda i: (every()[i].state != "live", i))


def resolve(text):
    text = text.strip()
    if text.isdigit():
        return [int(text)]
    want = text.lower()
    return named(text) or sorted(i for i, it in every().items() if it.name and want in it.name.lower())[:10]


PACK = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "addon", "WowCompanion_Items")
PER_FILE = 12000  # records a data file: two constants each, far under Lua 5.1's 262,143


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\t", "\\t").replace("\n", "\\n") + '"'


def provenance(ids):
    """Where the names of ids came from, in words, for a pack's first line: the census's sources and how
    many names are the server's (the cache's rows), how many the client's tables'."""
    by = collections.Counter(get(i).name_from for i in ids if get(i))
    return "%s; %d names from the server's rows, %d from the client's tables" % (described(), by["server"], by["client"])


def pack():
    """addon/WowCompanion_Items written again: every item a source names, as "name\tquality\tlevel"
    (the level it needs; a value no source says empty), and its .toc naming the data files."""
    c = _load()
    rows = sorted((i, it) for i, it in c["rows"].items() if it.name)
    show = lambda v: "" if v is None else str(v)  # noqa: E731
    for f in os.listdir(PACK):
        if f.startswith("Data") and f.endswith(".lua"):
            os.remove(os.path.join(PACK, f))
    files = []
    for n in range(0, len(rows), PER_FILE):
        name = "Data%d.lua" % (n // PER_FILE + 1)
        lines = ["-- generated by tools/items.py pack, never by hand: " + provenance([i for i, _ in rows]),
                 "local d = WowCompanionItems.item"]
        lines += ["d[%d]=%s" % (i, lua_str("%s\t%s\t%s" % (it.name, show(it.quality), show(it.required_level))))
                  for i, it in rows[n:n + PER_FILE]]
        with open(os.path.join(PACK, name), "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(lines) + "\n")
        files.append(name)
    toc = open(os.path.join(PACK, "WowCompanion_Items.toc"), encoding="utf-8").read().split("\n\n")[0]
    with open(os.path.join(PACK, "WowCompanion_Items.toc"), "w", encoding="utf-8", newline="\n") as f:
        f.write(toc + "\n\nItems.lua\n" + "".join(name + "\n" for name in files))
    print("%d items named, in %d files: %s\n%s" % (len(rows), len(files), provenance([i for i, _ in rows]), PACK))


def main(argv):
    if argv[:1] == ["pack"]:
        return pack()
    c = _load()
    rows = c["rows"]
    head = "%s; probe %s" % (described(c["source"]), "done " + c["source"]["probe_done"] if c["source"]["probe_done"]
                             else "not finished or not run")
    if not argv or argv[0] == "summary":
        print(head)
        for st, n in collections.Counter(r.state for r in rows.values()).most_common():
            print("%-16s %d" % (st, n))
        return
    if argv[0] == "list":
        for i in sorted(k for k, r in rows.items() if r.state == argv[1]):
            print(i)
        return
    print(head)
    for q in argv:
        hits = [int(q)] if q.isdigit() else named(q)
        if not hits:
            print("%s: no item by that name in the client's tables or the cache" % q)
        for i in hits:
            it = rows.get(i)
            if not it:
                print("%d: unknown (nowhere)" % i)
                continue
            print("%d %s: %s (%s)" % (i, it.name or "?", it.state, it.why))
            print("    " + ", ".join("%s %s" % (f, getattr(it, f)) for f in Item._fields[3:-2] if getattr(it, f) is not None)
                  + "; its name from the %s" % {"server": "server's row", "client": "client's table"}.get(it.name_from, "nowhere"))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    main(sys.argv[1:])
