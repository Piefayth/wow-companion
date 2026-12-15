"""The game's own data tables for Forever, offline: what the client itself knows.

    python -I tools/guard.py tools/gamedata.py table <Table> [col=value]   any table's rows, filtered
    python -I tools/guard.py tools/gamedata.py build                       the build in use and where it is cached

The tables are the client's DB2s for product wowf as wago.tools serves them as CSV
(https://wago.tools/db2/<Table>/csv?product=wowf&build=<version>), fetched once per
build into %LOCALAPPDATA%\\wow-companion\\gamedata\\<build>\\ and read from there after.
The active Forever install selects the build. Without it, use the last export or wago's newest wowf.

The server changes some rows by hotfix; the client keeps what it was sent in its own cache,
Cache/ADB/<locale>/DBCache.bin (`hotfixes`), each row in its table's layout for the client's version
(`layout`: the client's file formats as wowdev's WoWDBDefs documents them,
https://github.com/wowdev/WoWDBDefs at the commit DBD_COMMIT pins, fetched once a table into
gamedata\\dbd\\<commit>\\; a version no layout there names stops, and the pin is moved by hand).

Items are tools/itemdb.py's: `table` refuses an item table (Item, ItemSparse, any Item*) to every
caller but itemdb.py, so every item question goes there. Crafts are tools/recipes.py's.

What the client does not hold is the server's: which NPC trains, sells or drops a thing.
Those come from what was seen: Harvest's journal (tools/harvest.py), other players' records
(EG Link's and Forever Drop Tables', the Compendium's claims).
"""
import csv
import json
import os
import re
import struct
import sys
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import guard  # noqa: E402

HOME = os.path.join(os.environ.get("LOCALAPPDATA", "."), "wow-companion")
UA = {"User-Agent": "wow-companion gamedata"}
DBD_COMMIT = "3408a807c8e0f7256f3cfbdd5de6b4826efe2369"  # wowdev/WoWDBDefs, includes 1.60.1.71427
DBD = "https://raw.githubusercontent.com/wowdev/WoWDBDefs/%s/definitions/%s.dbd"
csv.field_size_limit(1 << 30)


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
        return r.read()


def build_info():
    client = game.client()
    return os.path.join(os.path.dirname(os.path.normpath(client)), ".build.info") if client else None


def installed():
    """One active Forever record supplies both the DB2 version and the CASC build key."""
    path = build_info()
    if not path or not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8-sig") as f:
        keys = [c.partition("!")[0] for c in next(f).rstrip().split("|")]
        rows = csv.DictReader(f, fieldnames=keys, delimiter="|")
        active = [r for r in rows if r["Product"] == "wowf" and r["Active"] == "1"]
    if len(active) > 1:
        raise ValueError("Multiple active Forever installs in .build.info")
    return active[0] if active else None


def exported_build():
    try:
        with open(os.path.join(HOME, "character.txt"), encoding="utf-8") as f:
            m = re.search(r"client (\d+\.\d+\.\d+) build (\d+)", f.read(400))
            return ".".join(m.groups()) if m else None
    except FileNotFoundError:
        return None


def game_build():
    row = installed()
    if row:
        return row["Version"]
    return exported_build() or json.loads(get("https://wago.tools/api/builds"))["wowf"][0]["version"]


def bake_build():
    """Publication also requires a matching game export."""
    row, export = installed(), exported_build()
    target = row and row["Version"]
    if not target or target != export:
        raise ValueError(f"Forever install and game export disagree: {target}, {export}")
    if BUILD and BUILD != target:
        raise ValueError(f"Already loaded tables for {BUILD}, not {target}")
    return target


BUILD = None


def table(name, locale=None):
    """A client table's rows; locale ("koKR"...) its text in that language, else enUS. An item table
    is itemdb.py's alone (its caller's file is asked)."""
    if name.startswith("Item") and os.path.basename(sys._getframe(1).f_globals.get("__file__", "")) != "itemdb.py":
        raise PermissionError("%s is an item table: ask tools/items.py" % name)
    global BUILD
    BUILD = BUILD or game_build()
    folder = os.path.join(HOME, "gamedata", BUILD)
    path = os.path.join(folder, name + ("." + locale if locale else "") + ".csv")
    with guard.produce(path) as stage:
        if stage is not None:
            data = get("https://wago.tools/db2/%s/csv?product=wowf&build=%s%s" % (name, BUILD, "&locale=" + locale if locale else ""))
            if not data.startswith(b"ID") and b"," not in data[:200]:
                sys.exit("wago.tools has no %s for build %s" % (name, BUILD))
            stage.write(data)
    with open(path, encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def by(rows, col):
    out = {}
    for r in rows:
        out.setdefault(r[col], []).append(r)
    return out


def spell_names():
    return {r["ID"]: r["Name_lang"] for r in table("SpellName")}


def category(cat):
    """A SpellCategory's name."""
    return next((r["Name_lang"] for r in table("SpellCategory") if r["ID"] == cat), "category %s" % cat)


def cooldowns():
    """{spell: (ms, category name or None)}: a spell's own cooldown (RecoveryTime) or its
    category's (CategoryRecoveryTime, shared by every spell in that SpellCategory: the
    transmutes), the longer of the two, and the category's name when that one binds."""
    cat_of = {r["SpellID"]: r["Category"] for r in table("SpellCategories") if r["DifficultyID"] == "0"}
    out = {}
    for r in table("SpellCooldowns"):
        if r["DifficultyID"] != "0":
            continue
        own, shared = int(r["RecoveryTime"] or 0), int(r["CategoryRecoveryTime"] or 0)
        if shared > own:
            out[r["SpellID"]] = (shared, category(cat_of.get(r["SpellID"])))
        elif own:
            out[r["SpellID"]] = (own, None)
    return out


def hours(ms):
    if ms < 60000:
        return "%g s" % (ms / 1000)
    if ms < 3600000:
        return "%g min" % round(ms / 60000, 1)
    return "%g h" % round(ms / 3.6e6, 1)


# --- the server's rows: the client's cache of them, read by each table's layout ------------------

def version(text):
    return tuple(int(x) for x in text.strip().split("."))


def parse_layout(text, build):
    """[(column, kind, bytes, signed, count)] of a .dbd's layout naming the version build ("1.60.1.71309",
    the whole of it: a build number alone is shared across products), in record order, the non-inline ID
    left out; kind is "int", "float" or "string"; None when no layout names it."""
    want = version(build)
    blocks = re.split(r"\n\s*\n", text.replace("\r", ""))
    types = {}
    for line in blocks[0].splitlines()[1:]:
        m = re.match(r"(\w+)(?:<[^>]*>)?\s+(\w+)", line)
        if m:
            types[m.group(2)] = "string" if m.group(1) in ("string", "locstring") else m.group(1)
    for block in blocks[1:]:
        lines = [l.split("//")[0].strip() for l in block.splitlines()]
        named = False
        for l in lines:
            if l.startswith("BUILD "):
                for b in l[6:].split(","):
                    ends = [version(x) for x in b.split("-")]
                    named = named or (len(ends[0]) == len(want) and ends[0] <= want <= ends[-1])
        if not named:
            continue
        fields = []
        for l in lines:
            m = re.match(r"(?:\$([^$]*)\$)?(\w+)(?:<(u?)(\d+)>)?(?:\[(\d+)\])?$", l)
            if not m or l.startswith(("BUILD", "LAYOUT", "COMMENT")) or "noninline" in (m.group(1) or ""):
                continue
            kind = types[m.group(2)]
            size = int(m.group(4)) // 8 if m.group(4) else (4 if kind == "float" else 0)
            fields.append((m.group(2), kind, size, m.group(3) != "u", int(m.group(5) or 1)))
        return fields


def dbd(name):
    """A table's definition, its text, from WoWDBDefs at DBD_COMMIT (fetched once)."""
    path = os.path.join(HOME, "gamedata", "dbd", DBD_COMMIT, name + ".dbd")
    with guard.produce(path) as stage:
        if stage is not None:
            stage.write(get(DBD % (DBD_COMMIT, name)))
    return open(path, encoding="utf-8").read()


def layout(name, build):
    """A table's record layout for a version ("1.60.1.71309"; parse_layout's)."""
    found = parse_layout(dbd(name), build)
    if not found:
        sys.exit("WoWDBDefs at %s has no %s layout for %s: move DBD_COMMIT (tools/gamedata.py) to a commit"
                 " that has" % (DBD_COMMIT[:10], name, build))
    return found


def record(fields, data):
    """A row's bytes as {column: value} by its layout (arrays as column_0...); raises ValueError when
    the bytes are not exactly one record of it."""
    row, off = {}, 0
    for name, kind, size, signed, count in fields:
        for k in range(count):
            if kind == "string":
                end = data.index(b"\0", off)
                value, off = data[off:end].decode("utf-8", "replace"), end + 1
            elif kind == "float":
                value, off = struct.unpack_from("<f", data, off)[0], off + 4
            else:
                value, off = int.from_bytes(data[off:off + size], "little", signed=signed), off + size
            row[name if count == 1 else "%s_%d" % (name, k)] = value
    if off != len(data):
        raise ValueError("a record of %d bytes read as %d" % (len(data), off))
    return row


def cache_path():
    """The client's DBCache.bin, enUS first; None when the game has none."""
    root = os.path.join(game.client() or "", "Cache", "ADB")
    for loc in ("enUS", "enGB") + tuple(os.listdir(root) if os.path.isdir(root) else ()):
        p = os.path.join(root, loc, "DBCache.bin")
        if os.path.exists(p):
            return p


SERVED, REMOVED, REFUSED = 1, 2, 3


def hotfixes(table_hash, path=None):
    """({record id: (status, bytes)}, the cache's build number) for one table of the client's
    DBCache.bin (by its DB2 table hash), the last entry of a record kept: status SERVED (the row's
    bytes the server sent), REMOVED, REFUSED (the server would not send it), others as written.
    ({}, None) with no cache."""
    path = path or cache_path()
    if not path:
        return {}, None
    b = open(path, "rb").read()
    if b[:4] != b"XFTH":
        return {}, None
    build = struct.unpack_from("<I", b, 8)[0]
    out, off = {}, 44
    while off + 32 <= len(b) and b[off:off + 4] == b"XFTH":
        _, _, _, th, rid, size, status = struct.unpack_from("<iiIIIIB", b, off + 4)
        if th == table_hash:
            out[rid] = (status, b[off + 32:off + 32 + size])
        off += 32 + size
    return out, build


def rows(name, filters):
    want = dict(f.split("=", 1) for f in filters)
    for r in table(name):
        if all(r.get(k) == v for k, v in want.items()):
            print(",".join(r.values()))


def main(argv):
    if argv[:1] == ["table"] and len(argv) > 1:
        rows(argv[1], argv[2:])
    elif argv[:1] == ["build"]:
        print(game_build(), os.path.join(HOME, "gamedata"))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
