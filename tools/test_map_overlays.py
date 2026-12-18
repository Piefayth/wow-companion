"""
  1. addon/WowCompanion_Compendium/MapOverlays.lua is what tools/make_map_overlays.py makes now, from the build it
     names (never stale, never edited by hand)
  2. known zones' pieces (Durotar, Elwynn Forest, Tirisfal Glades) are the client's rows, read here on their
     own: the art UiMapXMapArt gives the map, each WorldMapOverlay of it with its place and size, and its
     WorldMapOverlayTile files row by row
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import game  # noqa: E402
import make_map_overlays  # noqa: E402

COMPENDIUM_UI = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Compendium")
ZONES = {1411: 11, 1429: 12, 1420: 17}  # Durotar, Elwynn Forest, Tirisfal Glades: their overlays

problems = []


def check(what, ok):
    if not ok:
        problems.append(what)


def read(name, folder=COMPENDIUM_UI):
    return open(os.path.join(folder, name), encoding="utf-8").read()


def main():
    written = read("MapOverlays.lua")
    game.BUILD = re.search(r'^build = "([^"]+)"', written, re.M).group(1)
    arts = make_map_overlays.build()
    check("1 MapOverlays.lua is not what tools/make_map_overlays.py makes now: run it",
          written == make_map_overlays.lua(arts, game.BUILD))

    art_of = {int(r["UiMapID"]): int(r["UiMapArtID"]) for r in game.db2_table("UiMapXMapArt")}
    tiles = {}
    for r in game.db2_table("WorldMapOverlayTile"):
        tiles.setdefault(int(r["WorldMapOverlayID"]), []).append((int(r["RowIndex"]), int(r["ColIndex"]), int(r["FileDataID"])))
    for zone, count in ZONES.items():
        rows = sorted((r for r in game.db2_table("WorldMapOverlay") if int(r["UiMapArtID"]) == art_of[zone]), key=lambda r: int(r["ID"]))
        want = [(int(r["TextureWidth"]), int(r["TextureHeight"]), int(r["OffsetX"]), int(r["OffsetY"]),
                 [f for _, _, f in sorted(tiles[int(r["ID"])])]) for r in rows]
        check("2 map %d has %d overlays in the client's table, %d known" % (zone, len(want), count), len(want) == count)
        check("2 map %d's pieces are not the client's rows" % zone, arts.get(art_of[zone]) == want)

    for p in problems:
        print("FAIL", p)
    print("map overlays: %d problems" % len(problems))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
