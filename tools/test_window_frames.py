"""No frame of the Companion window's content is made with a parent once the
window is built (python -I tools/test_window_frames.py; needs `pip install lupa`).

CreateFrame given a parent runs SmartNavigation's hook (SmartNavigation.lua,
SetupFrameHooks), which re-reads the window holding the parent; in a fight
that re-read is refused, "Interface action failed" for each frame. A reply
drawn in the Companion window mid-fight did it nine at a time (2026-12-01,
Style.Run's frame under a turn's divider). So every frame made while drawing
goes through WC.ChildFrame (Engine.lua), which makes it with no parent.

This loads the real Style.lua, ScrollBar.lua and Transcript.lua (and
WC.ChildFrame cut from Engine.lua) under LuaJIT, on a stand-in of the game's
frames whose CreateFrame fails when given a parent while drawing; builds the
transcript, then draws every kind of line the transcript knows (headings,
bullets, links, quotes, dividers, code, pictures, notes, the work entry), each
of its words in one of the chat's own fonts (Transcript.lua's: the window's sizes), a
clear and a replay, the pending lines' turn backing, a list's rows, a vine
and a button. A positive control first proves the stand-in does fail.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
AGENT = os.path.join(ROOT, "addon", "WowCompanion_Agent")

GAME = r"""
DRAWING, MADE = false, 0
local Region = {}
local function region(parent)
	return setmetatable({ parent = parent, w = 400, h = 300, text = "" }, Region)
end
local methods = {
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end,
	GetFrameLevel = function() return 1 end, GetEffectiveScale = function() return 1 end,
	GetVerticalScroll = function() return 0 end, GetVerticalScrollRange = function() return 0 end,
	GetStringHeight = function() return 12 end, GetStringWidth = function(s) return #tostring(s.text or "") * 6 end,
	SetPoint = function(s, ...) s.point = { ... } end,
	GetUnboundedStringWidthForText = function(_, t) return #t * 6 end,
	GetText = function(s) return s.text end, SetText = function(s, t) s.text = t end,
	GetTextColor = function() return 1, 1, 1 end,
	GetTop = function() return 100 end, GetBottom = function() return 0 end,
	IsVisible = function() return true end, IsShown = function() return true end,
	GetParent = function(s) return s.parent end, SetParent = function(s, p) s.parent = p end,
	CreateTexture = function(s) return region(s) end,
	CreateFontString = function(s) local fs = region(s) if CHAT then CHAT[#CHAT + 1] = fs end return fs end,
	SetFontObject = function(s, font) s.font = font end,
	GetNormalTexture = function(s) return region(s) end, GetPushedTexture = function(s) return region(s) end,
	GetHighlightTexture = function(s) return region(s) end, GetDisabledTexture = function(s) return region(s) end,
	IsEnabled = function() return true end,
}
-- a method of the game's (luagame.strict) this does not keep is a no-op, a name no frame has
-- reads nil, so calling a misspelt one fails as in the game; a field never set reads nil, as on the game's frames
Region.__index = function(s, k)
	if methods[k] then return methods[k] end
	-- a bare widget answers the client's widget methods; a frame made from a template its mixins' too
	if type(k) == "string" and (Widget(k) or (rawget(s, "template") and Known(k))) then return function() end end
end
function CreateFrame(kind, name, parent, template)
	if parent ~= nil and DRAWING then
		error("a " .. kind .. " made with a parent while drawing:\n" .. debug.traceback(), 2)
	end
	if DRAWING then MADE = MADE + 1 end
	local f = region(parent)
	if name then _G[name] = f end
	return f
end
function CreateFont(name) local f = region() _G[name] = f return f end
for _, font in ipairs({ "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall",
	"GameFontNormalLarge", "ChatFontNormal", "GameFontDisableSmall", "GameFontHighlightMed2" }) do
	_G[font] = region()
end
GameTooltip = region()
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
C_Spell = { GetSpellTexture = function() return 136096 end }
C_Item = { GetItemIconByID = function() return 135349 end, GetItemQualityByID = function() return 4 end,
	GetItemQualityColor = function() return 0.64, 0.21, 0.93 end }
C_Timer = { After = function() end }
date, time = os.date, os.time
GetPhysicalScreenSize = function() return 3840, 2160 end
IsShiftKeyDown = function() return false end
CreateColor = function() return {} end
hooksecurefunc = function() end
WC = {
	Module = function() return { On = function() end } end,
	HasAtlas = function() end, Mouse = function() return false end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	Companion = { LOG_KEEP = 300 },
	FadeStacked = function(tex) return tex end, -- Window.lua's (the faded window's stacked stones)
}
"""

DRAW = r"""
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
debugprofilestop = debugprofilestop or CPU_MS
local list = WC.Style.List(t.content, function() end)
DRAWING = true

-- the control: the stand-in refuses a parented frame while drawing
assert(not pcall(CreateFrame, "Frame", nil, window), "the stand-in let a parented frame through")

local reply = {
	"# A heading", "## A smaller one", "Some **bold**, `code` and ![x](icon:spell:8921) inline.",
	"", "- a bullet with [Moonfire](spell:8921) and [Thunderfury](item:19019)",
	"  - nested, [a quest](quest:123)", "1. numbered", "> a quote", "> with [Moonfire](spell:8921)",
	">", "---", "```", "code | line", "```", "![shot](shot:name:200x100)", "plain words",
}
local function conversation()
	t:Add("you", "show me [Moonfire](spell:8921)", false, nil, 7)
	local live = t:AddLive("Claude", "reading")
	t:EndLive(live, "done", true)
	for i, line in ipairs(reply) do t:Add("claude", line, i > 1) end
	t:Add("game", "slot 5 now spell Moonfire (was nothing)")
	t:Add("error", "nothing heard")
	t:EndLive(t:AddLive("Claude", "working"), "cancelled", false)
end
CHAT = {}
conversation()
-- every word the transcript drew in one of the chat's own fonts
assert(#CHAT > 0, "the transcript drew no words")
for _, fs in ipairs(CHAT) do
	assert(type(fs.font) == "string" and fs.font:find("^WowCompanionChat"), "a transcript line not in a chat font: " .. tostring(fs.text))
end
CHAT = nil
t:Clear()
t:Hold(true)
conversation()
conversation()
t:Hold(false)
t:Layout()
WC.Transcript.turnBand(t.content, "you")
list:View(0, 300)
list:Lay({ { name = "name 1", detail = "detail" }, { name = "name 2", detail = "detail" }, { name = "name 3", detail = "detail" } }, 0, 2, 0, false,
	function(row, e) row:SetLines(e.name, e.detail) end)
WC.Style.VineLine(WC.ChildFrame("Frame", t.content, true), "Thick", true, true, true)
WC.Style.Button(t.content):SetLabel("Cancel newest")
return MADE
"""


# The Chat tab's header (ConvList.lua): a conversation's place never moves as a state comes, ticks or
# goes after any name (the player, 2026-12-05: "when a timer is ticking all the tabs move around")
CONV = r"""
DRAWING = false
WC.Conversations = { list = { "", "l1", "l2", "r1", "r2", "quick" }, Label = function(k) return k == "" and "Main" or ("Conv " .. k) end }
WC.Pad = { Chord = function(k) return k == "" and { "PADSOCIAL" } or { "PAD" .. k } end }
WowCompanion_Glyph = function() return "[g]" end
WowCompanion_SetConversation = function() end
WC.Window = { Menu = function() end }
local function build(w)
	local frame, well = {}, CreateFrame("Frame")
	well.w, well.h = w, 28
	WC.Companion.ConvList(frame, well)
	return frame
end
local function places(frame)
	local out = {}
	for key, b in pairs(frame.convButtons) do out[key] = b.point and b.point[4] end
	return out
end
local function still(frame, before, key, word)
	frame.convButtons[key].Paint(WC.Conversations.Label(key), word)
	for k, x in pairs(places(frame)) do
		assert(x == before[k], ("the conversation %q moved from %s to %s as %q showed %q"):format(k, tostring(before[k]), tostring(x), key, word))
	end
end
-- a band with room: nothing moves as a state comes, ticks or goes (the stand-in draws a letter 6
-- wide and the mic's escape as its letters, so "room" here is wide)
local wide = build(2400)
local before = places(wide)
for _, key in ipairs({ "l2", "", "quick" }) do
	for _, word in ipairs({ "1s", "35s", "999s", "new", "|A:voicechat-icon-mic:16:16|a", "" }) do still(wide, before, key, word) end
end
-- a band too narrow for every place's room: a place may move as a state comes or goes, never as it ticks
local narrow = build(900)
narrow.convButtons["l2"].Paint(WC.Conversations.Label("l2"), "1s")
local ticking = places(narrow)
for _, word in ipairs({ "2s", "35s", "999s" }) do still(narrow, ticking, "l2", word) end
"""


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    luagame.gate(lua)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    for path in (os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(AGENT, "Transcript.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    made = lua.execute(DRAW)
    lua.execute(open(os.path.join(AGENT, "ConvList.lua"), encoding="utf-8").read())
    lua.execute(CONV)
    print(f"window frames: {made} made while drawing, none with a parent")
    return 0


if __name__ == "__main__":
    sys.exit(main())
