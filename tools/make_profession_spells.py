"""The professions' spells, for the Compendium (python -I tools/guard.py tools/make_profession_spells.py).

Writes addon/Compendium_Professions/Data.lua: the client's professions (its Profession table:
each a skill line, the twelve the game itself calls professions, First Aid, Cooking and Fishing among
them; never SkillLine's categories, which hold Poisons, riding and racials beside them, and a test
line), and every spell of a profession's line (the client's SkillLineAbility, each line taken to its
top line), its line by ID. A trainer's lesson is a spell, so the profession a trainer teaches is told
by its lessons' spells for every trainer ever read, by an ID (no language's name of it;
src/items/profession_spells.rs checks it against the client's Profession table and other players'
records of what each lesson needs). The taught spell's own line: for a profession's lesson the same
line as the skill it needs (a rogue's Blind needs Poisons, its spell is Subtlety's; neither is a
profession, so neither is here). A spell on several profession lines tells no lesson's profession, so
it is left out of that map, and said.

The recipes are every craft in the native recipe catalogue (an item's use, the Salt Shaker's, among
them), with what makes and uses each item and each line's recipes (a recipe on two lines on both).

For the profession page's catalog (player/research/profession-catalog-design-2026-12-08.md): each
recipe's group, Blizzard's own (the client's TradeSkillCategory, named and ordered as its window
orders them; Season of Discovery's copies one group of their own, last), each profession's icon
(SkillLine's), and the skill a recipe needs from an EG Link lesson, the pattern's RequiredSkillRank
or 1 for a recipe learned with the profession itself.
"""
from collections import defaultdict
from pathlib import Path
import subprocess
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import game
from lupa import lua51

OUT = os.path.join(HERE, "..", "addon", "Compendium_Professions", "Data.lua")


def trainer_lessons():
    """Only the trainer chunks named by the shipped EG Link generation."""
    lua = lua51.LuaRuntime()
    addon = Path(HERE).parent / "addon"
    pack = addon / "Compendium_EGLink"
    for name in (pack / "Compendium_EGLink.toc").read_text(encoding="utf-8").splitlines():
        if name.endswith(".lua") and name.startswith(("Data_Init_", "Data_trainer_")):
            lua.execute((pack / name).read_bytes())
    lua.execute("HarvestChecklist = {Sources={EGLink=function() return CompendiumEGLink end, DropTables=function() end, Baseline=function() end}}")
    lua.execute((addon / "Harvest_Checklist/Claims.lua").read_bytes())
    claims = lua.globals().HarvestChecklist.Claims
    for npc in claims.Ids("trainer").values():
        for row in claims.Trainer(npc).rows.values():
            yield npc, row


def profession_lines():
    """the client's professions' skill lines (its Profession table)"""
    return sorted(int(r["SkillLineID"]) for r in game.db2_table("Profession"))


def profession_spells():
    """{ spell: {line} }: each spell of the lines of profession_lines(), with every line it is on"""
    professions = set(profession_lines())
    lines = {r["ID"]: r for r in game.db2_table("SkillLine")}

    def top(i):
        while lines.get(i) and (lines[i].get("ParentSkillLineID") or "0") != "0":
            i = lines[i]["ParentSkillLineID"]
        return int(i)
    by = {}
    for r in game.db2_table("SkillLineAbility"):
        t = top(r["SkillLine"])
        if t in professions:
            by.setdefault(int(r["Spell"]), set()).add(t)
    return by


def recipe_tables(crafts, lines):
    """(the recipes in the pack's order, { index: { id: [spell] } }): every craft crafts() knows (a
    recipe of a profession's line and an item whose use makes or uses an item alike), the recipes
    making each item (RecipesMaking) and using it (RecipesUsing), and each line's recipes (LineRecipes;
    a recipe on two lines on both, an item's use on none)"""
    order = sorted(crafts.items(), key=lambda pair: (pair[1]["name"], int(pair[0])))
    indexes = {key: {} for key in ("RecipesMaking", "RecipesUsing", "LineRecipes")}
    for key, c in order:
        spell = int(key)
        for side, index in (("makes", "RecipesMaking"), ("reagents", "RecipesUsing")):
            for i in dict.fromkeys(int(i) for i, n in c[side]):
                indexes[index].setdefault(i, []).append(spell)
        for line in sorted(lines.get(spell, ())):
            indexes["LineRecipes"].setdefault(line, []).append(spell)
    return order, indexes


def recipe_groups(retained):
    """({ spell: category }, { category: (name, order, season) }) for the recipes kept: each spell's
    TradeSkillCategory (its first non-zero one), the category's name and Blizzard's OrderIndex;
    Season of Discovery's copies (a top-level category ordered 9999) named so and ordered last"""
    cats = {int(r["ID"]): r for r in game.db2_table("TradeSkillCategory")}
    group = {}
    for r in game.db2_table("SkillLineAbility"):
        spell, cat = int(r["Spell"]), int(r["TradeSkillCategoryID"] or 0)
        if spell in retained and cat and cat in cats and spell not in group:
            group[spell] = cat
    groups = {}
    for cat in sorted(set(group.values())):
        r = cats[cat]
        season = r["ParentTradeSkillCategoryID"] in ("", "0") and "SEASON OF DISCOVERY" in r["Name_lang"].upper()
        groups[cat] = ("Season of Discovery" if season else r["Name_lang"], 99999 if season else int(r["OrderIndex"] or 0), season)
    return group, groups


def recipe_skills(retained, lessons, crafts):
    """{ spell: skill } the recipes kept need: a trainer lesson's rank (the lowest any record says),
    else the rank the pattern teaching it needs (the catalogue's learn), else 1 for one learned with
    the profession itself (AcquireMethod 1: Light Armor Kit), else absent"""
    out = {}
    for spell in retained:
        ranks = [r for r in lessons.get(spell, ()) if r > 0]
        if ranks:
            out[spell] = min(ranks)
        elif crafts[str(spell)].get("learn"):
            out[spell] = int(crafts[str(spell)]["learn"])
        elif crafts[str(spell)].get("acquire") == "1":
            out[spell] = 1
    return out


def profession_icons():
    """{ line: icon file ID } for the professions (SkillLine's SpellIconFileID)"""
    lines = set(profession_lines())
    return {int(r["ID"]): int(r["SpellIconFileID"]) for r in game.db2_table("SkillLine")
            if int(r["ID"]) in lines and (r.get("SpellIconFileID") or "0") != "0"}


def main():
    game.db2_bake_build()
    lines = profession_spells()
    spells = {s: next(iter(ls)) for s, ls in lines.items() if len(ls) == 1}
    several = sorted(s for s, ls in lines.items() if len(ls) > 1)
    rows = ["-- Generated by tools/make_profession_spells.py from client build %s and EG Link trainer records." % game.BUILD,
            "CompendiumProfessions = CompendiumProfessions or {}",
            "CompendiumProfessions.ProfessionLines = { %s }" % ", ".join(map(str, profession_lines())),
            "CompendiumProfessions.ProfessionSpells = {"]
    for s in sorted(spells):
        rows.append("\t[%d] = %d," % (s, spells[s]))
    rows.append("}")
    trainers, lessons = defaultdict(set), defaultdict(set)
    for npc, row in trainer_lessons():
        if row.skill and row.rank is not None:
            lessons[row.spell].add(row.rank)
        trainers[row.spell].add(npc)
    rows.append("CompendiumProfessions.Recipes = {")
    notices = json.loads((Path(HERE)/"data"/"forever_recipe_notices.json").read_text(encoding="utf8"))
    assert notices["product"] == "wowf"
    official = {r["spell"]: r for r in notices["recipes"]}
    teachers = {}
    crafts = json.loads(subprocess.check_output([game.companion(), "recipes", "catalogue"]))
    order, indexes = recipe_tables(crafts, lines)
    retained = {int(key) for key in crafts}
    for key, c in order:
        spell = int(key)
        if spell in official and official[spell]["name"] != c["name"]:
            raise ValueError(f"Official recipe identity needs review: {spell} {c['name']}")
        if c["taught"]:
            teachers[spell] = sorted({int(i) for i in c["taught"]})
        fields = [json.dumps(c["name"], ensure_ascii=False)]
        for side in ("makes", "reagents"):
            fields.append("{%s}" % ",".join("%s,%g" % (i, n) for i, n in c[side]))
        rows.append("\t[%d] = {%s}," % (spell, ",".join(fields)))
    rows.append("}")
    if set(official) - retained:
        raise ValueError("Missing official recipe identity; review for this build")
    rows.append("CompendiumProfessions.RecipeNoticeSource = " + json.dumps(notices["source"], ensure_ascii=False))
    rows.append("CompendiumProfessions.RecipeNotices = {")
    for spell,r in sorted(official.items()):
        rows.append("\t[%d] = {%s}," % (spell, ",".join(json.dumps(v, ensure_ascii=False) for v in (r["date"],r.get("lesson")) if v)))
    rows.append("}")
    group, groups = recipe_groups(retained)
    rows.append("CompendiumProfessions.RecipeGroups = {")
    for cat, (name, order, season) in sorted(groups.items()):
        rows.append("	[%d] = {%s,%d%s}," % (cat, json.dumps(name, ensure_ascii=False), order, ",true" if season else ""))
    rows.append("}")
    for key, table in (("RecipeGroup", group), ("RecipeSkill", recipe_skills(retained, lessons, crafts)),
                       ("ProfessionIcons", profession_icons())):
        rows.append("CompendiumProfessions.%s = {" % key)
        rows.extend("	[%d] = %d," % (k, v) for k, v in sorted(table.items()))
        rows.append("}")
    indexes.update(RecipePatterns=teachers, RecipeTrainers={s:sorted(trainers[s]) for s in sorted(retained) if trainers.get(s)})
    for key, index in indexes.items():
        rows.append("CompendiumProfessions.%s = {" % key)
        rows.extend("\t[%d] = {%s}," % (i, ",".join(map(str, ids))) for i, ids in sorted(index.items()))
        rows.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(rows) + "\n")
    print("%d spells and %d recipes written to %s; left out of ProfessionSpells, on several profession lines: %s"
          % (len(spells), len(crafts), OUT, several or "none"))


if __name__ == "__main__":
    main()
