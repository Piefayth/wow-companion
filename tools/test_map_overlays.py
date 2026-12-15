"""The Compendium's whole maps (python -I tools/guard.py tools/test_map_overlays.py; needs lupa).

  1. addon/WowCompanion_Compendium/MapOverlays.lua is what tools/make_map_overlays.py makes now, from the build it
     names (never stale, never edited by hand)
  2. known zones' pieces (Durotar, Elwynn Forest, Tirisfal Glades) are the client's rows, read here on their
     own: the art UiMapXMapArt gives the map, each WorldMapOverlay of it with its place and size, and its
     WorldMapOverlayTile files row by row
  3. MapArt draws every piece of a map's art where the game says nothing is explored (no exploration API
     at all in the stand-in), each at its place in the art
"""
import math
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402  (contained)
import gamedata  # noqa: E402
import make_map_overlays  # noqa: E402

ADDON = os.path.join(os.path.dirname(HERE), "addon", "Harvest_Checklist")
COMPENDIUM_UI = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Compendium")
ZONES = {1411: 11, 1429: 12, 1420: 17}  # Durotar, Elwynn Forest, Tirisfal Glades: their overlays

problems = []


def check(what, ok):
    if not ok:
        problems.append(what)


def read(name, folder=COMPENDIUM_UI):
    return open(os.path.join(folder, name), encoding="utf-8").read()


STAND_IN = r"""
local shown = {}
SHOWN = shown
local function texture()
	local t = { rect = nil }
	function t:Show() shown[self] = true end
	function t:Hide() shown[self] = nil end
	function t:SetTexture(f) self.file = f end
	function t:SetTexCoord(...) self.coord = { ... } end
	function t:SetSize() end
	function t:SetPoint() end
	function t:SetShown(v) shown[self] = v or nil end
	return t
end
FRAME = { CreateTexture = function() return texture() end }
C_Map = {
	GetMapArtLayers = function() return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256, minScale = 1, maxScale = 1 } } end,
	GetMapArtLayerTextures = function() local t = {} for i = 1, 12 do t[i] = 1000 + i end return t end,
	GetMapArtID = function(map) return ART[map] end,
}
"""


def main():
    written = read("MapOverlays.lua")
    gamedata.BUILD = re.search(r'^build = "([^"]+)"', written, re.M).group(1)
    arts = make_map_overlays.build()
    check("1 MapOverlays.lua is not what tools/make_map_overlays.py makes now: run it",
          written == make_map_overlays.lua(arts, gamedata.BUILD))

    art_of = {int(r["UiMapID"]): int(r["UiMapArtID"]) for r in gamedata.table("UiMapXMapArt")}
    tiles = {}
    for r in gamedata.table("WorldMapOverlayTile"):
        tiles.setdefault(int(r["WorldMapOverlayID"]), []).append((int(r["RowIndex"]), int(r["ColIndex"]), int(r["FileDataID"])))
    for zone, count in ZONES.items():
        rows = sorted((r for r in gamedata.table("WorldMapOverlay") if int(r["UiMapArtID"]) == art_of[zone]), key=lambda r: int(r["ID"]))
        want = [(int(r["TextureWidth"]), int(r["TextureHeight"]), int(r["OffsetX"]), int(r["OffsetY"]),
                 [f for _, _, f in sorted(tiles[int(r["ID"])])]) for r in rows]
        check("2 map %d has %d overlays in the client's table, %d known" % (zone, len(want), count), len(want) == count)
        check("2 map %d's pieces are not the client's rows" % zone, arts.get(art_of[zone]) == want)

    lua = luagame.runtime()
    lua.execute(STAND_IN)
    lua.globals().ART = lua.table_from({m: art_of[m] for m in ZONES})
    lua.execute(read("Game.lua", ADDON))
    for name in ("MapOverlays.lua", "MapArt.lua"):
        lua.execute(read(name))
    for zone in ZONES:
        pieces = sum(math.ceil(w / 256) * math.ceil(h / 256) for w, h, _, _, _ in arts[art_of[zone]])
        art = lua.eval("WowCompanionCompendium.MapArt.New(FRAME)")
        art.Draw(art, zone)
        drawn = lua.eval("function(art) local n = 0 for i = 1, art.shown[2] do if SHOWN[art.overlays[i]] then n = n + 1 end end return n end")(art)
        check("3 map %d drew %d of its %d overlay pieces with nothing explored" % (zone, drawn, pieces), drawn == pieces)
        first = arts[art_of[zone]][0]
        t = art.overlays[1]
        check("3 map %d's first piece: file %s at %s, the pack's %d at %d, %d" % (zone, t.file, (t.rect[1], t.rect[2]), first[4][0], first[2], first[3]),
              t.file == first[4][0] and (t.rect[1], t.rect[2]) == (first[2], first[3]))

    for p in problems:
        print("FAIL", p)
    print("map overlays: %d problems" % len(problems))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
