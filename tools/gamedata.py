"""The game's own data tables for Forever, offline: what the client itself knows.

    python -I tools/gamedata.py recipe <spell id | name>    a craft: skill line, colour ranks,
                                                            reagents, what it makes and how many,
                                                            its cooldown (and the category sharing
                                                            it), the item that teaches it (its skill
                                                            need, bind, price) or that none does,
                                                            and the trainers seen teaching it (see
                                                            below); an item whose use makes
                                                            something (the Salt Shaker) is a craft
    python -I tools/gamedata.py uses <item id | name>       every craft that uses the item, each as
                                                            `recipe` prints it
    python -I tools/gamedata.py makes <item id | name>      every craft that makes the item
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
the player opened, by npc ID), other players' records (EG Link's and Forever Drop Tables', the
Compendium's claims), Wowhead's Forever data (https://nether.wowhead.com/forever/tooltip/<kind>/<id>).
This tool says so rather than guess.
"""
import csv
import json
import os
import re
import sys
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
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


def table(name, locale=None):
    """A client table's rows; locale ("koKR"...) its text in that language, else enUS."""
    global BUILD
    BUILD = BUILD or game_build()
    folder = os.path.join(HOME, "gamedata", BUILD)
    path = os.path.join(folder, name + ("." + locale if locale else "") + ".csv")
    if not os.path.exists(path):
        os.makedirs(folder, exist_ok=True)
        data = get("https://wago.tools/db2/%s/csv?product=wowf&build=%s%s" % (name, BUILD, "&locale=" + locale if locale else ""))
        if not data.startswith(b"ID") and b"," not in data[:200]:
            sys.exit("wago.tools has no %s for build %s" % (name, BUILD))
        open(path + ".part", "wb").write(data)
        os.replace(path + ".part", path)
    with open(path, encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def item_names(ids):
    """{ item: its name } for ids, as the client's ItemSparse names them (Display_lang); an item the
    table lacks is left out"""
    want = set(ids)
    return {int(r["ID"]): r["Display_lang"] for r in table("ItemSparse") if int(r["ID"]) in want and r.get("Display_lang")}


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


def count(effect):
    """How many a create-item effect makes: its base points, none written being one (the
    Salt Shaker's salt). Cure Rugged Hide's is 2, as Wowhead's Forever tooltip says."""
    return max(1, round(float(effect["EffectBasePointsF"] or 0)))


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


CRAFTS = None


def crafts():
    """Every craft the client knows, {spell: craft}: each recipe of a SKILLS line that uses or
    makes an item (SkillLineAbility), and each item whose use makes an item (the Salt Shaker,
    the essences). A craft is a dict: spell, name, skill (the line's name, or the used item's
    required skill, or None), learn (the skill the items teaching it or the item used need,
    None when no item says), yellow and grey (SkillLineAbility's colour ranks, None for an
    item's), acquire (SkillLineAbility's AcquireMethod: 1 is learned with the profession),
    reagents [(item, n)] (an item used up by its use among them, a fraction when it has several
    charges), makes [(item, n)], cooldown (ms, 0 for none), shared (the category
    whose cooldown it shares), used (the item whose use casts it) and taught ([items])."""
    global CRAFTS
    if CRAFTS is not None:
        return CRAFTS
    spells = names("spell")
    sp = sparse()
    reagents, makes = {}, {}
    for r in table("SpellReagents"):
        reagents[r["SpellID"]] = [(r["Reagent_%d" % i], int(r["ReagentCount_%d" % i])) for i in range(8)
                                  if r.get("Reagent_%d" % i, "0") not in ("0", "")]
    for r in table("SpellEffect"):
        if r["Effect"] == "24" and r["EffectItemType"] not in ("0", "") and r["DifficultyID"] == "0":
            makes.setdefault(r["SpellID"], []).append((r["EffectItemType"], count(r)))
    cds = cooldowns()
    effects = {r["ID"]: r for r in table("ItemEffect")}
    taught, used = {}, {}
    for r in table("ItemXItemEffect"):
        e = effects.get(r["ItemEffectID"])
        if e and e["TriggerType"] == "6":
            taught.setdefault(e["SpellID"], []).append(r["ItemID"])
        elif e and e["TriggerType"] == "0" and e["SpellID"] in makes:
            used.setdefault(e["SpellID"], (r["ItemID"], e))

    def need(items):
        ranks = [int(sp[i]["RequiredSkillRank"]) for i in items
                 if i in sp and sp[i]["RequiredSkill"] not in ("", "0")]
        return min(ranks) if ranks else None

    def craft(spell, skill, yellow, grey, acquire, item=None):
        cd, shared = cds.get(spell, (0, None))
        return {"spell": spell, "name": spells.get(spell, "?"), "skill": skill,
                "learn": need([item] if item else taught.get(spell, [])), "yellow": yellow, "grey": grey,
                "acquire": acquire, "reagents": reagents.get(spell, []), "makes": makes.get(spell, []),
                "cooldown": cd, "shared": shared, "used": item, "taught": taught.get(spell, [])}

    CRAFTS = {}
    for r in table("SkillLineAbility"):
        spell = r["Spell"]
        if r["SkillLine"] in SKILLS and spell not in CRAFTS and (spell in reagents or spell in makes):
            CRAFTS[spell] = craft(spell, SKILLS[r["SkillLine"]], int(r["TrivialSkillLineRankLow"]),
                                  int(r["TrivialSkillLineRankHigh"]), r["AcquireMethod"])
    for spell, (item, e) in used.items():
        if spell in CRAFTS:
            continue
        it = sp.get(item, {})
        c = craft(spell, SKILLS.get(it.get("RequiredSkill"), None), None, None, None, item)
        # negative charges: the item is used up after that many uses (an essence broken up)
        if int(e["Charges"]) < 0:
            c["reagents"] = [(item, 1 / -int(e["Charges"]))] + c["reagents"]
        # the item's own cooldown on use, and its category's, beside the spell's
        own, shared = int(e["CoolDownMSec"]), int(e["CategoryCoolDownMSec"])
        if max(own, shared) > c["cooldown"]:
            c["cooldown"] = max(own, shared)
            c["shared"] = category(e["SpellCategoryID"]) if shared > own else None
        CRAFTS[spell] = c
    return CRAFTS


def hours(ms):
    if ms < 60000:
        return "%g s" % (ms / 1000)
    if ms < 3600000:
        return "%g min" % round(ms / 60000, 1)
    return "%g h" % round(ms / 3.6e6, 1)


def learned(c, trainers):
    """How the craft is learned, from the tables and the trainers Harvest saw open."""
    out = []
    if c["used"]:
        out.append("by using item " + item_line(c["used"]))
    out += ["taught by item " + item_line(i) for i in c["taught"]]
    for npc, rows in sorted(trainers.items()):
        r = rows.get(int(c["spell"]))
        if r:
            out.append("taught by trainer npc %d: %s, needs skill %s (seen %s)"
                       % (npc, "cost ?" if r["cost"] is None else game.money(r["cost"]), r["rank"], harvest.when(r["at"])))
    if c["acquire"] == "1":
        out.append("learned with the profession (AcquireMethod 1)")
    if not out:
        out.append("taught by no item and by no trainer the journal has seen open: a trainer not opened yet"
                   " teaches it, or nothing does (server data: other players' records, Wowhead's Forever data)")
    return out


def craft_text(c, trainers):
    lines = ["== %s %s" % (c["spell"], c["name"])]
    if c["yellow"] is not None:
        lines.append("%s, learnt at %s; yellow %d, grey %d; AcquireMethod %s"
                     % (c["skill"], c["learn"] if c["learn"] is not None else "the rank its trainer asks",
                        c["yellow"], c["grey"], c["acquire"]))
    if c["reagents"]:
        lines.append("reagents: " + ", ".join("%s x%g" % (item_name(i), n) for i, n in c["reagents"]))
    lines += ["makes: %d x %s" % (n, item_line(i)) for i, n in c["makes"]]
    lines.append("cooldown: " + ("none" if not c["cooldown"] else hours(c["cooldown"]) +
                                 (", shared by every spell of %s" % c["shared"] if c["shared"] else "")))
    lines += learned(c, trainers)
    return "\n".join(lines)


SPARSE = None


def sparse():
    """ItemSparse by item ID."""
    global SPARSE
    SPARSE = SPARSE or {r["ID"]: r for r in table("ItemSparse")}
    return SPARSE


def item_line(item):
    r = sparse().get(item)
    if not r:
        return "item %s (not in ItemSparse)" % item
    need = ""
    if r.get("RequiredSkill") not in (None, "", "0"):
        need = ", needs %s %s" % (SKILLS.get(r["RequiredSkill"], "skill " + r["RequiredSkill"]), r["RequiredSkillRank"])
    return "%s %s%s, %s, buy %s, sells for %s" % (item, r["Display_lang"], need, BOND.get(r["Bonding"], r["Bonding"]),
                                                game.money(r["BuyPrice"]), game.money(r["SellPrice"]))


def recipe(what):
    trainers = harvest.trainers(harvest.read())
    for spell in resolve("spell", what):
        c = crafts().get(spell)
        print(craft_text(c, trainers) if c else "== %s %s: no recipe line and no item makes anything with it"
              % (spell, names("spell").get(spell, "?")))


def related(what, side):
    """Every craft whose reagents (side "reagents": `uses`) or products ("makes") hold the item."""
    trainers = harvest.trainers(harvest.read())
    for item in resolve("item", what):
        found = [c for c in crafts().values() if any(i == item for i, _ in c[side])]
        print("### %s: crafts %s it: %d" % (item_name(item), "using" if side == "reagents" else "making", len(found)))
        for c in sorted(found, key=lambda c: (c["skill"] or "", c["learn"] or c["yellow"] or 0, c["name"])):
            print(craft_text(c, trainers))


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
                      % (npc, game.money(r["price"]), r["stack"], harvest.costs(r), harvest.when(r["at"])))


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
    elif cmd in ("uses", "makes"):
        related(" ".join(rest), "reagents" if cmd == "uses" else "makes")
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
