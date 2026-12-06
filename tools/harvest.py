"""What Harvest's journal says: this player's rates, the stage-0 measurements, the path.

    python -I tools/harvest.py            everything below
    python -I tools/harvest.py rates [npc id]
                                          per source, each rate with its 95% Wilson interval
    python -I tools/harvest.py measure    the measurements built into the collector
    python -I tools/harvest.py path       the ground walked, per map
    python -I tools/harvest.py compare    its kills beside WowCompanion_Loot's kill log, and its
                                          creature rates beside Loot's tallies
                                          (tools/farm.py) for the same creatures
    python -I tools/harvest.py vendors [id]   what each vendor opened sells (id: an npc or an item)
    python -I tools/harvest.py stock [id]     each limited item's stock at every visit, and what that
                                          bounds its restock to (id: an npc or an item)
    python -I tools/harvest.py trainers [id]  what each trainer opened teaches (id: an npc or a spell)
    python -I tools/harvest.py handins [item] what each hand-in of one kind of item gives
    python -I tools/harvest.py vignettes [id] each vignette seen and where (id: a vignette, npc or object)
    python -I tools/harvest.py questgivers [id]  the quests each map offers, where their givers stand
                                          (id: a map or a quest)
    python -I tools/harvest.py offers [id]    the quests each giver's windows showed, offered or the
                                          player's (id: an npc, object or quest)
    python -I tools/harvest.py taxis [id]     the flight masters on each map (id: a map or a node)
    python -I tools/harvest.py pois [id]      the points of interest on each map (id: a map or a POI)
    python -I tools/harvest.py respawns [npc] each kill and the creatures of its ID first seen after
                                          it, nearer and nearer its spot, with the seconds between
    python -I tools/harvest.py edges [npc]    each creature's plate coming and going and interaction distances
                                          crossed, in yards from where its dialog opened, and how they spread
    python -I tools/harvest.py recipes [character]  the recipes each character knows per
                                          profession, its rank, and when each cooldown is ready
    python -I tools/harvest.py quests [character]   each character's completed quests and when,
                                          its level-ups, and its quest log as last read
    python -I tools/harvest.py reps [character]     each character's reputation standings, and
                                          when each reaction changed
    python -I tools/harvest.py check      lines no game could have written: a place off its map,
                                          a kill number used twice, a creature level outside
                                          1 to 63 (-1, a boss's, allowed);
                                          each listed, none dropped

It reads HarvestDB from the newest SavedVariables (written at a reload or logout), every
chunk kept there. tools/plan.py and tools/recipes.py read it too. A vendor's or trainer's
price is kept by the NPC's reaction to whoever read it, the highest seen being the least
discounted, never the newest. `measure` and `respawns` read the layer stretches (layered): cut
at each layer move, instance and group change. `respawns` goes by place: a GUID names a life,
never its spawn point (plan.md m3). IDs only: the journal holds no names (player/research/data-harvest/plan.md).

A creature's rate per kill is two steps (plan.md, 3.2), solo kills only:

    P(item per kill) = lootable / (lootable + empty)  x  corpses with the item / corpses opened

so a corpse left unopened is neutral and an empty one counts. The first step is over the
kills whose corpse the game answered for and whose tap was read (not another player's): a
corpse with loot is known without its tap and an empty one is not, so kills with the tap
unread would lean to "lootable". Its interval is the product of the two steps' Wilson
intervals, each at 97.5%, which holds 95% between them. In a group an unlootable corpse may
be another player's, so a group's rate is per opened corpse only, and reads high.

Not yet told apart: a quest item drops only while its objective is open, and which item an
objective asks for is in the quest data the cache reader will bring (stage 4); until then a
quest item's rate here is over every corpse, and reads low.
"""
import collections
import glob
import math
import os
import re
import sys
import time
from collections import Counter, defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import market  # noqa: E402

# a record's fields in its line, as addon/Harvest/Model.lua's FIELDS (the test compares them),
# in the schema Journal.lua writes now
SCHEMA = 27
FIELDS = {
    "kill": ["k", "npc", "group", "map", "x", "y", "late"],
    "corpse": ["k", "npc", "result", "by", "tap"],
    "loot": ["window", "source", "k", "group", "map", "x", "y", "copper", "items", "rank", "hid", "facing", "odd", "currencies", "taken",
             "area", "age"],
    "empty": ["window", "map", "x", "y", "rank", "source"],
    "variant": ["window", "source", "item", "suffix", "bonus"],
    "container": ["id", "copper", "items", "mixed", "busy"],
    "at": ["map", "x", "y", "as", "z", "ze", "area", "art"],
    "unit": ["via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "attack", "near", "tap", "them", "sex",
             "pvp", "uclass", "behind", "drunk", "ctype", "related", "quests", "combat", "target", "threat", "life"],
    "dialog": ["what", "source", "map", "x", "y", "life"],
    "edge": ["edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms", "alpha", "range", "tap", "combat", "target",
             "threat", "speed", "runspeed", "mine"],
    "life": ["life", "npc", "guid"],
    "soft": ["soft", "source", "life", "map", "x", "y", "facing", "arc", "reach", "near", "combat", "target", "threat"],
    "rungs": ["rows"],
    "gossip": ["source", "rows"],
    "object": ["source", "map", "x", "y"],
    "log": ["rows"],
    "done": ["base", "add", "drop"],
    "level": ["level"],
    "rep": ["base", "rows"],
    "layer": ["map", "x", "y"],
    "instance": ["type", "id", "difficulty"],
    "group": ["size", "raid"],
    "skill": ["line", "rank"],
    "encounter": ["id", "difficulty", "size", "won", "creatures"],
    "vendor": ["npc", "map", "x", "y", "hid", "rows", "reaction", "repair"],
    "trainer": ["npc", "map", "x", "y", "filtered", "hid", "rows", "reaction", "type"],
    "handin": ["quest", "source", "items", "currencies", "rewards", "choices", "coin", "xp", "spells", "skill"],
    "gain": ["xp", "rows", "pool", "rested"],
    "drunk": ["degree"],
    "turnin": ["quest", "xp", "coin"],
    "progress": ["quest", "objective", "have", "need", "map", "x", "y"],
    "refuse": ["quest", "error"],
    "balk": ["source", "error", "need", "map", "x", "y"],
    "questmap": ["map", "rows"],
    "craft": ["spell", "color", "line", "rank", "map", "x", "y"],
    "made": ["item", "quantity"],
    "offer": ["source", "window", "hid", "rows"],
    "vignette": ["vignette", "source", "type", "quest", "map", "x", "y"],
    "questline": ["map", "rows"],
    "taxi": ["map", "rows"],
    "flight": ["source", "node", "map", "x", "y", "rows"],
    "flew": ["node", "seconds", "map", "x", "y"],
    "jump": ["spell", "ago", "load", "from", "fx", "fy", "map", "x", "y"],
    "ride": ["inst", "rows"],
    "speed": ["run", "swim", "mounted", "ghost", "form"],
    "bound": ["source", "map", "x", "y", "area"],
    "poi": ["map", "rows"],
    "graveyard": ["map", "rows"],
    "events": ["events"],
    "recipes": ["line", "rank", "filtered", "rows"],
}
# a list's row values, as Model.lua's ROWS
ROWS = {
    "vendor": ["item", "price", "stack", "stock", "usable", "items", "currencies", "purchasable", "queststart"],
    "trainer": ["spell", "cost", "level", "rank", "state", "item"],
    "questline": ["quest", "line", "x", "y"],
    "offer": ["quest", "state", "trivial", "frequency", "repeatable"],
    "log": ["quest", "state", "objectives"],
    "rep": ["faction", "reaction", "standing"],
    "taxi": ["node", "x", "y", "faction", "known"],
    "poi": ["poi", "x", "y", "texture", "faction", "link"],
    "recipes": ["spell", "ready"],
    "gossip": ["option", "icon", "override"],
    "flight": ["node", "reach", "cost", "hops"],
    "ride": ["t", "x", "y"],
    "graveyard": ["graveyard", "poi", "x", "y", "selectable"],
    "entrance": ["instance", "poi", "x", "y"],  # schemas 17 to 24's (none written since)
    "gain": ["faction", "delta"],
    "questmap": ["quest", "x", "y", "type"],
    "rungs": ["spell", "min", "max"],
}
# An older schema's fields where they differ from FIELDS, as Model.lua's BEFORE (the test
# compares them): the chunks copied off the save are kept forever, and each chunk is read by
# the schema its session header names (none: 1). A kind no longer written (schema 1's "can",
# the m5 measurement's) reads as its kind alone. Schema 5 changed a meaning, not a field: a
# trainer's `filtered` no longer counts the used filter, so before it every list read filtered.
# Schema 6 added a kind (offer) and changed no older line. Schema 7 wrote the log line in place
# of quest (the item objectives open, "quest.objective" each, kept as its text) and added done,
# level, rep and layer. Schema 8 gave the at line the player's height (z, and its standard
# error ze, in yards: Height.lua). Schema 9 gave the unit line `attack`: whether the player could
# attack it (UnitCanAttack). Schema 10 dropped the back line (a GUID never lives again: Model.lua),
# added the instance and group lines (Company.lua: each change of instance, difficulty or group),
# and the header's instance ("none" in the open world), iid, difficulty and raid; and the skill
# line (Skills.lua: a profession's rank at each change); and the encounter line (Encounters.lua:
# each boss encounter's end, won or not, and its bosses' creature IDs); and loot's facing (a
# fishing catch's: the way the player faced at the cast, radians: Windows.lua). Schema 11 (the
# audit's missing records) gave unit near, tap, them, sex, pvp and uclass; loot odd; container
# busy; at area and art; handin rewards, choices, coin and xp; and added the empty, variant,
# gossip, object, balk, gain, progress, refuse, questmap, craft and made lines and the header's region.
# Schema 12 (the Fable audit) dropped unit cx, cy and cd (m19: ClosestUnitPosition never answered,
# 0 of 3,148), and gave unit behind (a plate's unit behind the camera) and the header
# nameplateShowEnemyMinus and nameplateShowOffscreen, and vendor and trainer reaction (the NPC's to
# the player: what its prices are for), gain pool and rested (the rested pool before and after), and
# kill late (made at the loot: a corpse we looted that no kill of ours named); loot currencies,
# taken (slots already taken), area (a catch's area IDs) and age (a cast's seconds to its window);
# unit drunk and the drunk line (the player's drunkenness, 0 to 3: a level read drunk may be wrong);
# the turnin line (a quest handed in, its experience and copper). Schema 13 added the edge line (Edges.lua:
# each plate's coming and going and each interaction distance crossed, with the player's place) and
# gave dialog life (the creature's life in the UI session, as its edges name it). Schema 16 gave the
# vendor line repair (CanMerchantRepair: whether the NPC repairs). Schema 17 (the 2026-12-04 audit)
# gave trainer type (C_Trainer.GetTrainerType: 0 general, 2 tradeskills, 3 pet, whose cost is
# training points) and a trainer row's item (a service whose tooltip is an item's), wrote no trainer
# list before its services load (every earlier visit began with an empty list, which is no list),
# and a trainer window's dialog line; unit ctype, related and quests (the quests its tooltip names);
# vendor rows purchasable and queststart; handin spells and skill; offer rows trivial, frequency and
# repeatable; gossip rows override; craft its place; the flight, graveyard and entrance lines; and
# wrote an empty window whose corpse the game's answer named as that corpse's kill window, nothing in it.
# Schema 18 added the header's events and the events line (Holidays.lua: the holidays on, by the game's
# calendar, {event ID: icon file ID}; unknown until the calendar answers) and changed no older line.
# Schema 19 gave unit and edge whether the creature was disturbed (below): a pulled creature's sighting
# is where it was dragged to, never where it stands, so only an undisturbed one places it.
UNIT3 = ["via", "npc", "level", "class", "reaction", "map", "x", "y"]
UNIT8 = ["via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "cx", "cy", "cd"]
QUEST6 = ["open"]
AT7 = ["map", "x", "y", "as"]
BACK9 = ["k", "npc"]
LOOT9 = ["window", "source", "k", "group", "map", "x", "y", "copper", "items", "rank", "hid"]
UNIT10 = ["via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "cx", "cy", "cd", "attack"]
HANDIN10 = ["quest", "source", "items", "currencies"]
AT10 = ["map", "x", "y", "as", "z", "ze"]
CONTAINER10 = ["id", "copper", "items", "mixed"]
LOOT10 = ["window", "source", "k", "group", "map", "x", "y", "copper", "items", "rank", "hid", "facing"]
BEFORE = {
    1: {"unit": ["via", "npc", "level", "class", "reaction", "health", "map", "x", "y"],
        "vendor": ["npc", "map", "x", "y", "filtered", "hid", "rows"], "quest": QUEST6, "at": AT7, "loot": LOOT9},
    2: {"unit": UNIT3, "vendor": ["npc", "map", "x", "y", "filtered", "hid", "rows"], "quest": QUEST6, "at": AT7, "loot": LOOT9},
    3: {"unit": UNIT3, "quest": QUEST6, "at": AT7, "loot": LOOT9},
    4: {"unit": UNIT8, "quest": QUEST6, "at": AT7, "back": BACK9, "loot": LOOT9},
    5: {"unit": UNIT8, "quest": QUEST6, "at": AT7, "back": BACK9, "loot": LOOT9},
    6: {"unit": UNIT8, "quest": QUEST6, "at": AT7, "back": BACK9, "loot": LOOT9},
    7: {"unit": UNIT8, "at": AT7, "back": BACK9, "loot": LOOT9},
    8: {"unit": UNIT8, "back": BACK9, "loot": LOOT9},
    9: {"back": BACK9, "loot": LOOT9},
}
# schema 11 changed these kinds: every older schema with no entry of its own for one had schema 10's
for _schema in range(1, 11):
    for _kind, _fields in {"unit": UNIT10, "loot": LOOT10, "container": CONTAINER10, "at": AT10, "handin": HANDIN10}.items():
        BEFORE.setdefault(_schema, {}).setdefault(_kind, _fields)
# schema 12 changed these: every older schema with no entry of its own for one had schema 11's
CHANGED12 = {
    "unit": UNIT10 + ["near", "tap", "them", "sex", "pvp", "uclass"],
    "vendor": ["npc", "map", "x", "y", "hid", "rows"],
    "trainer": ["npc", "map", "x", "y", "filtered", "hid", "rows"],
    "gain": ["xp", "rows"],
    "kill": ["k", "npc", "group", "map", "x", "y"],
    "loot": LOOT10 + ["odd"],
}
for _schema in range(1, 12):
    for _kind, _fields in CHANGED12.items():
        BEFORE.setdefault(_schema, {}).setdefault(_kind, _fields)
# schema 13 changed the dialog line: every older schema had schema 12's
for _schema in range(1, 13):
    BEFORE.setdefault(_schema, {}).setdefault("dialog", ["what", "source", "map", "x", "y"])
# schema 14 changed the edge line (schema 13 wrote it first)
BEFORE.setdefault(13, {})["edge"] = ["edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms"]
# schema 16 gave the vendor line repair (CanMerchantRepair): every older schema had schema 15's
for _schema in range(1, 16):
    BEFORE.setdefault(_schema, {}).setdefault("vendor", ["npc", "map", "x", "y", "hid", "rows", "reaction"])
# schema 17 changed these: every older schema with no entry of its own for one had schema 16's
CHANGED17 = {
    "unit": ["via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "attack", "near", "tap", "them", "sex",
             "pvp", "uclass", "behind", "drunk"],
    "trainer": ["npc", "map", "x", "y", "filtered", "hid", "rows", "reaction"],
    "handin": ["quest", "source", "items", "currencies", "rewards", "choices", "coin", "xp"],
    "craft": ["spell", "color", "line", "rank"],
}
for _schema in range(1, 17):
    for _kind, _fields in CHANGED17.items():
        BEFORE.setdefault(_schema, {}).setdefault(_kind, _fields)
# schema 19 gave unit and edge whether the creature was disturbed: combat (UnitAffectingCombat), target
# (it had one), threat (the player's UnitThreatSituation on it, -1 off its threat list), and edge tap;
# every older schema with no entry of its own had schema 18's
for _schema in range(1, 19):
    BEFORE.setdefault(_schema, {}).setdefault("unit", CHANGED17["unit"] + ["ctype", "related", "quests"])
    BEFORE.setdefault(_schema, {}).setdefault("edge", ["edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms",
                                                       "alpha", "range"])
# schema 20 gave unit its life (Edges.lua's number, when its plate had shown); every older schema with no
# entry of its own had schema 19's
for _schema in range(1, 20):
    BEFORE.setdefault(_schema, {}).setdefault("unit", CHANGED17["unit"] + ["ctype", "related", "quests", "combat", "target",
                                                                           "threat"])
# schema 21 gave edge the creature's speed and runspeed (GetUnitSpeed, yards a second); every older
# schema with no entry of its own had schema 20's
for _schema in range(1, 21):
    BEFORE.setdefault(_schema, {}).setdefault("edge", ["edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms",
                                                       "alpha", "range", "tap", "combat", "target", "threat"])
# schema 22 gave edge mine (the player's target or a soft target); every older schema with no entry of
# its own had schema 21's
for _schema in range(1, 22):
    BEFORE.setdefault(_schema, {}).setdefault("edge", ["edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms",
                                                       "alpha", "range", "tap", "combat", "target", "threat", "speed", "runspeed"])
# schema 26 gave empty its source (what the cast was aimed at); every older schema with no entry of its own
# had schema 25's
for _schema in range(1, 26):
    BEFORE.setdefault(_schema, {}).setdefault("empty", ["window", "map", "x", "y", "rank"])
# schema 27 read the variant line's suffix and bonus from the link's fields by their places: the schemas
# before it that wrote the line (11 to 26) read them shifted (empty fields dropped), kept under other names
for _schema in range(11, 27):
    BEFORE.setdefault(_schema, {})["variant"] = ["window", "source", "item", "shiftedSuffix", "shiftedBonus"]
# schema 25 wrote no entrance line (its reader answered nothing on Forever): the schemas that wrote it keep it
for _schema in range(17, 25):
    BEFORE.setdefault(_schema, {})["entrance"] = ["map", "rows"]
HEADERS = {"session", "count"}  # key=value lines
WORDS = {"result", "by", "window", "via", "class", "what", "as", "open", "state", "error", "edge", "guid", "soft"}  # kept as text
FLAGS = {"tap", "mixed", "filtered", "usable", "repair", "known", "dead", "base", "attack", "raid", "won", "busy", "pvp", "behind", "late", "loading",
         "purchasable", "queststart", "related", "trivial", "repeatable", "selectable", "combat", "target", "mine",
         "mounted", "ghost"}
TABLES = {"items", "currencies", "rewards", "choices", "range", "events"}  # {id: n}, empty for "-"
LISTS = {"add", "drop", "objectives", "creatures", "area", "bonus", "shiftedBonus", "quests", "spells", "hops"}  # numbers joined by "," (a row's by "+"), empty for "-"
SOURCES = {"n": "npc", "o": "object", "i": "item"}
Z95, Z975 = 1.959964, 2.241403


def number(text):
    try:
        return int(text)
    except ValueError:
        try:
            return float(text)
        except ValueError:
            return text


def value(name, word, pair=":", sep=",", schema=SCHEMA):
    """One field's word as its value; None for "-" (not known); a table empty for "." (known to
    hold nothing; before schema 12 "-" was both, read as empty); a list (text its writer joined)
    empty for "-", which its writers give for none."""
    empty = word == "." or (word == "-" and schema < 12)
    if name in TABLES:
        return {} if empty else None if word == "-" else {int(i): int(n) for i, n in (p.split(pair) for p in word.split(sep))}
    if name in LISTS:
        return [] if word == "-" else [int(n) for n in re.split("[,+]", word)]
    if word == "-":
        return None
    if name in FLAGS:
        return word == "1"
    if name in WORDS:
        return word
    return number(word)


def parse_line(line, schema=SCHEMA):
    """One journal line of a chunk in `schema` as a record: its `dt`, `kind` and fields; None
    for an unknown value."""
    dt, kind, *words = line.split(" ")
    rec = {"dt": number(dt), "kind": kind}
    if kind in HEADERS:
        for word in words:
            key, _, v = word.partition("=")
            if key in TABLES:
                rec[key] = value(key, v)  # only schema 18 on writes one
                continue
            rec[key] = None if v == "-" else int(v) if v.lstrip("-").isdigit() else v
        return rec
    fields = BEFORE.get(schema, {}).get(kind) or FIELDS.get(kind, [])
    for name, word in zip(fields, words):
        if name == "source":
            rec["src"], rec["id"] = (None, None) if word == "-" else (SOURCES[word[0]], int(word[1:]))
        elif name == "rows":
            rec[name] = [] if word == "." or (word == "-" and schema < 12) else None if word == "-" else [
                {n: value(n, w, "*", "+", schema=schema) for n, w in zip(ROWS[kind], row.split("/"))} for row in word.split(",")]
        else:
            rec[name] = value(name, word, schema=schema)
    return rec


def records(chunks):
    """Every record of the chunks, in order, each with `at` (the server's time) when its
    chunk's header gives one."""
    out = []
    for text in chunks:
        began, schema = None, 1
        for line in text.split("\n"):
            if not line:
                continue
            rec = parse_line(line, schema)
            if rec["kind"] == "session":
                began, schema = rec.get("time"), rec.get("schema") or 1
            rec["at"] = began + rec["dt"] if began is not None else None
            out.append(rec)
    return out


def store(db):
    """The folder the companion copies the journal's chunks into (src/harvest.rs)."""
    return os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "harvest", str(db.get("install")))


def journal():
    """(HarvestDB as Python, its chunks in order) from the newest save: the chunks the
    companion copied (src/harvest.rs, %LOCALAPPDATA%\\wow-companion\\harvest\\<install>),
    and the save's own not copied yet; (None, []) without a save."""
    text = market.saved("Harvest")
    at = text.find("HarvestDB = {") if text else -1
    if at < 0:
        return None, []
    db = market.lua_table(text, text.index("{", at))
    chunks = db.get("chunks") or {}
    if isinstance(chunks, list):
        chunks = dict(enumerate(chunks, 1))
    folder = store(db)
    for name in os.listdir(folder) if os.path.isdir(folder) else []:
        if name.endswith(".txt") and name[:-4].isdigit():
            chunks.setdefault(int(name[:-4]), open(os.path.join(folder, name), encoding="utf-8", newline="").read())
    return db, [chunks[k] for k in sorted(chunks)]


def read():
    """Every record of the journal, in order ([] without one)."""
    return records(journal()[1])


def lists(recs, kind, key, money):
    """Each NPC's vendor or trainer list by its records: {npc: {row[key]: row}}, each row
    with `at`, when it was last seen. A list with nothing left out (and, for a trainer, its
    available and unavailable services both shown) is the whole list and replaces what the NPC had; any other only adds and
    updates rows, since what it lacks proves nothing (Errands' Sellers.lua keeps its index
    by the same rule). A vendor's old `filtered` flag is ignored: Forever's merchant window
    has none, and the API's answer marked every list (2026-12-02).
    A price falls with the buyer's standing with the NPC (the Fable audit's 1), so each row's
    `money` field (price, cost) is by reaction: `<money>s` {reaction: copper} over every list
    of the NPC (None: not told; a list before schema 12 takes the reaction of a sighting of the
    NPC earlier in its session, the same reading), and `<money>` the highest of them, the least
    discounted seen, never the newest."""
    out, by, react = {}, {}, {}
    for rec in recs:
        if rec["kind"] == "session":
            react = {}
        elif rec["kind"] == "unit" and rec.get("reaction") is not None:
            react[rec["npc"]] = rec["reaction"]
        if rec["kind"] != kind:
            continue
        reaction = rec.get("reaction")
        if reaction is None:
            reaction = react.get(rec["npc"])
        whole = rec["hid"] is None and (kind == "vendor" or rec["filtered"] is False)
        rows = {} if whole else out.get(rec["npc"], {})
        for row in rec["rows"]:
            seen = by.setdefault((rec["npc"], row[key]), {})
            seen[reaction] = row[money]
            rows[row[key]] = dict(row, at=rec["at"], **{money + "s": dict(seen), money: max(seen.values())})
        out[rec["npc"]] = rows
    return out


def reactions(recs):
    """{(character, npc): reaction} each NPC's reaction to each character (the session header's
    `character`), the newest the journal holds: a vendor's or trainer's list, or a sighting."""
    out, who = {}, None
    for rec in recs:
        if rec["kind"] == "session":
            who = rec.get("character")
        elif rec["kind"] in ("vendor", "trainer", "unit") and rec.get("reaction") is not None:
            out[(who, rec.get("npc"))] = rec["reaction"]
    return out


def vendors(recs):
    """What each vendor sells: {npc: {item: row}}, a row's price in copper for its stack,
    stock -1 for unlimited, and its extended cost (items, currencies: {id: n})."""
    return lists(recs, "vendor", "item", "price")


def trainers(recs):
    """What each trainer teaches: {npc: {spell: row}}, a row's cost in copper, the level and
    skill rank it needs and its state (available, unavailable). Rows of services already
    known ("used") are wrong in this game (player/research/data-harvest/fields.md) and left out."""
    return {npc: {s: r for s, r in rows.items() if r["state"] != "used"}
            for npc, rows in lists(recs, "trainer", "spell", "cost").items()}


def handins(recs):
    """What a hand-in of one kind of item gives: {item: {"n": how many it asks, "currencies":
    {id: n}, "quest", "at"}}, the newest offer for each item."""
    out = {}
    for rec in recs:
        if rec["kind"] == "handin" and len(rec["items"] or {}) == 1:
            (item, n), = rec["items"].items()
            out[item] = {"n": n, "currencies": rec["currencies"], "quest": rec["quest"], "at": rec["at"]}
    return out


def offers(recs):
    """The quests each giver's windows showed: {(src, id): {quest: {"state", "window", "at"}}},
    each quest as last seen. Rows only add: a list is what this character was offered then
    (quests done or out of reach are not in it), not all the giver has."""
    out = defaultdict(dict)
    for rec in recs:
        if rec["kind"] == "offer" and rec["src"]:
            for row in rec["rows"]:
                out[(rec["src"], rec["id"])][row["quest"]] = {"state": row["state"], "window": rec["window"], "at": rec["at"]}
    return dict(out)


def maps(recs, kind, key):
    """A per-map list's rows ever seen: {map: {row[key]: row}}, each row as last seen, with
    `at`. Rows only add: what a list lacks is what this character was offered then (quests
    done, a node unknown), not what the map holds."""
    out = defaultdict(dict)
    for rec in recs:
        if rec["kind"] == kind:
            for row in rec["rows"]:
                out[rec["map"]][row[key]] = dict(row, at=rec["at"])
    return dict(out)


def vignettes(recs):
    """Each vignette ID seen: {vignette: {"src", "id", "type", "quest", "places": [(map, x, y, at)]}},
    one place per instance the game listed in a session."""
    out = {}
    for rec in recs:
        if rec["kind"] == "vignette":
            v = out.setdefault(rec["vignette"], {"places": []})
            v.update(src=rec["src"], id=rec["id"], type=rec["type"], quest=rec["quest"])
            v["places"].append((rec["map"], rec["x"], rec["y"], rec["at"]))
    return out


def wilson(k, n, z=Z95):
    """The Wilson score interval of k hits in n trials, or None with no trial."""
    if n == 0:
        return None
    centre = (k + z * z / 2) / (n + z * z)
    half = z * math.sqrt(k * (n - k) / n + z * z / 4) / (n + z * z)
    return max(0.0, centre - half), min(1.0, centre + half)


def pct(k, n, z=Z95):
    lo, hi = wilson(k, n, z)
    return "%d/%d = %.1f%% [%.1f-%.1f%%]" % (k, n, 100 * k / n, 100 * lo, 100 * hi)


class Tally:
    """Windows of one source: how many, their coin, and per item the windows it was in, the
    total and the stacks."""

    def __init__(self):
        self.n = self.copper = self.mixed = 0
        self.items = defaultdict(lambda: [0, 0, Counter()])

    def add(self, rec, items=True):
        self.n += 1
        self.copper += rec.get("copper") or 0
        for item, q in (rec["items"] if items else {}).items():
            r = self.items[item]
            r[0], r[1] = r[0] + 1, r[1] + q
            r[2][q] += 1


class Creature:
    def __init__(self):
        self.kills = 0
        self.results = Counter()  # the corpses' last word, and "unsaid"
        self.had, self.none = 0, 0  # the first step's lootable and empty: tap read, not denied
        self.opened = Tally()
        # lootable corpses no kill window of ours recorded, and of them the skinned: each was
        # emptied unrecorded (an empty window before schema 17 named no corpse), so none is in
        # `opened`, neither its contents nor its being empty
        self.unopened, self.skinned = 0, 0


def facts(recs):
    """The journal's counts: creatures per bucket ("solo", "group"), every other kind of
    window per source, and how many windows were left out for a hidden slot."""
    kills, last = {}, {}
    for rec in recs:
        if rec["kind"] == "kill":
            kills[rec["k"]] = rec
        elif rec["kind"] == "corpse":
            last[rec["k"]] = rec
    opened, skinned = set(), set()
    for rec in recs:
        if rec["kind"] == "loot" and rec.get("k") is not None:
            (opened if rec["window"] == "kill" else skinned if rec["window"] == "skin" else set()).add(rec["k"])
    creatures = {"solo": defaultdict(Creature), "group": defaultdict(Creature)}
    for k, kill in kills.items():
        c = creatures["solo" if kill["group"] == 0 else "group"][kill["npc"]]
        c.kills += 1
        corpse = last.get(k)
        c.results[corpse["result"] if corpse else "unsaid"] += 1
        if corpse and corpse["tap"] is False:
            c.had += corpse["result"] == "lootable"
            c.none += corpse["result"] == "empty"
        if corpse and corpse["result"] == "lootable" and k not in opened:
            c.unopened += 1
            c.skinned += k in skinned
    other, hidden = defaultdict(Tally), 0
    for rec in recs:
        if rec["kind"] == "container":
            # several opened at once: the coin is each one's own, the items nobody's
            t = other[("container", "item", rec["id"])]
            t.add(rec, items=not rec["mixed"])
            t.mixed += bool(rec["mixed"])
        elif rec["kind"] == "loot":
            if rec["hid"]:
                hidden += 1
            elif rec["window"] == "kill" and rec["src"] == "npc":
                creatures["solo" if rec["group"] == 0 else "group"][rec["id"]].opened.add(rec)
            elif rec["window"] == "fish":
                # by the catch's area IDs where the line has them (schema 12), else its map
                where = rec.get("area")
                other[("fish", "area", ",".join(map(str, where))) if where else ("fish", "map", rec["map"])].add(rec)
            elif rec["src"]:
                other[(rec["window"], rec["src"], rec["id"])].add(rec)
            else:
                other[(rec["window"], "unnamed", None)].add(rec)
    return creatures, other, hidden


def item_lines(tally, first=None):
    """One line per item of a tally, most windows first; `first` is the first step's (had, of)."""
    out = []
    for item, (n, q, stacks) in sorted(tally.items.items(), key=lambda e: (-e[1][0], e[0])):
        line = "    item %d: %s of its windows" % (item, pct(n, tally.n))
        if first and sum(first):
            a, b = wilson(first[0], sum(first), Z975), wilson(n, tally.n, Z975)
            line += "; per kill %.1f%% [%.1f-%.1f%%]" % (100 * first[0] / sum(first) * n / tally.n, 100 * a[0] * b[0], 100 * a[1] * b[1])
        out.append(line + "; %d in all (%s)" % (q, " ".join("%dx%d" % (s, t) for s, t in sorted(stacks.items()))))
    return out


def print_rates(recs, only=None):
    creatures, other, hidden = facts(recs)
    for bucket in ("solo", "group"):
        for npc, c in sorted(creatures[bucket].items(), key=lambda e: (-e[1].kills, e[0])):
            if only and npc != only:
                continue
            r = c.results
            print("npc %d %s: kills %d | corpses lootable %d empty %d tagged %d unknown %d not said yet %d | opened %d" % (
                npc, bucket, c.kills, r["lootable"], r["empty"], r["tagged"], r["unknown"], r["unsaid"], c.opened.n))
            if c.unopened:
                print("    lootable and never opened on record: %d (%d of them skinned, so emptied unrecorded): left out of the rates" % (
                    c.unopened, c.skinned))
            first = None
            if bucket == "solo":
                first = (c.had, c.none)
                print("    held loot: %s" % (pct(c.had, c.had + c.none) if sum(first) else "no corpse answered for with its tap read"))
            if c.opened.n:
                print("    %s a corpse opened" % game.money(c.opened.copper / c.opened.n))
                for line in item_lines(c.opened, first):
                    print(line)
    for (window, src, ident), t in sorted(other.items(), key=lambda e: (e[0][0], -e[1].n, str(e[0][2]))):
        if only:
            continue
        mixed = ", %d with their items mixed (coin only)" % t.mixed if t.mixed else ""
        print("%s %s %s: %d windows%s, %s each" % (window, src, ident, t.n, mixed, game.money(t.copper / t.n)))
        of = Tally()
        of.n, of.items = t.n - t.mixed, t.items
        for line in item_lines(of):
            print(line)
    if hidden and not only:
        print("left out: %d window sources with a slot the game hid" % hidden)


def counts(recs):
    total = Counter()
    for rec in recs:
        if rec["kind"] == "count":
            for key, n in rec.items():
                if key not in ("dt", "kind", "at") and isinstance(n, int):
                    total[key] += n
    return total


def print_measure(recs):
    total = counts(recs)

    print("m10 how far off a creature's nameplate comes and goes, and where its interaction distances are crossed")
    print("    (Edges.lua), against where its dialog opened (`edges` lists each creature):")
    print_edge_summary(edge_stats(edges(recs), map_yards() if any(r["kind"] == "edge" for r in recs) else {}))
    print("    the player's nameplate settings, read at each session:")
    for name in ("nameplateMaxDistance", "nameplateShowAll", "nameplateShowEnemies", "nameplateShowFriendlyNpcs",
                 "nameplateShowEnemyMinus", "nameplateShowOffscreen"):
        values = sorted({str(rec.get(name)) for rec in recs if rec["kind"] == "session"})
        print("      %s: %s" % (name, ", ".join(values) or "no session yet"))
    behind = Counter(rec["behind"] for rec in recs if rec["kind"] == "unit" and rec["via"] == "plate" and "behind" in rec)
    print("    a plate's unit behind the camera as its plate came (schema 12; the Fable audit's 4: whether a unit")
    print("    off the screen gets one): %d behind, %d in front, %d not told" % (behind[True], behind[False], behind[None]))
    for m, what in ((15, "vignette lists"), (16, "available quest lines"), (17, "flight master lists"), (18, "area POI lists")):
        print("m%d %s: %d read, %d holding any" % (m, what, total["m%d.calls" % m], total["m%d.some" % m]))
        if m == 17:
            print("      looks at a map said to show none: %d" % total["m17.unshown"])
    print("m20 GetAllCompletedQuestIDs: of %d quests turned in, %d in the set at the next read, %d flagged by"
          " IsQuestFlaggedCompleted then; reads that answered nothing: %d" % (
              total["m20.turnin"], total["m20.set"], total["m20.flag"], total["done.none"]))
    dropped = [q for r in recs if r["kind"] == "done" for q in r["drop"]]
    again = repeatable(recs)
    bad = bad_drops(recs, again or set())
    print("    quests that left a completed set: %d; %s" % (len(dropped), (
        "none of them" if not bad else "%d of them never seen offered again (Harvest's offer rows), each a set read"
        " before the game had loaded it: %s" % (len(bad), " ".join(map(str, bad)))) if again is not None else
        "which were repeatable is unknown (no offer line carries the game's repeatable flag yet)"))
    print("m25 logins whose set grew from PLAYER_ENTERING_WORLD to the first QUEST_LOG_UPDATE after it: %d of %d" % (
        total["m25.grew"], total["m25.logins"]))
    print("m24 reputation list: collapsed headers met (one a header a read): %d; reads with no faction (not loaded): %d" % (
        total["rep.collapsed"], total["rep.none"]))
    print("layer moves (SHARD_TRANSFER): %d, in %d layer stretches" % (
        sum(r["kind"] == "layer" for r in recs), max(layered(recs), default=0)))
    print("the path's height: each at record's fix taken (free) or why not, a session a line:")
    sessions = path_tracking(recs)
    for began, who, c in sessions:
        n = sum(c.values())
        print("      %s %s: %d records, %s; %d heights read" % (
            time.strftime("%m-%d %H:%M", time.localtime(began)) if began else "?", who or "-", n,
            ", ".join("%s %d (%.0f%%)" % (k, v, 100.0 * v / n) for k, v in c.most_common() if k != "height"), c["height"]))
    if not sessions:
        print("      no session with heights counted yet (Harvest before schema 8)")
    print("read sites (reads, hidden by the game):")
    # a measurement's counts are "mNN.<...>", answered ones' too in older chunks; the path's are above
    for key in sorted(k for k in total if not k.endswith("!") and not re.match(r"m\d+\.|path\.", k)):
        print("      %-18s %8d %8d" % (key, total[key], total[key + "!"]))


def path_tracking(recs):
    """[(session's start time, character, Counter)]: per session (a login, reload or Record turned on,
    with the chunks that continue it), its at records by what Height.lua said ("free": a fix started;
    "fight", "dungeonnav", "unplaced"... why none could), and "height": the fixes that gave one.
    Sessions that counted none are left out."""
    out, cur = [], None
    for rec in recs:
        if rec["kind"] == "session" and rec.get("start") != "chunk":
            cur = (rec.get("time"), rec.get("character"), Counter())
            out.append(cur)
        elif rec["kind"] == "count" and cur:
            for key, n in rec.items():
                if isinstance(n, int) and key.startswith("path."):
                    cur[2][key[5:]] += n
                elif key == "height" and isinstance(n, int):
                    cur[2]["height"] += n
    return [s for s in out if s[2]]


def repeatable(recs):
    """The quests the game said a giver offers again (an offer row's repeatable flag or a
    frequency, Harvest's own offer lines since schema 17); None while no offer line carries them."""
    rows = [row for r in recs if r["kind"] == "offer" for row in r["rows"]
            if row.get("repeatable") is not None or row.get("frequency") is not None]
    if not rows:
        return None
    return {row["quest"] for row in rows if row.get("repeatable") or (row.get("frequency") or 0) > 0}


def bad_drops(recs, again):
    """The quests a done line dropped that are not in `again` (repeatable): a completed flag is
    taken off only to offer a quest again, so each is a set read before the game loaded it."""
    return sorted(q for r in recs if r["kind"] == "done" for q in r["drop"] if q not in again)


def map_yards():
    """{uiMapID: (width, height) in yards} for each map drawn whole from one world region
    (UiMapAssignment, UiMin 0,0 to UiMax 1,1: every zone, city and battleground of
    Forever's; Azeroth is drawn from two). The map's x runs along world Y (Region_1 to
    Region_4), its y along world X (Region_0 to Region_3)."""
    import gamedata
    rows = gamedata.by(gamedata.table("UiMapAssignment"), "UiMapID")
    out = {}
    for ui, assigned in rows.items():
        a = assigned[0]
        whole = [float(a[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")] == [0, 0, 1, 1]
        if len(assigned) == 1 and whole:
            r = [float(a["Region_%d" % i]) for i in range(6)]
            out[int(ui)] = (r[4] - r[1], r[3] - r[0])
    return out


def edges(recs):
    """Each creature's life with both a dialog spot and edges (Edges.lua): {life: {"npc", "spots": [(map,
    x, y, z)], "edges": [edge record with "z" and "reach"]}}, life its GUID where a life line named one
    (schema 15: one GUID across reloads is one life), else (UI session, number): a life is numbered
    within a UI session (a login or reload begins one; a chunk or Record turned on continues it). A
    dialog's spot is where the player stood as the creature's window opened. z is the height of the path's
    last point on that map in the UI session (the path writes one at most 5 thousandths of the map
    apart, so it is the player's height up to there), None where the path had none; reach the
    session header's nameplateMaxDistance; each edge's "rungs" the spells' ranges as the last rungs
    record before it gave them, {spell: (min, max)}."""
    session, z, reach, rungs, guids = 0, {}, None, {}, {}
    spots, lines, npcs = defaultdict(list), defaultdict(list), {}

    def life(n):
        return guids.get((session, n), (session, n))
    for rec in recs:
        kind = rec["kind"]
        if kind == "session":
            if rec.get("start") in ("login", "reload"):
                session, z = session + 1, {}
            reach = rec.get("nameplateMaxDistance")
        elif kind == "life" and rec["life"] is not None and rec["guid"] is not None:
            guids[(session, rec["life"])] = rec["guid"]
        elif kind == "at" and rec.get("z") is not None:
            z[rec["map"]] = rec["z"]
        elif kind == "rungs" and rec["rows"] is not None:
            rungs = {r["spell"]: (r["min"], r["max"]) for r in rec["rows"]}
        elif kind == "dialog" and rec.get("life") is not None and rec["src"] == "npc" and rec["x"] is not None:
            spots[life(rec["life"])].append((rec["map"], rec["x"], rec["y"], z.get(rec["map"])))
        elif kind == "edge" and rec["life"] is not None:
            lines[life(rec["life"])].append(dict(rec, z=z.get(rec["map"]), reach=reach, rungs=rungs))
            npcs[life(rec["life"])] = rec["npc"]
    return {key: {"npc": npcs[key], "spots": spots[key], "edges": lines[key]} for key in spots if key in lines}


def edge_stats(found, size):
    """What the edges say against their creature's dialog spot (the first), in yards by `size`
    (map_yards): {"in", "out": [(2D, 3D or None)] of the plate edges read as reach (not dead, not in a
    loading screen, out of every interaction distance: near 0); "near": {bit: [(2D, 3D)]} of each
    interaction distance crossed (its bit changed); "rung": {(spell, min, max): [(2D, 3D)]} of each
    spell range crossed (its answer changed between two edges of the life); "outs": Counter of every plate's going by what the
    game told of it ("dead", "loading", "within" an interaction distance, "unread": the unit already gone
    or a fight, "reach": none of those); "reach": the nameplateMaxDistance values; "unplaced": edges
    on another map than the spot or one whose size is unknown}."""
    out = {"in": [], "out": [], "near": defaultdict(list), "rung": defaultdict(list), "outs": Counter(), "reach": set(), "unplaced": 0}
    for life in found.values():
        sm, sx, sy, sz = life["spots"][0]
        last, ranges = None, None
        for e in life["edges"]:
            if e["edge"] == "out":
                out["outs"]["dead" if e["dead"] else "loading" if e["loading"] else "unread" if e["near"] is None else
                            "within" if e["near"] else "reach"] += 1
            w, h = size.get(e["map"], (None, None))
            if e["map"] != sm or not w or e["x"] is None:
                out["unplaced"] += 1
                last = e["near"] if e["edge"] != "out" else None
                ranges = e.get("range") if e["edge"] != "out" else None
                continue
            flat = math.hypot((e["x"] - sx) * w / 1000, (e["y"] - sy) * h / 1000)
            d = (flat, math.hypot(flat, e["z"] - sz) if e["z"] is not None and sz is not None else None)
            if e["edge"] in ("in", "out") and not e["dead"] and not e["loading"] and e["near"] == 0:
                out[e["edge"]].append(d)
                if e["reach"] is not None:
                    out["reach"].add(e["reach"])
            elif e["edge"] == "near" and last is not None:
                for bit in (1, 2, 4, 8):
                    if (last ^ e["near"]) & bit:
                        out["near"][bit].append(d)
            if e.get("range") is not None and ranges is not None:
                for spell, now in e["range"].items():
                    if spell in ranges and ranges[spell] != now and spell in e["rungs"]:
                        out["rung"][(spell,) + tuple(e["rungs"][spell])].append(d)
            last = e["near"] if e["edge"] != "out" else None
            ranges = e.get("range") if e["edge"] != "out" else None
    return out


def spread(ds):
    """n, mean, standard deviation, least and most of distances; None for none."""
    if not ds:
        return None
    mean = sum(ds) / len(ds)
    sd = math.sqrt(sum((d - mean) ** 2 for d in ds) / (len(ds) - 1)) if len(ds) > 1 else 0.0
    return len(ds), mean, sd, min(ds), max(ds)


def print_spread(label, pairs):
    for dim, ds in (("2D", [p[0] for p in pairs]), ("3D", [p[1] for p in pairs if p[1] is not None])):
        s = spread(ds)
        print("      %-34s %s %s" % (label, dim, "none" if not s else "%d: %.1f yd, sd %.1f, %.1f to %.1f" % s))


def print_edge_summary(st):
    print("      the plates' reach in the session headers: %s" % (", ".join(map(str, sorted(st["reach"], key=str))) or "none read"))
    print_spread("a plate coming, read as reach", st["in"])
    print_spread("a plate going, read as reach", st["out"])
    for bit in sorted(st["near"]):
        print_spread("interaction distance %d crossed" % (bit.bit_length()), st["near"][bit])
    for spell, lo, hi in sorted(st["rung"], key=lambda k: (k[2], k[1], k[0])):
        print_spread("spell %d's range (%g-%g yd) crossed" % (spell, lo, hi), st["rung"][(spell, lo, hi)])
    n = sum(st["outs"].values())
    print("      plates gone: %d; %s" % (n, ", ".join("%s %d (%.0f%%)" % (k, v, 100.0 * v / n) for k, v in st["outs"].most_common()) or "none"))
    print("      edges on another map than the dialog's, or on a map of unknown size: %d" % st["unplaced"])


def print_edges(recs, only=None):
    found = {k: v for k, v in edges(recs).items() if only in (None, v["npc"])}
    size = map_yards() if found else {}
    if not found:
        print("no creature with both a dialog and edges yet" + ("" if only is None else " of npc %d" % only))
        return
    print("each creature's edges (Edges.lua), against where the player stood as its dialog opened: in or out (its plate),")
    print("near (an interaction distance crossed: the bits after), its yards off in 2D (and 3D by the path's height),")
    print("and what the game told: dead, loading, the interaction distances it was within (near bits)")
    for life, c in sorted(found.items(), key=lambda kv: str(kv[0])):
        m, x, y, _ = c["spots"][0]
        w, h = size.get(m, (None, None))
        named = life if isinstance(life, str) else "UI session %d, life %d" % life
        print("npc %d (%s): dialog on map %d at %s, %d dialogs" % (c["npc"], named, m, spot(x, y), len(c["spots"])))
        for e in c["edges"]:
            if e["map"] == m and w and e["x"] is not None:
                flat = math.hypot((e["x"] - x) * w / 1000, (e["y"] - y) * h / 1000)
                off = "%.1f yd" % flat
            else:
                off = "map %s" % e["map"]
            within = sorted(s for s, v in (e.get("range") or {}).items() if v)
            print("    %s %-5s %-9s near %s%s%s%s%s" % (
                time.strftime("%H:%M:%S", time.localtime(e["at"])) if e["at"] else "?", e["edge"], off,
                "-" if e["near"] is None else e["near"], "" if e.get("range") is None else " within " + (",".join(map(str, within)) or "none"),
                "" if e.get("alpha") is None else " alpha %.2f" % e["alpha"], " dead" if e["dead"] else "", " loading" if e["loading"] else ""))
    print()
    print_edge_summary(edge_stats(found, size))


def print_path(recs):
    maps = defaultdict(lambda: {"n": 0, "xs": [], "ys": [], "zs": [], "walked": 0.0, "as": Counter()})
    before = None
    for rec in recs:
        if rec["kind"] == "session":
            before = None  # a new session: no step from the last one's end
        if rec["kind"] != "at":
            continue
        m = maps[rec["map"]]
        m["n"] += 1
        m["as"][rec["as"] or "on foot"] += 1
        if rec.get("z") is not None:
            m["zs"].append(rec["z"])
        if rec["x"] is not None:
            m["xs"].append(rec["x"])
            m["ys"].append(rec["y"])
            if before and before["map"] == rec["map"] and before["x"] is not None:
                m["walked"] += math.hypot(rec["x"] - before["x"], rec["y"] - before["y"])
        before = rec
    if not maps:
        print("no ground walked yet")
    for where, m in sorted(maps.items(), key=lambda e: -e[1]["n"]):
        extent = "x %.1f-%.1f%%, y %.1f-%.1f%%" % (min(m["xs"]) / 10, max(m["xs"]) / 10, min(m["ys"]) / 10, max(m["ys"]) / 10) if m["xs"] else "no position given there"
        height = ", %d with a height (%.1f to %.1f yd)" % (len(m["zs"]), min(m["zs"]), max(m["zs"])) if m["zs"] else ""
        print("map %s: %d breadcrumbs (%s)%s, %s, path %.1f%% of the map's width" % (
            where, m["n"], ", ".join("%s %d" % e for e in sorted(m["as"].items())), height, extent, m["walked"] / 10))


def print_compare(recs):
    """Loot's kills since the journal's first record, from its kill log, beside the
    journal's (equal while Loot is fed by Harvest alone); and each item's share of the
    corpses opened, the journal's beside Loot's over all its time (its item tallies
    carry no times), quest items from its quest tally."""
    text = market.saved("WowCompanion_Loot")
    at = text.find("WowCompanionLootDB = {") if text else -1
    if at < 0:
        print("no WowCompanion_Loot save to compare with")
        return
    db = market.lua_table(text, text.index("{", at))
    mobs = db.get("mobs") or {}
    since = min((r["at"] for r in recs if r["at"] is not None), default=None)
    logged = Counter()
    for line in (db.get("log") or {}).values() if isinstance(db.get("log"), dict) else db.get("log") or []:
        t, npc, _ = line.split(" ")
        if since is not None and int(t) >= since:
            logged[int(npc)] += 1
    creatures, _, _ = facts(recs)
    journal_kills = {npc: c.kills for npc, c in creatures["solo"].items()}
    for npc, c in creatures.get("group", {}).items():
        journal_kills[npc] = journal_kills.get(npc, 0) + c.kills
    differ = {npc for npc in set(journal_kills) | set(logged) if journal_kills.get(npc, 0) != logged[npc]}
    print("kills since the journal began: journal %d, Loot's log %d; %s" % (
        sum(journal_kills.values()), sum(logged.values()),
        "every creature the same" if not differ else "differ for " + ", ".join(
            "npc %d (%d against %d)" % (n, journal_kills.get(n, 0), logged[n]) for n in sorted(differ))))
    shown = 0
    for npc, c in sorted(creatures["solo"].items(), key=lambda e: (-e[1].opened.n, e[0])):
        m = mobs.get(npc)
        if not m or not c.opened.n:
            continue
        shown += 1
        corpses = m.get("n", 0) + m.get("e", 0)
        theirs = {r["id"]: r.get("n", 0) for r in (m.get("q") or {}).values() if isinstance(r, dict) and "id" in r}
        theirs.update({item: r["n"] for item, r in (m.get("i") or {}).items()})
        print("npc %d: journal %d corpses opened | Loot, all its time, %d opened + %d empty" % (
            npc, c.opened.n, m.get("n", 0), m.get("e", 0)))
        for item, (n, _, _) in sorted(c.opened.items.items(), key=lambda e: (-e[1][0], e[0])):
            lo, hi = wilson(n, c.opened.n)
            r = theirs.get(item)
            print("    item %d: journal %d/%d opened [%.1f-%.1f%%] | Loot %s" % (
                item, n, c.opened.n, 100 * lo, 100 * hi,
                "%d/%d, %.1f%%" % (r, corpses, 100 * r / corpses) if r and corpses else "never"))
    if not shown:
        print("no creature in both yet")


def when(at):
    return time.strftime("%Y-%m-%d", time.localtime(at)) if at else "?"


def stamp(at):
    return time.strftime("%Y-%m-%d %H:%M", time.localtime(at)) if at else "?"


def costs(row):
    parts = ["item %d x%d" % e for e in sorted(row["items"].items())]
    parts += ["currency %d x%d" % e for e in sorted(row["currencies"].items())]
    return " + " + ", ".join(parts) if parts else ""


def by_reaction(prices):
    """A row's prices by the NPC's reaction, when they differ: "; by reaction 4 5s, 6 4s50c"."""
    if len(set(prices.values())) < 2:
        return ""
    return "; by reaction " + ", ".join("%s %s" % ("?" if r is None else r, game.money(c)) for r, c in
                                        sorted(prices.items(), key=lambda e: (e[0] is None, e[0] or 0)))


def print_vendors(recs, only=None):
    shown = False
    for npc, rows in sorted(vendors(recs).items()):
        rows = rows if only in (None, npc) else {i: r for i, r in rows.items() if i == only}
        if not rows:
            continue
        shown = True
        print("npc %d:" % npc)
        for item, r in sorted(rows.items()):
            print("    item %d: %s for %d%s%s (seen %s)%s" % (item, game.money(r["price"]), r["stack"], costs(r),
                  "" if r["stock"] == -1 else ", stock %d" % r["stock"], when(r["at"]), by_reaction(r["prices"])))
    if not shown:
        print("no vendor list holds it yet")


def stock_seen(recs):
    """{(npc, item): [(time, stock), ...]} for each limited row (stock not -1), one entry per
    sighting (a change of stock, or the same stock over 10 minutes later), oldest first. A list with rows left out
    (hid) still counts for the rows it holds."""
    out = collections.defaultdict(list)
    for rec in recs:
        if rec["kind"] != "vendor":
            continue
        for row in rec["rows"]:
            if row["stock"] != -1:
                seen = out[(rec["npc"], row["item"])]
                # the same stock again within one stop is the same sighting
                if not seen or seen[-1][1] != row["stock"] or rec["at"] - seen[-1][0] > 600:
                    seen.append((rec["at"], row["stock"]))
    return out


def restocks(seen):
    """What the visits bound a restock to: each rise in stock between two visits says one
    came in that gap ((before, after) seconds); a fall is a purchase, ours or another's."""
    return [(a[0], b[0]) for a, b in zip(seen, seen[1:]) if b[1] > a[1]]


def print_stock(recs, only=None):
    shown = False
    for (npc, item), seen in sorted(stock_seen(recs).items()):
        if only not in (None, npc, item):
            continue
        shown = True
        print("npc %d item %d: %s" % (npc, item, ", ".join(
            "%s %d" % (time.strftime("%m-%d %H:%M", time.localtime(t)), n) for t, n in seen)))
        for a, b in restocks(seen):
            print("    restocked between %s and %s (within %.1f h)" % (
                time.strftime("%m-%d %H:%M", time.localtime(a)), time.strftime("%m-%d %H:%M", time.localtime(b)), (b - a) / 3600))
    if not shown:
        print("no limited stock seen yet" + ("" if only is None else " for %d" % only))


def print_trainers(recs, only=None):
    shown = False
    for npc, rows in sorted(trainers(recs).items()):
        rows = rows if only in (None, npc) else {s: r for s, r in rows.items() if s == only}
        if not rows:
            continue
        shown = True
        print("npc %d:" % npc)
        for spell, r in sorted(rows.items()):
            need = ", ".join(p for p in ("level %s" % r["level"] if r["level"] else "",
                                         "skill %s" % r["rank"] if r["rank"] else "") if p)
            cost = "?" if r["cost"] is None else game.money(r["cost"])
            print("    spell %d: %s, %s%s (seen %s)%s" % (spell, cost, r["state"], ", needs " + need if need else "", when(r["at"]),
                  by_reaction(r["costs"])))
    if not shown:
        print("no trainer list holds it yet")


def print_handins(recs, only=None):
    for item, h in sorted(handins(recs).items()):
        if only not in (None, item):
            continue
        gives = ", ".join("currency %d x%d" % e for e in sorted(h["currencies"].items())) or "no currency"
        print("item %d x%d: %s (quest %s, seen %s)" % (item, h["n"], gives, h["quest"], when(h["at"])))


def spot(x, y):
    return "?" if x is None else "%.1f,%.1f" % (x / 10, y / 10)


def print_vignettes(recs, only=None):
    shown = False
    for vid, v in sorted(vignettes(recs).items()):
        if only not in (None, vid, v["id"]):
            continue
        shown = True
        places = sorted({(m, spot(x, y)) for m, x, y, _ in v["places"]}, key=str)
        print("vignette %d: %s, type %s%s; seen %d times, last %s; at %s" % (
            vid, "%s %d" % (v["src"], v["id"]) if v["src"] else "no creature or object", v["type"],
            ", rewards quest %d" % v["quest"] if v["quest"] else "", len(v["places"]), when(v["places"][-1][3]),
            ", ".join("map %s %s" % p for p in places)))
    if not shown:
        print("no vignette seen yet")


def print_maps(recs, kind, key, only, line):
    shown = False
    for where, rows in sorted(maps(recs, kind, key).items()):
        rows = rows if only in (None, where) else {k: r for k, r in rows.items() if k == only}
        if not rows:
            continue
        shown = True
        print("map %d:" % where)
        for k, r in sorted(rows.items()):
            print("    %s %d at %s%s (seen %s)" % (key, k, spot(r["x"], r["y"]), line(r), when(r["at"])))
    if not shown:
        print("no %s list holds it yet" % kind)


def print_questgivers(recs, only=None):
    print_maps(recs, "questline", "quest", only, lambda r: ", quest line %d" % r["line"] if r["line"] else "")


def print_offers(recs, only=None):
    shown = False
    for (src, gid), quests in sorted(offers(recs).items()):
        quests = quests if only in (None, gid) else {q: r for q, r in quests.items() if q == only}
        if not quests:
            continue
        shown = True
        print("%s %d:" % (src, gid))
        for quest, r in sorted(quests.items()):
            print("    quest %d: %s, in its %s window (seen %s)" % (quest, r["state"], r["window"], when(r["at"])))
    if not shown:
        print("no giver's window has shown it yet")


def print_taxis(recs, only=None):
    print_maps(recs, "taxi", "node", only, lambda r: ", faction %s, %s" % (
        r["faction"], {True: "known", False: "unknown", None: "known?"}[r["known"]]))


def print_pois(recs, only=None):
    print_maps(recs, "poi", "poi", only, lambda r: "".join(
        ", %s %s" % (name, r[name]) for name in ("texture", "faction", "link") if r[name] is not None))


def respawns(recs):
    """Each kill of a creature and what was seen after it: {npc: [kill]}, a kill
    {"at", "map", "x", "y", "seen"}. `seen`: the creatures of the same ID seen
    for the first time after the death (a first nameplate, not dead) on the same map in the
    same session, each nearer the death's spot than every one seen before it, as (seconds,
    x, y): where the player stood when its plate showed. A nameplate is recorded once per creature a session, so a
    plate after the death is a creature not plated before it; a session is from a login or
    reload, or Record turned on, or quests added to the completed set (each creature is plated
    again), to the next, and cut where the layer stretch changes (layered: a creature on another
    layer is not the one that died, RareScanner's gap; the Fable audit's 11)."""
    out, kills, plates = defaultdict(list), [], defaultdict(list)
    session = 0
    for rec, stretch in zip(recs, layered(recs)):
        kind = rec["kind"]
        if (kind == "session" and rec.get("start") != "chunk") or (kind == "done" and rec["add"] and not rec["base"]):
            session += 1
        elif kind == "kill" and rec["at"] is not None:
            kills.append(((session, stretch), rec))
        elif kind == "unit" and rec["via"] == "plate" and rec.get("dead") is not True and rec["at"] is not None:
            if rec["x"] is not None:
                plates[((session, stretch), rec["npc"], rec["map"])].append((rec["at"], rec["x"], rec["y"]))
    for session, kill in kills:
        k = {"at": kill["at"], "map": kill["map"], "x": kill["x"], "y": kill["y"], "seen": []}
        if kill["x"] is not None:
            nearest = None
            for at, x, y in plates[(session, kill["npc"], kill["map"])]:
                d = math.hypot(x - kill["x"], y - kill["y"])
                if at > kill["at"] and (nearest is None or d < nearest):
                    nearest = d
                    k["seen"].append((at - kill["at"], x, y))
        out[kill["npc"]].append(k)
    return dict(out)


def span(seconds):
    m, s = divmod(int(seconds), 60)
    return "%dh%02dm" % divmod(m, 60) if m >= 60 else "%dm%02ds" % (m, s)


def print_respawns(recs, only=None):
    found = {npc: ks for npc, ks in respawns(recs).items() if only in (None, npc)}
    size = map_yards() if found else {}

    def off(k, x, y):
        w, h = size.get(k["map"], (None, None))
        if w:
            return "%.0f yd" % math.hypot((x - k["x"]) * w / 1000, (y - k["y"]) * h / 1000)
        return "%.1f thousandths" % math.hypot(x - k["x"], y - k["y"])

    if found:
        print("each kill: where the player stood, then each creature of its ID first seen after it nearer than the"
              " last, how long after and how far off (where the player stood when its plate showed)")
    for npc, ks in sorted(found.items(), key=lambda e: (-len(e[1]), e[0])):
        print("npc %d: %d kills, %d with a new one seen after" % (npc, len(ks), sum(bool(k["seen"]) for k in ks)))
        for k in ks:
            seen = "; ".join("%s later %s off" % (span(s), off(k, x, y)) for s, x, y in k["seen"]) or "none seen after"
            print("    %s map %s %s: %s" % (time.strftime("%m-%d %H:%M:%S", time.localtime(k["at"])), k["map"], spot(k["x"], k["y"]), seen))
    if not found:
        print("no kill recorded yet" + ("" if only is None else " of %d" % only))


def characters():
    """{character ID: its folder name, "First-Last"}: each character's own Harvest save
    (WTF\\Account\\<account>\\<realm>\\<character>\\SavedVariables\\Harvest.lua) holds the
    random ID the journal's session headers name it by."""
    out = {}
    for path in glob.glob(os.path.join(game.client() or "", "WTF", "Account", "*", "*", "*", "SavedVariables", "Harvest.lua")):
        text = open(path, encoding="utf-8").read()
        at = text.find("HarvestCharacterDB = {")
        if at >= 0:
            ident = market.lua_table(text, text.index("{", at)).get("id")
            if ident:
                out[ident] = os.path.basename(os.path.dirname(os.path.dirname(path)))
    return out


def recipes(recs):
    """What each character knows, by the character ID of the session each record is in:
    {character: {line: {"rank", "at", "spells": {spell: {"ready", "at"}}}}}. A list with no
    filter on replaces the profession's; any other only adds and updates, since what it
    lacks proves nothing. `ready` is when the recipe could next be made, as of `at`; None
    when it could be then (or has no cooldown)."""
    out, who = defaultdict(dict), None
    for rec in recs:
        if rec["kind"] == "session":
            who = rec.get("character")
        elif rec["kind"] == "recipes" and who:
            known = out[who].get(rec["line"])
            spells = {} if rec["filtered"] is False or not known else known["spells"]
            for row in rec["rows"]:
                spells[row["spell"]] = {"ready": row["ready"], "at": rec["at"]}
            out[who][rec["line"]] = {"rank": rec["rank"], "at": rec["at"], "spells": spells}
    return dict(out)


def chosen(found, who):
    """(each character ID's name, the entries of `found` {character: ...} for the character asked
    for by its whole name or its first, or all with no `who`)."""
    names = characters()
    want = who and who.replace(" ", "-").lower()
    return names, {c: v for c, v in found.items()
                   if want is None or want in (names.get(c, "").lower(), names.get(c, "").lower().split("-")[0])}


def quests(recs):
    """Each character's quests as the journal tells them, by the session each record is in:
    {character: {"done": {quest: at}, "base", "dropped": [(at, quest)], "log": {quest: row},
    "log_at", "levels": [(at, level)]}}. `done` holds each quest completed and when it entered
    the set: a base's quests at the base's time ("done by then": nothing earlier is known),
    `base` that time (None: no base read, the set holds only what was added since). A quest
    dropped leaves `done`. `log` is the last log line's rows (quest, state, objectives)."""
    out, who = {}, None
    for rec in recs:
        kind = rec["kind"]
        if kind == "session":
            who = rec.get("character")
            continue
        if not who or kind not in ("done", "log", "level"):
            continue
        c = out.setdefault(who, {"done": {}, "base": None, "dropped": [], "log": {}, "log_at": None, "levels": []})
        if kind == "done":
            if rec["base"]:
                c["done"], c["base"] = {}, rec["at"]
            for q in rec["add"]:
                c["done"][q] = rec["at"]
            for q in rec["drop"]:
                c["done"].pop(q, None)
                c["dropped"].append((rec["at"], q))
        elif kind == "log":
            c["log"], c["log_at"] = {row["quest"]: row for row in rec["rows"]}, rec["at"]
        else:
            c["levels"].append((rec["at"], rec["level"]))
    return out


def standings(recs):
    """Each character's reputation standings, by the session each record is in: {character:
    {faction: [(at, reaction, points)]}}, one entry per line naming the faction (a base names
    every faction; after it, only a faction new or at another reaction)."""
    out, who = defaultdict(lambda: defaultdict(list)), None
    for rec in recs:
        if rec["kind"] == "session":
            who = rec.get("character")
        elif rec["kind"] == "rep" and who:
            for row in rec["rows"]:
                out[who][row["faction"]].append((rec["at"], row["reaction"], row["standing"]))
    return {c: dict(f) for c, f in out.items()}


def layered(recs):
    """Each record's layer stretch, a number per record in order: records with the same number
    were on one layer. A stretch begins at every login, reload or Record turned on (which layer
    the game put the character on is unknown), at every layer line (the game moved it), and at
    every instance or group line (an instance left or a group joined can put it on another
    layer; whether SHARD_TRANSFER fires then is unmeasured: Layers.lua)."""
    out, n = [], 0
    for rec in recs:
        if (rec["kind"] == "session" and rec.get("start") != "chunk") or rec["kind"] in ("layer", "instance", "group"):
            n += 1
        out.append(n)
    return out


REACTIONS = {1: "hated", 2: "hostile", 3: "unfriendly", 4: "neutral", 5: "friendly", 6: "honored", 7: "revered", 8: "exalted"}


def print_quests(recs, who=None):
    names, known = chosen(quests(recs), who)
    if not known:
        print("no quest state recorded yet" + ("" if who is None else " for %s" % who))
        return
    for c, q in sorted(known.items(), key=lambda e: names.get(e[0], e[0])):
        print("%s (character %s):" % (names.get(c, "a character with no save here"), c))
        base = [x for x, at in q["done"].items() if at == q["base"]] if q["base"] is not None else []
        print("    %d quests completed: %s" % (len(q["done"]), "%d by %s (the first read), %d since" % (
            len(base), when(q["base"]), len(q["done"]) - len(base)) if q["base"] is not None else "no whole set read; only those added since"))
        for quest, at in sorted(q["done"].items(), key=lambda e: (e[1] or 0, e[0])):
            if at != q["base"]:
                print("        quest %d completed %s" % (quest, stamp(at)))
        for at, quest in q["dropped"]:
            print("        quest %d left the set %s" % (quest, stamp(at)))
        for at, level in q["levels"]:
            print("    level %s reached %s" % (level, stamp(at)))
        print("    the log (%s): %s" % (when(q["log_at"]), ", ".join("quest %d %s%s" % (
            quest, r["state"] or "?", " (item objectives open: %s)" % " ".join(map(str, r["objectives"])) if r["objectives"] else "")
            for quest, r in sorted(q["log"].items())) or "empty"))


def print_reps(recs, who=None):
    names, known = chosen(standings(recs), who)
    if not known:
        print("no standing recorded yet" + ("" if who is None else " for %s" % who))
        return
    for c, factions in sorted(known.items(), key=lambda e: names.get(e[0], e[0])):
        print("%s (character %s):" % (names.get(c, "a character with no save here"), c))
        for faction, seen in sorted(factions.items()):
            print("    faction %d: %s" % (faction, "; then ".join("%s (%s points) %s" % (
                REACTIONS.get(r, r), s, stamp(at)) for at, r, s in seen)))


def print_recipes(recs, who=None):
    names, known = chosen(recipes(recs), who)
    if not known:
        print("no profession window recorded yet" + ("" if who is None else " for %s" % who))
        return
    import gamedata
    cooldowns = gamedata.cooldowns()
    now = time.time()
    for c, lines in sorted(known.items(), key=lambda e: names.get(e[0], e[0])):
        print("%s (character %s):" % (names.get(c, "a character with no save here"), c))
        for line, p in sorted(lines.items()):
            print("    skill line %d, rank %s (seen %s): %d recipes known: %s" % (
                line, p["rank"], when(p["at"]), len(p["spells"]), " ".join(str(s) for s in sorted(p["spells"]))))
            for spell, r in sorted(p["spells"].items()):
                cd = cooldowns.get(str(spell))
                if r["ready"] is None and not cd:
                    continue
                every = " (cooldown %s%s)" % (gamedata.hours(cd[0]), ", shared: " + cd[1] if cd[1] else "") if cd else ""
                if r["ready"] is None:
                    state = "ready when seen, %s" % time.strftime("%Y-%m-%d %H:%M", time.localtime(r["at"]))
                elif r["ready"] <= now:
                    state = "ready since %s" % time.strftime("%Y-%m-%d %H:%M", time.localtime(r["ready"]))
                else:
                    state = "ready at %s" % time.strftime("%Y-%m-%d %H:%M", time.localtime(r["ready"]))
                print("        spell %d%s: %s" % (spell, every, state))


def impossible(chunks):
    """The lines no game could have written (M32), as (chunk number, line, why): a place off
    its map (outside 0 to 1000, or 0,0, the game's "none"), a kill number used twice in the
    journal (a chunk doubled; other lines may repeat honestly: a quest window's dialog), a creature
    level outside 1 to 63 (-1 is a boss's). Read, never dropped: what to do with one is the
    reader's."""
    out, kills = [], {}
    for n, text in enumerate(chunks):
        schema = 1
        for line in text.split("\n"):
            if not line:
                continue
            rec = parse_line(line, schema)
            if rec["kind"] == "session":
                schema = rec.get("schema") or 1
            x, y = rec.get("x"), rec.get("y")
            if isinstance(x, (int, float)) and isinstance(y, (int, float)) and (not (0 <= x <= 1000 and 0 <= y <= 1000) or x == y == 0):
                out.append((n, line, "a place off its map"))
            level = rec.get("level") if rec["kind"] == "unit" and not rec.get("drunk") else None
            if isinstance(level, int) and level != -1 and not 1 <= level <= 63:
                out.append((n, line, "a level no creature has"))
            if rec["kind"] == "kill" and rec.get("k") is not None:
                if rec["k"] in kills:
                    out.append((n, line, "kill number %s used before (chunk %d)" % (rec["k"], kills[rec["k"]])))
                kills.setdefault(rec["k"], n)
    return out


def print_check(chunks):
    found = impossible(chunks)
    for n, line, why in found:
        print("chunk %d: %s  (%s)" % (n, line, why))
    print("%d lines no game could have written" % len(found))


def main():
    what = sys.argv[1] if len(sys.argv) > 1 else "all"
    db, chunks = journal()
    if db is None:
        print("no journal yet: Harvest writes HarvestDB at the first reload or logout after it is installed")
        return
    if what == "check":
        print_check(chunks)
        return
    recs = records(chunks)
    by_character = {"recipes": print_recipes, "quests": print_quests, "reps": print_reps}
    if what in by_character:
        by_character[what](recs, " ".join(sys.argv[2:]) or None)
        return
    only = int(sys.argv[2]) if len(sys.argv) > 2 else None
    readers = {"vendors": print_vendors, "stock": print_stock, "trainers": print_trainers, "handins": print_handins, "vignettes": print_vignettes,
               "questgivers": print_questgivers, "offers": print_offers, "taxis": print_taxis, "pois": print_pois, "respawns": print_respawns,
               "edges": print_edges}
    if what in readers:
        readers[what](recs, only)
        return
    sessions = [r for r in recs if r["kind"] == "session"]
    print("install %s, schema %s: %d chunks kept (%d KB), %d records, recording %s" % (
        db.get("install"), db.get("schema"), len(chunks), sum(len(c) for c in chunks) // 1024, len(recs),
        "on" if db.get("on") else "off"))
    if sessions:
        print("builds %s; %d kills" % (", ".join(sorted({str(s.get("build")) for s in sessions if s.get("build")})), sum(r["kind"] == "kill" for r in recs)))
    if what in ("all", "rates"):
        print("\n-- rates")
        print_rates(recs, only)
    if what in ("all", "measure"):
        print("\n-- measurements")
        print_measure(recs)
    if what in ("all", "path"):
        print("\n-- path")
        print_path(recs)
    if what == "compare":
        print("\n-- beside WowCompanion_Loot's tallies")
        print_compare(recs)


if __name__ == "__main__":
    main()
