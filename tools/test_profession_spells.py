"""The professions' spells agree with other players' word for a lesson's profession
(python -I tools/test_profession_spells.py).

addon/Harvest_Checklist/ProfessionSpells.lua (tools/make_profession_spells.py: each profession spell's
skill line, from the client's tables) is the lesson's spell's own line. Held to:
  0. every line in it one of the professions it carries (ProfessionLines), and those the client's
     own Profession table's (where the client's tables can be read here: tools/gamedata.py)
  1. other players' lessons (the EG Link pack's trainers): every lesson the map holds whose record
     names the skill it needs names that same line (a profession's lesson needs its own line; a
     rogue's Blind, needing Poisons, is no profession spell and not in the map)
  2. our own records, where the player's journal is here (tools/harvest.py): how many of our
     recorded lessons the map tells a profession of (said, nothing to hold: the map is the one word)
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
ROOT = os.path.join(HERE, "..")
MAP = os.path.join(ROOT, "addon", "Harvest_Checklist", "ProfessionSpells.lua")
TRAINERS = os.path.join(ROOT, "addon", "Compendium_EGLink", "Data_trainer1.lua")


def shipped():
    return {int(s): int(l) for s, l in re.findall(r"^\t\[(\d+)\] = (\d+),$", open(MAP, encoding="utf-8").read(), re.M)}


def lines():
    m = re.search(r"^HarvestChecklist\.ProfessionLines = \{ ([\d, ]+) \}$", open(MAP, encoding="utf-8").read(), re.M)
    return {int(x) for x in m.group(1).split(",")} if m else set()


def main():
    problems = []
    spells = shipped()
    if len(spells) < 100:
        problems.append("ProfessionSpells.lua holds %d spells" % len(spells))
    # 0: the professions' lines alone (never a Poisons, a riding or a test line)
    professions = lines()
    stray = sorted({l for l in spells.values() if l not in professions})
    if not professions or stray:
        problems.append("the map's lines %s are no profession of its ProfessionLines %s" % (stray, sorted(professions)))
    try:
        import gamedata
        client = {int(r["SkillLineID"]) for r in gamedata.table("Profession")}
    except (Exception, SystemExit) as err:  # no network and no cache here
        client = None
        print("the client's Profession table: not here (%s)" % err)
    if client is not None and client != professions:
        problems.append("ProfessionLines %s are not the client's Profession table's %s" % (sorted(professions), sorted(client)))
    # 1: others' lessons' needs
    agree = 0
    text = open(TRAINERS, encoding="utf-8").read()
    for m in re.finditer(r'^d\[(\d+)\]="((?:[^"\\]|\\.)*)"', text, re.M):
        for row in m.group(2).split("\\t")[0].split(";"):
            p = row.split(",")
            if len(p) > 2 and p[0] and p[2] and int(p[0]) in spells:
                if spells[int(p[0])] != int(p[2]):
                    problems.append("trainer %s's lesson %s needs line %s, the map says %s" % (m.group(1), p[0], p[2], spells[int(p[0])]))
                else:
                    agree += 1
    print("others' lessons: %d profession lessons' needs agree with the map" % agree)
    # 2: our records, where the journal is here
    try:
        import harvest
        _, chunks = harvest.journal()
    except Exception as err:  # no game folder, no save here
        chunks = []
        print("our records: none here (%s)" % err)
    if chunks:
        rows = [row for rec in harvest.records(chunks) if rec["kind"] == "trainer" for row in rec.get("rows") or []]
        told = sum(1 for row in rows if row.get("spell") in spells)
        print("our records: %d lessons, %d of them a profession's by the map" % (len(rows), told))
    for p in problems:
        print("FAIL", p)
    print("profession spells: %d problems" % len(problems))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
