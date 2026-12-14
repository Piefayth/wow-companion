"""EG Link's Forever data reduced into the Compendium's data addon, addon/Compendium_EGLink.

    python -I tools/guard.py tools/data/eglink_pack.py          fetch (cached), reduce, write the addon's data files
    python -I tools/guard.py tools/data/eglink_pack.py stats    what the reduction holds, written nowhere
    python -I tools/guard.py tools/data/eglink_pack.py combined every build combined, cached once a commit (combined())

Every build of the live product is read, oldest first (eglink.py, pinned commit), and combined as
EG Link itself combines contributions (its DATASETS.md): facts take the newest build's value, counts
add up across builds, sets and positions are unions. A record keeps the newest build it came from
(an index into the addon's builds list) and how many players' files it came from in that build
(`sources`; across builds the same player may count again, so it is a floor of "at least").

Quest instructions and descriptions are separate from the index: no player dialogue or gossip,
and no recipient inferred from prose. The index holds ids, names, levels,
places (where the contributing player stood: at an NPC when its window opened, at a corpse when it
was looted), services, quests given and taken, wares and prices, lessons, loot counts, flight nodes.
Every name and title is English, from the per-language datasets' enUS files alone (creature_details,
object_details, quests): the other datasets' names are in whatever language each player's client used
(DATASETS.md), and a Korean one stood over the English (33 creatures, Find by name missed them). A
thing those files do not name has no name here: the game's client names it (Creatures.lua).

The addon's files are Lua: each record one string of tab-separated fields (lists ';', parts ','),
so a file holds two constants a record and stays far under Lua 5.1's limit of one chunk, and the
game parses a record only when the Compendium first asks for it (Claims.lua in Harvest_Checklist).
The addon is in the WowCompanion group and loads at login.
Licence: CC BY 4.0, credited in the addon's LICENSE-DATA.txt and its Credits page.
"""
from graphlib import TopologicalSorter
from urllib.parse import quote
import json
import re
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import eglink  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from compendium_index import indexed
from pack_publish import claims_chunks, publish_pack  # noqa: E402
import gamedata  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "addon", "Compendium_EGLink")
PER_FILE = 12000  # records a data file: two constants each, far under Lua 5.1's 262,143

# EG Link's interaction names as Harvest names the same windows (Units.lua: Enum.PlayerInteractionType,
# its first letter small; Harvest's own dialog names for the four it records itself)
WINDOWS = {"Merchant": "merchant", "Trainer": "trainer", "QuestGiver": "quest", "Gossip": "gossip",
           "TaxiNode": "taxiNode", "Binder": "binder", "Banker": "banker", "Auctioneer": "auctioneer",
           "StableMaster": "stableMaster", "MailInfo": "mailInfo", "GuildBanker": "guildBanker",
           "SpiritHealer": "spiritHealer", "BattleMaster": "battleMaster", "Registrar": "registrar",
           "PetitionVendor": "petitionVendor", "TabardVendor": "tabardVendor", "Barber": "barber",
           "Transmogrifier": "transmogrifier", "ItemText": "text"}


def bkey(b):
    return tuple(int(p) for p in b.split("."))


def clean(s):
    """A name or title as a field: no separators, no WoW escape bar."""
    return (s or "").replace("\t", " ").replace(";", ",").replace("|", "/").replace("\n", " ")


def quest_text(s):
    """The enUS cache has templates, not the character's rendered log. Never invent a value."""
    s = (s or "").replace("\t", " ").replace("\r", "").replace("|5", "").replace("|", "||")
    s = re.sub(r"\$[gG]([^:;]*):([^;]*);", lambda m: f"[{m[1].strip()}/{m[2].strip()}]", s)
    s = re.sub(r"\$\d+oa", "[amount]", s)
    tokens = {"n": "[name]", "r": "[race]", "c": "[class]", "b": "\n"}
    return re.sub(r"\$([nrcb])", lambda m: tokens[m[1].lower()], s, flags=re.I).strip()


def pts_add(into, positions):
    for p in positions or []:
        m, x, y = p.get("uiMap"), p.get("mapX"), p.get("mapY")
        if m and x is not None and y is not None:
            into.add((int(m), int(round(x * 1000)), int(round(y * 1000))))


def pts_str(s):
    return ";".join("%d,%d,%d" % t for t in sorted(s))


# the languages of the clients whose players' records EG Link holds (a lesson's skill is named in its
# recorder's): a name in another stops the pack (skill_line)
LOCALES = ["enUS", "koKR"]


def skill_lines():
    """{name: {line, ...}}: every skill line without a parent (a profession's tiers are its children),
    by its name in each of LOCALES, the client's own SkillLine table in that language"""
    out = {}
    for locale in LOCALES:
        for r in gamedata.table("SkillLine", None if locale == "enUS" else locale):
            if (r.get("ParentSkillLineID") or "0") == "0" and r.get("DisplayName_lang"):
                out.setdefault(r["DisplayName_lang"], set()).add(int(r["ID"]))
    return out


def skill_line(lines, name):
    """The skill line a lesson needs, named as EG Link recorded the requirement: the one line of exactly
    that name; the pack stops on a name no line or several lines have (never a guess)"""
    found = lines.get(name, set())
    if len(found) != 1:
        sys.exit("a lesson's skill %r is the name of %d skill lines (gamedata's SkillLine in %s)"
                 % (name, len(found), ", ".join(LOCALES)))
    return min(found)


# the client's map types a quest can be listed on (UiMap's Type: zone, dungeon, micro, orphan); a
# cosmic, world or continent map holds zones, never a quest's own place
PLACE_MAPS = {"3", "4", "5", "6"}


def area_maps():
    """area -> (the maps a quest of it is listed on, whether they are an area above it's): the
    client's UiMapAssignment maps of the area (of PLACE_MAPS' types), else its parent area's
    (AreaTable's ParentAreaID, a subzone's zone), and so up; an empty set when none has one (an
    instance's areas, a quest sort such as Crafting). Exact data: a set of more than one map is never
    chosen from (Pack.records stops on it)."""
    kinds = {r["ID"]: r["Type"] for r in gamedata.table("UiMap")}
    parent = {r["ID"]: r["ParentAreaID"] for r in gamedata.table("AreaTable")}
    own = {}
    for r in gamedata.table("UiMapAssignment"):
        if kinds.get(r["UiMapID"]) in PLACE_MAPS:
            own.setdefault(r["AreaID"], set()).add(int(r["UiMapID"]))

    def of(area, seen):
        if own.get(area):
            return own[area], bool(seen)
        up = parent.get(area)
        if up and up != "0" and up not in seen:
            return of(up, seen | {area})
        return set(), False
    return lambda area: of(str(area), set())


def creature_types():
    """{ creature type ID: its name }: the client's CreatureType table"""
    return {int(r["ID"]): r["Name_lang"] for r in gamedata.table("CreatureType")}


def encounter_names():
    """{ encounter ID: its English name }: the client's DungeonEncounter table"""
    return {int(r["ID"]): r["Name_lang"] for r in gamedata.table("DungeonEncounter") if r.get("Name_lang")}


def map_names():
    """{ instance map ID: its English name }: the client's Map table"""
    return {int(r["ID"]): r["MapName_lang"] for r in gamedata.table("Map") if r.get("MapName_lang")}


NO_TYPE = 10  # the client's CreatureType "Not specified": a type that says nothing


def type_name(ctype, types):
    """a creature's type (EG Link's ID) by the client's name of it; "" for none or NO_TYPE, and the
    pack stops on an ID the client has no type of"""
    if ctype in (None, "") or int(ctype) == NO_TYPE:
        return ""
    if int(ctype) not in types:
        sys.exit("creature type %s is no type of the client's CreatureType table" % ctype)
    return types[int(ctype)]


def race_ids():
    """(the bit of each playable race: { race ID: ChrRaces.PlayableRaceBit }), from the client's table"""
    return {int(r["ID"]): int(r["PlayableRaceBit"]) for r in gamedata.table("ChrRaces")
            if r.get("PlayableRaceBit") not in (None, "", "-1")}


def races_of(mask, bits):
    """A quest's race mask (16 hex digits: each playable race's PlayableRaceBit) as the races it is
    for: "*" every playable race, else their IDs ";"-joined; "" with no mask"""
    if not mask:
        return ""
    m = int(mask, 16)
    ids = sorted(race for race, bit in bits.items() if (m >> bit) & 1)
    return "*" if len(ids) == len(bits) else ";".join(map(str, ids))


def race_sides():
    """{ race ID: "A" | "H" | None }: each playable race's side (ChrRaces' Alliance column: 0 the
    Alliance, 1 the Horde; a neutral race, such as a Pandaren before it chose, None)"""
    return {int(r["ID"]): {"0": "A", "1": "H"}.get(r.get("Alliance")) for r in gamedata.table("ChrRaces")
            if r.get("PlayableRaceBit") not in (None, "", "-1")}


def side_of(races, sides):
    """The side a quest is for, from its races (races_of's): "A" when every race of a side it is for is
    the Alliance's, "H" the Horde's; "" for both, every race, or none known. Never the side whose scans
    the server answered (quest_scan's factions: both sides see the other's quests there)."""
    if not races or races == "*":
        return ""
    found = {sides.get(int(r)) for r in races.split(";")} - {None}
    return found.pop() if len(found) == 1 else ""


def quest_xp():
    """level -> [the experience of each difficulty]: the client's QuestXP table"""
    out = {}
    for r in gamedata.table("QuestXP"):
        out[int(r["ID"])] = [int(r["Difficulty_%d" % i]) for i in range(10) if ("Difficulty_%d" % i) in r]
    return out


def quest_faction_reward():
    """{ 1: positive tier amounts, 2: negative tier amounts }: the client's QuestFactionReward table"""
    out = {}
    for r in gamedata.table("QuestFactionReward"):
        out[int(r["ID"])] = [int(r["Difficulty_%d" % i]) for i in range(10) if ("Difficulty_%d" % i) in r]
    return out


def rep_amount_of(tier, override, table):
    """A quest cache reward reputation's numeric value: override/100 when explicit, else QuestFactionReward[tier]."""
    if override is not None:
        return int(round(override / 100.0))
    if tier is None:
        return ""
    if tier == 0:
        return 0
    row = table.get(1 if tier > 0 else 2)
    idx = abs(int(tier))
    if row and 0 <= idx < len(row):
        return row[idx]
    return ""


def xp_of(q, table):
    """A quest's experience: the client's QuestXP row for its level at its difficulty, times its
    multiplier (EG Link's DATASETS.md); "" when any of them is unknown (a level that scales, -1)"""
    level, diff, mult = q.get("level"), q.get("xpDifficulty"), q.get("xpMultiplier")
    row = table.get(level) if isinstance(level, int) else None
    if row is None or diff is None or mult is None or not 0 <= diff < len(row):
        return ""
    return str(int(round(row[diff] * mult)))


# Forever account/tutorial completions documented in the pinned quest-data audit.
ACCOUNT_FLAGS = {95998, 96101, 96604, 96605, 96606, 96607, 96608, 99582}


def observed_before(rows):
    """Transitive reduction of this build's co-completion graph. No ordering across builds."""
    graph = {int(q): set(row["before"]) - ACCOUNT_FLAGS for q, row in rows.items() if int(q) not in ACCOUNT_FLAGS}
    ancestors = {}
    for quest in TopologicalSorter(graph).static_order():
        parents = graph.get(quest, set())
        indirect = set().union(*(ancestors[p] for p in parents))
        ancestors[quest] = parents | indirect
        if quest in graph:
            yield quest, sorted(parents - indirect)


def bartering(row):
    return "+".join(f"{rank}:{standing}:{price}" for rank, costs in sorted((row.get("bartered") or {}).items())
                    for standing, price in sorted(costs.items()))


def flag(row, field):
    return str(int(row[field])) if field in row else ""


class Pack:
    def __init__(self):
        self.lines = skill_lines()
        self.builds = []
        self.npc = {}
        self.obj = {}
        self.quest = {}
        self.also = {}
        self.loot = {}
        self.vendor = {}
        self.trainer = {}
        self.flight = {}
        self.route = {}
        self.quest_obj = {}
        self.encounter = {}
        self.roll = {}
        self.hidden = {}
        self.turn_in = {}
        self.creature_pay = {}

    def qo(self, i):
        return self.quest_obj.setdefault(int(i), {"ticks": {}, "completed": None, "failed": None,
                                                   "gossip": {}, "item_uses": {}, "startItem": None, "itemDrops": []})

    def build_index(self, b):
        if b not in self.builds:
            self.builds.append(b)
        return self.builds.index(b) + 1

    def n(self, i):
        return self.npc.setdefault(int(i), {"pts": set(), "died": set(), "offers": set(), "takes": set(),
                                             "windows": set(), "levels": set(), "react": {}})

    def o(self, i):
        return self.obj.setdefault(int(i), {"pts": set(), "near": set(), "offers": set(), "takes": set(),
                                             "windows": set()})

    def stamp(self, r, bi, src):
        r["build"] = bi
        r["sources"] = max(r.get("sources", 0), src or 0)

    def add(self, b):
        bi = self.build_index(b)
        d = eglink.dataset(b, "npcs")
        if d:
            for i, v in (d.get("npcs") or {}).items():
                r = self.n(i)
                if v.get("side"):
                    r["side"] = v["side"]
                r["levels"].update(v.get("levels") or [])
                r["windows"].update(WINDOWS.get(w, w[:1].lower() + w[1:]) for w in v.get("interactions") or [])
                r["offers"].update(int(q) for q in (v.get("offers") or {}))
                r["takes"].update(int(q) for q in (v.get("takes") or {}))
                pts_add(r["pts"], v.get("positions"))
                self.stamp(r, bi, v.get("sources"))
            for i, v in (d.get("objects") or {}).items():
                r = self.o(i)
                r["windows"].update(WINDOWS.get(w, w[:1].lower() + w[1:]) for w in v.get("interactions") or [])
                r["offers"].update(int(q) for q in (v.get("offers") or {}))
                r["takes"].update(int(q) for q in (v.get("takes") or {}))
                pts_add(r["pts"], v.get("positions"))
                self.stamp(r, bi, v.get("sources"))
            for i, v in (d.get("approached") or {}).items():
                r = self.o(i)
                pts_add(r["near"], v.get("positions"))
                self.stamp(r, bi, v.get("sources"))
            for qid, hv in (d.get("hidden") or {}).items():
                q = int(qid)
                src = hv.get("sources", 0)
                for kind in ("offers", "takes"):
                    for inst, visits in (hv.get(kind) or {}).items():
                        if not str(inst).isdigit():
                            continue
                        h = self.hidden.setdefault(int(inst), {"offers": {}, "takes": {}, "sources": 0})
                        h[kind][q] = h[kind].get(q, 0) + visits
                        h["build"] = bi
                        h["sources"] = max(h["sources"], src)
        d = eglink.dataset(b, "creatures")
        if d:
            for i, v in (d.get("creatures") or {}).items():
                r = self.n(i)
                r["levels"].update(int(l) for l in (v.get("levels") or {}))
                if v.get("classifications"):
                    r["class"] = v["classifications"][-1]
                for f, rs in (v.get("reactions") or {}).items():
                    if rs:
                        r["react"][f[:1]] = rs[-1] if isinstance(rs, list) else rs
                pts_add(r["died"], v.get("positions"))
                self.stamp(r, bi, v.get("sources"))
                if v.get("rep") or v.get("xp"):
                    cp = self.creature_pay.setdefault(int(i), {"rep": {}, "xp": {}, "sources": 0})
                    for rkey, facs in (v.get("rep") or {}).items():
                        race, _, dip_part = rkey.partition("|diplomat:")
                        dip = int(dip_part) if dip_part.isdigit() else 0
                        for fid, chgs in (facs or {}).items():
                            if not str(fid).isdigit():
                                continue
                            for chg, cnt in (chgs or {}).items():
                                try:
                                    cval = int(chg)
                                except ValueError:
                                    continue
                                k = (clean(race), dip, int(fid), cval)
                                cp["rep"][k] = cp["rep"].get(k, 0) + cnt
                    for pair, xps in (v.get("xp") or {}).items():
                        clvl, _, mlvl = pair.partition(":")
                        if not (clvl.isdigit() and mlvl.isdigit()):
                            continue
                        for xval, cnt in (xps or {}).items():
                            if not str(xval).isdigit():
                                continue
                            k = (int(clvl), int(mlvl), int(xval))
                            cp["xp"][k] = cp["xp"].get(k, 0) + cnt
                    cp["build"] = bi
                    cp["sources"] = max(cp["sources"], v.get("sources") or 0)
        d = eglink.dataset(b, "creature_details.enUS")
        if d:
            for i, v in (d.get("creatures") or {}).items():
                if int(i) not in self.npc:
                    continue  # what a creature is, kept only for one seen somewhere
                r = self.npc[int(i)]
                if v.get("name"):
                    r["name"] = v["name"]
                if v.get("title"):
                    r["title"] = v["title"]
                if v.get("classification") is not None:
                    r["cls"] = v["classification"]
                if v.get("type") is not None:
                    r["ctype"] = v["type"]
        d = eglink.dataset(b, "object_details.enUS")
        if d:
            for i, v in (d.get("objects") or {}).items():
                if int(i) in self.obj:
                    r = self.obj[int(i)]
                    if v.get("name"):
                        r["name"] = v["name"]
                    if v.get("type") is not None:
                        r["otype"] = v["type"]
        d = eglink.dataset(b, "vendors")
        if d:
            for i, v in (d.get("vendors") or {}).items():
                rows = []
                for key, e in (v.get("entries") or {}).items():
                    thing = ("i%d" % e["itemId"]) if "itemId" in e else ("c%d" % e["currencyId"]) if "currencyId" in e \
                        else ("s%d" % e["spellId"]) if "spellId" in e else None
                    if not thing:
                        continue
                    costs = e.get("costs") or {}
                    extra = "+".join("%s%dx%d" % ("i" if "itemId" in c else "c", c.get("itemId") or c.get("currencyId"),
                                                   c.get("amount", 1)) for c in e.get("costItems") or [])
                    rows.append(",".join([thing, str(e.get("stack", 1)), "1" if e.get("limited") else "",
                                          str(e.get("stockMax", "")),
                                          "/".join(str(costs.get(str(s), "")) for s in range(4, 9)), extra, key, bartering(e), flag(e, "startsQuest")]))
                self.vendor[int(i)] = {"rows": ";".join(sorted(rows)), "build": bi, "sources": v.get("sources", 0)}
                r = self.n(i)
                if "repairs" in v:
                    r["repairs"] = 1 if v["repairs"] else 0
                r["windows"].add("merchant")
                pts_add(r["pts"], v.get("positions"))
                self.stamp(r, bi, v.get("sources"))
        d = eglink.dataset(b, "trainers")
        if d:
            for i, v in (d.get("trainers") or {}).items():
                t = self.trainer.setdefault(int(i), {"rows": {}})
                for sid, s in (v.get("services") or {}).items():
                    costs = s.get("costs") or {}
                    skill = s.get("skill")
                    t["rows"][int(sid)] = ",".join([str(sid), str(s.get("level", "")),
                                                   str(skill_line(self.lines, skill)) if skill else "",
                                                   str(s.get("skillRank", "")),
                                                   "/".join(str(costs.get(str(st), "")) for st in range(4, 9)),
                                                   bartering(s), "+".join(quote(a, safe="") for a in s.get("abilities") or []),
                                                   flag(s, "profession"), flag(s, "step"), str(bi)])
                t["build"], t["sources"] = bi, max(t.get("sources", 0), v.get("sources", 0))
                r = self.n(i)
                if v.get("trainerType") is not None:
                    r["ttype"] = v["trainerType"]
                r["windows"].add("trainer")
                pts_add(r["pts"], v.get("positions"))
                self.stamp(r, bi, v.get("sources"))
        d = eglink.dataset(b, "flights")
        if d:
            for i, v in (d.get("masters") or {}).items():
                if v.get("node") is not None:
                    self.flight[int(i)] = v["node"]
                    self.n(i)["windows"].add("taxiNode")
            for key, v in (d.get("routes") or {}).items():
                a, _, b2 = key.partition(">")
                if not (a.isdigit() and b2.isdigit()):
                    continue
                r = self.route.setdefault(int(a), {}).setdefault(int(b2), {"costs": {}, "seconds": {}, "hops": []})
                for st, c in (v.get("costs") or {}).items():
                    r["costs"][int(st)] = c
                for sec, n in (v.get("seconds") or {}).items():
                    r["seconds"][int(sec)] = r["seconds"].get(int(sec), 0) + n
                if v.get("hops"):
                    r["hops"] = [int(h) for h in v["hops"]]
                r["build"], r["sources"] = bi, max(r.get("sources", 0), v.get("sources", 0))
        d = eglink.dataset(b, "loot")
        if d:
            for key, v in (d.get("sources") or {}).items():
                l = self.loot.setdefault(key, {"windows": 0, "items": {}, "deaths": 0, "empty": 0, "unknown": 0,
                                                 "copper": 0, "copperWindows": 0})
                l["windows"] += v.get("windows", 0)
                l.setdefault("maps", set()).update(p["uiMap"] for p in v.get("positions") or [] if p.get("uiMap"))
                # coin, which the addon's records leave out: tools/farm.py's worth of a corpse
                l["copper"] += v.get("copper", 0)
                l["copperWindows"] += v.get("copperWindows", 0)
                for it, iv in (v.get("items") or {}).items():
                    # drops, units, the drops whose units went uncounted (a slot several sources shared), and
                    # whether EG Link flagged it a quest item (its chance is its quest's own)
                    got = l["items"].setdefault(int(it), [0, 0, 0, 0])
                    got[0] += iv.get("drops", 0)
                    got[1] += iv.get("quantity", 0)
                    got[2] += iv.get("shared", 0)
                    got[3] = got[3] or (1 if iv.get("quest") else 0)
                # a |quest key's loot counted per quest the creature was tied to (a quest item's chance
                # is its quest's own, DATASETS.md)
                for q, qv in (v.get("quests") or {}).items():
                    lq = l.setdefault("quests", {}).setdefault(int(q), {"windows": 0, "items": {}, "deaths": 0, "empty": 0, "unknown": 0})
                    lq["windows"] += qv.get("windows", 0)
                    for it, iv in (qv.get("items") or {}).items():
                        got = lq["items"].setdefault(int(it), [0, 0, 0])
                        got[0] += iv.get("drops", 0)
                        got[1] += iv.get("quantity", 0)
                        got[2] += iv.get("shared", 0)
                l["build"], l["sources"] = bi, max(l.get("sources", 0), v.get("sources", 0))
            for key, v in (d.get("kills") or {}).items():
                l = self.loot.setdefault(key, {"windows": 0, "items": {}, "deaths": 0, "empty": 0, "unknown": 0,
                                                 "copper": 0, "copperWindows": 0})
                l["deaths"] += v.get("deaths", 0)
                l["empty"] += v.get("empty", 0)
                l["unknown"] += v.get("unknown", 0)
                for q, qv in (v.get("quests") or {}).items():
                    lq = l.setdefault("quests", {}).setdefault(int(q), {"windows": 0, "items": {}, "deaths": 0, "empty": 0, "unknown": 0})
                    for f in ("deaths", "empty", "unknown"):
                        lq[f] += qv.get(f, 0)
                l["build"], l["sources"] = bi, max(l.get("sources", 0), v.get("sources", 0))
            for key, v in (d.get("rolls") or {}).items():
                rl = self.roll.setdefault(key, {"kills": 0, "unconfirmed": 0, "items": {}, "sources": 0})
                rl["kills"] += v.get("kills", 0)
                rl["unconfirmed"] += v.get("unconfirmed", 0)
                for it, iv in (v.get("items") or {}).items():
                    if not str(it).isdigit():
                        continue
                    got = rl["items"].setdefault(int(it), [0, 0])
                    got[0] += iv.get("drops", 0)
                    got[1] += iv.get("quantity", 0)
                rl["build"] = bi
                rl["sources"] = max(rl["sources"], v.get("sources", 0))
        d = eglink.dataset(b, "encounters")
        if d:
            for eid, ev in (d.get("encounters") or {}).items():
                if not str(eid).isdigit():
                    continue
                e = self.encounter.setdefault(int(eid), {"map": None, "pulls": 0, "kills": 0, "runs": 0,
                                                          "difficulties": {}, "bosses": set(), "sameRun": {},
                                                          "pts": set(), "sources": 0})
                if ev.get("map") is not None:
                    e["map"] = int(ev["map"])
                e["pulls"] += ev.get("pulls", 0)
                e["kills"] += ev.get("kills", 0)
                e["runs"] += ev.get("runs", 0)
                for did, cnt in (ev.get("difficulties") or {}).items():
                    if str(did).isdigit():
                        e["difficulties"][int(did)] = e["difficulties"].get(int(did), 0) + cnt
                for bid in ev.get("bosses") or []:
                    e["bosses"].add(int(bid))
                for oid, cnt in (ev.get("sameRun") or {}).items():
                    if str(oid).isdigit():
                        e["sameRun"][int(oid)] = e["sameRun"].get(int(oid), 0) + cnt
                for p in ev.get("positions") or []:
                    pm, px, py = p.get("map"), p.get("x"), p.get("y")
                    if pm is not None and px is not None and py is not None:
                        e["pts"].add((int(pm), int(p.get("uiMap") or 0), int(round(px)), int(round(py))))
                e["build"] = bi
                e["sources"] = max(e["sources"], ev.get("sources", 0))
        d = eglink.dataset(b, "quest_prerequisites")
        if d:
            for quest, before in observed_before(d["quests"]):
                row = d["quests"][str(quest)]
                self.also[quest] = "\t".join([str(row["characters"]), str(row["members"]), str(bi),
                                               ";".join(map(str, before))])
        d = eglink.dataset(b, "quests.enUS")
        if d:
            for i, v in (d.get("quests") or {}).items():
                q = self.quest.setdefault(int(i), {})
                q["text"] = "\t".join(quest_text(v.get(k)) for k in ("objectivesText", "description"))
                for k in ("title", "level", "minLevel", "zoneAreaId", "nextQuestId", "raceMask"):
                    if v.get(k) is not None:
                        q[k] = v[k]
                q["obj"] = ";".join("%s,%s,%s,%s" % (o.get("type", o.get("typeId", "")), o.get("objectId", ""),
                                                     o.get("amount", ""), o.get("id", "")) for o in v.get("objectives") or [])
                rw = v.get("rewards") or {}
                q["money"] = rw.get("money", "")
                q["xpDifficulty"], q["xpMultiplier"] = rw.get("xpDifficulty"), rw.get("xpMultiplier")
                q["items"] = ";".join("%d,%d" % (it["itemId"], it.get("count", 1)) for it in rw.get("items") or [])
                q["choices"] = ";".join("%d,%d" % (it["itemId"], it.get("count", 1)) for it in rw.get("choices") or [])
                q["build"] = bi
                if v.get("startItemId") or v.get("itemDrops"):
                    qo = self.qo(i)
                    if v.get("startItemId"):
                        qo["startItem"] = int(v["startItemId"])
                    if v.get("itemDrops"):
                        qo["itemDrops"] = [(int(it["itemId"]), int(it.get("count", 1))) for it in v["itemDrops"]]
                    qo["build"] = bi
                if rw.get("reputation"):
                    ti = self.turn_in.setdefault(int(i), {"obs": {}, "rewards": [], "build": 0})
                    ti["rewards"] = [(int(r["factionId"]), r.get("tier"), r.get("override"))
                                     for r in rw["reputation"] if r.get("factionId")]
                    ti["build"] = bi
        d = eglink.dataset(b, "turn_ins")
        if d:
            for legacy, bucket in ((0, "quests"), (1, "withLegacy")):
                for qid, obs_list in (d.get(bucket) or {}).items():
                    if not str(qid).isdigit():
                        continue
                    ti = self.turn_in.setdefault(int(qid), {"obs": {}, "rewards": [], "build": 0})
                    for obs in obs_list or []:
                        rep_rows = []
                        for r in obs.get("rep") or []:
                            if not r.get("factionId"):
                                continue
                            rep_rows.append((int(r["factionId"]), r.get("change"), r.get("to"), r.get("bonus")))
                        rep_rows.sort()
                        key = (
                            legacy,
                            (obs.get("faction") or "")[:1],
                            clean(obs.get("race") or ""),
                            obs.get("level"),
                            obs.get("xp"),
                            obs.get("money"),
                            1 if obs.get("maxLevel") else 0,
                            1 if obs.get("xpDisabled") else 0,
                            obs.get("diplomat") or 0,
                            {"event": "e", "comparison": "c"}.get(obs.get("repFrom") or "", ""),
                            tuple(rep_rows),
                        )
                        ti["obs"][key] = max(ti["obs"].get(key, 0), obs.get("sources") or 1)
                    ti["build"] = bi
        d = eglink.dataset(b, "objectives")
        if d:
            for qid, objs in (d.get("quests") or {}).items():
                qo = self.qo(qid)
                for oi, ov in (objs or {}).items():
                    if not str(oi).isdigit():
                        continue
                    t = qo["ticks"].setdefault(int(oi), {"type": "", "required": "", "gains": 0, "pts": set(), "sources": 0})
                    if ov.get("type"):
                        t["type"] = ov["type"]
                    if ov.get("required") is not None:
                        t["required"] = ov["required"]
                    t["gains"] += ov.get("gains", 0)
                    pts_add(t["pts"], ov.get("positions"))
                    t["sources"] = max(t["sources"], ov.get("sources", 0))
                qo["build"] = bi
            for qid, cv in (d.get("completed") or {}).items():
                qo = self.qo(qid)
                c = qo["completed"] or {"times": 0, "pts": set(), "sources": 0}
                qo["completed"] = c
                c["times"] += cv.get("times", 0)
                pts_add(c["pts"], cv.get("positions"))
                c["sources"] = max(c["sources"], cv.get("sources", 0))
                qo["build"] = bi
            for qid, fv in (d.get("failed") or {}).items():
                qo = self.qo(qid)
                f = qo["failed"] or {"times": 0, "sources": 0}
                qo["failed"] = f
                f["times"] += fv.get("times", 0)
                f["sources"] = max(f["sources"], fv.get("sources", 0))
                qo["build"] = bi
            for qid, gs in (d.get("gossip") or {}).items():
                qo = self.qo(qid)
                for choice, gv in (gs or {}).items():
                    actor, _, opt_part = choice.partition("|option:")
                    side, _, aid = actor.partition(":")
                    if side not in ("npc", "object") or not aid.isdigit():
                        continue
                    opt = opt_part if opt_part.isdigit() else ""
                    g = qo["gossip"].setdefault((side[0], int(aid), opt), {"soon": 0, "before": 0, "sources": 0})
                    g["soon"] += gv.get("soon", 0)
                    g["before"] += gv.get("before", 0)
                    g["sources"] = max(g["sources"], gv.get("sources", 0))
                qo["build"] = bi
        d = eglink.dataset(b, "item_uses")
        if d:
            for qid, items in (d.get("quests") or {}).items():
                qo = self.qo(qid)
                for it, iv in (items or {}).items():
                    if not str(it).isdigit():
                        continue
                    u = qo["item_uses"].setdefault(int(it), {"spell": "", "uses": 0, "progressed": 0, "targets": {},
                                                              "objs": {}, "pts": set(), "sources": 0})
                    if iv.get("spellId"):
                        u["spell"] = int(iv["spellId"])
                    u["uses"] += iv.get("uses", 0)
                    u["progressed"] += iv.get("progressed", 0)
                    for tk, cnt in (iv.get("targets") or {}).items():
                        if tk.startswith("npc:") and tk[4:].isdigit():
                            ntk = "n" + tk[4:]
                        elif tk.startswith("object:") and tk[7:].isdigit():
                            ntk = "o" + tk[7:]
                        elif tk in ("none", "other"):
                            ntk = tk
                        else:
                            continue
                        u["targets"][ntk] = u["targets"].get(ntk, 0) + cnt
                    for oi, cnt in (iv.get("objectives") or {}).items():
                        if str(oi).isdigit():
                            u["objs"][int(oi)] = u["objs"].get(int(oi), 0) + cnt
                    pts_add(u["pts"], iv.get("positions"))
                    u["sources"] = max(u["sources"], iv.get("sources", 0))
                qo["build"] = bi

    def records(self):
        """kind -> [(id, string)]"""
        out = {"npc": [], "object": [], "quest": [], "questText": [], "questObj": [], "vendor": [], "trainer": [], "loot": [], "lootOf": [], "flight": [], "route": [], "item": [],
               "zoneQuests": [], "lootQuest": [], "encounter": [], "roll": [], "instance": [],
               "turnIn": [], "creaturePay": [], "factionRep": [], "also": sorted(self.also.items())}
        # who gives and takes each quest, and what comes before it: the reverse of the NPCs' and
        # objects' own lists and of each quest's next
        givers, enders, prev = {}, {}, {}
        for side, recs in (("n", self.npc), ("o", self.obj)):
            for i, r in recs.items():
                for q in r["offers"]:
                    givers.setdefault(q, []).append("%s%d" % (side, i))
                for q in r["takes"]:
                    enders.setdefault(q, []).append("%s%d" % (side, i))
        for i, q in self.quest.items():
            nx = q.get("nextQuestId")
            if nx:
                prev.setdefault(int(nx), []).append(str(i))
        types = creature_types()
        for i, r in sorted(self.npc.items()):
            lv = sorted(r["levels"])
            react = ",".join("%s%s" % (k, v) for k, v in sorted(r["react"].items()))
            out["npc"].append((i, "\t".join([clean(r.get("name")), clean(r.get("title")), (r.get("side") or "")[:1],
                                             str(lv[0]) if lv else "", str(lv[-1]) if lv else "",
                                             str(r.get("cls", r.get("class", ""))), type_name(r.get("ctype"), types),
                                             ";".join(sorted(r["windows"])), pts_str(r["pts"]),
                                             ";".join(map(str, sorted(r["offers"]))), ";".join(map(str, sorted(r["takes"]))),
                                             str(r.get("repairs", "")), str(r.get("ttype", "")),
                                             str(r.get("build", "")), str(r.get("sources", "")), pts_str(r["died"]), react])))
        for i, r in sorted(self.obj.items()):
            out["object"].append((i, "\t".join([clean(r.get("name")), str(r.get("otype", "")), ";".join(sorted(r["windows"])),
                                                pts_str(r["pts"]), ";".join(map(str, sorted(r["offers"]))),
                                                ";".join(map(str, sorted(r["takes"]))), str(r.get("build", "")),
                                                str(r.get("sources", "")), pts_str(r["near"])])))
        bits, xps, sides = race_ids(), quest_xp(), race_sides()
        # A recorded quest window is independent of the enUS cache (including object hand-ins).
        for i in sorted(self.quest.keys() | givers.keys() | enders.keys()):
            q = self.quest.get(i, {})
            if q.get("text", "").strip():
                out["questText"].append((i, q["text"]))
            races = races_of(q.get("raceMask"), bits)
            out["quest"].append((i, "\t".join([clean(q.get("title")), str(q.get("level", "")), str(q.get("minLevel", "")),
                                               str(q.get("zoneAreaId", "")), str(q.get("nextQuestId", "")),
                                               races, q.get("obj", ""), str(q.get("money", "")),
                                               xp_of(q, xps), q.get("items", ""), q.get("choices", ""),
                                               side_of(races, sides), str(q.get("build", "")),
                                               ";".join(sorted(givers.get(i, []))), ";".join(sorted(enders.get(i, []))),
                                               ";".join(sorted(prev.get(i, []), key=int))])))
        for i, v in sorted(self.vendor.items()):
            out["vendor"].append((i, "%s\t%s\t%s" % (v["rows"], v["build"], v["sources"])))
        for i, t in sorted(self.trainer.items()):
            out["trainer"].append((i, "%s\t%s\t%s" % (";".join(t["rows"][s] for s in sorted(t["rows"])), t["build"], t["sources"])))
        # the items each quest asks for (its objectives of kind item, and its cache itemDrops)
        asked = {}
        for q, v in self.quest.items():
            for part in (v.get("obj") or "").split(";"):
                kind, _, rest = part.partition(",")
                oid = rest.partition(",")[0]
                if kind == "item" and oid.isdigit():
                    asked.setdefault(q, set()).add(int(oid))
        for q, qo in self.quest_obj.items():
            for it, _ in qo["itemDrops"]:
                asked.setdefault(q, set()).add(it)
        for q, qo in sorted(self.quest_obj.items()):
            if not (qo["startItem"] or qo["itemDrops"] or qo["ticks"] or qo["completed"] or qo["failed"]
                    or qo["gossip"] or qo["item_uses"]):
                continue
            ticks = ";".join("%d,%s,%s,%d,%d" % (oi, clean(t["type"]), t["required"], t["gains"], t["sources"])
                             for oi, t in sorted(qo["ticks"].items()))
            tick_pts = ";".join("%d,%d,%d,%d" % (oi, m, x, y)
                                for oi, t in sorted(qo["ticks"].items()) for m, x, y in sorted(t["pts"]))
            comp = "%d,%d" % (qo["completed"]["times"], qo["completed"]["sources"]) if qo["completed"] else ""
            comp_pts = pts_str(qo["completed"]["pts"]) if qo["completed"] else ""
            fail = "%d,%d" % (qo["failed"]["times"], qo["failed"]["sources"]) if qo["failed"] else ""
            gossip = ";".join("%s%d,%s,%d,%d,%d" % (sc, aid, opt, g["soon"], g["before"], g["sources"])
                              for (sc, aid, opt), g in sorted(qo["gossip"].items()))
            uses = ";".join("%d,%s,%d,%d,%d" % (it, u["spell"], u["uses"], u["progressed"], u["sources"])
                            for it, u in sorted(qo["item_uses"].items()))
            use_targets = ";".join("%d,%s,%d" % (it, tk, cnt)
                                   for it, u in sorted(qo["item_uses"].items()) for tk, cnt in sorted(u["targets"].items()))
            use_objs = ";".join("%d,%d,%d" % (it, oi, cnt)
                                for it, u in sorted(qo["item_uses"].items()) for oi, cnt in sorted(u["objs"].items()))
            use_pts = ";".join("%d,%d,%d,%d" % (it, m, x, y)
                               for it, u in sorted(qo["item_uses"].items()) for m, x, y in sorted(u["pts"]))
            out["questObj"].append((q, "\t".join([
                str(qo["startItem"]) if qo["startItem"] else "",
                ";".join("%d,%d" % (it, cnt) for it, cnt in sorted(qo["itemDrops"])),
                ticks, tick_pts, comp, comp_pts, fail, gossip, uses, use_targets, use_objs, use_pts,
                str(qo.get("build", "")),
            ])))
        for key, l in sorted(self.loot.items()):
            looted = ";".join("%d,%d,%d" % (it, d, q) + (",%d,1" % s if f else (",%d" % s if s else "")) for it, (d, q, s, f) in sorted(l["items"].items()))
            # per quest: "quest:deaths,empty,unknown,windows:items" joined by "/"; only the quests that ask
            # for an item their windows held, here or under the key's |group twin (a quest item's chance
            # is its quest's own; a group key's share comes from its lone twin's count for the quest)
            twin = self.loot.get(key[:-len("|group")] if key.endswith("|group") else key + "|group") or {}
            kept = []
            for q, lq in sorted((l.get("quests") or {}).items()):
                held = set(lq["items"]) | set(((twin.get("quests") or {}).get(q) or {}).get("items") or {})
                if held & asked.get(q, set()):
                    kept.append("%d:%d,%d,%d,%d:%s" % (q, lq["deaths"], lq["empty"], lq["unknown"], lq["windows"],
                                                       ";".join("%d,%d,%d" % (it, d, n) + (",%d" % s if s else "")
                                                                for it, (d, n, s) in sorted(lq["items"].items()))))
            if kept:
                out["lootQuest"].append((key, "/".join(kept)))
            counts = "%d,%d,%d,%d" % (l["deaths"], l["empty"], l["unknown"], l["windows"])
            maps = ";".join(map(str, sorted(l.get("maps", ()))))
            out["loot"].append((key, "\t".join([counts, looted, str(l.get("build", "")), str(l.get("sources", "")), maps]).rstrip("\t")))
        # a thing's loot keys, each its way past the thing ("", "|group", "|spell:8613|quest"...): a
        # thing's page reads every way it gave without walking every key
        ways = {}
        for key in self.loot:
            head = key.split("|", 1)[0]
            ways.setdefault(head, []).append(key[len(head):])
        for head, rest in sorted(ways.items()):
            out["lootOf"].append((head, ";".join(sorted(rest))))
        for i, node in sorted(self.flight.items()):
            out["flight"].append((i, str(node)))
        # a node's routes: to, costs by standing, the most often timed seconds, hops, build, sources
        for a, tos in sorted(self.route.items()):
            parts = []
            for b2, r in sorted(tos.items()):
                secs = max(r["seconds"].items(), key=lambda kv: (kv[1], -kv[0]))[0] if r["seconds"] else ""
                parts.append(",".join([str(b2), "/".join(str(r["costs"].get(st, "")) for st in range(4, 9)), str(secs),
                                       "-".join(map(str, r["hops"])), str(r.get("build", "")), str(r.get("sources", ""))]))
            out["route"].append((a, ";".join(parts)))
        # Reverse references only. Counts and terms stay on their original rows.
        items = {}
        def index(item, column, key):
            items.setdefault(item, [set(), set(), set()])[column].add(key)
        for npc, vendor in self.vendor.items():
            for row in vendor["rows"].split(";"):
                if row.startswith("i"):
                    index(int(row[1:].split(",")[0]), 0, npc)
        for key, loot in self.loot.items():
            for item in loot["items"]:
                index(item, 1, key)
        for quest, rec in self.quest.items():
            for field in ("items", "choices"):
                for reward in filter(None, rec.get(field, "").split(";")):
                    index(int(reward.split(",")[0]), 2, quest)
        for item, cols in sorted(items.items()):
            out["item"].append((item, "\t".join(";".join(map(str, sorted(col))) for col in cols)))
        # the quests each map lists, by their zone (an area): its one map (area_maps); an area of
        # several stops the pack, one of none is listed on no map and said
        maps_of, on, none = area_maps(), {}, {}
        for i, q in self.quest.items():
            area = q.get("zoneAreaId")
            if not area:
                continue
            maps, above = maps_of(area)
            if len(maps) > 1:
                sys.exit("quest %d's area %s is on %d maps (%s): the client's tables name no one" % (i, area, len(maps), sorted(maps)))
            if maps:
                # a quest of an area within the map's (a subzone, a dungeon's entrance): "q@area"
                on.setdefault(min(maps), []).append("%d@%s" % (i, area) if above else str(i))
            else:
                none[area] = none.get(area, 0) + 1
        for m in sorted(on):
            out["zoneQuests"].append((m, ";".join(sorted(on[m], key=lambda s: int(s.split("@")[0])))))
        self.unlisted = none
        enc_names, m_names = encounter_names(), map_names()
        by_inst = {}
        for eid, e in sorted(self.encounter.items()):
            if e["map"] is not None:
                by_inst.setdefault(e["map"], []).append(eid)
            out["encounter"].append((eid, "\t".join([
                clean(enc_names.get(eid, "")),
                str(e["map"]) if e["map"] is not None else "",
                "%d,%d,%d" % (e["pulls"], e["kills"], e["runs"]),
                ";".join("%d,%d" % (d, c) for d, c in sorted(e["difficulties"].items())),
                ";".join(map(str, sorted(e["bosses"]))),
                ";".join("%d,%d" % (o, c) for o, c in sorted(e["sameRun"].items())),
                ";".join("%d,%d,%d,%d" % t for t in sorted(e["pts"])),
                str(e.get("build", "")),
                str(e.get("sources", "")),
            ])))
        for key, rl in sorted(self.roll.items()):
            items = ";".join("%d,%d,%d" % (it, d, q) for it, (d, q) in sorted(rl["items"].items()))
            out["roll"].append((key, "%d,%d\t%s\t%s\t%s" % (rl["kills"], rl["unconfirmed"], items,
                                                            rl.get("build", ""), rl.get("sources", ""))))
        for inst in sorted(set(by_inst) | set(self.hidden)):
            h = self.hidden.get(inst) or {"offers": {}, "takes": {}, "sources": 0}
            encs = by_inst.get(inst, [])
            bi = h.get("build", 0)
            src = h.get("sources", 0)
            for eid in encs:
                bi = max(bi, self.encounter[eid].get("build", 0))
                src = max(src, self.encounter[eid].get("sources", 0))
            out["instance"].append((inst, "\t".join([
                clean(m_names.get(inst, "")),
                ";".join(map(str, sorted(encs))),
                ";".join("%d,%d" % (q, v) for q, v in sorted(h["offers"].items())),
                ";".join("%d,%d" % (q, v) for q, v in sorted(h["takes"].items())),
                str(bi) if bi else "",
                str(src) if src else "",
            ])))
        qfr = quest_faction_reward()
        fac_q, fac_c = {}, {}
        for qid, ti in sorted(self.turn_in.items()):
            if not (ti["obs"] or ti["rewards"]):
                continue
            obs_rows, rep_rows = [], []
            for idx, (key, src) in enumerate(sorted(ti["obs"].items(), key=lambda kv: (kv[0][0], kv[0][1], kv[0][2], kv[0][3] or 0, kv[0][4] or 0, kv[0][5] or 0, kv[0][8], kv[0][9])), 1):
                legacy, side, race, lvl, xp, money, maxl, xpdis, dip, rfrom, reps = key
                obs_rows.append(",".join([
                    str(idx), str(legacy), side, race,
                    "" if lvl is None else str(lvl),
                    "" if xp is None else str(xp),
                    "" if money is None else str(money),
                    "1" if maxl else "",
                    "1" if xpdis else "",
                    str(dip) if dip else "",
                    rfrom,
                    str(src),
                ]))
                for fid, chg, to, bonus in reps:
                    fac_q.setdefault(fid, set()).add(qid)
                    rep_rows.append(",".join([
                        str(idx), str(fid),
                        "" if chg is None else str(chg),
                        "" if to is None else str(to),
                        "" if bonus is None else str(bonus),
                    ]))
            rw_rows = []
            for fid, tier, ovr in ti["rewards"]:
                fac_q.setdefault(fid, set()).add(qid)
                amt = rep_amount_of(tier, ovr, qfr)
                rw_rows.append(",".join([
                    str(fid),
                    "" if tier is None else str(tier),
                    "" if ovr is None else str(ovr),
                    str(amt),
                ]))
            out["turnIn"].append((qid, "\t".join([
                ";".join(obs_rows),
                ";".join(rep_rows),
                ";".join(rw_rows),
                str(ti.get("build", "")),
            ])))
        for nid, cp in sorted(self.creature_pay.items()):
            if not (cp["rep"] or cp["xp"]):
                continue
            r_rows = []
            for (race, dip, fid, chg), cnt in sorted(cp["rep"].items()):
                fac_c.setdefault(fid, set()).add(nid)
                r_rows.append("%s,%s,%d,%d,%d" % (race, str(dip) if dip else "", fid, chg, cnt))
            x_rows = ["%d,%d,%d,%d" % (cl, ml, xv, cnt) for (cl, ml, xv), cnt in sorted(cp["xp"].items())]
            out["creaturePay"].append((nid, "\t".join([
                ";".join(r_rows),
                ";".join(x_rows),
                str(cp.get("build", "")),
                str(cp.get("sources", "")),
            ])))
        for fid in sorted(set(fac_q) | set(fac_c)):
            out["factionRep"].append((fid, "%s\t%s" % (
                ";".join(map(str, sorted(fac_q.get(fid, ())))),
                ";".join(map(str, sorted(fac_c.get(fid, ())))),
            )))
        return out


def reverse_index(records):
    """Build the same postings as the in-game importer of older packs."""
    from pathlib import Path
    from lupa import lua51
    lua = lua51.LuaRuntime()
    claims = lua.execute(Path(ROOT, "addon/Harvest_Checklist/Claims.lua").read_bytes())
    data = lua.table()
    for kind in ("quest", "flight", "encounter", "instance", "roll"):
        data[kind] = lua.table_from(dict(records[kind]))

    def plain(value):
        if lua51.lua_type(value) != "table":
            return value
        return {k: plain(v) for k, v in value.items()}

    return plain(claims.BuildReverse(data, lua.eval("function() end")))


def write(pack):
    recs = pack.records()
    metadata = dict(reverse=reverse_index(recs), formatVersion=1, provenance="EG Link", licence="CC BY 4.0", builds=pack.builds,
                    repo=eglink.REPO, commit=eglink.COMMIT, product=eglink.PRODUCT, credit=eglink.CREDIT)
    sizes = {}
    publish_pack(OUT, "Compendium_EGLink", "Efficient Games' data",
                 "What EG Link players recorded on World of Warcraft: Forever (vendors, trainers, quest givers, creatures, loot counts, flight masters), for the Compendium. Data from Efficient Games (https://efficient.games), CC BY 4.0.",
                 indexed(claims_chunks("CompendiumEGLink", metadata, recs, PER_FILE, sizes), "CompendiumEGLink", recs),
                 author="data: Efficient Games (CC BY 4.0); packed by WoW Companion")
    return recs, sizes


def main(argv):
    if argv[:1] == ["combined"]:
        combined()
        return
    pack = Pack()
    for b in eglink.builds():
        pack.add(b)
    if argv[:1] == ["stats"]:
        recs = pack.records()
        for k, rows in recs.items():
            print(k, len(rows), sum(len(s) for _, s in rows))
        return
    recs, sizes = write(pack)
    if pack.unlisted:
        print("areas on no map, their quests listed on none: %s" % ", ".join("%s (%d)" % kv for kv in sorted(pack.unlisted.items(), key=lambda kv: -kv[1])))
    total = 0
    for k, rows in recs.items():
        print("%-8s %6d records %8.0f KB" % (k, len(rows), sizes.get(k, 0) / 1024))
        total += sizes.get(k, 0)
    print("total %.0f KB in %s" % (total / 1024, OUT))


COMBINED_FORM = 7  # what combined() keeps: a change makes a new cache


def combined():
    """Every build of the live product combined (a Pack with each build added, as the Compendium's pack
    combines them), for the tools that read EG Link's records whole (farm.py, nav/travel.py): cached once
    a pinned commit in the data folder (fetch.py's)."""
    import pickle
    folder = os.path.join(gamedata.HOME, "data", "eglink")
    os.makedirs(folder, exist_ok=True)
    cache = os.path.join(folder, "combined-%s-%d.pkl" % (eglink.COMMIT[:12], COMBINED_FORM))
    if os.path.exists(cache):
        with open(cache, "rb") as f:
            return pickle.load(f)
    print("combining EG Link's builds (once a commit)...", file=sys.stderr)
    pack = Pack()
    for b in eglink.builds():
        pack.add(b)
    with open(cache + ".part", "wb") as f:
        pickle.dump(pack, f)
    os.replace(cache + ".part", cache)
    return pack


if __name__ == "__main__":
    # run as the module the tools import (eglink_pack), so the Pack combined() pickles here is
    # eglink_pack.Pack: one pickled as __main__.Pack could not be read back by any other tool (CI's
    # test_travel, 2026-12-09: "Can't get attribute 'Pack' on <module '__main__'>")
    import eglink_pack
    eglink_pack.main(sys.argv[1:])
