"""The EG Link pack's rules that need no download (python -I tools/test_eglink_pack.py).

A lesson's skill is the requirement EG Link recorded, by its name in the recorder's language: the one
skill line without a parent of exactly that name in the client's SkillLine table of one of the
pack's languages (Kaplak's Blind needs Poisons 1; the line its spell is of, Subtlety, is not it), and
the pack stops on a name no line or several lines have.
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
    for p in problems:
        print("FAIL", p)
    print("eglink pack: %d problems" % len(problems))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
