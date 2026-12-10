"""WC.ReturnFocus gives the controller to a shown window of ours, one already in the cycle too
(python -I tools/guard.py tools/test_return_focus.py; needs lupa).

Engine.lua's WC.ReturnFocus and WC.IsFocused on a model of Blizzard's controls manager as its code
reads (Blizzard_GamepadSharedUtility/FrameControlsManager.lua): FrameShown returns at once, focusing
nothing, for a frame already among the shown frames; else it adds the frame and focuses it; FrameHidden
takes a frame out, the focus passing to another when it had it. The first version called FrameShown
alone: a bag item used at the auction house left the cursor in the bags (the player, 2026-12-05).
  - an open window without the focus takes it, and is in the cycle once;
  - a window not in the cycle yet joins it with the focus;
  - a window that has the focus is left alone (nothing called);
  - in a fight, and for a hidden window, nothing is called.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ENGINE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "addon", "WowCompanion", "Engine.lua")

GAME = r"""
CALLS, FIGHT = 0, false
InCombatLockdown = function() return FIGHT end
local function frame(name) return { name = name, shown = true, IsShown = function(self) return self.shown end, GetParent = function() end } end
BAGS, OURS, OTHER = frame("bags"), frame("ours"), frame("other")
M = { shownFrames = {}, isUIFocused = true, focusedFrame = nil }
local function index(f) for i, x in ipairs(M.shownFrames) do if x == f then return i end end return 0 end
function M:FrameShown(f, isPopup, focus)
	CALLS = CALLS + 1
	if index(f) > 0 then return false end
	table.insert(self.shownFrames, f)
	self.isUIFocused = true
	if focus ~= false then self.focusedFrame = f end
	return true
end
function M:FrameHidden(f)
	CALLS = CALLS + 1
	local i = index(f)
	if i == 0 then return false end
	table.remove(self.shownFrames, i)
	if self.focusedFrame == f then self.focusedFrame = self.shownFrames[1] end
end
function STATE()
	local t = {}
	for i, f in ipairs(M.shownFrames) do t[i] = f.name end
	return table.concat(t, ",") .. " focus " .. tostring(M.focusedFrame and M.focusedFrame.name)
end
WC = {}
local function manager() return M end
"""


def main():
    engine = open(ENGINE, encoding="utf-8").read()
    parts = []
    for name in ("IsFocused", "ReturnFocus"):
        m = re.search(r"(?ms)^(\s*)function WC\.%s\(.*?^\1end$" % name, engine)
        if not m:
            sys.exit("WC.%s not found in Engine.lua" % name)
        parts.append(m.group(0))
    lua = luagame.runtime()
    lua.execute(GAME + "\n".join(parts))
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s: %r, wanted %r" % (name, got, expect))

    state = lua.eval("STATE")
    lua.execute("M:FrameShown(OURS) M:FrameShown(BAGS)")
    want("the bags have the focus, ours open", state(), "ours,bags focus bags")
    lua.execute("WC.ReturnFocus(OURS)")
    want("an open window without the focus takes it, in the cycle once", state(), "bags,ours focus ours")
    lua.execute("CALLS = 0 WC.ReturnFocus(OURS)")
    want("a window with the focus is left alone", lua.eval("CALLS"), 0)
    lua.execute("WC.ReturnFocus(OTHER)")
    want("a window not in the cycle joins it with the focus", state(), "bags,ours,other focus other")
    lua.execute("FIGHT = true CALLS = 0 WC.ReturnFocus(OURS) FIGHT = false")
    want("in a fight nothing is called", lua.eval("CALLS"), 0)
    lua.execute("BAGS.shown = false CALLS = 0 WC.ReturnFocus(BAGS)")
    want("a hidden window is not asked for", lua.eval("CALLS"), 0)
    panels = engine[engine.index('local panels = kept'):engine.index('-- Tell the controller')]
    lua.execute(GAME + r"""
local E, owed = {}, {}
local function kept() return {} end
local function key(kind, f) return kind .. f.name end
local function owe(k, fn) owed[k] = fn end
local later = owe
Enum = { AddOnRestrictionType = { Combat = 1 }, AddOnRestrictionState = { Activating = 1 } }
function CreateFrame() return { RegisterEvent = function() end, SetScript = function(_, _, fn) START = fn end } end
UIPanelWindows = { ours = {} }
function OURS:GetName() return self.name end
function OURS:IsProtected() return false end
function OURS:Hide() self.shown = false M:FrameHidden(self) end
function OURS:Show() self.shown = true end
function ShowUIPanel(f) f:Show() M:FrameShown(f) end
function OURS:GetNumPoints() return 0 end
function OURS:IsClampedToScreen() return true end
function OURS:SetClampedToScreen() end
function OURS:ClearAllPoints() end
function OURS:SetPoint() end
""" + panels + r"""
WC.ShowPanel(OURS)
M:FrameShown(BAGS)
START(nil, nil, 1, 1)
FIGHT = true
WC.HidePanel(OURS)
WC.ShowPanel(OURS)
FIGHT = false
for _, fn in pairs(owed) do fn() end
assert(M.focusedFrame == OURS and OURS:IsShown(), "reopened window lost focus at combat end")
""")
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("return focus: an open window takes the controller, one already in the cycle too")
    return 0


if __name__ == "__main__":
    sys.exit(main())
