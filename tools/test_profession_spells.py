"""The professions' spells agree with other players' word for a lesson's profession
(python -I tools/guard.py tools/test_profession_spells.py).

addon/Compendium_Professions/Data.lua (tools/make_profession_spells.py: each profession spell's
skill line, from the client's tables) is the lesson's spell's own line. Held to:
  0. every line in it one of the professions it carries (ProfessionLines), and those the client's
     own Profession table's (where the client's tables can be read here: `wow-companion items`)
  1. other players' lessons (the EG Link pack's trainers): every lesson the map holds whose record
     names the skill it needs names that same line (a profession's lesson needs its own line; a
     rogue's Blind, needing Poisons, is no profession spell and not in the map)
  2. every recipe trainer must come from EG Link, and skill ranks from EG Link or the client
  3. the catalog's groups and skills (player/research/profession-catalog-design-2026-12-08.md): the
     skill a recipe needs from its lesson's rank or its pattern, never MinSkillLineRank (Rugged Armor
     Kit 225, Turtle Scale Breastplate 185, Wicked Leather Gauntlets 235); Season of Discovery's copy
     of Turtle Scale Breastplate in its own group (2597), ordered last; Light Armor Kit, learned with
     the profession, 1; every recipe in a group of its profession's
  4. every craft tools/recipes.py's crafts() knows (an item's use and a recipe on two lines too) that
     makes an item in RecipesMaking, where the client's tables can be read here
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
ROOT = os.path.join(HERE, "..")
MAP = os.path.join(ROOT, "addon", "Compendium_Professions", "Data.lua")


def block(name):
    """the generated table CompendiumProfessions.<name>'s lines, { key: value text }"""
    m = re.search(r"^CompendiumProfessions\.%s = \{\n(.*?)^\}" % name, open(MAP, encoding="utf-8").read(), re.M | re.S)
    return {int(k): v for k, v in re.findall(r"^\t\[(\d+)\] = (.*),$", m.group(1), re.M)} if m else {}


def shipped():
    return {s: int(l) for s, l in block("ProfessionSpells").items()}


def lines():
    m = re.search(r"^CompendiumProfessions\.ProfessionLines = \{ ([\d, ]+) \}$", open(MAP, encoding="utf-8").read(), re.M)
    return {int(x) for x in m.group(1).split(",")} if m else set()


def main():
    problems = []
    spells = shipped()
    if len(spells) < 100:
        problems.append("Compendium_Professions/Data.lua holds %d spells" % len(spells))
    # 0: the professions' lines alone (never a Poisons, a riding or a test line)
    professions = lines()
    stray = sorted({l for l in spells.values() if l not in professions})
    if not professions or stray:
        problems.append("the map's lines %s are no profession of its ProfessionLines %s" % (stray, sorted(professions)))
    try:
        import game
        client = {int(r["SkillLineID"]) for r in game.db2_table("Profession")}
    except (Exception, SystemExit) as err:  # no network and no cache here
        client = None
        print("the client's Profession table: not here (%s)" % err)
    if client is not None and client != professions:
        problems.append("ProfessionLines %s are not the client's Profession table's %s" % (sorted(professions), sorted(client)))
    recipes = set(block("Recipes"))
    trainers, ranks = {}, {}
    agree = 0
    import compendium
    for npc, lesson in compendium.lessons():
        if lesson.spell in recipes:
            trainers.setdefault(lesson.spell, set()).add(npc)
            if lesson.skill and lesson.rank is not None:
                ranks.setdefault(lesson.spell, set()).add(lesson.rank)
        if lesson.skill and lesson.spell in spells:
            if spells[lesson.spell] != lesson.skill:
                problems.append(f"trainer {npc}'s lesson {lesson.spell} needs line {lesson.skill}, the map says {spells[lesson.spell]}")
            else:
                agree += 1
    if not agree:
        problems.append("no profession lessons read from the shipped pack")
    print("others' lessons: %d profession lessons' needs agree with the map" % agree)
    packed = {s: list(map(int, v.strip("{}").split(","))) for s, v in block("RecipeTrainers").items()}
    if packed != {s: sorted(ids) for s, ids in trainers.items()}:
        problems.append("RecipeTrainers differs from EG Link lessons")
    # 3: the catalog's groups and skills
    group = {s: int(v) for s, v in block("RecipeGroup").items()}
    skill = {s: int(v) for s, v in block("RecipeSkill").items()}
    groups = block("RecipeGroups")
    for spell, want in ((19058, 225), (10511, 185), (19049, 235), (2152, 1)):
        if skill.get(spell) != want:
            problems.append("recipe %d needs skill %s, the catalog says %s" % (spell, want, skill.get(spell)))
    if group.get(439116) != 2597 or not groups.get(2597, "").startswith('{"Season of Discovery",'):
        problems.append("Turtle Scale Breastplate's copy 439116 is in group %s (%s), not Season of Discovery's 2597"
                        % (group.get(439116), groups.get(group.get(439116))))
    if group.get(10511) != 2563 or not groups.get(2563, "").startswith('{"Mail Chestguards",'):
        problems.append("Turtle Scale Breastplate is in group %s, not Mail Chestguards" % group.get(10511))
    last = max(int(v.strip("{}").split(",")[1]) for v in groups.values())
    if not groups[2597].endswith(",true}") or int(groups[2597].split(",")[1]) != last:
        problems.append("Season of Discovery's group is not the last: %s" % groups[2597])
    stray = sorted(s for s in group if s not in recipes or group[s] not in groups)
    if stray:
        problems.append("grouped spells that are no recipe, or in no group named: %s" % stray[:10])
    print("catalog: %d of %d recipes grouped, %d with the skill they need" % (len(group), len(recipes), len(skill)))
    # 4: every craft the client's tables hold that makes an item is among that item's makers
    if client is not None:
        import recipes as client_recipes
        from make_profession_spells import recipe_skills
        crafts = client_recipes.crafts()
        if skill != recipe_skills(recipes, ranks, crafts):
            problems.append("RecipeSkill differs from EG Link lessons and client recipes")
        making = {i: {int(s) for s in v.strip("{}").split(",")} for i, v in block("RecipesMaking").items()}
        lost = sorted((int(i), int(spell)) for spell, c in crafts.items()
                      for i, _ in c["makes"] if int(spell) not in making.get(int(i), ()))
        if lost:
            problems.append("crafts missing from RecipesMaking (item, spell): %s" % lost[:10])
    for p in problems:
        print("FAIL", p)
    print("profession spells: %d problems" % len(problems))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
