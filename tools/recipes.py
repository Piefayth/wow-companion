"""Every craft the client knows, from its own tables (tools/gamedata.py) and the items' census
(tools/items.py):

    python -I tools/recipes.py recipe <spell id | name>   a craft: skill line, colour ranks,
                                                          reagents, what it makes and how many,
                                                          its cooldown (and the category sharing
                                                          it), the item that teaches it (its skill
                                                          need, bind, price) or that none does,
                                                          and the trainers seen teaching it (see
                                                          below); an item whose use makes
                                                          something (the Salt Shaker) is a craft
    python -I tools/recipes.py uses <item id | name>      every craft that uses the item, each as
                                                          `recipe` prints it
    python -I tools/recipes.py makes <item id | name>     every craft that makes the item
    python -I tools/recipes.py item <item id | name>      an item's state, skill need, bind, prices,
                                                          the spells it casts or teaches, and the
                                                          vendors seen selling it

What the client does not hold is the server's: which NPC trains, sells or drops a thing.
Those come from what was seen: Harvest's journal (tools/harvest.py: every trainer and vendor
the player opened, by npc ID), other players' records (EG Link's and Forever Drop Tables', the
Compendium's claims), Wowhead's Forever data (https://nether.wowhead.com/forever/tooltip/<kind>/<id>).
This tool says so rather than guess.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import gamedata  # noqa: E402
import harvest  # noqa: E402
import items  # noqa: E402

SKILLS = {"129": "First Aid", "164": "Blacksmithing", "165": "Leatherworking", "171": "Alchemy",
          "182": "Herbalism", "185": "Cooking", "186": "Mining", "197": "Tailoring", "202": "Engineering",
          "333": "Enchanting", "356": "Fishing", "393": "Skinning"}
BOND = {0: "no bind", 1: "binds on pickup", 2: "binds on equip", 3: "binds on use", 4: "quest item"}


def count(effect):
    """How many a create-item effect makes: its base points, none written being one (the
    Salt Shaker's salt). Cure Rugged Hide's is 2, as Wowhead's Forever tooltip says."""
    return max(1, round(float(effect["EffectBasePointsF"] or 0)))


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
    spells = gamedata.spell_names()
    reagents, makes = {}, {}
    for r in gamedata.table("SpellReagents"):
        reagents[r["SpellID"]] = [(r["Reagent_%d" % i], int(r["ReagentCount_%d" % i])) for i in range(8)
                                  if r.get("Reagent_%d" % i, "0") not in ("0", "")]
    for r in gamedata.table("SpellEffect"):
        if r["Effect"] == "24" and r["EffectItemType"] not in ("0", "") and r["DifficultyID"] == "0":
            makes.setdefault(r["SpellID"], []).append((r["EffectItemType"], count(r)))
    cds = gamedata.cooldowns()
    effects = {r["ID"]: r for r in gamedata.table("ItemEffect")}
    taught, used = {}, {}
    for r in gamedata.table("ItemXItemEffect"):
        e = effects.get(r["ItemEffectID"])
        if e and e["TriggerType"] == "6":
            taught.setdefault(e["SpellID"], []).append(r["ItemID"])
        elif e and e["TriggerType"] == "0" and e["SpellID"] in makes:
            used.setdefault(e["SpellID"], (r["ItemID"], e))

    def need(made):
        ranks = [it.skill_rank for it in map(items.get, made) if it and it.skill]
        return min(ranks) if ranks else None

    def craft(spell, skill, yellow, grey, acquire, item=None):
        cd, shared = cds.get(spell, (0, None))
        return {"spell": spell, "name": spells.get(spell, "?"), "skill": skill,
                "learn": need([item] if item else taught.get(spell, [])), "yellow": yellow, "grey": grey,
                "acquire": acquire, "reagents": reagents.get(spell, []), "makes": makes.get(spell, []),
                "cooldown": cd, "shared": shared, "used": item, "taught": taught.get(spell, [])}

    CRAFTS = {}
    for r in gamedata.table("SkillLineAbility"):
        spell = r["Spell"]
        if r["SkillLine"] in SKILLS and spell not in CRAFTS and (spell in reagents or spell in makes):
            CRAFTS[spell] = craft(spell, SKILLS[r["SkillLine"]], int(r["TrivialSkillLineRankLow"]),
                                  int(r["TrivialSkillLineRankHigh"]), r["AcquireMethod"])
    for spell, (item, e) in used.items():
        if spell in CRAFTS:
            continue
        it = items.get(item)
        c = craft(spell, SKILLS.get(str(it.skill)) if it else None, None, None, None, item)
        # negative charges: the item is used up after that many uses (an essence broken up)
        if int(e["Charges"]) < 0:
            c["reagents"] = [(item, 1 / -int(e["Charges"]))] + c["reagents"]
        # the item's own cooldown on use, and its category's, beside the spell's
        own, shared = int(e["CoolDownMSec"]), int(e["CategoryCoolDownMSec"])
        if max(own, shared) > c["cooldown"]:
            c["cooldown"] = max(own, shared)
            c["shared"] = gamedata.category(e["SpellCategoryID"]) if shared > own else None
        CRAFTS[spell] = c
    return CRAFTS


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
    lines.append("cooldown: " + ("none" if not c["cooldown"] else gamedata.hours(c["cooldown"]) +
                                 (", shared by every spell of %s" % c["shared"] if c["shared"] else "")))
    lines += learned(c, trainers)
    return "\n".join(lines)


def item_name(item):
    return "%s %s" % (item, items.name(item) or "?")


def item_line(item):
    it = items.get(item)
    if not it:
        return "item %s (no source names it)" % item
    need = ", needs %s %s" % (SKILLS.get(str(it.skill), "skill %s" % it.skill), it.skill_rank) if it.skill else ""
    coin = lambda c: "?" if c is None else game.money(c)  # noqa: E731
    return "%s %s (%s)%s, %s, buy %s, sells for %s" % (item, it.name or "?", it.state, need, BOND.get(it.bonding, "bind %s" % it.bonding),
                                                     coin(it.buy), coin(it.sell))


def spells(what):
    names = gamedata.spell_names()
    if what.isdigit():
        return [what]
    want = what.lower()
    hits = [i for i, n in names.items() if n.lower() == want]
    return hits or [i for i, n in names.items() if want in n.lower()][:10]


def recipe(what):
    trainers = harvest.trainers(harvest.read())
    for spell in spells(what):
        c = crafts().get(spell)
        print(craft_text(c, trainers) if c else "== %s %s: no recipe line and no item makes anything with it"
              % (spell, gamedata.spell_names().get(spell, "?")))


def related(what, side):
    """Every craft whose reagents (side "reagents": `uses`) or products ("makes") hold the item."""
    trainers = harvest.trainers(harvest.read())
    for item in map(str, items.resolve(what)):
        found = [c for c in crafts().values() if any(i == item for i, _ in c[side])]
        print("### %s: crafts %s it: %d" % (item_name(item), "using" if side == "reagents" else "making", len(found)))
        for c in sorted(found, key=lambda c: (c["skill"] or "", c["learn"] or c["yellow"] or 0, c["name"])):
            print(craft_text(c, trainers))


def item(what):
    names = gamedata.spell_names()
    vendors = harvest.vendors(harvest.read())
    for i in map(str, items.resolve(what)):
        print("== " + item_line(i))
        effects = {r["ItemEffectID"] for r in gamedata.table("ItemXItemEffect") if r["ItemID"] == i}
        for r in gamedata.table("ItemEffect"):
            if r["ID"] in effects:
                verb = "teaches" if r["TriggerType"] == "6" else "casts (trigger %s)" % r["TriggerType"]
                print("%s spell %s %s" % (verb, r["SpellID"], names.get(r["SpellID"], "?")))
        for npc, rows in sorted(vendors.items()):
            r = rows.get(int(i))
            if r:
                print("sold by vendor npc %d: %s for %d%s (seen %s)"
                      % (npc, game.money(r["price"]), r["stack"], harvest.costs(r), harvest.when(r["at"])))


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
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
