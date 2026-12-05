"""Farms for a level: what killing each creature is worth, from the player's own kills and other
players' kills on Forever (EG Link), never a server emulator's database.

    python -I tools/farm.py [level] [--character NAME] [--band N] [--top N] [--zone TEXT] [--sort COLUMN]
                                         creatures within N levels (default 3) of the level
                                         (default the character's), sorted on a column (SORTS,
                                         default gph), most first
    python -I tools/farm.py mob <npc id | name>
                                         one creature: your corpses and other players' side by side
    python -I tools/farm.py sources [item id | name] [--top N] [--days N]
                                         the other way round: what gold left the house in its
                                         scans of the last days, most first, and where each item
                                         comes from (creatures, skins, nodes and chests, fishing,
                                         containers, vendors, the game's recipes); one item: all
                                         of its sources

What it reads, every time (nothing remembered but EG Link's download, combined once a commit,
cached in FOLDER, farm/ in the companion's folder):
  - the loot recorder (WowCompanion_Loot's saved variables, as of the last reload): kills,
    corpses opened or found empty with their coin and items, skins, and when each kill was (the pace)
  - EG Link's Forever data (tools/data/eglink.py, pinned; Efficient Games, CC BY 4.0): what other
    players' corpses gave (items, coin, skins), how many they opened or found empty, where each
    creature died, its levels, kind (normal, elite, rare), creature type and reaction to each
    side; the vendors' wares; what nodes, chests, fishing and containers gave. Every build of the
    live product combined as the Compendium's data addon combines them (eglink_pack.Pack)
  - the game's tables (tools/gamedata.py): each item's class, quality and vendor price, the
    creature types' and zones' names, the recipes
  - the scans of the character's faction's house, the last 3 days (tools/market.py): an item's
    auction value is the lower of its lowest price each in the newest scan and the mean price
    each of what left the house between scans (sold or cancelled), after the 5% cut. An item not
    both listed now and seen leaving is worth its vendor price only (`mob` says which each is)
  - the character: the newest export of the one named (--character, its first name), else the
    newest export of any (character.txt, character-<slot>.txt); its level, side and Skinning

A creature's worth per kill: every corpse with a known result, yours and other players', counted
together (coin and each item per corpse; skins per skin taken, counted on every kill when the
character's Skinning reaches the creature). Fewer than 20 corpses: the row says so. None anywhere:
listed apart, as the ones worth 20 kills to measure. What no player's record holds is not known:
respawn times and spawn counts are the server's, so a farm's pace is never capped by them.

Each farm's columns: gph, the expected gold an hour of every drop; steady_gph, the same without
gear and recipe drops; sd_h, the standard deviation of one hour's gold (each item's drops taken as
independent counts whose variance is their mean, Poisson); per_kill; kills_h; corpses (how many
corpses the worth rests on). Per hour: the creature's own measured pace, else the player's usual
pace (their runs of kills, one kill within 2 minutes of the last). The usual pace is an
assumption the output names: a creature that hits back or stands far apart can halve it.
"""
import collections
import glob
import os
import pickle
import re
import statistics
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "data"))
import gamedata as gd  # noqa: E402
import items as census  # noqa: E402
import market  # noqa: E402
import game  # noqa: E402
import eglink  # noqa: E402
import eglink_pack  # noqa: E402

GAME = game.need()
SAVED = os.path.join(GAME, "WTF", "Account")
FOLDER = os.path.join(gd.HOME, "farm")
CUT, PRICE_DAYS = 0.05, 3
MEASURED = 20     # corpses with a known result before a creature's worth is called measured
RUN_GAP = 120     # seconds between kills that still make one run
RUN_KILLS = 10    # kills before a run counts toward a pace
PACE_DAYS = 7     # the usual pace is the runs of these last days: the level and gear of now
FORM = 1          # what others() keeps: a change makes a new cache
CRITTER = 8       # the game's CreatureType for critters
ZONE = "3"        # the game's UiMap type of a zone (an instance's map is another)
KINDS = ("coin", "grey", "cloth", "trade goods", "gear", "recipe", "other", "skin")
GEAR_RECIPE = ("gear", "recipe")  # left out of steady_gph
SORTS = ("gph", "steady_gph", "sd_h", "per_kill", "kills_h", "corpses")
NORMAL = ("normal", 0)  # EG's classification: the creatures dataset's word, the details' number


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


# --- other players' records: EG Link ------------------------------------------------------------

def others():
    """EG Link's Forever data, every build of the live product combined (eglink_pack.Pack, the
    Compendium's own combination), cached once a pinned commit."""
    os.makedirs(FOLDER, exist_ok=True)
    cache = os.path.join(FOLDER, "eglink-%s-%d.pkl" % (eglink.COMMIT[:12], FORM))
    if os.path.exists(cache):
        return pickle.load(open(cache, "rb"))
    print("combining EG Link's builds (once a commit)...", file=sys.stderr)
    pack = eglink_pack.Pack()
    for b in eglink.builds():
        pack.add(b)
    pickle.dump(pack, open(cache, "wb"))
    return pack


def parse_key(key):
    """A loot source's key ("npc:123|quest|spell:10768|bountifulHarvest:2|group") as
    (kind, id, {flag: value or True})."""
    head, *rest = key.split("|")
    kind, _, ident = head.partition(":")
    flags = {}
    for part in rest:
        name, _, value = part.partition(":")
        flags[name] = value or True
    return kind, int(ident) if ident.isdigit() else ident, flags


def gather_line(spell, names):
    """The profession a gathering spell is ("skin", "herb", "mine", "open"), None for another."""
    name = (names.get(str(spell)) or "").lower()
    for word, line in (("skinning", "skin"), ("herbalism", "herb"), ("mining", "mine"), ("opening", "open")):
        if name.startswith(word):
            return line
    return None


def their_totals(pack, names):
    """{npc: totals} of other players' solo corpses (a group's are another kill: shared loot):
    corpses with a known result (opened or found empty), coin, {item: quantity}, and skins
    ({"n": skins taken, "i": {item: quantity}})."""
    out = {}
    for key, l in pack.loot.items():
        kind, ident, flags = parse_key(key)
        if kind != "npc" or "group" in flags:
            continue
        t = out.setdefault(ident, {"corpses": 0, "coin": 0, "items": collections.Counter(),
                                   "skin": {"n": 0, "i": collections.Counter()}})
        spell = flags.get("spell")
        if spell:
            if gather_line(spell, names) == "skin":
                t["skin"]["n"] += l["windows"]
                for item, (_, q) in l["items"].items():
                    t["skin"]["i"][item] += q
            continue
        t["corpses"] += l["windows"] + l["empty"]
        t["coin"] += l["copper"]
        for item, (_, q) in l["items"].items():
            t["items"][item] += q
    return out


def my_totals(m):
    """The same totals from a creature's entry in the loot record."""
    t = {"corpses": m.get("n", 0) + m.get("e", 0), "coin": m.get("c", 0),
         "items": collections.Counter({item: r["q"] for item, r in (m.get("i") or {}).items()}),
         "skin": {"n": 0, "i": collections.Counter()}}
    sk = (m.get("g") or {}).get("skin") or {}
    t["skin"]["n"] = sk.get("n", 0)
    for item, r in (sk.get("i") or {}).items():
        t["skin"]["i"][item] += r["q"]
    return t


def pooled(*totals):
    out = {"corpses": 0, "coin": 0, "items": collections.Counter(), "skin": {"n": 0, "i": collections.Counter()}}
    for t in totals:
        if not t:
            continue
        out["corpses"] += t["corpses"]
        out["coin"] += t["coin"]
        out["items"].update(t["items"])
        out["skin"]["n"] += t["skin"]["n"]
        out["skin"]["i"].update(t["skin"]["i"])
    return out


# --- items and prices ---------------------------------------------------------------------------

def items():
    """{item id: (class, subclass, quality, vendor copper, name)}: the game's own tables; an item
    the shipped ItemSparse lacks (the server's hotfix rows: Twig of the World Tree, 13047) takes
    its class from the Item table, its quality from the item census's probe and its name from the
    game's own cache (tools/items.py), its vendor price unknown (0)."""
    sparse = {r["ID"]: r for r in gd.table("ItemSparse")}
    cache, probe = census.read_cache()[0], census.read_probe()[0]
    out = {}
    for r in gd.table("Item"):
        s, i = sparse.get(r["ID"]), int(r["ID"])
        if s:
            out[i] = (int(r["ClassID"] or 0), int(r["SubclassID"] or 0), int(s["OverallQualityID"] or 0),
                      int(s["SellPrice"] or 0), s["Display_lang"])
        elif probe.get(i, -1) >= 0:
            out[i] = (int(r["ClassID"] or 0), int(r["SubclassID"] or 0), probe[i], 0,
                      (cache.get(i) or (0, None))[1] or "item %d" % i)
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
    def __init__(self, house=None):
        self.items = items()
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


def vendors(pack=None):
    """[(npc, item, limited stock or 0, copper each at a neutral standing, stack)] of other players'
    shop reads (EG Link), the wares bought for gold alone (one costing items or a currency is
    left out): what crafts.py prices a reagent bought from a vendor at."""
    pack = pack or others()
    out = []
    for npc, v in pack.vendor.items():
        for row in v["rows"].split(";"):
            if not row.startswith("i"):
                continue
            f = row[1:].split(",")
            costs = [c for c in (f[4].split("/") if len(f) > 4 else []) if c]
            if not costs or (len(f) > 5 and f[5]):
                continue
            stack = int(f[1] or 1)
            out.append((npc, int(f[0]), int(f[3] or 0) if f[2] else 0, int(costs[0]) / max(1, stack), stack))
    return out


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
    """The Skinning a creature of this level needs (the game's rule)."""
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

def worth(t, v, skins):
    """(copper a kill, {kind: copper}, drops [(copper a kill, item, count a kill, kind)]) from
    totals: per corpse with a known result; skins per skin taken, counted on every kill."""
    by, top = collections.defaultdict(float), []
    if t["corpses"]:
        by["coin"] = t["coin"] / t["corpses"]
        for item, q in t["items"].items():
            k = kind(v.items.get(item))
            if k:
                each = q * v.each(item)[0] / t["corpses"]
                by[k] += each
                top.append((each, item, q / t["corpses"], k))
    if skins and t["skin"]["n"]:
        for item, q in t["skin"]["i"].items():
            each = q * v.each(item)[0] / t["skin"]["n"]
            by["skin"] += each
            top.append((each, item, q / t["skin"]["n"], "skin"))
    return sum(by.values()), dict(by), sorted(top, reverse=True)


def zones():
    """{uiMap: (name, type)} from the game's tables."""
    return {int(r["ID"]): (r["Name_lang"], r["Type"]) for r in gd.table("UiMap")}


def creature_types():
    return {int(r["ID"]): r["Name_lang"] for r in gd.table("CreatureType")}


def normal(r):
    cls = r.get("class", r.get("cls"))
    return cls in NORMAL or cls is None


def attackable(r, side):
    """By the reaction other players of the character's side read (the game's UnitReaction: 4
    neutral and below can be attacked); unknown when none of that side read it."""
    got = (r.get("react") or {}).get((side or "?")[:1])
    return got is None or int(got) <= 4


def where(points, maps):
    """(zone name, (x, y) the densest tenth of the map's points' middle, in percent) of the zone
    most points are on; None when it is no zone (an instance's map, or none known)."""
    if not points:
        return None
    zone = collections.Counter(m for m, _, _ in points).most_common(1)[0][0]
    name, kind_ = maps.get(zone, ("map %d" % zone, ""))
    if kind_ != ZONE:
        return None
    pts = [(x / 10, y / 10) for m, x, y in points if m == zone]
    cell = collections.Counter((int(x // 10), int(y // 10)) for x, y in pts).most_common(1)[0][0]
    dense = [(x, y) for x, y in pts if (int(x // 10), int(y // 10)) == cell]
    return name, (sum(x for x, _ in dense) / len(dense), sum(y for _, y in dense) / len(dense))


def candidates(level, band, zone_text, pack, maps, side):
    """Creatures other players killed in the open world (a zone's map), of normal kind, not
    critters, that the character's side can attack, within the levels."""
    for nid, r in pack.npc.items():
        lv = sorted(r["levels"])
        if not lv or lv[-1] < level - band or lv[0] > level + band:
            continue
        if not normal(r) or r.get("ctype") == CRITTER or not attackable(r, side):
            continue
        at = where(r["died"], maps)
        if not at:
            continue
        if zone_text and zone_text.lower() not in at[0].lower():
            continue
        yield nid, r, lv, at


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
    v = Values(side)
    pack, maps, types = others(), zones(), creature_types()
    theirs = their_totals(pack, gd.names("spell"))
    pace, usual, runs = paces(record.get("log") or {})
    mobs = record.get("mobs") or {}
    rows, unknown = [], []
    for nid, r, lv, (zone, centre) in candidates(level, band, zone_text, pack, maps, side):
        mine = my_totals(mobs[nid]) if nid in mobs else None
        t = pooled(mine, theirs.get(nid))
        if not t["corpses"]:
            unknown.append((r, lv, zone, centre))
            continue
        skins = skinning >= skin_needed(lv[-1])
        each, by, drops = worth(t, v, skins)
        yours = mine["corpses"] if mine else 0
        basis = "%d corpses (%d yours, %d other players')%s" % (
            t["corpses"], yours, t["corpses"] - yours, "" if t["corpses"] >= MEASURED else ", few")
        own = pace.get(nid)
        if own and own[0] >= RUN_KILLS:
            per_hour, pace_basis = own[0] / own[1], "your pace here"
        else:
            per_hour, pace_basis = usual or 0, "your usual pace"
        steady = each - sum(by.get(k, 0) for k in GEAR_RECIPE)
        # each drop's value squared times its expected count: an hour's variance (Poisson), over the kills
        spread = sum(c * c / q for c, _, q, _ in drops if q > 0)
        rows.append({"gph": each * per_hour, "steady_gph": steady * per_hour, "sd_h": (spread * per_hour) ** 0.5,
                     "per_kill": each, "kills_h": per_hour, "corpses": t["corpses"], "pace": pace_basis,
                     "basis": basis, "name": r.get("name") or "creature %d" % nid, "levels": lv, "zone": zone,
                     "centre": centre, "drops": drops, "rare": [d for d in drops if d[3] in GEAR_RECIPE and d[2] > 0],
                     "type": types.get(r.get("ctype"), "type unknown")})
    rows.sort(key=lambda r: -r[order])
    age = (time.time() - v.scanned) / 3600
    print("Farms for level %d (creatures %d-%d), %s. The character: %s (level %d %s, %s, Skinning %d), its export of %s"
          % (level, level - band, level + band, side, name, own_level, cls, file, skinning,
             time.strftime("%Y-%m-%d %H:%M", time.localtime(at))))
    others_ = [f for k, f in sorted(found.items()) if f[1] != name]
    if others_:
        print("Other characters exported: " + "; ".join("%s (level %d %s, Skinning %d, %s)" % (
            f[1], f[2], f[3], f[5], time.strftime("%Y-%m-%d %H:%M", time.localtime(f[0]))) for f in others_)
              + ". --character NAME takes one.")
    print("Columns: gph (expected gold an hour, every drop), steady_gph (without gear and recipe drops), sd_h (one hour's")
    print("standard deviation), per_kill, kills_h, corpses (what the worth rests on). Sorted on %s (--sort: %s)."
          % (order, ", ".join(SORTS)))
    print("Prices: the %s house, newest scan %.0f h old; your loot record as of %s; other players' corpses from EG Link"
          % (side, age, time.strftime("%Y-%m-%d %H:%M", time.localtime(saved))))
    print("(Efficient Games, CC BY 4.0). Respawn times and spawn counts are the server's: no pace here is capped by them.")
    print("Your usual pace: %s (%d runs of kills in the last %d days)." % (
        "%.0f kills an hour" % usual if usual else "unknown", runs, PACE_DAYS))
    print()
    for r in rows[:top]:
        lv, centre = r["levels"], r["centre"]
        print("%s (%d-%d %s), %s around %.0f,%.0f" % (r["name"], lv[0], lv[-1], r["type"], r["zone"], centre[0], centre[1]))
        print("   gph %s, steady_gph %s, sd_h %s, per_kill %s, kills_h %.0f (%s; %s)" % (
            gold(r["gph"]), gold(r["steady_gph"]), gold(r["sd_h"]), gold(r["per_kill"]), r["kills_h"], r["basis"], r["pace"]))
        if r["rare"]:
            print("   gear and recipes: " + "; ".join("%s 1 in %.0f kills (%.1f h) at %s" % (
                v.name(i), 1 / q, 1 / q / r["kills_h"] if r["kills_h"] else float("inf"), gold(c / q))
                for c, i, q, _ in r["rare"][:3]))
        print("   top drops: " + "; ".join("%s %.2g a kill %s" % (v.name(i), q, gold(c)) for c, i, q, _ in r["drops"][:4]))
    if unknown:
        print()
        print("Killed but no corpse recorded opened or found empty, by you or other players: 20 kills of one measures it")
        for r, lv, zone, centre in sorted(unknown, key=lambda u: u[0].get("name") or "")[:20]:
            print("  %s (%d-%d), %s around %.0f,%.0f" % (r.get("name") or "?", lv[0], lv[-1], zone, centre[0], centre[1]))


def one(what):
    record, _ = loot_record()
    v = Values()
    pack = others()
    if what.isdigit():
        nid = int(what)
    else:
        hits = [i for i, r in pack.npc.items() if (r.get("name") or "").lower() == what.lower()]
        hits += [i for i, m in (record.get("mobs") or {}).items() if (m.get("name") or "").lower() == what.lower()]
        if not hits:
            sys.exit("no creature named %r" % what)
        nid = hits[0]
    r = pack.npc.get(nid, {})
    m = (record.get("mobs") or {}).get(nid)
    print("%s (%d), %s" % (r.get("name") or (m or {}).get("name") or "creature %d" % nid, nid,
                           creature_types().get(r.get("ctype"), "type unknown")))
    mine = my_totals(m) if m else None
    theirs = their_totals(pack, gd.names("spell")).get(nid)
    for label, t in (("yours", mine), ("other players' (EG Link)", theirs), ("together", pooled(mine, theirs))):
        if not t or not t["corpses"]:
            print("%s: no corpse recorded" % label)
            continue
        each, _, drops = worth(t, v, skins=True)
        print("%s: %d corpses, %s a kill" % (label, t["corpses"], gold(each)))
        for c, i, q, _ in drops[:10]:
            print("  %s %.2g a kill %s (%s)" % (v.name(i), q, gold(c), v.each(i)[1]))


HOW = (("drop", "dropped by", "a kill"), ("skin", "skinned from", "a skin"), ("node", "gathered from", "an opening"),
       ("fish", "fished in", "a catch"), ("container", "inside", "an opening"), ("vendor", "sold by", ""),
       ("craft", "made by", ""))


def whence(pack, names):
    """{item: [(how, source, amount)]}: every way other players' records (EG Link) and the game's
    recipes say an item comes, the amount the count of one kill, skin, opening or catch (a
    vendor's: its limited stock, 0 for none; a craft's: (skill line, rank))."""
    out = collections.defaultdict(list)
    for key, l in pack.loot.items():
        kind_, ident, flags = parse_key(key)
        if "group" in flags:
            continue
        line = gather_line(flags["spell"], names) if flags.get("spell") else None
        if kind_ == "npc":
            how, n = ("skin", l["windows"]) if line == "skin" else ("drop", l["windows"] + l["empty"])
        elif kind_ == "object":
            how, n = "node", l["windows"]
        elif kind_ == "fishing":
            how, n = "fish", l["windows"]
        elif kind_ == "item":
            how, n = "container", l["windows"]
        else:
            continue
        if n:
            for item, (_, q) in l["items"].items():
                out[item].append((how, ident, q / n))
    for npc, item, stock, _, _ in vendors(pack):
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
    info = items()
    pack, maps, types = others(), zones(), creature_types()
    scans, left = left_house(days)
    low = lowest(scans[-1])
    # what left at its own prices, each capped by the lowest listed now (prices(): one joke
    # listing gone, a Moist Cornbread at 1,000,000 g, would otherwise top it)
    value = {i: min(c, n * low[i]) if i in low else c for i, (n, c, _) in left.items()}
    known = whence(pack, gd.names("spell"))
    spells = gd.names("spell")
    if wanted:
        what = " ".join(wanted)
        chosen = [int(what)] if what.isdigit() else [i for i, v in info.items() if v[4].lower() == what.lower()]
        if not chosen:
            sys.exit("no item named %r" % what)
        shown = 10
    else:
        chosen = sorted((i for i in left if kind(info.get(i)) not in (None, "grey")), key=lambda i: -value[i])[:top]
        shown = 3

    def creature(nid):
        r = pack.npc.get(nid)
        if not r:
            return "creature %d" % nid
        lv = sorted(r["levels"])
        at = where(r["died"] or r["pts"], maps) if (r["died"] or r["pts"]) else None
        cls = r.get("class", r.get("cls"))
        about = ["%d-%d" % (lv[0], lv[-1]) if lv else "", "" if cls in NORMAL or cls is None else str(cls),
                 types.get(r.get("ctype"), "type unknown")]
        return "%s (%s, %s)" % (r.get("name") or "creature %d" % nid, " ".join(a for a in about if a),
                                at[0] if at else "no zone known")

    def source(how, s, amount):
        if how in ("drop", "skin", "vendor"):
            return creature(s) + (", %d in stock" % amount if how == "vendor" and amount else "")
        if how == "node":
            return (pack.obj.get(s) or {}).get("name") or "object %d" % s
        if how == "fish":
            return maps.get(s, ("map %s" % s,))[0]
        if how == "container":
            return info.get(s, (0, 0, 0, 0, "item %d" % s))[4]
        skill, yellow, grey = amount
        return "%s (%s, yellow at %s, grey at %s)" % (spells.get(s, "spell %s" % s), skill, yellow, grey)

    print("What left the %s house between its scans of the last %d days (%d pairs; sold or cancelled, never an"
          % (game.house(), days, len(scans) - 1))
    print("auction that could have expired), most gold first (at its own prices, capped by the lowest listed now), and where")
    print("each comes from: other players' records on Forever (EG Link, Efficient Games, CC BY 4.0: what they looted,")
    print("skinned, gathered, fished and opened, and the shops they read) and the game's own recipes.")
    for item in chosen:
        units, copper, pairs = left.get(item, (0, 0.0, 0))
        name = info.get(item, (0, 0, 0, 0, "item %d" % item))[4]
        print()
        print("%s (%d): %d left in %d of %d pairs, %s%s; lowest now %s" % (
            name, item, units, pairs, len(scans) - 1, gold(value.get(item, 0)),
            " at %s each" % gold(copper / units) if units else "", gold(low[item]) if item in low else "none listed"))
        ways = known.get(item, [])
        if not ways:
            print("   no source in either: no player's record holds one (disenchanting, pickpockets, a quest's)")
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
    if argv[:1] == ["sources"]:
        sources(argv[1:])
    elif argv[:1] == ["mob"] and len(argv) > 1:
        one(" ".join(argv[1:]))
    else:
        rank(argv)
