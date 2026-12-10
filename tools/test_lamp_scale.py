"""The lit row's lamp keeps its proportion at any resolution (python -I tools/test_lamp_scale.py;
needs lupa).

A look's size is in UI units, drawn as whole physical pixels, at least one (Style.Snap, Style.lua).
The lamp was approved at 3840x2160 at the player's scale (about 2 pixels a unit: a two-line row 94
px, 47 at 1920x1080): its lines 4 pixels there and the wash under the foot line 5. Counted in
physical pixels, the lines stood twice as thick in proportion at 1920x1080 (the player, 2026-12-08).
Its lines stand on the row's edges, where the dividers are (the foot line lifted off the row's foot
stood above the divider: the player, 2026-12-09), the wash under the foot line below the row.

This loads the real Style.lua under the game's Lua on a stand-in of the frames, lays a two-line
row's lamp at each screen height with the window at that scale, resolves its bands' anchors and
checks, in physical pixels: at 2160 the lines 4 and the lift 5, as approved; at every height the
lines and the lift the approved ones as units, at that height's pixels, rounded, at least 1 (so
whole pixels); the top line to the foot line filling the row from its top to its foot with nothing
between the bands, the wash under the foot line below the row; and the space between the lines on
the row's middle.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")

# the player's scale: pixels a unit at 3840x2160 (a two-line row of 48 units drawn 94 px)
PER_UNIT_4K = 94 / 48
ROW_UNITS = 48

GAME = r"""
SCREEN_H, SCALE = 2160, 1
local Region = {}
local function region(parent)
	return setmetatable({ parent = parent, w = 400, h = 0, points = {}, text = "" }, Region)
end
local methods = {
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end,
	GetFrameLevel = function() return 1 end, GetEffectiveScale = function() return SCALE end,
	SetPoint = function(s, point, rel, relPoint, x, y)
		if type(rel) == "number" then rel, relPoint, x, y = nil, nil, rel, relPoint end
		s.points[#s.points + 1] = { point = point, rel = rel or s.parent, relPoint = relPoint or point, x = x or 0, y = y or 0 }
	end,
	ClearAllPoints = function(s) s.points = {} end,
	Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
	SetShown = function(s, on) s.shown = on and true or false end, IsShown = function(s) return s.shown end,
	GetParent = function(s) return s.parent end,
	CreateTexture = function(s) return region(s) end,
	CreateFontString = function(s) return region(s) end,
	SetTexture = function(s, t) s.texture = t end,
	SetTexCoord = function(s, ...) s.coord = { ... } end,
}
Region.__index = function(s, k)
	if methods[k] then return methods[k] end
	if type(k) == "string" and Widget(k) then return function() end end
end
function CreateFrame(kind, name, parent) local f = region(parent) if name then _G[name] = f end return f end
function CreateFont(name) local f = region() _G[name] = f return f end
GetPhysicalScreenSize = function() return SCREEN_H * 16 / 9, SCREEN_H end
CreateColor = function() return {} end
hooksecurefunc = function() end
C_Timer = { After = function() end }
WC = { Kept = function(n) KEPT = KEPT or {} KEPT[n] = KEPT[n] or {} return KEPT[n] end, 
	Module = function() return { On = function() end } end,
	HasAtlas = function() end, Mouse = function() return false end,
	ChildFrame = function(kind, parent) return CreateFrame(kind, nil, parent) end,
}
"""

# a region's top and foot in its row's units, up from the row's foot, from its anchors
LAY = r"""
local function edges(r, row)
	if r == row then return row.h, 0 end
	local top, foot
	for _, p in ipairs(r.points) do
		local rt, rf = edges(p.rel, row)
		local y = (p.relPoint:find("TOP") and rt or p.relPoint:find("BOTTOM") and rf or (rt + rf) / 2) + p.y
		if p.point:find("TOP") then top = y elseif p.point:find("BOTTOM") then foot = y end
	end
	top = top or foot + r.h
	foot = foot or top - r.h
	return top, foot
end
function LAMP_AT(high, scale, units)
	SCREEN_H, SCALE = high, scale
	local row = CreateFrame("Button")
	row.h = units
	local lamp = WC.Style.Lamp(row)
	lamp:Show()
	local px = WC.Style.Pixel(row)
	local out = {}
	for i, t in ipairs(lamp.bands) do
		local top, foot = edges(t, row)
		out[i] = { top / px, foot / px, t:IsShown() }
	end
	return out, row.h / px
end
"""


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    luagame.gate(lua)
    for name in ("Background.lua", "Style.lua"):
        lua.execute(open(os.path.join(CORE, name), encoding="utf-8").read())
    lua.execute(LAY)
    # the window's scale that gives the player's pixels a unit at 2160 (the screen 768 units at 1)
    scale = PER_UNIT_4K * 768 / 2160
    faults, said = [], []
    for high in (2160, 1440, 1080, 768):
        bands, row_px = lua.eval("LAMP_AT")(high, scale, ROW_UNITS)
        bands = [(bands[i][1], bands[i][2], bands[i][3]) for i in range(1, len(bands) + 1)]
        k = high / 2160
        # the approved 4 and 5 pixels as units (2 and 2.5), at this height's pixels a unit, rounded
        per_unit = PER_UNIT_4K * k
        want_line, want_lift = (max(1, int(units * per_unit + 0.5)) for units in (2, 2.5))
        if high == 2160 and (want_line, want_lift) != (4, 5):
            faults.append(f"the approved lamp is not 4 and 5 at 2160 but {want_line} and {want_lift}")
        (t1, f1, _), (t2, f2, _), (t3, f3, _), (t4, f4, _) = bands
        line, lift, foot_line = t1 - f1, t4 - f4, t3 - f3
        for i, (_, _, shown) in enumerate(bands, 1):
            if not shown:
                faults.append(f"{high}: band {i} hidden")
        if abs(t1 - row_px) > 1e-6 or abs(f3) > 1e-6:
            faults.append(f"{high}: the lines span {f3:.2f} to {t1:.2f}, not the row's 0 to {row_px:.2f}")
        if abs(t4) > 1e-6:
            faults.append(f"{high}: the wash under the foot line begins at {t4:.2f}, not the row's foot")
        if abs(f1 - t2) > 1e-6 or abs(f2 - t3) > 1e-6 or abs(f3 - t4) > 1e-6:
            faults.append(f"{high}: the bands do not meet: {bands}")
        if abs(line - want_line) > 1e-6 or abs(foot_line - want_line) > 1e-6:
            faults.append(f"{high}: the lines are {line:.2f} and {foot_line:.2f} px, not {want_line}")
        if abs(lift - want_lift) > 1e-6:
            faults.append(f"{high}: the lift is {lift:.2f} px, not {want_lift}")
        # the space between the lines: its middle over the row's, against the approved one's in proportion
        over = (f1 + t3) / 2 - row_px / 2
        if abs(over) > 1e-6:
            faults.append(f"{high}: the space between the lines stands {over:.2f} px over the row's middle")
        said.append(f"{high}: lines {line:.0f}, lift {lift:.0f}, space {over:+.1f} px of a {row_px:.0f} px row")
    if faults:
        print("lamp scale: FAIL\n  " + "\n  ".join(faults))
        return 1
    print("lamp scale: ok (" + "; ".join(said) + ")")
    return 0


if __name__ == "__main__":
    sys.exit(main())
