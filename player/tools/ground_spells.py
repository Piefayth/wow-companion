"""Builds player/addons/SimpleController_QuickCast/GroundSpells.lua: every spell with an effect aimed at a
spot on the ground (SpellEffect ImplicitTarget 87), from the build's DB2 that
tools/gamedata.py fetched. Run: python -I player/tools/ground_spells.py <SpellEffect csv>"""
import csv
import sys

def main(path):
    ids = set()
    with open(path, newline="", encoding="utf-8") as fh:
        for r in csv.DictReader(fh):
            if r["ImplicitTarget_0"] == "87" or r["ImplicitTarget_1"] == "87":
                ids.add(int(r["SpellID"]))
    ids = sorted(ids)
    rows = ["\t" + ", ".join(f"[{i}]=1" for i in ids[k:k + 10]) + "," for k in range(0, len(ids), 10)]
    out = ("-- Spells placed on the ground (a circle to place), from the client's own data: every\n"
           "-- spell with an effect whose target is a spot on the ground (SpellEffect ImplicitTarget\n"
           f"-- 87, TARGET_DEST_DEST), {len(ids)} of them, for Quick cast (QuickCast.lua). Items count by the\n"
           "-- spell they cast. Built offline by player/tools/ground_spells.py from the build's DB2.\n"
           "local _, qc = ...\nQC.GROUND = {\n" + "\n".join(rows) + "\n}\n")
    with open("player/addons/SimpleController_QuickCast/GroundSpells.lua", "w", encoding="utf-8", newline="\n") as fh:
        fh.write(out)
    print(len(ids), "spells")

if __name__ == "__main__":
    main(sys.argv[1])
