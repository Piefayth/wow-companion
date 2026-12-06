"""The EG Link pack's rules that need no download (python -I tools/test_eglink_pack.py).

A lesson's skill is the requirement EG Link recorded, by its name in the recorder's language: the one
skill line without a parent of exactly that name in the client's SkillLine table of one of the
pack's languages (Kaplak's Blind needs Poisons 1; the line its spell is of, Subtlety, is not it), and
the pack stops on a name no line or several lines have. A quest's area is listed on the map the
client's UiMapAssignment gives it (of a zone's, a dungeon's, a micro or orphan map's type), else its
parent area's, saying so; none for an area of none. Its race mask is the races whose ChrRaces
PlayableRaceBit it holds (a Skyborne's bit 32, never race ID - 1), "*" all of them; its experience
the client's QuestXP at its level and difficulty times its multiplier, none for a level that scales.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "data"))
import eglink_pack  # noqa: E402

# a client's SkillLine rows by language: a profession, its tier (a child of the same name), Poisons,
# Subtlety, and two lines without a parent sharing a name
TABLES = {
    None: [{"ID": "165", "DisplayName_lang": "Leatherworking", "ParentSkillLineID": "0"},
           {"ID": "2945", "DisplayName_lang": "Leatherworking", "ParentSkillLineID": "165"},
           {"ID": "40", "DisplayName_lang": "Poisons", "ParentSkillLineID": "0"},
           {"ID": "39", "DisplayName_lang": "Subtlety", "ParentSkillLineID": "0"},
           {"ID": "1", "DisplayName_lang": "Survival", "ParentSkillLineID": "0"},
           {"ID": "2", "DisplayName_lang": "Survival", "ParentSkillLineID": "0"}],
    "koKR": [{"ID": "165", "DisplayName_lang": "가죽세공", "ParentSkillLineID": "0"},
             {"ID": "40", "DisplayName_lang": "독", "ParentSkillLineID": "0"}],
}
# maps: 1 a continent, 10 a zone, 20 a dungeon's, 21 its second floor; areas: 100 the zone's (its
# own assignment, and the continent's), 101 a subzone of it (no assignment), 102 a dungeon on two
# floors, 103 an area of none
GAME = {
    "UiMap": [{"ID": "1", "Type": "2"}, {"ID": "10", "Type": "3"}, {"ID": "20", "Type": "4"}, {"ID": "21", "Type": "4"}],
    "AreaTable": [{"ID": "100", "ParentAreaID": "0"}, {"ID": "101", "ParentAreaID": "100"}, {"ID": "102", "ParentAreaID": "0"},
                  {"ID": "103", "ParentAreaID": "0"}],
    "UiMapAssignment": [{"UiMapID": "10", "AreaID": "100"}, {"UiMapID": "1", "AreaID": "100"}, {"UiMapID": "20", "AreaID": "102"},
                        {"UiMapID": "21", "AreaID": "102"}],
    "ChrRaces": [{"ID": "1", "PlayableRaceBit": "0"}, {"ID": "2", "PlayableRaceBit": "1"}, {"ID": "95", "PlayableRaceBit": "32"},
                 {"ID": "96", "PlayableRaceBit": "33"}, {"ID": "15", "PlayableRaceBit": "-1"}],
    "QuestXP": [{"ID": "10", **{"Difficulty_%d" % i: str(100 * (i + 1)) for i in range(10)}}],
}


def main():
    problems = []
    eglink_pack.gamedata.table = lambda name, locale=None: TABLES[locale] if name == "SkillLine" else []
    lines = eglink_pack.skill_lines()
    for name, want in (("Poisons", 40), ("Leatherworking", 165), ("가죽세공", 165), ("독", 40)):
        got = eglink_pack.skill_line(lines, name)
        if got != want:
            problems.append("skill %r: line %s, want %s" % (name, got, want))
    for name in ("Survival", "Lederverarbeitung", "poisons"):
        try:
            eglink_pack.skill_line(lines, name)
            problems.append("skill %r: a line given, want the pack stopped" % name)
        except SystemExit:
            pass
    eglink_pack.gamedata.table = lambda name, locale=None: GAME[name]
    maps = eglink_pack.area_maps()
    for area, want in ((100, ({10}, False)), (101, ({10}, True)), (102, ({20, 21}, False)), (103, (set(), False))):
        if maps(area) != want:
            problems.append("area %d: maps %s, want %s" % (area, maps(area), want))
    bits = eglink_pack.race_ids()
    for mask, want in (("0000000100000000", "95"), ("0000000300000002", "2;95;96"), ("0000000300000003", "*"), ("", "")):
        if eglink_pack.races_of(mask, bits) != want:
            problems.append("race mask %r: %r, want %r" % (mask, eglink_pack.races_of(mask, bits), want))
    xps = eglink_pack.quest_xp()
    for q, want in (({"level": 10, "xpDifficulty": 4, "xpMultiplier": 1.5}, "750"), ({"level": -1, "xpDifficulty": 4, "xpMultiplier": 1}, ""),
                    ({"level": 10, "xpDifficulty": 4}, "")):
        if eglink_pack.xp_of(q, xps) != want:
            problems.append("quest %s: xp %r, want %r" % (q, eglink_pack.xp_of(q, xps), want))
    for p in problems:
        print("FAIL", p)
    print("eglink pack: %d problems" % len(problems))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
