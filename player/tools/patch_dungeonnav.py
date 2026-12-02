"""Our two changes to a DungeonNav release (player/integrations-notes.md), applied
to its installed folder: python -I player/tools/patch_dungeonnav.py "<AddOns>/DungeonNav"

1. Its ToggleWorldMap hook goes: it closed Blizzard's world map from addon code
   (HideUIPanel), which taints the controller's focus.
2. DungeonNavView, the view for a controller (Providers/DungeonNav.lua): pan,
   turn and tilt, fit. Its own math, on its own locals, which nothing outside
   its file can reach otherwise.

Each change is found by its text; a release where one is not found exactly once
stops here with nothing written, to be read again by hand."""

import sys
from pathlib import Path

HOOK = """        BuildMinimapButton()
        hooksecurefunc("ToggleWorldMap", function()
            if CurrentMap() then
                if WorldMapFrame and WorldMapFrame:IsShown() then
                    HideUIPanel(WorldMapFrame)
                end
                ToggleWindow()
            end
        end)
"""

SLASH = """SLASH_DUNGEONNAV1, SLASH_DUNGEONNAV2 = "/dnav", "/dungeonnav"
"""

VIEW = """-- WoW Companion: the view for a controller (pixels, radians, tilt's own units)
DungeonNavView = {
    Pan = function(dx, dy)
        if not (frame and map and frame:IsShown()) then return end
        offsetX, offsetY = offsetX + dx, offsetY + dy
        ApplyView()
    end,
    Turn = function(dyaw, dtilt)
        if not (frame and map and stack and frame:IsShown()) then return end
        yaw, tilt = yaw + dyaw, math.max(0.2, math.min(1, tilt + dtilt))
        ShowGroups()
        ShowMarks()
    end,
    Fit = function()
        if frame and map and frame:IsShown() then Fit() end
    end,
    Stacked = function() return stack end,
}

"""


def main(folder):
    path = Path(folder) / "DungeonNav.lua"
    text = path.read_text(encoding="utf-8")
    nl = "\r\n" if "\r\n" in text else "\n"
    edits = [(HOOK, "        BuildMinimapButton()\n"), (SLASH, VIEW + SLASH)]
    for old, new in edits:
        old, new = old.replace("\n", nl), new.replace("\n", nl)
        if text.count(old) != 1:
            sys.exit(f"not found exactly once in {path}:\n{old[:200]}")
        text = text.replace(old, new)
    path.write_bytes(text.encode("utf-8"))
    print(f"patched {path}")


if __name__ == "__main__":
    main(sys.argv[1])
