"""Which items are really in Forever, and in what state: the one answer to "does this item exist?".

    python -I tools/items.py <item id | name> ...   each item's state and where it came from
    python -I tools/items.py summary                counts per state
    python -I tools/items.py list <state>           every item ID in a state, one per line

Why this exists (2026-12-04): gamedata.py reads the DB2s the client ships (wago.tools), but
the server changes them. It adds rows by hotfix (Bracers of the Eclipse: not in the shipped
ItemSparse, loads blue) and withholds shipped ones (Blackfury: shipped, never loads). Classic
databases know neither. Three sources, best last:
  shipped   the client's ItemSparse / Item tables (gamedata.table)
  cache     the game's own record of what the server sent: Cache/ADB/<locale>/DBCache.bin,
            written by the client (status 1 = row served, 3 = the server refused it,
            2 = removed). As of the game's last write of it.
  probe     the ItemProbe module (player/modules/ItemProbe.lua): asks the server for every
            item ID the client has; saved in WowCompanion.lua at a reload.
States: live (the server served its data), refused (asked; the server would not), silent
(asked; no answer), shipped-unasked (only in the client's files), unknown (nowhere).
Only live is "in the game". A tool that lists gear should keep live items only.
"""
import collections
import glob
import os
import re
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gamedata  # noqa: E402
import game  # noqa: E402

GAME = game.client() or ""
ITEMSPARSE, ITEM = 0x919BE54E, 0x50238EC2


def cache_path():
    root = os.path.join(GAME, "Cache", "ADB")
    for loc in ("enUS", "enGB") + tuple(os.listdir(root) if os.path.isdir(root) else ()):
        p = os.path.join(root, loc, "DBCache.bin")
        if os.path.exists(p):
            return p


def read_cache():
    """{item id: (status, name or None)} for ItemSparse rows, last entry wins."""
    p = cache_path()
    out = {}
    if not p:
        return out, None
    b = open(p, "rb").read()
    if b[:4] != b"XFTH":
        return out, None
    build = struct.unpack_from("<I", b, 8)[0]
    off = 44
    while off + 32 <= len(b) and b[off:off + 4] == b"XFTH":
        _, push, _, th, rid, size, status = struct.unpack_from("<iiIIIIB", b, off + 4)
        if th == ITEMSPARSE:
            name = None
            if status == 1:
                m = re.search(rb"[\x20-\x7e]{3,}", b[off + 32:off + 32 + min(size, 200)])
                name = m.group().decode() if m else None
            out[rid] = (status, name)
        off += 32 + size
    return out, build


def read_probe():
    """{item id: quality, -1 refused, -2 silent} from the ItemProbe module's saved table."""
    # modules save in their own table since 2026-12-04 (WowCompanionModulesDB, the Agent's
    # save); Core's save held them before: the newest of either, on any account
    found = glob.glob(os.path.join(GAME, "WTF", "Account", "*", "SavedVariables", "WowCompanion_Agent.lua"))
    found += glob.glob(os.path.join(GAME, "WTF", "Account", "*", "SavedVariables", "WowCompanion.lua"))
    found = [f for f in found if '["ItemProbe"]' in open(f, encoding="utf-8", errors="replace").read()]
    if not found:
        return {}, None
    text = open(max(found, key=os.path.getmtime), encoding="utf-8", errors="replace").read()
    i = text.find('["ItemProbe"]')
    if i < 0:
        return {}, None
    s = re.search(r'\["s"\] = "([^"]*)"', text[i:i + 4000000])
    done = re.search(r'\["done"\] = "([^"]+)"', text[i:i + 4000000])
    pairs = re.findall(r"(\d+)=(-?\d+)", s.group(1)) if s else []
    return {int(a): int(b) for a, b in pairs}, done and done.group(1)


def census():
    sparse = {int(r["ID"]): r["Display_lang"] for r in gamedata.table("ItemSparse")}
    item = {int(r["ID"]) for r in gamedata.table("Item")}
    cache, build = read_cache()
    probe, done = read_probe()
    rows = {}
    for i in set(sparse) | item | set(cache) | set(probe):
        name = sparse.get(i) or (cache.get(i, (0, None))[1])
        st, why = "unknown", []
        if i in sparse:
            st = "shipped-unasked"; why.append("shipped")
        elif i in item:
            why.append("Item row only")
        if i in cache:
            cs = cache[i][0]
            why.append("cache " + {1: "served", 2: "removed", 3: "refused"}.get(cs, str(cs)))
            st = {1: "live", 3: "refused", 2: "refused"}.get(cs, st)
        if i in probe:
            v = probe[i]
            why.append("probe " + ("q%d" % v if v >= 0 else {-1: "refused", -2: "silent"}[v]))
            st = "live" if v >= 0 else ("refused" if v == -1 else ("silent" if st != "live" else st))
        rows[i] = (st, name, why)
    return rows, build, done


def main(argv):
    rows, build, done = census()
    head = "cache build %s; probe %s" % (build, "done " + done if done else "not finished or not run")
    if not argv or argv[0] == "summary":
        print(head)
        for st, n in collections.Counter(r[0] for r in rows.values()).most_common():
            print("%-16s %d" % (st, n))
        return
    if argv[0] == "list":
        for i in sorted(k for k, r in rows.items() if r[0] == argv[1]):
            print(i)
        return
    print(head)
    for q in argv:
        hits = [int(q)] if q.isdigit() else [i for i, r in rows.items() if r[1] and r[1].lower() == q.lower()]
        if not hits:
            print("%s: no item by that name in the client's tables or the cache" % q)
        for i in hits:
            st, name, why = rows.get(i, ("unknown", None, []))
            print("%d %s: %s (%s)" % (i, name or "?", st, ", ".join(why) or "nowhere"))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    main(sys.argv[1:])
