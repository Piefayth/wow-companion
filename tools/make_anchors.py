"""Writes addon/Harvest/Anchors.lua: every flight master's place in the world, Harvest's
anchors for the player's height (Height.lua).

    python -I tools/guard.py tools/make_anchors.py

From the client's own TaxiNodes table for the game's build (tools/gamedata.py): each node's
ID, the instance map it stands on (ContinentID, UnitPosition's fourth value) and its Pos (x
north, y west, z up: UnitPosition's frame). Left out: a node with no place (Pos 0, 0, 0:
the ship and zeppelin routes' stand-ins) and one at the very place of a node with a lower ID
(a copy kept under an old name). Every ID kept was taken by
C_SuperTrack.SetSuperTrackedMapPin(TaxiNode, id) in game (2026-12-02, build 71139: a made-up
ID was refused). Run again after a build changes the table; the file is committed.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gamedata  # noqa: E402

OUT = os.path.join(HERE, "..", "addon", "Harvest", "Anchors.lua")


def anchors(rows):
    """{instance map: [(id, x, y, z)]}, by ID."""
    out, at = {}, set()
    for row in sorted(rows, key=lambda r: int(r["ID"])):
        place = tuple(round(float(row["Pos_%d" % i]), 2) for i in range(3))
        key = (int(row["ContinentID"]),) + place
        if place == (0, 0, 0) or key in at:
            continue
        at.add(key)
        out.setdefault(key[0], []).append((int(row["ID"]),) + place)
    return out


def number(v):
    return ("%.2f" % v).rstrip("0").rstrip(".")


def main():
    found = anchors(gamedata.table("TaxiNodes"))
    lines = [
        "-- Written by tools/make_anchors.py from the client's TaxiNodes table, build %s: never by hand." % gamedata.BUILD,
        "-- Harvest.Anchors[instance map] = { id, x, y, z, id, x, y, z, ... }: each flight master's node",
        "-- and where it stands, in UnitPosition's frame (x north, y west, z up), in yards.",
        "Harvest.Anchors = {",
    ]
    for inst in sorted(found):
        cells = ", ".join("%d, %s, %s, %s" % (a[0], number(a[1]), number(a[2]), number(a[3])) for a in found[inst])
        lines.append("\t[%d] = { %s }," % (inst, cells))
    lines.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("%d anchors on %d maps, %d bytes" % (sum(len(v) for v in found.values()), len(found), os.path.getsize(OUT)))


if __name__ == "__main__":
    main()
