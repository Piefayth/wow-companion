"""Every item of Forever, in one place: the one answer to "does this item exist?" and to its name,
quality, level, class, prices and icon. Every tool asks here; none reads the item tables itself
(tools/test_items.py fails one that does).

    python -I tools/items.py <item id | name> ...   each item's state, fields and where they came from
    python -I tools/items.py summary                counts per state
    python -I tools/items.py list <state>           every item ID in a state, one per line

    import items
    items.get(i)        its Item (below), None when nothing names it
    items.state(i)      live, refused, silent, shipped-unasked or unknown
    items.name(i)       its name, None when none is known
    items.named(text)   the IDs named exactly that, any case
    items.resolve(text) an ID's digits, else named(), else the first 10 whose name holds it
    items.every()       {id: Item}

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
IconFileDataID), why (where its state came from).

The whole census is kept in %LOCALAPPDATA%\\wow-companion\\items\\<build>.pickle and made again when
the build, the client's DBCache.bin or the probe's save changes (their sizes and times: a stat each).
"""
import collections
import glob
import os
import pickle
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gamedata  # noqa: E402
import game  # noqa: E402

ITEMSPARSE, ITEM = 0x919BE54E, 0x50238EC2  # the tables' DB2 hashes, as DBCache.bin names them
SPARSE_COLS = (("name", "Display_lang"), ("quality", "OverallQualityID"), ("level", "ItemLevel"),
               ("required_level", "RequiredLevel"), ("inventory", "InventoryType"), ("sell", "SellPrice"),
               ("buy", "BuyPrice"), ("stack", "Stackable"), ("bonding", "Bonding"), ("skill", "RequiredSkill"),
               ("skill_rank", "RequiredSkillRank"))
ITEM_COLS = (("cls", "ClassID"), ("sub", "SubclassID"), ("icon", "IconFileDataID"))
Item = collections.namedtuple("Item", ("id", "state") + tuple(f for f, _ in SPARSE_COLS + ITEM_COLS) + ("why",))
SCHEMA = 1  # the kept census's shape; a change to it or to how it is made goes up by one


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


def served(table, name):
    """{id: (status, row or None)} of a table's rows in the client's cache, each served row read by
    the table's layout for the cache's build."""
    rows, build = gamedata.hotfixes(table)
    fields = gamedata.layout(name, build) if any(s == gamedata.SERVED for s, _ in rows.values()) else None
    return {i: (s, gamedata.record(fields, data) if s == gamedata.SERVED else None) for i, (s, data) in rows.items()}, build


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
        out[i] = Item(i, st, *own, *fields(ci or item.get(i), ITEM_COLS), ", ".join(why) or "nowhere")
    return out


def _make():
    probe, done = read_probe()
    cache_sparse, build = served(ITEMSPARSE, "ItemSparse")
    cache_item, _ = served(ITEM, "Item")
    rows = census(shipped("ItemSparse", SPARSE_COLS), shipped("Item", ITEM_COLS), cache_sparse, cache_item, probe)
    return {"rows": rows, "cache_build": build, "probe_done": done}


def _key():
    def stat(p):
        try:
            s = os.stat(p)
            return (p, s.st_size, s.st_mtime_ns)
        except (OSError, TypeError):
            return (p, None, None)
    return (SCHEMA, gamedata.BUILD or gamedata.game_build(), stat(gamedata.cache_path()), tuple(stat(p) for p in probe_files()))


_CENSUS = None


def _load():
    global _CENSUS
    if _CENSUS is None:
        key = _key()
        path = os.path.join(gamedata.HOME, "items", "%s.pickle" % key[1])
        try:
            with open(path, "rb") as f:
                kept = pickle.load(f)
            if kept["key"] != key:
                kept = None
        except (OSError, EOFError, pickle.UnpicklingError, KeyError):
            kept = None
        if kept is None:
            kept = _make()
            kept["key"] = key
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path + ".part", "wb") as f:
                pickle.dump(kept, f, protocol=pickle.HIGHEST_PROTOCOL)
            os.replace(path + ".part", path)
        _CENSUS = kept
    return _CENSUS


def every():
    return _load()["rows"]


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


def main(argv):
    c = _load()
    rows = c["rows"]
    head = "cache build %s; probe %s" % (c["cache_build"], "done " + c["probe_done"] if c["probe_done"] else "not finished or not run")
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
            print("    " + ", ".join("%s %s" % (f, getattr(it, f)) for f in Item._fields[3:-1] if getattr(it, f) is not None))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    main(sys.argv[1:])
