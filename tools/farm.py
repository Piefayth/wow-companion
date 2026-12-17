"""Rank solo kills including one recorded gather per learned profession at auction prices of the
character's own house (its export's faction); `sources` reads the player's house (game.house()).

farm.py [LEVEL] [--zone TEXT] [--character NAME] [--band N] [--top N] [--sort per_kill|corpses]
farm.py mob NAME_OR_ID [--character NAME]
farm.py sources
Each gather has its own denominator. Use the last day's volume-weighted fills, else
the price at one stack of depth in the latest scan. Keep the higher of net and vendor.
"""
import collections
import glob
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "data"))
import recipes  # noqa: E402
import scan_math  # noqa: E402
import scans  # noqa: E402
import game  # noqa: E402
import eglink_pack  # noqa: E402

PRICE_DAYS = 3
CRITTER = 8       # the game's CreatureType for critters
ZONE = "3"        # the game's UiMap type of a zone (an instance's map is another)
SORTS = ("per_kill", "corpses")
GATHERS = {"skin": "Skinning", "herb": "Herbalism", "mine": "Mining"}
GATHER_SKILL_IDS = {393: "skin", 182: "herb", 186: "mine"}  # Forever SkillLine.ID: Skinning, Herbalism, Mining
NORMAL = ("normal", 0)  # EG's classification: the creatures dataset's word, the details' number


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
    # asked for here, not at import: a tool that imports this one for its vendors needs no game (the
    # release's checks run with none, and failed on the import)
    SAVED = os.path.join(game.need(), "WTF", "Account")
    paths = [os.path.join(SAVED, a, "SavedVariables", "WowCompanion_Loot.lua") for a in os.listdir(SAVED)]
    paths = [p for p in paths if os.path.exists(p)]
    if not paths:
        sys.exit("no loot record (WowCompanion_Loot's saved variables) under " + SAVED)
    path = max(paths, key=os.path.getmtime)
    return lua_tables(open(path, encoding="utf-8").read()).get("WowCompanionLootDB", {}), os.path.getmtime(path)


# --- other players' records: EG Link ------------------------------------------------------------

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


def npc_method(flags, names):
    # EG Link gives a spell ID, not its target. Only Skinning is corpse-specific:
    # a Mining tag even occurs on ordinary coin loot. Harvest checks the cast target.
    if "spell" not in flags:
        return "drop"
    if names.get(str(flags["spell"])) == "Skinning":
        return "skin"


def sample():
    return {"n": 0, "coin": 0, "items": collections.Counter()}


def samples():
    return collections.defaultdict(sample)


def ordinary_items(record):
    for item, (_, quantity, _, quest) in record["items"].items():
        if not quest:
            yield item, quantity


def their_totals(pack, names):
    """Solo trials by creature and method. Quest and group rows are separate populations."""
    out = collections.defaultdict(samples)
    for key, l in pack.loot.items():
        kind, ident, flags = parse_key(key)
        if kind != "npc" or "group" in flags or "quest" in flags:
            continue
        method = npc_method(flags, names)
        if not method:
            continue
        t = out[ident][method]
        t["n"] += l["windows"] + (l["empty"] if method == "drop" else 0)
        t["coin"] += l["copper"]
        for item, q in ordinary_items(l):
            t["items"][item] += q
    return out


def my_totals(m):
    """The same totals from a creature's entry in the loot record."""
    out = samples()
    for method, t in [("drop", m), *(m.get("g") or {}).items()]:
        if method == "drop" or method in GATHERS:
            out[method] = {"n": t.get("n", 0) + (t.get("e", 0) if method == "drop" else 0),
                           "coin": t.get("c", 0),
                           "items": collections.Counter({i: r["q"] for i, r in (t.get("i") or {}).items()})}
    return out


def pooled(*totals):
    out = samples()
    for source in totals:
        for method, t in (source or {}).items():
            out[method]["n"] += t["n"]
            out[method]["coin"] += t["coin"]
            out[method]["items"].update(t["items"])
    return out


# --- items and prices ---------------------------------------------------------------------------

def kind(it):
    """An item's kind of income (an items.Item, None for one no source names)."""
    if not it:
        return "other"
    cls, sub, quality = it.cls, it.sub, it.quality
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


def house_scans(days, house):
    since = scans.now() - (days + 1) * 86400
    found = sorted((s for s in scans.research_scans(since).values() if s["house"] == house and s["taken"] >= since + 86400),
                   key=lambda s: s["taken"])
    if not found:
        sys.exit("no %s auction house scan in the last %d days: scan there first" % (house, days))
    return found


def left_house(days, house):
    """Units, copper and scan pairs with departures, cause unknown."""
    found = house_scans(days, house)
    left = collections.defaultdict(lambda: [0, 0.0, 0])
    for a, b in zip(found, found[1:]):
        for item, (units, copper) in scan_math.gone(a, b).items():
            left[item][0] += units
            left[item][1] += copper
            left[item][2] += 1
    return found, left


class Values:
    def __init__(self, house):
        self.scan = house_scans(PRICE_DAYS, house)[-1]
        self.demand, _ = scans.api_demand(house)
        self.cut = scan_math.CUT.get(house, 0.05)

    def each(self, item):
        it = game.item(item)
        vendor = it.sell if it else None
        price, basis = scan_math.valuation(self.scan["items"].get(item, ()), it and it.stack, self.demand.get(item))
        net = price * (1 - self.cut) if basis in ("stack", "filled") else None
        if net and net > (vendor or 0):
            return net, basis
        return (vendor, "vendor") if vendor else (None, "price unknown")

    def item(self, item):
        return game.item(item)

    def name(self, item):
        return game.item_name(item) or "item %d" % item


def vendors(pack=None):
    """Coin-only sources in other players' shop reads (EG Link)."""
    pack = pack or eglink_pack.combined()
    out = []
    for npc, v in pack.vendor.items():
        for row in v["rows"].split(";"):
            if not row.startswith("i"):
                continue
            f = row[1:].split(",")
            costs = [c for c in (f[4].split("/") if len(f) > 4 else []) if c]
            if not costs or (len(f) > 5 and f[5]):
                continue
            out.append((npc, int(f[0]), int(f[3] or 0) if f[2] else 0))
    return out


# --- the player ---------------------------------------------------------------------------------

def exports():
    """{first name: (export time, name, level, class, side or None, gathering ranks, file)}: the newest export
    of each character in the companion's character files (character.txt, the last export, and
    each conversation's copy, character-<slot>.txt). An export's time is its header's, else the
    file's."""
    out = {}
    for path in glob.glob(os.path.join(game.HOME, "character*.txt")):
        text = open(path, encoding="utf-8").read(200000)
        name = re.search(r"^name: (.+)$", text, re.M)
        level = re.search(r"^level: (\d+)", text, re.M)
        if not (name and level):
            continue
        at = re.search(r"WowCompanion context, (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)", text)
        at = time.mktime(time.strptime(at.group(1), "%Y-%m-%d %H:%M:%S")) if at else os.path.getmtime(path)
        side = re.search(r"^faction: (\w+)", text, re.M)
        cls = re.search(r"^class: (.+)$", text, re.M)
        skills = {}
        in_skills = False
        for line in text.splitlines():
            stripped = line.strip()
            if stripped.startswith("== ") and stripped.endswith(" =="):
                in_skills = stripped == "== skills =="
                continue
            if not in_skills or stripped.startswith("--"):
                continue
            hit = re.search(r"\((\d+)\)\s+(\d+)/", stripped)
            if hit:
                method = GATHER_SKILL_IDS.get(int(hit.group(1)))
                if method:
                    skills[method] = int(hit.group(2))
        got = (at, name.group(1).strip(), int(level.group(1)), cls.group(1).strip() if cls else "?",
               side and side.group(1), skills, os.path.basename(path))
        key = got[1].split()[0].lower()
        if key not in out or at > out[key][0]:
            out[key] = got
    return out


def character(name=None):
    """The newest export of the character named (a first name, or first and last), else of any."""
    found = exports()
    if not found:
        sys.exit("no character exported yet: a reload in the game writes one")
    got = max(found.values()) if name is None else found.get(name.split()[0].lower())
    if not got:
        sys.exit("no export of %s; exported: %s" % (name, ", ".join(sorted(v[1] for v in found.values()))))
    if not got[4]:
        sys.exit("%s's export (%s) names no faction, so no house is theirs: a reload in the game writes a new one"
                 % (got[1], got[6]))
    return got, found


def professions(skills):
    return ", ".join(f"{GATHERS[k]} {rank}" for k, rank in skills.items()) or "no gathering profession recorded"


def worth(t, v, skills):
    """Sum means, not counts. A gather-only record cannot price a kill."""
    by, drops, missing = {}, [], collections.Counter()
    if not t.get("drop", {}).get("n"):
        return None, by, drops, missing
    for method in ("drop", *skills):
        s = t.get(method)
        if not s or not s["n"]:
            continue
        n = s["n"]
        value = s["coin"] / n if s["coin"] else None
        partial = False
        for item, q in s["items"].items():
            if not kind(v.item(item)):
                continue
            price, _ = v.each(item)
            if price is None:
                missing[item] += q
                partial = True
                continue
            contribution = q * price / n
            value = (value or 0) + contribution
            drops.append((contribution, item, q / n, method))
        by[method] = value if partial else value or 0
    known = [x for x in by.values() if x is not None]
    return sum(known) if known else None, by, sorted(drops, reverse=True), missing


def breakdown(t, by):
    return "; ".join("%s %s (%d)" % (GATHERS.get(k, "Loot"), game.money(value) if value is not None else "unpriced", t[k]["n"])
                     for k, value in by.items()) if len(by) > 1 else ""


def estimate(value, missing, v):
    parts = [game.money(value)] if value is not None else []
    if missing:
        parts.append("%d unpriced in sample (%s)" % (sum(missing.values()), ", ".join(v.name(i) for i in sorted(missing))))
    return " + ".join(parts) or "unknown"


def zones():
    """{uiMap: (name, type)} from the game's tables."""
    return {int(r["ID"]): (r["Name_lang"], r["Type"]) for r in game.db2_table("UiMap")}


def creature_types():
    return {int(r["ID"]): r["Name_lang"] for r in game.db2_table("CreatureType")}


def normal(r):
    cls = r.get("class", r.get("cls"))
    return cls in NORMAL or cls is None


def attackable(r, side):
    """By the reaction other players of the character's side read (the game's UnitReaction: 4
    neutral and below can be attacked); unknown when none of that side read it."""
    got = (r.get("react") or {}).get(side[:1])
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


def bleed(r, types):
    if types.get(r.get("ctype")) == "Elemental":
        return "elemental excluded"
    if r.get("bleedImmune") is True:
        return "bleed immune"
    return "bleed immunity unknown" if r.get("bleedImmune") is not False else "bleeds"


def candidates(level, band, zone_text, pack, maps, side, types):
    """Creatures other players killed in the open world (a zone's map), of normal kind, not
    critters, that the character's side can attack, within the levels."""
    for nid, r in pack.npc.items():
        lv = sorted(r["levels"])
        if not lv or lv[-1] < level - band or lv[0] > level + band:
            continue
        if bleed(r, types) in ("elemental excluded", "bleed immune"):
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
    band, top, zone_text, who, order = 3, 25, None, None, "per_kill"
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
    (at, name, own_level, cls, side, skills, file), found = character(who)
    level = int(rest[0]) if rest else own_level
    record, saved = loot_record()
    v = Values(side)
    pack, maps, types = eglink_pack.combined(), zones(), creature_types()
    theirs = their_totals(pack, game.spell_names())
    mobs = record.get("mobs") or {}
    rows, unknown = [], []
    for nid, r, lv, (zone, centre) in candidates(level, band, zone_text, pack, maps, side, types):
        mine = my_totals(mobs[nid]) if nid in mobs else None
        t = pooled(mine, theirs.get(nid))
        if not t["drop"]["n"]:
            unknown.append((r, lv, zone, centre))
            continue
        each, by, drops, unpriced = worth(t, v, skills)
        yours = mine["drop"]["n"] if mine else 0
        rows.append(dict(per_kill=each, corpses=t["drop"]["n"], yours=yours, name=r.get("name") or f"creature {nid}",
                         levels=lv, zone=zone, centre=centre, drops=drops, type=types.get(r.get("ctype"), "type unknown") + ", " + bleed(r, types),
                         breakdown=breakdown(t, by),
                         unpriced=unpriced))
    rows.sort(key=lambda r: (order == "per_kill" and bool(r["unpriced"]), r[order] is None, -(r[order] or 0), r["name"]))
    age = (scans.now() - v.scan["taken"]) / 3600
    print("Farms for level %d (creatures %d-%d), %s. The character: %s (level %d %s, %s, %s), its export of %s"
          % (level, level - band, level + band, side, name, own_level, cls, file, professions(skills),
             time.strftime("%Y-%m-%d %H:%M", time.localtime(at))))
    others_ = [f for k, f in sorted(found.items()) if f[1] != name]
    if others_:
        print("Other characters exported: " + "; ".join("%s (level %d %s, %s, %s)" % (
            f[1], f[2], f[3], professions(f[5]), time.strftime("%Y-%m-%d %H:%M", time.localtime(f[0]))) for f in others_)
              + ". --character NAME takes one.")
    print("Estimated per resolved solo kill, sorted by %s. %s scan %.1f h old. Loot saved %s." %
          (order, side, age, time.strftime("%Y-%m-%d %H:%M", time.localtime(saved))))
    print("Others' records from EG Link (Efficient Games, CC BY 4.0). Auction estimates assume sale after cut.")
    print(GATHER_NOTE)
    for r in rows[:top]:
        lv, centre = r["levels"], r["centre"]
        print("%s (%d-%d %s), %s around %.0f,%.0f" % (r["name"], lv[0], lv[-1], r["type"], r["zone"], centre[0], centre[1]))
        print("   per_kill %s (%d corpses, %d yours)" % (estimate(r["per_kill"], r["unpriced"], v), r["corpses"], r["yours"]))
        if r["breakdown"]:
            print("   included: " + r["breakdown"])
        print("   top drops: " + "; ".join("%s %.2g a kill %s" % (v.name(i), q, game.money(c)) for c, i, q, _ in r["drops"][:4]))
    if unknown:
        print()
        print("Killed but no corpse recorded opened or found empty, by you or other players")
        for r, lv, zone, centre in sorted(unknown, key=lambda u: u[0].get("name") or "")[:20]:
            print("  %s (%d-%d), %s around %.0f,%.0f" % (r.get("name") or "?", lv[0], lv[-1], zone, centre[0], centre[1]))


GATHER_NOTE = ("Includes one gather per learned profession with a sample, assuming sufficient skill. "
               "Herbalism and Mining use only target-matched Harvest records.")


def one(args):
    who = None
    if "--character" in args:
        i = args.index("--character")
        who = args[i + 1]
        args = args[:i] + args[i + 2:]
    what = " ".join(args)
    (_, name, _, _, side, skills, _), _ = character(who)
    record, _ = loot_record()
    v = Values(side)
    pack = eglink_pack.combined()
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
    print(f"{name}: {professions(skills)}. {bleed(r, creature_types())}. {GATHER_NOTE}")
    mine = my_totals(m) if m else None
    theirs = their_totals(pack, game.spell_names()).get(nid)
    for label, t in (("yours", mine), ("other players' (EG Link)", theirs), ("together", pooled(mine, theirs))):
        if not t or not t["drop"]["n"]:
            print("%s: no corpse recorded" % label)
            continue
        each, by, drops, unpriced = worth(t, v, skills)
        print("%s: %d corpses, %s estimate %s per kill" % (label, t["drop"]["n"], side, estimate(each, unpriced, v)))
        if len(by) > 1:
            print("  included: " + breakdown(t, by))
        for c, i, q, _ in drops[:10]:
            print("  %s %.2g a kill %s (%s)" % (v.name(i), q, game.money(c), v.each(i)[1]))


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
        if "group" in flags or "quest" in flags:
            continue
        if kind_ == "npc":
            how = npc_method(flags, names)
            if not how:
                continue
            n = l["windows"] + (l["empty"] if how == "drop" else 0)
        elif kind_ == "object":
            how, n = "node", l["windows"]
        elif kind_ == "fishing":
            how, n = "fish", l["windows"]
        elif kind_ == "item":
            how, n = "container", l["windows"]
        else:
            continue
        if n:
            for item, q in ordinary_items(l):
                out[item].append((how, ident, q / n))
    for npc, item, stock in vendors(pack):
        out[item].append(("vendor", npc, stock))
    for c in recipes.crafts().values():
        if c["yellow"] is not None:  # a profession's recipe (recipes.crafts: an item's use has no ranks)
            for item, _ in c["makes"]:
                out[int(item)].append(("craft", c["spell"], (c["skill"], c["yellow"], c["grey"])))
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
    pack, maps, types = eglink_pack.combined(), zones(), creature_types()
    house = game.house()
    scans, left = left_house(days, house)
    known = whence(pack, game.spell_names())
    spells = game.spell_names()
    if wanted:
        what = " ".join(wanted)
        chosen = [int(what)] if what.isdigit() else game.items_named(what)
        if not chosen:
            sys.exit("no item named %r" % what)
        shown = 10
    else:
        chosen = sorted((i for i in left if kind(game.item(i)) not in (None, "grey")), key=lambda i: -left[i][1])[:top]
        shown = 3

    def creature(nid):
        r = pack.npc.get(nid)
        if not r:
            return "creature %d" % nid
        lv = sorted(r["levels"])
        at = where(r["died"] or r["pts"], maps) if (r["died"] or r["pts"]) else None
        cls = r.get("class", r.get("cls"))
        about = ["%d-%d" % (lv[0], lv[-1]) if lv else "", "" if cls in NORMAL or cls is None else str(cls),
                 types.get(r.get("ctype"), "type unknown"), bleed(r, types)]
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
            return game.item_name(s) or "item %d" % s
        skill, yellow, grey = amount
        return "%s (%s, yellow at %s, grey at %s)" % (spells.get(s, "spell %s" % s), skill, yellow, grey)

    print("What left the %s house between its scans of the last %d days (%d pairs; cause unknown, never an"
          % (house, days, len(scans) - 1))
    print("auction that could have expired), highest listed value first, and where")
    print("each comes from: other players' records on Forever (EG Link, Efficient Games, CC BY 4.0: what they looted,")
    print("skinned, gathered, fished and opened, and the shops they read) and the game's own recipes.")
    for item in chosen:
        units, copper, pairs = left.get(item, (0, 0.0, 0))
        low = min((b / n for n, b, _ in scans[-1]["items"].get(item, ()) if n > 0 and b > 0), default=None)
        name = game.item_name(item) or "item %d" % item
        print()
        if len(scans) < 2:
            print(f"{name} ({item}): departures unknown, no scan pairs")
        else:
            print("%s (%d): %d left in %d of %d pairs, %s%s; last scan low %s" % (
            name, item, units, pairs, len(scans) - 1, game.money(copper),
            " at %s each" % game.money(copper / units) if units else "", game.money(low) if low else "none listed"))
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
        one(argv[1:])
    else:
        rank(argv)
