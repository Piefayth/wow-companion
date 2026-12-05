"""The settings page's rows are reachable by the controller's cursor (python -I tools/test_settings_reach.py;
needs lupa).

SmartNavigation takes a row in a scroll frame for scrolled out of view unless the point its cursor
sits at lies strictly inside the scroll frame (SmartNavigationMixin:IsButtonValid, Blizzard's
SmartNavigation.lua). A row's cursor point is its LEFT edge (WC.SetCursorAnchor's relative point;
IsButtonValid reads the relative point and drops the offset). The scroll child spans the scroll frame
from its left edge, so a row placed at the scroll child's very left lies on the edge, never inside:
4171cfd put every settings row there and no row could be reached (the player, 2026-12-04: "can't
even get my cursor into settings"). This runs SettingsPage.lua on stand-in frames that record their
points, adds a row of each kind, shows the page and lays it out, and fails a row whose cursor point
is not strictly right of the scroll frame's left edge.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402

ROOT = os.path.dirname(HERE)
SRC = os.path.join(ROOT, "addon", "WowCompanion", "SettingsPage.lua")

STAND_IN = r"""
-- anything: callable, indexable, arithmetic as 0, so the page's look code runs on it
local any
local anyMeta = {}
anyMeta.__index = function() return any end
anyMeta.__call = function() return any end
for _, op in ipairs({ "__add", "__sub", "__mul", "__div", "__unm", "__mod", "__pow" }) do
	anyMeta[op] = function() return 0 end
end
anyMeta.__concat = function() return "" end
any = setmetatable({}, anyMeta)

frames = {}
anchors = {} -- frame -> the cursor anchor's x and relative point
local Frame = {}
Frame.__index = function(self, k)
	local m = rawget(Frame, k)
	if m then return m end
	return any
end
function Frame:SetPoint(point, a, b, c, d)
	local rel, relPoint, x, y = self.parent, point, 0, 0
	if type(a) == "number" then x, y = a, b or 0
	elseif a ~= nil then
		rel = a
		if type(b) == "string" then relPoint, x, y = b, c or 0, d or 0 else x, y = b or 0, c or 0 end
	end
	self.points[point] = { rel = rel, relPoint = relPoint, x = x, y = y }
end
function Frame:ClearAllPoints() self.points = {} end
function Frame:SetAllPoints(rel) self.points.TOPLEFT = { rel = rel or self.parent, relPoint = "TOPLEFT", x = 0, y = 0 } end
function Frame:GetParent() return self.parent end
function Frame:SetParent(p) self.parent = p end
function Frame:Show() local was = self.shown self.shown = true if not was and self.scripts.OnShow then self.scripts.OnShow(self) end end
function Frame:Hide() self.shown = false end
function Frame:IsShown() return self.shown end
function Frame:SetShown(on) if on then self:Show() else self:Hide() end end
function Frame:SetScript(name, fn) self.scripts[name] = fn end
function Frame:HookScript(name, fn) self.scripts[name] = self.scripts[name] or fn end
function Frame:GetScript(name) return self.scripts[name] end
function Frame:GetObjectType() return self.kind end
function Frame:SetScrollChild(c) self.child = c c.scroller = self end
function Frame:GetFrameLevel() return 1 end
function Frame:GetChildren() return end
function Frame:GetHeight() return 36 end
function Frame:GetWidth() return 600 end
function CreateFrame(kind, name, parent)
	local f = setmetatable({ kind = kind, parent = parent, points = {}, scripts = {}, shown = true }, Frame)
	frames[#frames + 1] = f
	if name then _G[name] = f end
	return f
end
UIParent = CreateFrame("Frame", "UIParent")
function InCombatLockdown() return false end
function geterrorhandler() return function(e) error(e, 0) end end
function hooksecurefunc() end
-- every other global of the game's: anything
setmetatable(_G, { __index = function() return any end })
WC = setmetatable({
	Style = setmetatable({ BLEED_X = 9, BLEED_Y = 9, OVER_SHADE = 20, FONT = setmetatable({}, { __index = function() return "GameFontNormal" end }),
		GOLD = { 1, 0.8, 0 }, LABEL = { 1, 1, 1 }, DEEPER = 0.5 }, { __index = function() return any end }),
	ScrollBar = setmetatable({ ROOM = 20, Build = function() return CreateFrame("Frame") end }, { __index = function() return any end }),
	SetCursorAnchor = function(frame, x) anchors[frame] = { x = x, relPoint = "LEFT" } end,
}, { __index = function() return any end })
"""

KINDS = r"""
local n = 0
for _, kind in ipairs({ "dropdown", "slider", "button", "fact" }) do
	n = n + 1
	WC.SettingsPage.Add({ kind = kind, section = "S" .. n % 2, order = n, label = kind, text = "",
		options = function() return { "a" } end, get = function() return kind == "slider" and 0 or "a" end, set = function() end,
		min = 0, max = 1, steps = 1, button = "x", onClick = function() end, value = function() return "" end })
end
local host = CreateFrame("Frame", nil, UIParent)
WowCompanionSettingsPage:Hide()
WC.SettingsPage.ShowIn(host)
"""


CHECK = r"""
-- f's left edge relative to upto's, along its TOPLEFT/LEFT chain (a scroll child's left is its
-- scroll frame's)
local function left(f, upto)
	local x = 0
	while f and f ~= upto do
		local p = f.points.TOPLEFT or f.points.LEFT or f.points.BOTTOMLEFT
		if not p then
			if not f.scroller then return nil end
			f = f.scroller
		else
			if p.relPoint ~= "TOPLEFT" and p.relPoint ~= "LEFT" and p.relPoint ~= "BOTTOMLEFT" then return nil end
			x = x + p.x
			f = p.rel
		end
	end
	return f == upto and x or nil
end
local page, scroll = WowCompanionSettingsPage, nil
for _, f in ipairs(frames) do if f.kind == "ScrollFrame" and f.parent == page then scroll = f end end
local out, n = {}, 0
if not scroll then return { "the settings page has no scroll frame" }, 0 end
local edge = left(scroll, page)
for f in pairs(anchors) do
	n = n + 1
	local x = left(f, page)
	if not (x and edge) then
		out[#out + 1] = "a row's place could not be read along its left edges"
	elseif not (x > edge) then
		out[#out + 1] = ("a row's cursor point (its LEFT, x %.1f) is not inside its scroll frame (left edge %.1f): the cursor can never reach it"):format(x, edge)
	end
end
if n == 0 then out[#out + 1] = "no row set a cursor anchor" end
return out, n
"""


def main():
    lua = luagame.runtime()
    lua.execute(STAND_IN)
    lua.execute(open(SRC, encoding="utf-8").read())
    lua.execute(KINDS)
    found, n = lua.execute(CHECK)
    problems = list(found.values())
    for p in problems:
        print(p)
    print("settings reach: %d rows, %d problems" % (n, len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
