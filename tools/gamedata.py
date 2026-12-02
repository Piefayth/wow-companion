"""The game's own data tables for Forever, offline: what the client itself knows.

    python -I tools/gamedata.py recipe <spell id | name>    a craft: skill line, colour ranks,
                                                            reagents, what it makes, the item that
                                                            teaches it (its skill need, bind, price)
                                                            or that none does, and the trainers
                                                            seen teaching it (see below)
    python -I tools/gamedata.py item <item id | name>       an item's skill need, bind, prices, the
                                                            spells it casts or teaches, and the
                                                            vendors seen selling it
    python -I tools/gamedata.py table <Table> [col=value]   any table's rows, filtered
    python -I tools/gamedata.py build                       the build in use and where it is cached

The tables are the client's DB2s for product wowf as wago.tools serves them as CSV
(https://wago.tools/db2/<Table>/csv?product=wowf&build=<version>), fetched once per
build into %LOCALAPPDATA%\\wow-companion\\gamedata\\<build>\\ and read from there after.
The build is the game's own, from its last export, else wago's newest for wowf.

What the client does not hold is the server's: which NPC trains, sells or drops a thing.
Those come from what was seen: Harvest's journal (tools/harvest.py: every trainer and vendor
the player opened, by npc ID), Polestar.Codex (recordings), Wowhead's Forever data
(https://nether.wowhead.com/forever/tooltip/<kind>/<id>). This tool says so rather than guess.
"""
import csv
import json
import os
import re
import sys
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import harvest  # noqa: E402

HOME = os.path.join(os.environ.get("LOCALAPPDATA", "."), "wow-companion")
UA = {"User-Agent": "wow-companion gamedata"}
csv.field_size_limit(1 << 30)


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
        return r.read()


def game_build():
    """The client's build as the game last exported it (character.txt's "client 1.60.1 build
    71091"), else wago's newest for wowf."""
    try:
        head = open(os.path.join(HOME, "character.txt"), encoding="utf-8").read(400)
        m = re.search(r"client (\d+\.\d+\.\d+) build (\d+)", head)
        return "%s.%s" % m.groups()
    except Exception:
        return json.loads(get("https://wago.tools/api/builds"))["wowf"][0]["version"]


BUILD = None


def table(name):
    global BUILD
    BUILD = BUILD or game_build()
    folder = os.path.join(HOME, "gamedata", BUILD)
    path = os.path.join(folder, name + ".csv")
    if not os.path.exists(path):
        os.makedirs(folder, exist_ok=True)
        data = get("https://wago.tools/db2/%s/csv?product=wowf&build=%s" % (name, BUILD))
        if not data.startswith(b"ID") and b"," not in data[:200]:
            sys.exit("wago.tools has no %s for build %s" % (name, BUILD))
        open(path + ".part", "wb").write(data)
        os.replace(path + ".part", path)
    with open(path, encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def by(rows, col):
    out = {}
    for r in rows:
        out.setdefault(r[col], []).append(r)
    return out


def names(kind):
    if kind == "spell":
        return {r["ID"]: r["Name_lang"] for r in table("SpellName")}
    return {r["ID"]: r["Display_lang"] for r in table("ItemSparse")}


def resolve(kind, what):
    if what.isdigit():
        return [what]
    want = what.lower()
    hits = [i for i, n in names(kind).items() if n.lower() == want]
    return hits or [i for i, n in names(kind).items() if want in n.lower()][:10]


SKILLS = {"129": "First Aid", "164": "Blacksmithing", "165": "Leatherworking", "171": "Alchemy",
          "182": "Herbalism", "185": "Cooking", "186": "Mining", "197": "Tailoring", "202": "Engineering",
          "333": "Enchanting", "356": "Fishing", "393": "Skinning"}
BOND = {"0": "no bind", "1": "binds on pickup", "2": "binds on equip", "3": "binds on use", "4": "quest item"}


def money(c):
    c = int(c or 0)
    return "%dg%02ds%02dc" % (c // 10000, c // 100 % 100, c % 100)


def teachers(spell):
    """Items whose effect teaches the spell (an ItemEffect naming it, TriggerType 6 'learn')."""
    effects = {r["ID"] for r in table("ItemEffect") if r["SpellID"] == spell and r["TriggerType"] == "6"}
    return [r["ItemID"] for r in table("ItemXItemEffect") if r["ItemEffectID"] in effects]


def item_line(item):
    rows = [r for r in table("ItemSparse") if r["ID"] == item]
    if not rows:
        return "item %s (not in ItemSparse)" % item
    r = rows[0]
    need = ""
    if r.get("RequiredSkill") not in (None, "", "0"):
        need = ", needs %s %s" % (SKILLS.get(r["RequiredSkill"], "skill " + r["RequiredSkill"]), r["RequiredSkillRank"])
    return "%s %s%s, %s, buy %s, sells for %s" % (item, r["Display_lang"], need, BOND.get(r["Bonding"], r["Bonding"]),
                                                money(r["BuyPrice"]), money(r["SellPrice"]))


def recipe(what):
    spells = names("spell")
    trainers = harvest.trainers(harvest.read())
    sla = by(table("SkillLineAbility"), "Spell")
    for spell in resolve("spell", what):
        print("== %s %s" % (spell, spells.get(spell, "?")))
        for r in sla.get(spell, []):
            print("skill line %s (%s); TrivialSkillLineRankLow %s, TrivialSkillLineRankHigh %s; MinSkillLineRank %s; AcquireMethod %s"
                  % (r["SkillLine"], SKILLS.get(r["SkillLine"], "?"), r["TrivialSkillLineRankLow"],
                     r["TrivialSkillLineRankHigh"], r["MinSkillLineRank"], r["AcquireMethod"]))
        for r in table("SpellReagents"):
            if r["SpellID"] == spell:
                parts = ["%s x%s" % (item_name(r["Reagent_%d" % i]), r["ReagentCount_%d" % i])
                         for i in range(8) if r.get("Reagent_%d" % i, "0") not in ("0", "")]
                print("reagents: " + ", ".join(parts))
        for r in table("SpellEffect"):
            if r["SpellID"] == spell and r["Effect"] == "24" and r["EffectItemType"] != "0":
                print("makes: " + item_line(r["EffectItemType"]))
        taught = teachers(spell)
        for item in taught:
            print("taught by item: " + item_line(item))
        seen = [(npc, rows[int(spell)]) for npc, rows in sorted(trainers.items())
                if int(spell) in rows]
        for npc, r in seen:
            print("taught by trainer npc %d: %s, needs skill %s (seen %s)"
                  % (npc, "cost ?" if r["cost"] is None else money(r["cost"]), r["rank"], harvest.when(r["at"])))
        if not taught and not seen:
            print("taught by no item and by no trainer the journal has seen open: a trainer not opened yet"
                  " teaches it, or nothing does. Which trainer is server data: Polestar.Codex, or Wowhead's"
                  " Forever data.")


ITEM_NAMES = None


def item_name(item):
    global ITEM_NAMES
    ITEM_NAMES = ITEM_NAMES or names("item")
    return "%s %s" % (item, ITEM_NAMES.get(item, "?"))


def item(what):
    spells = names("spell")
    vendors = harvest.vendors(harvest.read())
    for i in resolve("item", what):
        print("== " + item_line(i))
        effects = {r["ItemEffectID"] for r in table("ItemXItemEffect") if r["ItemID"] == i}
        for r in table("ItemEffect"):
            if r["ID"] in effects:
                verb = "teaches" if r["TriggerType"] == "6" else "casts (trigger %s)" % r["TriggerType"]
                print("%s spell %s %s" % (verb, r["SpellID"], spells.get(r["SpellID"], "?")))
        for npc, rows in sorted(vendors.items()):
            r = rows.get(int(i))
            if r:
                print("sold by vendor npc %d: %s for %d%s (seen %s)"
                      % (npc, money(r["price"]), r["stack"], harvest.costs(r), harvest.when(r["at"])))


def rows(name, filters):
    want = dict(f.split("=", 1) for f in filters)
    for r in table(name):
        if all(r.get(k) == v for k, v in want.items()):
            print(",".join(r.values()))


def main(argv):
    if len(argv) < 1:
        sys.exit(__doc__)
    cmd, rest = argv[0], argv[1:]
    if cmd == "recipe":
        recipe(" ".join(rest))
    elif cmd == "item":
        item(" ".join(rest))
    elif cmd == "table":
        rows(rest[0], rest[1:])
    elif cmd == "build":
        print(game_build(), os.path.join(HOME, "gamedata"))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
