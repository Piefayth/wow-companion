"""Farms for a level: what killing each creature is worth, from the player's own kills first
and the Classic database second.

    python -I tools/farm.py [level] [--character NAME] [--band N] [--top N] [--zone TEXT] [--sort COLUMN]
                                         creatures within N levels (default 3) of the level
                                         (default the character's), sorted on a column (SORTS,
                                         default gph), most first
    python -I tools/farm.py calibrate    how the player's kills compare with the database, by
                                         kind of drop: the corrections the ranking applies
    python -I tools/farm.py mob <npc id | name>
                                         one creature, measured and database side by side
    python -I tools/farm.py sources [item id | name] [--top N] [--days N]
                                         the other way round: what gold left the house in its
                                         scans of the last days, most first, and where each item
                                         comes from (creatures, skins, nodes and chests, fishing,
                                         containers, vendors, the game's recipes); one item: all
                                         of its sources

Each creature is named with its type (beast, elemental, undead...) from the Classic database.

What it reads, every time (nothing remembered but the database download):
  - the loot recorder (WowCompanion_Loot's saved variables, as of the last reload): kills,
    corpses opened or found empty with their coin and items, skins, herbs and ore taken from
    corpses, and when each kill was (the pace)
  - Polestar's Codex (the installed addon's files): each creature's levels, flags, side and
    spawn points on Forever, the Forever-only creatures too
  - the Classic 1.12 server database (cmangos classic-db, fetched once into
    %LOCALAPPDATA%\\wow-companion\\farm\\): loot and skinning tables, coin, respawn times. It
    is Classic's, not Forever's: Forever changed some of it (no Turtle Scale in 12 skins where
    it says 25%, 2026-11-20)
  - the game's tables (tools/gamedata.py): each item's class, quality and vendor price
  - the scans of the character's faction's house (ranking; else the house played), the last 3 days (tools/market.py): an item's auction value is
    the lower of its lowest price each in the newest scan and the mean price each of what
    left the house between scans (sold or cancelled), after the 5% cut. An item not both
    listed now and seen leaving is worth its vendor price only (`mob` says which each is)
  - the character: the newest export of the one named (--character, its first name), else the
    newest export of any; the companion keeps an export per conversation (character.txt,
    character-<slot>.txt), so a character played earlier may be there. Its level, side and
    Skinning, the export's time, and the other characters found are printed

A creature's worth per kill:
  - measured: 20 or more corpses with a known result recorded. What its corpses gave, per
    corpse; its skins per skin, counted on every kill (the player skins what they kill)
  - database, corrected: the database's expected drops per kill, each kind of drop (coin,
    greys, cloth, trade goods, gear, recipes, other, skins) scaled by how the player's own
    kills of every recorded creature compared with the database for that kind (calibrate)
  - unknown: in neither (Forever's own creatures): listed apart, with their spawns, as the
    ones worth 20 kills to measure
Each farm's columns: gph, the expected gold an hour of every drop; steady_gph, the same
without gear and recipe drops; sd_h, the standard deviation of one hour's gold (each item's
drops taken as independent counts whose variance is their mean, Poisson: an hour's variance
is kills x the sum of each item's expected count a kill x its value squared); per_kill;
kills_h; spawns; and its gear and recipe drops, each with kills per drop and its value.
Per hour: the creature's own measured pace, else the player's usual pace (all their runs of
kills, one kill within 2 minutes of the last), capped by what its spawns supply (spawns x
3600 / respawn). The usual pace is an assumption the output names: a creature that hits back
or stands far apart can halve it.
"""
import collections
import glob
import gzip
import os
import pickle
import re
import statistics
import sys
import time
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gamedata as gd  # noqa: E402
import market  # noqa: E402

import game  # noqa: E402

GAME = game.need()
CODEX = os.path.join(GAME, "Interface", "AddOns", "Polestar_Codex")
SAVED = os.path.join(GAME, "WTF", "Account")
FOLDER = os.path.join(gd.HOME, "farm")
DB_URL = "https://raw.githubusercontent.com/cmangos/classic-db/master/Full_DB/ClassicDB_1_12_1_z2815.sql.gz"
CUT, PRICE_DAYS = 0.05, 3
MEASURED = 20     # corpses with a known result before a creature's own record is its worth
RUN_GAP = 120     # seconds between kills that still make one run
RUN_KILLS = 10    # kills before a run counts toward a pace
PACE_DAYS = 7     # the usual pace is the runs of these last days: the level and gear of now
DB_FORM = 2       # what classic_db keeps: a change makes a new cache
TYPES = {1: "beast", 2: "dragonkin", 3: "demon", 4: "elemental", 5: "giant", 6: "undead", 7: "humanoid",
         8: "critter", 9: "mechanical", 11: "totem"}  # cmangos CreatureType
CRITTER = 8
KINDS = ("coin", "grey", "cloth", "trade goods", "gear", "recipe", "other", "skin")
GEAR_RECIPE = ("gear", "recipe")  # left out of steady_gph, and of the backtest (too few over 20 corpses)
TELLS = 5  # items a kind must be expected over the recorded kills before its ratio is used
SORTS = ("gph", "steady_gph", "sd_h", "per_kill", "kills_h", "spawns")


def gold(c):
    return "%.1fg" % (c / 1e4) if abs(c) >= 1e4 else "%.0fs" % (c / 100)


# --- Lua saved variables ------------------------------------------------------------------------

LUA_NUM = re.compile(r"-?(?:0x[0-9a-fA-F]+|\d+\.?\d*(?:[eE][-+]?\d+)?)")
LUA_ESC = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\", '"': '"', "'": "'", "\n": "\n"}


def lua_tables(text):
    """`NAME = value` assignments of a SavedVariables file, as Python values."""
    pos, n = 0, len(text)

    def skip():
        nonlocal pos
        while pos < n:
            c = text[pos]
            if c in " \t\r\n,;":
                pos += 1
            elif text.startswith("--", pos):
                end = text.find("\n", pos)
                pos = n if end < 0 else end
            else:
                return

    def value():
        nonlocal pos
        skip()
        c = text[pos]
        if c == "{":
            pos += 1
            out, index = {}, 1
            while True:
                skip()
                if text[pos] == "}":
                    pos += 1
                    return out
                if text[pos] == "[":
                    pos += 1
                    key = value()
                    skip()
                    pos += 1  # ]
                    skip()
                    pos += 1  # =
                    out[key] = value()
                else:
                    out[index] = value()
                    index += 1
        if c == '"':
            pos += 1
            buf = []
            while text[pos] != '"':
                if text[pos] == "\\":
                    d = text[pos + 1]
                    digits = re.match(r"\d{1,3}", text[pos + 1:pos + 4])
                    if digits:
                        buf.append(chr(int(digits.group())))
                        pos += 1 + len(digits.group())
                        continue
                    buf.append(LUA_ESC.get(d, d))
                    pos += 2
                    continue
                buf.append(text[pos])
                pos += 1
            pos += 1
            return "".join(buf)
        for word, v in (("true", True), ("false", False), ("nil", None)):
            if text.startswith(word, pos):
                pos += len(word)
                return v
        m = LUA_NUM.match(text, pos)
        pos = m.end()
        t = m.group()
        return int(t, 16) if t.lower().startswith("0x") or t.lower().startswith("-0x") else (float(t) if "." in t or "e" in t.lower() else int(t))

    out = {}
    while True:
        skip()
        m = re.compile(r"(\w+)\s*=").match(text, pos)
        if not m:
            return out
        pos = m.end()
        out[m.group(1)] = value()


def loot_record():
    paths = [os.path.join(SAVED, a, "SavedVariables", "WowCompanion_Loot.lua") for a in os.listdir(SAVED)]
    paths = [p for p in paths if os.path.exists(p)]
    if not paths:
        sys.exit("no loot record (WowCompanion_Loot's saved variables) under " + SAVED)
    path = max(paths, key=os.path.getmtime)
    return lua_tables(open(path, encoding="utf-8").read()).get("WowCompanionLootDB", {}), os.path.getmtime(path)


# --- Polestar's Codex ---------------------------------------------------------------------------

def codex_args(src, start):
    """The arguments of a C.Register( call: strings (Lua escapes undone) or bare tokens."""
    i, out = start, []
    while True:
        c = src[i]
        if c in " ,\t\r\n":
            i += 1
        elif c == ")":
            return out
        elif c == '"':
            i += 1
            buf = []
            while src[i] != '"':
                if src[i] == "\\":
                    digits = re.match(r"\d{1,3}", src[i + 1:i + 4])
                    if digits:
                        buf.append(chr(int(digits.group())))
                        i += 1 + len(digits.group())
                        continue
                    buf.append(LUA_ESC.get(src[i + 1], src[i + 1]))
                    i += 2
                    continue
                buf.append(src[i])
                i += 1
            i += 1
            out.append("".join(buf))
        else:
            m = re.match(r"[^,)\s]+", src[i:])
            out.append(m.group())
            i += len(m.group())


def codex_group(prefix, group):
    """{id: (name, record)} of every Codex file starting with prefix."""
    out = {}
    for fn in sorted(os.listdir(CODEX)):
        if not (fn.startswith(prefix) and fn.endswith(".lua")):
            continue
        src = open(os.path.join(CODEX, fn), encoding="latin-1").read()
        args = codex_args(src, src.index('C.Register("%s",' % group) + len("C.Register("))
        names = dict(ln.partition("\t")[::2] for ln in (args[1] or "").split("\n") if ln)
        recs = dict(ln.partition("\t")[::2] for ln in (args[2] if len(args) > 2 else "").split("\n") if ln)
        for k, rec in recs.items():
            if k.isdigit():
                out[int(k)] = (names.get(k, "").split("\t", 1)[-1], rec)
    return out


def unescape(s):
    return re.sub(r"%([0-9A-Fa-f]{2})", lambda m: chr(int(m.group(1), 16)), s) if s else None


def codex_npcs():
    """{id: creature}: name, levels, side, flags, instance, spawns [(zone, x, y)]."""
    out = {}
    for prefix, group in (("Npcs", "npc"), ("Rares", "rare")):
        for nid, (name, rec) in codex_group(prefix, group).items():
            t = rec.split(";")
            if t and t[-1][:1] == "t":
                t = t[:-1]
            if t and t[-1][:1] == "z":
                t = t[:-1]
            flags = t[3] if len(t) > 3 else ""
            spawns = []
            for g in t[7:]:
                p = g.split(",")
                zone = int(p[0]) if p[0].isdigit() else None
                for k in range(2, len(p) - 1, 2):
                    try:
                        spawns.append((zone, float(p[k]) / 10, float(p[k + 1]) / 10))
                    except ValueError:
                        pass
            out.setdefault(nid, {
                "name": name, "level": int(t[0]) if t[0].isdigit() else None,
                "levelMax": int(t[1]) if len(t) > 1 and t[1].isdigit() else None,
                "side": t[2] if len(t) > 2 else "", "elite": "e" in flags, "boss": "b" in flags,
                "rare": "r" in flags or group == "rare", "instance": unescape(t[4]) if len(t) > 4 else None,
                "roles": bool(len(t) > 5 and t[5]), "spawns": spawns})
    return out


def codex_zones():
    src = open(os.path.join(CODEX, "Zones1.lua"), encoding="latin-1").read()
    args = codex_args(src, src.index('C.Register("zone",') + len("C.Register("))
    return {int(k): v.split("\t", 1)[-1] for k, _, v in (ln.partition("\t") for ln in args[1].split("\n")) if k.isdigit()}


# --- the Classic database -----------------------------------------------------------------------

def classic_db():
    """creature templates, loot tables (creature, reference, skinning) and respawns, parsed once
    per download into a pickle beside it."""
    os.makedirs(FOLDER, exist_ok=True)
    gz = os.path.join(FOLDER, "classicdb.sql.gz")
    if not os.path.exists(gz):
        print("fetching the Classic database (13 MB, once): " + DB_URL, file=sys.stderr)
        with urllib.request.urlopen(urllib.request.Request(DB_URL, headers=gd.UA), timeout=300) as r:
            open(gz + ".part", "wb").write(r.read())
        os.replace(gz + ".part", gz)
    cache = os.path.join(FOLDER, "classicdb-%d-%d.pkl" % (DB_FORM, os.path.getsize(gz)))
    if os.path.exists(cache):
        return pickle.load(open(cache, "rb"))
    print("reading the Classic database (once per download, a minute)...", file=sys.stderr)
    s = gzip.open(gz, "rt", encoding="latin-1").read()
    row = re.compile(r"\(((?:[^()']|'(?:[^'\\]|\\.)*')*)\)")
    field = re.compile(r"'((?:[^'\\]|\\.)*)'|([^,]+)")

    def rows(table):
        i = s.find("CREATE TABLE `%s`" % table)
        cols = re.findall(r"^\s+`(\w+)`", s[i:s.find(";", i)], re.M)
        tag, pos = "INSERT INTO `%s` VALUES " % table, 0
        while True:
            i = s.find(tag, pos)
            if i < 0:
                return
            j = s.find(";\n", i)
            for m in row.finditer(s, i + len(tag), j):
                vals = [f.group(1) if f.group(1) is not None else f.group(2).strip() for f in field.finditer(m.group(1))]
                yield dict(zip(cols, vals))
            pos = j

    def loot(table):
        out = collections.defaultdict(list)
        for r in rows(table):
            out[int(r["entry"])].append((int(r["item"]), float(r["ChanceOrQuestChance"]), int(r["groupid"]),
                                         int(r["mincountOrRef"]), int(r["maxcount"])))
        return dict(out)

    templates = {int(r["Entry"]): {"type": int(r["CreatureType"]), "rank": int(r["Rank"]),
                                   "coin": (int(r["MinLootGold"]) + int(r["MaxLootGold"])) / 2,
                                   "loot": int(r["LootId"]), "skin": int(r["SkinningLootId"]),
                                   "name": re.sub(r"\\(.)", r"\1", r["Name"]),
                                   "levels": (int(r["MinLevel"]), int(r["MaxLevel"]))}
                 for r in rows("creature_template")}
    respawn = collections.defaultdict(list)
    for r in rows("creature"):
        respawn[int(r["id"])].append((int(r["spawntimesecsmin"]) + int(r["spawntimesecsmax"])) / 2)
    db = {"ct": templates, "loot": loot("creature_loot_template"), "ref": loot("reference_loot_template"),
          "items": {int(r["entry"]): (int(r["class"]), int(r["subclass"]), int(r["Quality"]), int(r["SellPrice"]),
                                      re.sub(r"\\(.)", r"\1", r["name"]))
                    for r in rows("item_template")},
          "skin": loot("skinning_loot_template"),
          "node": loot("gameobject_loot_template"), "fish": loot("fishing_loot_template"),
          "container": loot("item_loot_template"),
          # chests, herbs and ore (type 3) and fishing pools (25): their loot table is data1
          "objects": {int(r["entry"]): (re.sub(r"\\(.)", r"\1", r["name"]), int(r["data1"]))
                      for r in rows("gameobject_template") if r["type"] in ("3", "25")},
          "vendor": [(int(r["entry"]), int(r["item"]), int(r["maxcount"])) for r in rows("npc_vendor")],
          "respawn": {k: statistics.median(v) for k, v in respawn.items()},
          "spawns": {k: len(v) for k, v in respawn.items()}}
    pickle.dump(db, open(cache, "wb"))
    return db


def expected(db, table, entry, memo):
    """{item: expected count} from one roll of a loot table, by cmangos's rules: a group gives
    at most one item, its explicit chances first and its chance-0 items sharing what is left;
    group 0's items roll each on their own; a negative count is a reference rolled `max` times;
    a negative chance is a quest drop (left out)."""
    key = (table, entry)
    if key in memo:
        return memo[key]
    memo[key] = {}
    out = collections.defaultdict(float)
    groups = collections.defaultdict(list)
    for r in db[table].get(entry, []):
        groups[r[2]].append(r)
    for group, rs in groups.items():
        explicit = sum(r[1] for r in rs if r[1] > 0)
        equal = [r for r in rs if r[1] == 0]
        share = max(0.0, 100 - explicit) / len(equal) if group and equal else 0.0
        for item, chance, _, low, high in rs:
            p = (chance if chance > 0 else share) / 100
            if chance < 0 or p <= 0:
                continue
            if low < 0:
                for it, q in expected(db, "ref", -low, memo).items():
                    out[it] += p * high * q
            else:
                out[item] += p * (low + high) / 2
    memo[key] = dict(out)
    return memo[key]


# --- items and prices ---------------------------------------------------------------------------

def items(db):
    """{item id: (class, subclass, quality, vendor copper, name)}: the game's own tables, and
    the Classic database's for what they lack (Forever's client holds no sparse row for many
    Classic items: Nocturnal Cloak, 15153)"""
    sparse = {r["ID"]: r for r in gd.table("ItemSparse")}
    out = dict(db["items"])
    for r in gd.table("Item"):
        s = sparse.get(r["ID"])
        if s:
            out[int(r["ID"])] = (int(r["ClassID"] or 0), int(r["SubclassID"] or 0), int(s["OverallQualityID"] or 0),
                                 int(s["SellPrice"] or 0), s["Display_lang"])
    return out


def kind(info):
    if not info:
        return "other"
    cls, sub, quality = info[0], info[1], info[2]
    if cls == 12:
        return None  # quest items: the quest's, never income
    if quality == 0:
        return "grey"
    if cls == 7:
        return "cloth" if sub == 5 else "trade goods"
    if cls == 9:
        return "recipe"
    if cls in (2, 4) and (quality or 0) >= 2:
        return "gear"
    return "other"


def left_house(days, house=None):
    """The house's scans of the last days, oldest first, and {item: [units, copper, pairs]}: what
    left between each two (sold or cancelled, market.gone) and in how many of the pairs."""
    since = time.time() - (days + 1) * 86400
    house = house or game.house()
    scans = sorted((s for s in market.scans(since).values() if s["house"] == house and s["taken"] >= since + 86400),
                   key=lambda s: s["taken"])
    if not scans:
        sys.exit("no %s auction house scan in the last %d days: scan there first" % (house, days))
    left = collections.defaultdict(lambda: [0, 0.0, 0])
    for a, b in zip(scans, scans[1:]):
        for item, (units, g) in market.gone(a, b).items():
            left[item][0] += units
            left[item][1] += g * 1e4
            left[item][2] += 1
    return scans, left


def lowest(scan):
    """{item: lowest copper each} listed in a scan."""
    low = {}
    for item, rows in scan["items"].items():
        each = [b / n for n, b, _ in rows if n > 0 and b > 0]
        if each:
            low[item] = min(each)
    return low


def prices(house=None):
    """{item: (copper each at auction after the cut, how it is known)} and the newest scan's time."""
    scans, left = left_house(PRICE_DAYS, house)
    low = lowest(scans[-1])
    # listed now and seen leaving, both: what left alone can be one joke listing gone
    # (a Moist Cornbread at 1,000,000 g, 2026-11-29), and the lowest now caps it
    out = {}
    for item, (units, copper, _) in left.items():
        if item in low:
            out[item] = (min(copper / units, low[item]) * (1 - CUT), "%d left the house in %d scans" % (units, len(scans)))
    return out, scans[-1]["taken"]


class Values:
    def __init__(self, db, house=None):
        self.items = items(db)
        self.auction, self.scanned = prices(house)

    def each(self, item):
        """(copper, basis): the better of the house (when seen selling) and the vendor."""
        vendor = self.items.get(item, (0, 0, 0, 0, ""))[3]
        a = self.auction.get(item)
        if a and a[0] > vendor:
            return a[0], "auction"
        return vendor, "vendor" if vendor else "nothing"

    def name(self, item):
        return self.items.get(item, (0, 0, 0, 0, "item %d" % item))[4]


# --- the player ---------------------------------------------------------------------------------

def exports():
    """{first name: (export time, name, level, class, side, Skinning, file)}: the newest export
    of each character in the companion's character files (character.txt, the last export, and
    each conversation's copy, character-<slot>.txt). An export's time is its header's, else the
    file's."""
    out = {}
    for path in glob.glob(os.path.join(gd.HOME, "character*.txt")):
        text = open(path, encoding="utf-8").read(200000)
        name = re.search(r"^name: (.+)$", text, re.M)
        level = re.search(r"^level: (\d+)", text, re.M)
        if not (name and level):
            continue
        at = re.search(r"WowCompanion context, (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)", text)
        at = time.mktime(time.strptime(at.group(1), "%Y-%m-%d %H:%M:%S")) if at else os.path.getmtime(path)
        side = re.search(r"^faction: (\w+)", text, re.M)
        cls = re.search(r"^class: (.+)$", text, re.M)
        skin = re.search(r"^Skinning (\d+)/", text, re.M)
        got = (at, name.group(1).strip(), int(level.group(1)), cls.group(1).strip() if cls else "?",
               side.group(1) if side else "?", int(skin.group(1)) if skin else 0, os.path.basename(path))
        key = got[1].split()[0].lower()
        if key not in out or at > out[key][0]:
            out[key] = got
    return out


def character(name=None):
    """The newest export of the character named (a first name, or first and last), else of any."""
    found = exports()
    if not found:
        sys.exit("no character exported yet: a reload in the game writes one")
    if name is None:
        return max(found.values()), found
    got = found.get(name.split()[0].lower())
    if not got:
        sys.exit("no export of %s; exported: %s" % (name, ", ".join(sorted(v[1] for v in found.values()))))
    return got, found


def skin_needed(level):
    """The Skinning a creature of this level needs (Classic's rule)."""
    if level <= 10:
        return 1
    if level <= 20:
        return level * 10 - 100
    return level * 5


def paces(log):
    """({npc: (kills, hours)}, usual kills an hour, runs counted) from the kill log: a run is
    kills each within RUN_GAP of the last, of RUN_KILLS or more; a creature's pace is its share
    of the runs it was killed in; the usual pace is over the runs of the last PACE_DAYS."""
    kills = sorted((int(t), int(npc)) for t, npc, *_ in (e.split() for e in log.values()))
    runs, cur = [], []
    for t, npc in kills:
        if cur and t - cur[-1][0] > RUN_GAP:
            runs.append(cur)
            cur = []
        cur.append((t, npc))
    runs.append(cur)
    per = collections.defaultdict(lambda: [0, 0.0])
    total_k, total_h, counted = 0, 0.0, 0
    recent = time.time() - PACE_DAYS * 86400
    for run in runs:
        if len(run) < RUN_KILLS:
            continue
        hours = (run[-1][0] - run[0][0]) * len(run) / (len(run) - 1) / 3600
        if run[0][0] >= recent:
            counted += 1
            total_k, total_h = total_k + len(run), total_h + hours
        for npc, k in collections.Counter(n for _, n in run).items():
            per[npc][0] += k
            per[npc][1] += hours * k / len(run)
    return {n: tuple(v) for n, v in per.items()}, (total_k / total_h if total_h else None), counted


# --- worth --------------------------------------------------------------------------------------

def measured(m, v):
    """(copper a kill, {kind: copper}, drops [(copper a kill, item, count a kill, kind)]) from a
    creature's record (skins, herbs and ore per gathering, every kill gathered)."""
    corpses = m.get("n", 0) + m.get("e", 0)
    by, top = collections.defaultdict(float), []
    by["coin"] = m.get("c", 0) / corpses
    for item, r in (m.get("i") or {}).items():
        k = kind(v.items.get(item))
        if k:
            each = r["q"] * v.each(item)[0] / corpses
            by[k] += each
            top.append((each, item, r["q"] / corpses, k))
    for g in ("skin", "herb", "mine"):
        t = (m.get("g") or {}).get(g)
        if t and t.get("n"):
            for item, r in (t.get("i") or {}).items():
                k = "skin" if g == "skin" else "other"
                each = r["q"] * v.each(item)[0] / t["n"]
                by[k] += each
                top.append((each, item, r["q"] / t["n"], k))
    return sum(by.values()), dict(by), sorted(top, reverse=True)


class Classic:
    """The Classic server database's expectation of a kill: its loot and skinning tables
    and coin."""

    def __init__(self, db, v):
        self.db, self.v, self.memo = db, v, {}

    def kill(self, nid, skins):
        """({kind: expected copper}, {kind: expected count}, top drops [(copper, item, count,
        kind)]) of one kill; None for a creature the database lacks."""
        t = self.db["ct"].get(nid)
        if not t:
            return None
        drops = [(i, q, False) for i, q in expected(self.db, "loot", t["loot"], self.memo).items()] if t["loot"] else []
        if skins and t["skin"]:
            drops += [(i, q, True) for i, q in expected(self.db, "skin", t["skin"], self.memo).items()]
        worth, count, top = collections.defaultdict(float), collections.defaultdict(float), []
        worth["coin"] = count["coin"] = t["coin"]
        for item, q, as_skin in drops:
            k = "skin" if as_skin else kind(self.v.items.get(item))
            if k:
                each = q * self.v.each(item)[0]
                worth[k] += each
                count[k] += q
                top.append((each, item, q, k))
        return dict(worth), dict(count), sorted(top, reverse=True)


def codex_droppers():
    """Every creature the Codex has an item dropping from: what can be killed and looted. The
    Codex has no hostility, and Forever's townsfolk have no drops. (Its drop chances are not
    used for worth: with no coin or skins in them they came out at a median 0.15 of what the
    player got, over 31 creatures, 2026-11-29.)"""
    out = set()
    for _, rec in codex_group("Items", "item").values():
        for f in rec.split(";")[7:]:
            npc = f[1:].split(",")[0] if f[:1] == "d" else ""
            if npc.isdigit():
                out.add(int(npc))
    return out


def calibration(record, src):
    """{kind: (ratio, corpses, creatures)}: what the player's kills gave of each kind, over what
    the database expected of the same kills (counts; coin in copper; skins over skins taken). A
    kind expected fewer than TELLS times over them all is left out: its ratio is noise, and the
    database's figure stands uncorrected."""
    obs, exp = collections.defaultdict(float), collections.defaultdict(float)
    corpses_by, mobs_by = collections.defaultdict(int), collections.defaultdict(int)
    for nid, m in (record.get("mobs") or {}).items():
        corpses = m.get("n", 0) + m.get("e", 0)
        sk = (m.get("g") or {}).get("skin") or {}
        e = corpses >= MEASURED and src.kill(nid, skins=bool(sk.get("n")))
        if not e:
            continue
        seen = {"coin": m.get("c", 0), "skin": sum(r["q"] for r in (sk.get("i") or {}).values())}
        for item, r in (m.get("i") or {}).items():
            k = kind(src.v.items.get(item))
            if k:
                seen[k] = seen.get(k, 0) + r["q"]
        for k, q in e[1].items():
            times = sk["n"] if k == "skin" else corpses
            exp[k] += q * times
            obs[k] += seen.get(k, 0)
            corpses_by[k] += times
            mobs_by[k] += 1
    return {k: (obs[k] / exp[k], corpses_by[k], mobs_by[k]) for k in KINDS if exp[k] >= TELLS}


def candidates(level, band, zone_text, npcs, zones):
    """Open-world creatures of no side and no role (a side marks a faction's people, A or H:
    guards and townsfolk, never a farm), not elite, rare or a boss, within the levels."""
    for nid, n in npcs.items():
        lo, hi = n["level"], n["levelMax"] or n["level"]
        if lo is None or n["instance"] or not n["spawns"] or n["elite"] or n["boss"] or n["rare"]:
            continue
        if n["side"] or n["roles"] or hi < level - band or lo > level + band:
            continue
        zone = collections.Counter(s[0] for s in n["spawns"]).most_common(1)[0][0]
        name = zones.get(zone, "zone %s" % zone)
        if zone_text and zone_text.lower() not in name.lower():
            continue
        pts = [(x, y) for z, x, y in n["spawns"] if z == zone]
        cell = collections.Counter((int(x // 10), int(y // 10)) for x, y in pts).most_common(1)[0][0]
        dense = [(x, y) for x, y in pts if (int(x // 10), int(y // 10)) == cell]
        yield nid, n, name, (sum(x for x, _ in dense) / len(dense), sum(y for _, y in dense) / len(dense))


def rank(args):
    band, top, zone_text, who, order = 3, 25, None, None, "gph"
    rest = []
    it = iter(args)
    for a in it:
        if a == "--band":
            band = int(next(it))
        elif a == "--top":
            top = int(next(it))
        elif a == "--zone":
            zone_text = next(it)
        elif a == "--character":
            who = next(it)
        elif a == "--sort":
            order = next(it)
            if order not in SORTS:
                sys.exit("--sort takes one of: " + ", ".join(SORTS))
        else:
            rest.append(a)
    (at, name, own_level, cls, side, skinning, file), found = character(who)
    level = int(rest[0]) if rest else own_level
    record, saved = loot_record()
    db = classic_db()
    v = Values(db, side)
    npcs, zones = codex_npcs(), codex_zones()
    src = Classic(db, v)
    cal = calibration(record, src)
    test = [r for r, _ in backtest(record, src, cal)]
    pace, usual, runs = paces(record.get("log") or {})
    mobs = record.get("mobs") or {}
    rows, unknown = [], []
    for nid, n, zone, centre in candidates(level, band, zone_text, npcs, zones):
        t = db["ct"].get(nid)
        count = db["spawns"].get(nid, 0)
        if t and t["type"] == CRITTER:
            continue
        hi = n["levelMax"] or n["level"]
        skins = skinning >= skin_needed(hi)
        m = mobs.get(nid)
        corpses = (m.get("n", 0) + m.get("e", 0)) if m else 0
        if corpses >= MEASURED:
            worth, by, drops = measured(m, v)
            basis = "measured, %d corpses" % corpses
        else:
            e = src.kill(nid, skins)
            if not e:
                unknown.append((n, zone, centre, corpses, nid))
                continue
            by = {k: c * cal.get(k, (1.0,))[0] for k, c in e[0].items()}
            worth = sum(by.values())
            basis = "database, corrected" + (" (%d corpses of yours so far)" % corpses if corpses else "")
            drops = sorted(((c * cal.get(k, (1.0,))[0], i, q * cal.get(k, (1.0,))[0], k) for c, i, q, k in e[2]), reverse=True)
        own = pace.get(nid)
        if own and own[0] >= RUN_KILLS:
            per_hour, pace_basis = own[0] / own[1], "your pace here"
        else:
            per_hour, pace_basis = usual or 0, "your usual pace"
        respawn = db["respawn"].get(nid, 300)
        supply = count * 3600 / max(respawn, 60)
        if per_hour > supply:
            per_hour, pace_basis = supply, "capped by %d spawns at %.0f min" % (count, respawn / 60)
        steady = worth - sum(by.get(k, 0) for k in GEAR_RECIPE)
        # each drop's value squared times its expected count: an hour's variance (Poisson), over the kills
        spread = sum(c * c / q for c, _, q, _ in drops if q > 0)
        rows.append({"gph": worth * per_hour, "steady_gph": steady * per_hour, "sd_h": (spread * per_hour) ** 0.5,
                     "per_kill": worth, "kills_h": per_hour, "spawns": count, "pace": pace_basis, "basis": basis,
                     "n": n, "zone": zone, "centre": centre, "drops": drops,
                     "rare": [d for d in drops if d[3] in GEAR_RECIPE and d[2] > 0],
                     "type": TYPES.get(t["type"], "no type") if t else "type unknown"})
    rows.sort(key=lambda r: -r[order])
    age = (time.time() - v.scanned) / 3600
    print("Farms for level %d (creatures %d-%d), %s. The character: %s (level %d %s, %s, Skinning %d), its export of %s"
          % (level, level - band, level + band, side, name, own_level, cls, file, skinning,
             time.strftime("%Y-%m-%d %H:%M", time.localtime(at))))
    others = [f for k, f in sorted(found.items()) if f[1] != name]
    if others:
        print("Other characters exported: " + "; ".join("%s (level %d %s, Skinning %d, %s)" % (
            f[1], f[2], f[3], f[5], time.strftime("%Y-%m-%d %H:%M", time.localtime(f[0]))) for f in others)
              + ". --character NAME takes one.")
    print("Columns: gph (expected gold an hour, every drop), steady_gph (without gear and recipe drops), sd_h (one hour's")
    print("standard deviation), per_kill, kills_h, spawns. Sorted on %s (--sort: %s)." % (order, ", ".join(SORTS)))
    print("Prices: the %s house, newest scan %.0f h old; the loot record as of %s."
          % (side, age, time.strftime("%Y-%m-%d %H:%M", time.localtime(saved))))
    print("Your usual pace: %s (%d runs of kills in the last %d days)." % (
        "%.0f kills an hour" % usual if usual else "unknown", runs, PACE_DAYS))
    print("Database corrections (your kills over the Classic database, per kind): " + ", ".join(
        "%s x%.2f" % (k, r) for k, (r, c, _) in cal.items()))
    if test:
        print("Checked on %d creatures you have killed, a corrected estimate of the steady part came out at a median x%.2f"
              % (len(test), statistics.median(test)))
        print("of what you got (middle half x%.2f to x%.2f): read every database figure below as about that much high."
              % (test[len(test) // 4], test[(3 * len(test)) // 4]))
    print()
    for r in rows[:top]:
        n, centre = r["n"], r["centre"]
        print("%s (%d-%d %s), %s around %.0f,%.0f: %s spawns" % (
            n["name"], n["level"], n["levelMax"] or n["level"], r["type"], r["zone"], centre[0], centre[1],
            r["spawns"] or "no count of"))
        print("   gph %s, steady_gph %s, sd_h %s, per_kill %s, kills_h %.0f (%s; %s)" % (
            gold(r["gph"]), gold(r["steady_gph"]), gold(r["sd_h"]), gold(r["per_kill"]), r["kills_h"], r["basis"], r["pace"]))
        if r["rare"]:
            print("   gear and recipes: " + "; ".join("%s 1 in %.0f kills (%.1f h) at %s" % (
                v.name(i), 1 / q, 1 / q / r["kills_h"] if r["kills_h"] else float("inf"), gold(c / q))
                for c, i, q, _ in r["rare"][:3]))
        print("   top drops: " + "; ".join("%s %.2g a kill %s" % (v.name(i), q, gold(c)) for c, i, q, _ in r["drops"][:4]))
    if unknown:
        droppers = codex_droppers()
        named, others = {}, set()
        for u in unknown:
            if u[3] or u[4] in droppers:
                named.setdefault((u[0]["name"], u[1]), u)
            else:
                others.add(u[0]["name"])
        print()
        print("Not in the database (Forever's own), known to drop something: 20 kills of one measures it")
        for n, zone, centre, corpses, _ in sorted(named.values(), key=lambda u: (-u[3], u[0]["name"]))[:20]:
            print("  %s (%d-%d), %s around %.0f,%.0f%s" % (n["name"], n["level"], n["levelMax"] or n["level"], zone,
                  centre[0], centre[1], ", %d corpses of yours" % corpses if corpses else ""))
        print("  and %d more with nothing recorded dropping from them: townsfolk among them, so not listed" % len(others))


def backtest(record, src, cal):
    """[(estimate / measured, name)] of a kill's steady worth, for every creature recorded
    enough that the database knows: how far a corrected estimate lands from what was got."""
    out = []
    for nid, m in (record.get("mobs") or {}).items():
        corpses = m.get("n", 0) + m.get("e", 0)
        sk = (m.get("g") or {}).get("skin") or {}
        e = corpses >= MEASURED and src.kill(nid, skins=bool(sk.get("n")))
        if not e:
            continue
        got = measured(m, src.v)[1]
        steady = sum(c for k, c in got.items() if k not in GEAR_RECIPE)
        guess = sum(c * cal.get(k, (1.0,))[0] for k, c in e[0].items() if k not in GEAR_RECIPE)
        if steady > 0:
            out.append((guess / steady, m.get("name") or str(nid)))
    return sorted(out)


def calibrate():
    record, _ = loot_record()
    db = classic_db()
    v = Values(db)
    src = Classic(db, v)
    cal = calibration(record, src)
    print("Your kills over what the Classic database expects, per kind of drop (1.00: it is right):")
    for k, (r, corpses, mobs) in cal.items():
        print("  %-12s x%.2f   over %d corpses of %d creatures" % (k, r, corpses, mobs))
    test = backtest(record, src, cal)
    if test:
        q = [r for r, _ in test]
        print("Checked on %d of your creatures, the corrected steady worth a kill over what you got:" % len(q))
        print("  median x%.2f, middle half x%.2f to x%.2f; furthest: %s" % (
            statistics.median(q), q[len(q) // 4], q[(3 * len(q)) // 4],
            ", ".join("%s x%.2f" % (n, r) for r, n in (test[:2] + test[-2:]))))
    print("Counts, not value; coin in copper. Each creature with %d+ corpses counts; skins over skins taken." % MEASURED)
    print("A kind missing was expected fewer than %d times over your kills: left uncorrected." % TELLS)


def one(what):
    record, _ = loot_record()
    db = classic_db()
    v = Values(db)
    npcs = codex_npcs()
    if what.isdigit():
        nid = int(what)
    else:
        hits = [i for i, n in npcs.items() if n["name"].lower() == what.lower()]
        if not hits:
            sys.exit("no creature named %r" % what)
        nid = hits[0]
    n = npcs.get(nid, {"name": "creature %d" % nid})
    m = (record.get("mobs") or {}).get(nid)
    t = db["ct"].get(nid)
    print("%s (%d), %s" % (n["name"], nid, TYPES.get(t["type"], "no type") if t else "type unknown"))
    if m:
        worth, by, drops = measured(m, v)
        corpses = m.get("n", 0) + m.get("e", 0)
        print("measured: %d kills, %d corpses (%d empty): %s a kill" % (m.get("k", 0), corpses, m.get("e", 0), gold(worth)))
        for c, i, q, _ in drops[:10]:
            print("  %s %.2g a kill %s (%s)" % (v.name(i), q, gold(c), v.each(i)[1]))
    e = Classic(db, v).kill(nid, skins=True)
    if not e:
        print("the Classic database: not in it")
        return
    print("the Classic database: %s a kill, uncorrected" % gold(sum(e[0].values())))
    for c, i, q, _ in e[2][:10]:
        print("  %s %.2g a kill %s (%s)" % (v.name(i), q, gold(c), v.each(i)[1]))


HOW = (("drop", "dropped by", "a kill"), ("skin", "skinned from", "a skin"), ("node", "gathered from", "an opening"),
       ("fish", "fished in", "a catch"), ("container", "inside", "an opening"), ("vendor", "sold by", ""),
       ("craft", "made by", ""))


def whence(db):
    """{item: [(how, source, amount)]}: every way the Classic database and the game's recipes
    say an item comes, the amount the expected count of one kill, skin, opening or catch (a
    vendor's: its limited stock, 0 for none; a craft's: (skill line, rank))."""
    out, memo = collections.defaultdict(list), {}
    for nid, t in db["ct"].items():
        if t["type"] == CRITTER:
            continue
        for table, how in (("loot", "drop"), ("skin", "skin")):
            if t[table]:
                for item, q in expected(db, table, t[table], memo).items():
                    out[item].append((how, nid, q))
    for oid, (_, loot_id) in db["objects"].items():
        if loot_id:
            for item, q in expected(db, "node", loot_id, memo).items():
                out[item].append(("node", oid, q))
    for how, table in (("fish", "fish"), ("container", "container")):
        for entry in db[table]:
            for item, q in expected(db, table, entry, memo).items():
                out[item].append((how, entry, q))
    for npc, item, stock in db["vendor"]:
        out[item].append(("vendor", npc, stock))
    makes = {r["SpellID"]: int(r["EffectItemType"]) for r in gd.table("SpellEffect")
             if r["Effect"] == "24" and r["EffectItemType"] not in ("0", "")}
    for r in gd.table("SkillLineAbility"):
        if r["Spell"] in makes and r["SkillLine"] in gd.SKILLS:
            out[makes[r["Spell"]]].append(("craft", r["Spell"], (gd.SKILLS[r["SkillLine"]], r["TrivialSkillLineRankLow"],
                                                                  r["TrivialSkillLineRankHigh"])))
    return out


def sources(args):
    top, days, wanted, it = 25, PRICE_DAYS, [], iter(args)
    for a in it:
        if a == "--top":
            top = int(next(it))
        elif a == "--days":
            days = int(next(it))
        else:
            wanted.append(a)
    db = classic_db()
    info = items(db)
    npcs, zones = codex_npcs(), codex_zones()
    scans, left = left_house(days)
    low = lowest(scans[-1])
    # what left at its own prices, each capped by the lowest listed now (prices(): one joke
    # listing gone, a Moist Cornbread at 1,000,000 g, would otherwise top it)
    worth = {i: min(c, n * low[i]) if i in low else c for i, (n, c, _) in left.items()}
    known = whence(db)
    areas = {int(r["ID"]): r["AreaName_lang"] for r in gd.table("AreaTable")}
    spells = gd.names("spell")
    if wanted:
        what = " ".join(wanted)
        chosen = [int(what)] if what.isdigit() else [i for i, v in info.items() if v[4].lower() == what.lower()]
        if not chosen:
            sys.exit("no item named %r" % what)
        shown = 10
    else:
        chosen = sorted((i for i in left if kind(info.get(i)) not in (None, "grey")), key=lambda i: -worth[i])[:top]
        shown = 3

    def creature(nid):
        t, n = db["ct"].get(nid), npcs.get(nid)
        if not n:
            lo, hi = t["levels"]
            return "%s (%d-%d %s, not in the Codex: not on Forever's map)" % (t["name"], lo, hi, TYPES.get(t["type"], "no type"))
        where = "in " + n["instance"] if n["instance"] else (
            zones.get(collections.Counter(s[0] for s in n["spawns"]).most_common(1)[0][0], "?") if n["spawns"] else "no spawn")
        return "%s (%s-%s %s%s, %s)" % (n["name"], n["level"], n["levelMax"] or n["level"],
                                       "elite " if n["elite"] else "", TYPES.get(t["type"], "no type") if t else "?", where)

    def source(how, s, amount):
        if how in ("drop", "skin", "vendor"):
            name = creature(s) if s in db["ct"] else "creature %d" % s
            return name + (", %d in stock" % amount if how == "vendor" and amount else "")
        if how == "node":
            return db["objects"][s][0]
        if how == "fish":
            return areas.get(s, "area %d" % s)
        if how == "container":
            return info.get(s, (0, 0, 0, 0, "item %d" % s))[4]
        skill, yellow, grey = amount
        return "%s (%s, yellow at %s, grey at %s)" % (spells.get(s, "spell %s" % s), skill, yellow, grey)

    print("What left the %s house between its scans of the last %d days (%d pairs; sold or cancelled, never an"
          % (game.house(), days, len(scans) - 1))
    print("auction that could have expired), most gold first (at its own prices, capped by the lowest listed now), and where")
    print("each comes from: the Classic database (Classic's, not Forever's: Forever's own creatures and changes are")
    print("missing) and the game's own recipes.")
    for item in chosen:
        units, copper, pairs = left.get(item, (0, 0.0, 0))
        name = info.get(item, (0, 0, 0, 0, "item %d" % item))[4]
        print()
        print("%s (%d): %d left in %d of %d pairs, %s%s; lowest now %s" % (
            name, item, units, pairs, len(scans) - 1, gold(worth.get(item, 0)),
            " at %s each" % gold(copper / units) if units else "", gold(low[item]) if item in low else "none listed"))
        ways = known.get(item, [])
        if not ways:
            print("   no source in either: a Forever item, a quest's, or one this tool cannot see (disenchanting, pickpockets)")
        for how, said, per in HOW:
            these = [w for w in ways if w[0] == how]
            if not these:
                continue
            if how not in ("vendor", "craft"):
                these.sort(key=lambda w: -w[2])
            seen, parts = set(), []
            for _, s, amount in these:
                text = source(how, s, amount)
                if text in seen:
                    continue
                seen.add(text)
                if len(parts) < shown:
                    parts.append(text + (" %.2f %s" % (amount, per) if per else ""))
            more = len(seen) - len(parts)
            print("   %s: %s%s" % (said, "; ".join(parts), "; and %d more" % more if more else ""))


if __name__ == "__main__":
    argv = sys.argv[1:]
    if argv[:1] == ["calibrate"]:
        calibrate()
    elif argv[:1] == ["sources"]:
        sources(argv[1:])
    elif argv[:1] == ["mob"] and len(argv) > 1:
        one(" ".join(argv[1:]))
    else:
        rank(argv)
