"""No frame of the Companion window's content is made with a parent once the
window is built (python -I tools/guard.py tools/test_window_frames.py; needs `pip install lupa`).

CreateFrame given a parent runs SmartNavigation's hook (SmartNavigation.lua,
SetupFrameHooks), which re-reads the window holding the parent; in a fight
that re-read is refused, "Interface action failed" for each frame. A reply
drawn in the Companion window mid-fight did it nine at a time (2026-12-01,
Style.Run's frame under a turn's divider). So every frame made while drawing
goes through WC.ChildFrame (Engine.lua), which makes it with no parent.

This loads the real Style.lua, ScrollBar.lua and Transcript.lua (and
WC.ChildFrame cut from Engine.lua) under Lua 5.1, on a stand-in of the game's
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
MARKET = os.path.join(ROOT, "addon", "WowCompanion_Market")

GAME = r"""
DRAWING, MADE = false, 0
InCombatLockdown = function() return false end
function stepMotion(dt)
    local pieces=math.max(1,math.ceil(dt/.05))
    for i=1,pieces do WC.Motion.Step(dt/pieces) end
end
local Region = {}
local function region(parent)
	return setmetatable({ parent = parent, w = 400, h = 300, text = "" }, Region)
end
local methods = {
	GetAlpha = function(s) return s.alpha or 1 end, SetAlpha = function(s, a) s.alpha = a end,
	SetScript = function(s, k, f) s[k] = f end,
    HookScript = function(s,k,f)
        local old=s[k]
        s[k]=function(...) if old then old(...) end; f(...) end
    end,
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
	CreateFontString = function(s, n, layer, tpl)
		if n ~= nil and type(n) ~= "string" then error("bad argument #1 to 'CreateFontString' (string expected, got " .. type(n) .. ")", 2) end
		if layer ~= nil and type(layer) ~= "string" then error("bad argument #2 to 'CreateFontString' (string expected, got " .. type(layer) .. ")", 2) end
		if tpl ~= nil and type(tpl) ~= "string" then error("bad argument #3 to 'CreateFontString' (string expected, got " .. type(tpl) .. ")", 2) end
		local fs = region(s)
		if CHAT then CHAT[#CHAT + 1] = fs end
		return fs
	end,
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
C_Item = { IsItemDataCachedByID = function() return true end, GetItemIconByID = function() return 135349 end, GetItemQualityByID = function() return 4 end,
	GetItemQualityColor = function() return 0.64, 0.21, 0.93 end }
C_Timer = { After = function() end }
date, time = os.date, os.time
GetPhysicalScreenSize = function() return 3840, 2160 end
IsShiftKeyDown = function() return false end
CreateColor = function() return {} end
hooksecurefunc = function() end
WC = {
	Perf = { Wrap = function(_,fn) return fn end },
	Module = function() return { On = function() end } end,
	HasAtlas = function() end, Mouse = function() return false end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	Companion = { LOG_KEEP = 300 },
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
	t:Add({who="you", text="show me [Moonfire](spell:8921)", job=7})
	local live = t:AddLive("Claude", "reading")
	local height = t.height
	t:SetLive(live, "Reading", "working", ("é|"):rep(100))
	assert(t.height >= height and live.line.fs:GetText() == "Reading")
	assert(live.body.fs:GetText():find("||", 1, true))
	t:Batch(true)
	t:Add({who="you", text="a later queued turn", job=8})
	local nextRow = t.rows[#t.rows]
	t:EndLive(live, "done", true)
	t:Batch(false)
	assert(live.head.released and live.line.released and live.body.released and t.rows[#t.rows] == nextRow)
	for i, line in ipairs(reply) do t:Add({who="claude", text=line, continued=i > 1}) end
	t:Add({who="game", text="slot 5 now spell Moonfire (was nothing)"})
	t:Add({who="error", text="nothing heard"})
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
list:Lay({ { name = "name 1", detail = "detail" }, { name = "name 2", detail = "detail" }, { name = "name 3", detail = "detail" },
	-- an errand's state row (Style.StateRow) and a plan's slab with its distance column
	{ name = "an errand", state = { words = "17 left", tone = "amber", count = "3/20", away = "1,204 yd" } },
	{ name = "a plan", slab = { stops = { "done", "next", false }, next = "Mailbox", away = "98 yd" } } }, 0, 2, 0, false,
	function(row, e)
		row:SetLines(e.name, e.detail)
		row:SetState(e.state)
		row:SetSlab(e.slab)
	end)
WC.Style.VineLine(WC.ChildFrame("Frame", t.content, true), "Thick", true, true, true)
WC.Style.Button(t.content):SetLabel("Cancel newest")
assert(WC.Style.FactBlock == nil and WC.Style.FactGrid == nil and WC.Style.FACT_GRID == nil, "Style.FactBlock and Style.FactGrid must be removed")
local sum = WC.Style.Summary(t.content)
local srows = {
	heading = "Prices",
	{ "Walked", "8%", 0.08 },
	{ "Kill worth", "43s 91c", role = "lead", sub = "Skinning 18s 95c" },
	{ "Away", "13 yd", role = "secondary", sub = "to 109 yd" },
	{ "Killed", "721", role = "detail" },
	{ "Reaction", "Hostile", role = "detail" },
	more = "More…",
}
assert(sum:Measure(srows, 600) > 0, "Summary:Measure returned 0")
sum:Set(srows, 0, 0, 600)
assert(sum.layout and sum.layout.beside and sum.layout.hasHeading and sum.layout.hasVRule and sum.layout.vRules == 2 and sum.layout.bars == 1 and sum.layout.leads == 1 and sum.layout.secondary == 1 and sum.layout.details == 2,
	"wide Summary must place heading, bars, and content-sized horizontal groups with inset vertical hairlines")
assert(sum.box ~= nil and sum.head ~= nil and sum.vRules and #sum.vRules >= 2, "Summary must use its quiet Style.Container, optional heading, and inset vertical hairlines")
sum:Set(srows, 0, 0, 180, 110)
assert(sum.layout and not sum.layout.beside and not sum.layout.hasVRule and sum.layout.height <= 110, "narrow Summary must stack and obey maxH")
sum:Hide()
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
-- a band with room: nothing moves as a state comes, ticks or goes, OR as the active tab changes
local wide = build(2400)
local before = places(wide)
for _, key in ipairs({ "l1", "l2", "r1", "r2", "quick", "" }) do
	wide.showConversation(key)
	for k, x in pairs(places(wide)) do
		assert(x == before[k], ("the conversation %q moved from %s to %s when switching to %q"):format(k, tostring(before[k]), tostring(x), key))
	end
end
for _, key in ipairs({ "l2", "", "quick" }) do
	for _, word in ipairs({ "1s", "35s", "999s", "new", "|A:voicechat-icon-mic:16:16|a", "" }) do still(wide, before, key, word) end
end
-- a band too narrow for every place's room: a place may move as a state comes or goes, never as it ticks
local narrow = build(900)
narrow.convButtons["l2"].Paint(WC.Conversations.Label("l2"), "1s")
local ticking = places(narrow)
for _, word in ipairs({ "2s", "35s", "999s" }) do still(narrow, ticking, "l2", word) end
"""


# Service indicators (AH & Mail) at the left end of every tab's header band (Style.HeadIndicators,
# registered by Market.lua and Mail.lua): present at the exact same place on Chat, Settings,
# Errands and Counter; state follows house/mailbox open & close and pending mail immediately
# whatever tab is shown; textures only (never a cursor stop, no hover, no click, no parented frame
# while drawing); right end restored to -HEAD_END; no overlap with back chevron, crumbs, title,
# age, banner, gold, status or conversation buttons at any window width or longest breadcrumbs.
HEAD_GAME = r"""
DRAWING, MADE = false, 0
local BUS, EVENT_FRAMES = {}, {}
local Region = {}
local function region(parent, kind)
	return setmetatable({ parent = parent, kind = kind, w = 400, h = 28, text = "", shown = true, alpha = 1,
		scripts = {}, hooks = {}, points = {}, attrs = {}, events = {} }, Region)
end
local methods = {
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end,
	GetFrameLevel = function(s) return s.level or 1 end, SetFrameLevel = function(s, l) s.level = l end,
	GetEffectiveScale = function() return 1 end, GetScale = function() return 1 end,
	GetVerticalScroll = function(s) return s.vs or 0 end, SetVerticalScroll = function(s, v) s.vs = v end,
	GetVerticalScrollRange = function() return 0 end,
	GetStringHeight = function() return 12 end, GetStringWidth = function(s) return #tostring(s.text or "") * 6 end,
	GetUnboundedStringWidthForText = function(_, t) return #tostring(t or "") * 6 end,
	GetText = function(s) return s.text end, SetText = function(s, t) s.text = t or "" end,
	SetTextColor = function(s, r, g, b, a) s.textColor = { r, g, b, a or 1 } end,
	GetTextColor = function(s) local c = s.textColor if not c then return 1, 1, 1, 1 end return c[1], c[2], c[3], c[4] end,
	SetVertexColor = function(s, r, g, b, a) s.vertexColor = { r, g, b, a or 1 } end,
	SetDesaturated = function(s, on) s.desat = on and true or false end,
	GetAlpha = function(s) return s.alpha or 1 end, SetAlpha = function(s, a) s.alpha = a end,
	SetTexture = function(s, t) s.texture = t end, SetAtlas = function(s, a) s.atlas = a end,
	SetColorTexture = function(s, r, g, b, a) s.colour = { r, g, b, a } end,
	SetPoint = function(s, ...) s.point = { ... } s.points[#s.points + 1] = { ... } end,
	ClearAllPoints = function(s) s.point, s.points, s.allPoints = nil, {}, nil end,
	SetAllPoints = function(s, to) s.allPoints = to or true end,
	Show = function(s)
		s.shown = true
		if s.scripts.OnShow then s.scripts.OnShow(s) end
		for _, h in ipairs(s.hooks.OnShow or {}) do h(s) end
	end,
	Hide = function(s) s.shown = false end,
	SetShown = function(s, on)
		local was = s.shown
		s.shown = on and true or false
		if s.shown and not was then
			if s.scripts.OnShow then s.scripts.OnShow(s) end
			for _, h in ipairs(s.hooks.OnShow or {}) do h(s) end
		end
	end,
	IsShown = function(s) return s.shown end,
	IsVisible = function(s) local f = s while f do if not f.shown then return false end f = f.parent end return true end,
	IsMouseOver = function() return false end,
	GetParent = function(s) return s.parent end, SetParent = function(s, p) s.parent = p end,
	GetTop = function() return 100 end, GetBottom = function() return 0 end, GetRight = function(s) return s.w end,
	GetLeft = function() return 0 end,
	CreateTexture = function(s) local t = region(s, "Texture") TEXTURES[#TEXTURES + 1] = t return t end,
	CreateFontString = function(s, n, layer, tpl)
		if n ~= nil and type(n) ~= "string" then error("bad argument #1 to 'CreateFontString' (string expected, got " .. type(n) .. ")", 2) end
		if layer ~= nil and type(layer) ~= "string" then error("bad argument #2 to 'CreateFontString' (string expected, got " .. type(layer) .. ")", 2) end
		if tpl ~= nil and type(tpl) ~= "string" then error("bad argument #3 to 'CreateFontString' (string expected, got " .. type(tpl) .. ")", 2) end
		return region(s, "FontString")
	end,
	CreateLine = function(s) return region(s, "Line") end,
	GetNormalTexture = function(s) return region(s, "Texture") end,
	GetPushedTexture = function(s) return region(s, "Texture") end,
	GetHighlightTexture = function(s) return region(s, "Texture") end,
	GetDisabledTexture = function(s) return region(s, "Texture") end,
	IsEnabled = function() return true end,
	SetScript = function(s, k, f) s.scripts[k] = f end, GetScript = function(s, k) return s.scripts[k] end,
	HookScript = function(s, k, f) s.hooks[k] = s.hooks[k] or {} table.insert(s.hooks[k], f) end,
	SetAttribute = function(s, k, v) s.attrs[k] = v end, GetAttribute = function(s, k) return s.attrs[k] end,
	RegisterEvent = function(s, e) s.events[e] = true EVENT_FRAMES[s] = true end,
	UnregisterAllEvents = function(s) s.events = {} end,
	SetID = function(s, id) s.id = id end, GetID = function(s) return s.id or 1 end,
	SetFontObject = function(s, f) s.font = f end,
	SetWordWrap = function(s, on) s.wraps = on end,
	GetObjectType = function(s) return s.kind end,
	SetClipsChildren = function(s, on) s.clips = on end,
	SetTexCoord = function(s, ...) s.coords = { ... } end,
	SetBlendMode = function(s, mode) s.blend = mode end,
	SetGradient = function(s, ...) s.gradient = { ... } end,
}
Region.__index = function(s, k)
	if methods[k] then return methods[k] end
	if type(k) == "string" and (Widget(k) or (rawget(s, "template") and Known(k))) then return function() end end
end
function CreateFrame(kind, name, parent, template)
	if parent ~= nil and DRAWING then
		error("a " .. kind .. " made with a parent while drawing:\n" .. debug.traceback(), 2)
	end
	if DRAWING then MADE = MADE + 1 end
	local f = region(parent, kind)
	f.template = template
	if name then _G[name] = f end
	if template and parent == nil then
		for part in template:gmatch("[^,%s]+") do
			if part == "PanelTopTabButtonTemplate" or part == "PanelTabButtonTemplate" then
				error(part .. " cannot be created parentless (PanelTabButtonMixin:OnShow indexes self:GetParent())", 2)
			end
		end
	end
	if template and template:find("ButtonFrameTemplate", 1, true) then
		f.NineSlice = region(f, "Frame")
		-- its border's pieces, each a texture (dressed in our frame art)
		for _, piece in ipairs({ "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
			"TopEdge", "BottomEdge", "LeftEdge", "RightEdge" }) do f.NineSlice[piece] = f.NineSlice:CreateTexture() end
		f.TitleContainer = region(f, "Frame")
		f.CloseButton = region(f, "Button")
		f.Bg = region(f, "Texture")
	end
	return f
end
function CreateFont(name) local f = region(nil, "Font") _G[name] = f return f end
for _, font in ipairs({ "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall",
	"GameFontNormalLarge", "ChatFontNormal", "GameFontDisableSmall", "GameFontHighlightMed2" }) do
	_G[font] = region(nil, "Font")
end
UIParent = region(nil, "Frame")
UIParent.w, UIParent.h = 1920, 1080
GameTooltip = region(nil, "GameTooltip")
GameTooltip.IsOwned = function() return false end
GRAY_FONT_COLOR = { r = 0.5, g = 0.5, b = 0.5 }
UIPanelWindows = {}
ATTACHMENTS_MAX_SEND, ATTACHMENTS_MAX_RECEIVE = 12, 12
MAX_COD_AMOUNT, COPPER_PER_GOLD = 10000, 10000
Enum = {
	PlayerInteractionType = { MailInfo = 17 },
	ItemClass = { Weapon = 2, Armor = 4 },
	TooltipDataLineType = { Blank = 1, SellPrice = 11, ItemName = 22, Separator = 23 },
}
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
CreateColor = function() return {} end
hooksecurefunc = function() end
GetPhysicalScreenSize = function() return 3840, 2160 end
GetTime = function() return 100 end
time = function() return 1000 end
date = os.date
debugprofilestop = CPU_MS
InCombatLockdown = function() return false end
SecureHandlerWrapScript = function() end
SecureHandlerSetFrameRef = function() end
RegisterStateDriver = function() end
GetMoney = function() return 1000000 end
GetInboxNumItems = function() return 0, 0 end
HasSendMailItem = function() return false end
GetSendMailPrice = function() return 30 end
HAS_NEW_MAIL = false
HasNewMail = function() return HAS_NEW_MAIL end
UnitFactionGroup = function() return "Horde" end
C_Map = { GetBestMapForUnit = function() return nil end, GetPlayerMapPosition = function() return nil end }
C_Mail = { IsCommandPending = function() return false end }
C_Timer = { After = function() end }
C_Item = { IsItemDataCachedByID = function() return true end, GetItemInfo = function() return nil end, GetItemIconByID = function() return 134400 end }
C_TooltipInfo = { GetHyperlink = function() return nil end }
C_CurrencyInfo = { GetCoinTextureString = function(c) return tostring(c) .. "c" end }
PanelTemplates_SetNumTabs = function(f, n) f.numTabs = n end
PanelTemplates_SetTab = function(f, id) f.selectedTab = id end
WowCompanionAgentDB = {}
WowCompanionMarketDB = {}
SETTINGS_ROWS, TEXTURES = {}, {} -- every settings row added; every texture made
UNHEARD = false -- WC.Link.Unheard's answer: the companion heard
WowCompanion_Glyph = function() return "[g]" end
WowCompanion_SetConversation = function() end
WowCompanion_ViewSlot = function() return "" end
WowCompanion_Strip = { Command = function() end }
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
geterrorhandler = function() return function(e) error(e, 0) end end

function FIRE(ev, ...)
	for f in pairs(EVENT_FRAMES) do
		if f.events[ev] and f.scripts.OnEvent then f.scripts.OnEvent(f, ev, ...) end
	end
end

WC = {
	Saved = function() end,
	Send = function(msg, ...)
		for _, fn in ipairs(BUS[msg] or {}) do fn(...) end
	end,
	Module = function()
		return { On = function(_, msg, fn)
			BUS[msg] = BUS[msg] or {}
			table.insert(BUS[msg], fn)
		end }
	end,
	Say = function() end,
	Problem = function() end,
	Problems = function() return {} end,
	ProviderProblems = function() return {} end,
	HasAtlas = function() return { width = 16, height = 16 } end,
	Mouse = function() return false end,
	Pointed = function() return nil end,
	AfterCombat = function(fn) fn() end,
	MarkFocusable = function() end, MarkIgnored = function() end, HoldCursor = function() end, SetCursorAnchor = function() end,
	MarkTextScroll = function() end, RereadCursor = function() end,
	HidePanel = function() end,
	House = { Here = function() return "Horde" end, Cut = function() return 0.05 end, Pays = function(t) return t end },
	Stats = { Middle = function() return 0 end },
	Link = { Unheard = function() return UNHEARD end },
	Trade = { Me = function() return "Me" end, Record = function() return {} end, Mine = function() return {}, {} end },
	Conversations = { list = { "", "l1", "l2", "r1", "r2", "quick" },
		Label = function(k) return k == "" and "Main" or ("Conv " .. k) end, Wire = function(k) return k end },
	Pad = { Chord = function(k) return k == "" and { "PADSOCIAL" } or { "PAD" .. k } end },
	Companion = { LOG_KEEP = 300, modules = function() return {} end, clear = function() end },
	SettingsPage = { Add = function(row) SETTINGS_ROWS[#SETTINGS_ROWS + 1] = row end, ShowIn = function() end },
	FocusArt = { Dress = function() end },
	IsFocused = function() return false end,
	Perf = { Wrap = function(_, fn) return fn end },
}
"""

HEAD_CHECK = r"""
assert(type(WC.Style.HeadIndicator) == "function", "Core Style.HeadIndicator registry missing")
assert(type(WC.Style.HeadIndicators) == "function", "Core Style.HeadIndicators header part missing")

local win = WC.Window.buildLog()
win:Show()
-- Add Errands and Counter tabs using the real WC.ToolPage, matching ErrandsRoute and AuctionCounter
local errandsTool, counterTool
WC.Companion.AddTab("Errands", function(p)
	local stepPlace = { id = "plan:step", title = "Buy Heavy Leather",
		head = function() return "12 of 20 stops" end, items = function() return {} end }
	local planPlace = { id = "plan:run", title = "Orgrimmar Auction & Mail Run",
		head = function() return "12 of 20 stops" end,
		items = function() return { { kind = "door", key = "st1", name = "Buy Heavy Leather", dest = { place = stepPlace } } } end }
	local home = { id = "plans", title = "Plans", items = function() return { { kind = "door", key = "p1", name = "Orgrimmar Auction & Mail Run", dest = { place = planPlace } } } end }
	errandsTool = WC.ToolPage(p, home, "Errands", {}, {})
	errandsTool._plan, errandsTool._step = planPlace, stepPlace
end)
WC.Companion.AddTab("Counter", function(p)
	local versionsPlace = { id = "versions:1", title = "Other versions",
		head = function() return "100g 00s 00c", "10 min ago", [[Interface\Icons\INV_BannerPVP_01]] end,
		items = function() return {} end }
	local itemPlace = { id = "sell:item", title = "Bandit Cinch of the Owl",
		head = function() return "100g 00s 00c", "10 min ago", [[Interface\Icons\INV_BannerPVP_01]] end,
		items = function() return { { kind = "door", key = "v1", name = "Other versions", dest = { place = versionsPlace } } } end }
	local sellPlace = { id = "sell", title = "Sell",
		head = function() return "100g 00s 00c", "10 min ago", [[Interface\Icons\INV_BannerPVP_01]] end,
		items = function() return { { kind = "door", key = "i1", name = "Bandit Cinch of the Owl", dest = { place = itemPlace } } } end }
	local home = { id = "counter", title = "Counter",
		head = function() return "100g 00s 00c", "10 min ago", [[Interface\Icons\INV_BannerPVP_01]] end,
		items = function() return { { kind = "door", key = "s1", name = "Sell", dest = { place = sellPlace } } } end }
	counterTool = WC.ToolPage(p, home, "Counter", {}, {})
	counterTool._sell, counterTool._item, counterTool._versions = sellPlace, itemPlace, versionsPlace
end)
-- Settings page is always the last tab in win.pages
local settingsPage = win.pages[#win.pages]
local chatBar = win.headIndicators
local settingsBar = settingsPage.headIndicators
local errandsBar = errandsTool.header.indicators
local counterBar = counterTool.header.indicators
local bars = { Chat = chatBar, Settings = settingsBar, Errands = errandsBar, Counter = counterBar }

-- 1. Both indicators present at the left end of every tab at the exact same place and size; pure textures (no button, no hover/click)
local expectOffset1 = WC.Style.HEAD_PAD + WC.Style.HEAD_IND_SIZE / 2
local expectOffset2 = WC.Style.HEAD_PAD + WC.Style.HEAD_IND_SIZE + WC.Style.HEAD_IND_GAP + WC.Style.HEAD_IND_SIZE / 2
local refOffset1, refOffset2, refSize
for name, bar in pairs(bars) do
	assert(bar ~= nil, name .. " tab has no Style.HeadIndicators bar")
	assert(#bar.items == 2, name .. " tab has " .. tostring(#bar.items) .. " indicators, wanted 2")
	local ah, mail = bar.items[1], bar.items[2]
	-- the house indicator is the house's banner: away, the player's faction's (Horde here)
	assert(ah.key == "house" and ah.tex.texture == [[Interface\Icons\INV_BannerPVP_01]],
		name .. " tab AH indicator icon mismatch: " .. tostring(ah.tex.texture))
	assert(mail.key == "mail" and mail.tex.texture == [[Interface\Icons\INV_Letter_15]],
		name .. " tab Mail indicator icon mismatch: " .. tostring(mail.tex.texture))
	for _, it in ipairs({ ah, mail }) do
		assert(it.tex.kind == "Texture", name .. ": indicator must be a Texture, not " .. tostring(it.tex.kind))
		assert(not it.tex.scripts.OnClick and not it.tex.scripts.OnEnter, name .. ": indicator must have no hover/click")
		assert(it.tex.point[1] == "CENTER" and it.tex.point[3] == "LEFT" and it.tex.point[4] == it.offset and it.tex.point[5] == 0,
			name .. ": indicator not anchored CENTER to head LEFT at its offset, y=0")
	end
	assert(ah.offset == expectOffset1 and mail.offset == expectOffset2 and ah.size == WC.Style.HEAD_IND_SIZE and mail.size == WC.Style.HEAD_IND_SIZE,
		("%s indicator geometry (%s,%s,%s) differs from left spec (%s,%s,%s)"):format(
			name, tostring(ah.offset), tostring(mail.offset), tostring(ah.size),
			tostring(expectOffset1), tostring(expectOffset2), tostring(WC.Style.HEAD_IND_SIZE)))
	if not refOffset1 then
		refOffset1, refOffset2, refSize = ah.offset, mail.offset, ah.size
	else
		assert(ah.offset == refOffset1 and mail.offset == refOffset2 and ah.size == refSize and mail.size == refSize,
			("%s indicator geometry (%s,%s,%s) differs from reference (%s,%s,%s)"):format(
				name, tostring(ah.offset), tostring(mail.offset), tostring(ah.size),
				tostring(refOffset1), tostring(refOffset2), tostring(refSize)))
	end
end

-- Helper to assert state across ALL tabs simultaneously while Chat stays selected
local function assertStates(label, ahOn, mailOn, mailMarked)
	for name, bar in pairs(bars) do
		local ah, mail = bar.items[1], bar.items[2]
		assert(ah.on == ahOn, ("%s [%s]: ah.on=%s want %s"):format(label, name, tostring(ah.on), tostring(ahOn)))
		assert(ah.tex.desat == (not ahOn), ("%s [%s]: ah desat=%s"):format(label, name, tostring(ah.tex.desat)))
		assert((ah.tex:GetAlpha() == 1) == ahOn, ("%s [%s]: ah alpha=%s"):format(label, name, tostring(ah.tex:GetAlpha())))
		assert(ah.lit[1].shown == ahOn, ("%s [%s]: ah gold frame shown=%s"):format(label, name, tostring(ah.lit[1].shown)))
		assert(mail.on == mailOn, ("%s [%s]: mail.on=%s want %s"):format(label, name, tostring(mail.on), tostring(mailOn)))
		assert(mail.tex.desat == (not mailOn), ("%s [%s]: mail desat=%s"):format(label, name, tostring(mail.tex.desat)))
		assert((mail.tex:GetAlpha() == 1) == mailOn, ("%s [%s]: mail alpha=%s"):format(label, name, tostring(mail.tex:GetAlpha())))
		assert(mail.lit[1].shown == mailOn, ("%s [%s]: mail gold frame shown=%s"):format(label, name, tostring(mail.lit[1].shown)))
		assert(mail.marked == mailMarked and mail.mark.shown == mailMarked,
			("%s [%s]: mail mark shown=%s want %s"):format(label, name, tostring(mail.mark.shown), tostring(mailMarked)))
		assert(mail.mark.atlas == "communities-icon-notification", name .. ": mail mark atlas mismatch")
	end
end

-- 2. Live updates while Chat tab is active (and zero frames created while drawing/updating)
win.SelectTab(1) -- Chat tab shown
assertStates("initial", false, false, false)

DRAWING, MADE = true, 0
FIRE("AUCTION_HOUSE_SHOW")
assertStates("AH opened", true, false, false)
FIRE("AUCTION_HOUSE_CLOSED")
assertStates("AH closed", false, false, false)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.MailInfo)
assertStates("Mail opened", false, true, false)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", Enum.PlayerInteractionType.MailInfo)
assertStates("Mail closed", false, false, false)
HAS_NEW_MAIL = true
FIRE("UPDATE_PENDING_MAIL")
assertStates("Pending mail while dim", false, false, true)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.MailInfo)
assertStates("Pending mail while lit", false, true, true)
HAS_NEW_MAIL = false
FIRE("UPDATE_PENDING_MAIL")
assertStates("Pending mail cleared while lit", false, true, false)
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", Enum.PlayerInteractionType.MailInfo)
assertStates("All off again", false, false, false)
assert(MADE == 0, "updating header indicators made " .. MADE .. " frames")
DRAWING = false

-- 3. Same indicator place & no overlap with any tab's other header content at all 3 window widths
-- (Small, Medium, Large), including at the longest breadcrumbs each tab can show, and right end
-- restored to -HEAD_END (no indicator room reserved there).
local function rightOf(pt, W)
	assert(pt and pt[1] == "RIGHT", "expected RIGHT anchor")
	local dx = type(pt[2]) == "number" and pt[2] or pt[4]
	return W + dx
end
local function leftOf(pt)
	assert(pt and pt[1] == "LEFT", "expected LEFT anchor")
	return type(pt[2]) == "number" and pt[2] or pt[4]
end
-- a tool page's trail (Style.Trail): the first crumb's left, the earlier crumbs' right end (nil with
-- one crumb), the title's (the last crumb's) left and right end
local function trailOf(t)
	local shown = {}
	for _, b in ipairs(t.header.trail.buttons) do if b.shown ~= false then shown[#shown + 1] = b end end
	local last = shown[#shown]
	local before = shown[#shown - 1]
	return leftOf(shown[1].point), before and leftOf(before.point) + before:GetWidth() or nil,
		leftOf(last.point), leftOf(last.point) + last:GetWidth()
end
-- rightmost edge of the indicators including the 9x9 notification mark anchored TOPRIGHT (-1, -1)
local indMarkRight = refOffset2 + refSize / 2 + 3.5
local HEAD_END = WC.Style.HEAD_END
for _, winW in ipairs({ 560, 760, 980 }) do
	local bandW = winW - 6 - (6 + 6 + 14) -- RIM + (RIM + 2*CLOSE_PAD + CLOSE)

	-- Chat
	win.SelectTab(1)
	assert(win.convWell:IsShown(), "returning to Chat hid its conversation header")
	chatBar.head:SetSize(bandW, 28)
	for _, h in ipairs(chatBar.head.hooks.OnSizeChanged or {}) do h(chatBar.head) end
	local titleLeft = leftOf(win.convTitle.point)
	assert(titleLeft >= indMarkRight, ("Chat at %d: title overlaps indicators (%g < %g)"):format(winW, titleLeft, indMarkRight))
	local titleRight = titleLeft + win.convTitle:GetWidth()
	local maxRight = 0
	for key, b in pairs(win.convButtons) do
		local bx = leftOf(b.point)
		local br = bx + b:GetWidth()
		assert(bx >= titleRight, ("Chat at %d: conv %s overlaps title (%g < %g)"):format(winW, key, bx, titleRight))
		if br > maxRight then maxRight = br end
	end
	assert(math.abs(maxRight - (bandW - HEAD_END)) < 1e-6,
		("Chat at %d: right end not restored to HEAD_END (%g ~= %g)"):format(winW, maxRight, bandW - HEAD_END))

	-- Settings (longest section name + longest state "not heard from")
	win.SelectTab(#win.pages)
	assert(not win.convWell:IsShown(), "the Chat header stayed visible on Settings")
	UNHEARD = "companion not heard from"
	WC.Send("SETTINGS_WHERE", "Companion window")
	settingsBar.head:SetSize(bandW, 28)
	for _, h in ipairs(settingsBar.head.hooks.OnSizeChanged or {}) do h(settingsBar.head) end
	if settingsBar.head.scripts.OnUpdate then settingsBar.head.scripts.OnUpdate(settingsBar.head, 2) end
	local stTitle, stState = settingsPage.headTitle, settingsPage.headState
	local stTitleLeft = leftOf(stTitle.point)
	local stStateRight = rightOf(stState.point, bandW)
	local stStateLeft = stStateRight - stState:GetStringWidth()
	assert(stTitleLeft >= indMarkRight, ("Settings at %d: title overlaps indicators (%g < %g)"):format(winW, stTitleLeft, indMarkRight))
	assert(stStateRight == bandW - HEAD_END, ("Settings at %d: state right end not restored (%g ~= %g)"):format(winW, stStateRight, bandW - HEAD_END))
	assert(stTitleLeft + stTitle:GetWidth() <= stStateLeft,
		("Settings at %d: title overlaps state (%g > %g)"):format(winW, stTitleLeft + stTitle:GetWidth(), stStateLeft))

	-- Counter: front (depth 1) and deepest 4-level breadcrumbs with gold + age at right
	win.SelectTab(3)
	counterTool.head:SetSize(bandW, 28)
	counterTool.head.parent:SetSize(bandW, 400)
	while counterTool.nav:Depth() > 1 do counterTool:Pop() end
	counterTool:Draw()
	assert(not counterTool.header.back:IsShown(), ("Counter root at %d: back chevron should be hidden"):format(winW))
	local _, _, rootTitleLeft = trailOf(counterTool)
	assert(rootTitleLeft >= indMarkRight, ("Counter root at %d: title overlaps indicators (%g < %g)"):format(winW, rootTitleLeft, indMarkRight))
	counterTool:Push(counterTool._sell)
	counterTool:Push(counterTool._item)
	counterTool:Push(counterTool._versions)
	counterTool:Draw()
	assert(counterTool.header.back:IsShown(), ("Counter deep at %d: back chevron should be shown"):format(winW))
	local cBackLeft = leftOf(counterTool.header.back.point)
	local cBackRight = cBackLeft + counterTool.header.back:GetWidth()
	local cCrumbsLeft, cCrumbsRight, cTitleLeft, cTitleEnd = trailOf(counterTool)
	local goldRight = rightOf(counterTool.header.state.point, bandW)
	local goldLeft = goldRight - counterTool.header.state:GetStringWidth()
	local ageRight = rightOf(counterTool.header.age.point, bandW)
	local ageLeft = ageRight - counterTool.header.age:GetStringWidth()
	assert(cBackLeft >= indMarkRight, ("Counter at %d: back chevron overlaps indicators (%g < %g)"):format(winW, cBackLeft, indMarkRight))
	assert(cCrumbsLeft >= cBackRight, ("Counter at %d: crumbs overlap back chevron (%g < %g)"):format(winW, cCrumbsLeft, cBackRight))
	assert(cTitleLeft >= cCrumbsRight, ("Counter at %d: title overlaps crumbs (%g < %g)"):format(winW, cTitleLeft, cCrumbsRight))
	assert(goldRight == bandW - HEAD_END, ("Counter at %d: gold right end not restored (%g ~= %g)"):format(winW, goldRight, bandW - HEAD_END))
	assert(ageRight <= goldLeft, ("Counter at %d: age overlaps gold (%g > %g)"):format(winW, ageRight, goldLeft))
	assert(cTitleEnd <= ageLeft, ("Counter at %d: title overlaps age (%g > %g)"):format(winW, cTitleEnd, ageLeft))

	-- Errands: front (depth 1) and deepest breadcrumbs with stops count at right
	win.SelectTab(2)
	errandsTool.head:SetSize(bandW, 28)
	errandsTool.head.parent:SetSize(bandW, 400)
	while errandsTool.nav:Depth() > 1 do errandsTool:Pop() end
	errandsTool:Draw()
	assert(not errandsTool.header.back:IsShown(), ("Errands root at %d: back chevron should be hidden"):format(winW))
	assert(select(3, trailOf(errandsTool)) >= indMarkRight, ("Errands root at %d: title overlaps indicators"):format(winW))
	errandsTool:Push(errandsTool._plan)
	errandsTool:Push(errandsTool._step)
	errandsTool:Draw()
	assert(errandsTool.header.back:IsShown(), ("Errands deep at %d: back chevron should be shown"):format(winW))
	local eBackLeft = leftOf(errandsTool.header.back.point)
	local eBackRight = eBackLeft + errandsTool.header.back:GetWidth()
	local eCrumbsLeft, eCrumbsRight, eTitleLeft, eTitleEnd = trailOf(errandsTool)
	local eStateRight = rightOf(errandsTool.header.state.point, bandW)
	local eStateLeft = eStateRight - errandsTool.header.state:GetStringWidth()
	assert(eBackLeft >= indMarkRight, ("Errands at %d: back chevron overlaps indicators (%g < %g)"):format(winW, eBackLeft, indMarkRight))
	assert(eCrumbsLeft >= eBackRight, ("Errands at %d: crumbs overlap back chevron (%g < %g)"):format(winW, eCrumbsLeft, eBackRight))
	assert(eTitleLeft >= eCrumbsRight, ("Errands at %d: title overlaps crumbs (%g < %g)"):format(winW, eTitleLeft, eCrumbsRight))
	assert(eStateRight == bandW - HEAD_END, ("Errands at %d: state right end not restored (%g ~= %g)"):format(winW, eStateRight, bandW - HEAD_END))
	assert(eTitleEnd <= eStateLeft, ("Errands at %d: title overlaps state (%g > %g)"):format(winW, eTitleEnd, eStateLeft))

	-- Re-verify indicator coordinates stay identical across all 4 tabs at this window width
	for name, bar in pairs(bars) do
		assert(bar.items[1].offset == refOffset1 and bar.items[2].offset == refOffset2 and bar.items[1].size == refSize,
			("%s at %d: indicator geometry shifted"):format(name, winW))
	end
end

-- The page frame (docs/looks.md 2026-12-10, the player's pick of its trial), held by the geometry:
-- nothing stands between the window's frame and the pages or the transcript. The room and the chat
-- run from the header's rule to the foot's, border to border; the foot is the header turned over,
-- its gold rule over its slate, on the rim; the header's art stops at its rule, and each rule casts
-- the same shadow into the room; a page is its room, never clipped (SetClipsChildren on the room hid
-- every page in game, 2026-12-09), its grounds reaching no further than it, so its wells' own
-- padding is every margin (Style.PANEL_PAD).
do
	for _, r in ipairs(SETTINGS_ROWS) do assert(r.label ~= "Page frame", "Settings still offers the page frame's trial") end
	local chat = win.chatWell
	local page = win.pages[#win.pages]
	local room = page:GetParent()
	local function num(pattern) return tonumber((WINDOW_SRC:match(pattern))) end
	local RIM, BAND = num("local RIM = ([%d.]+)"), num("local BAND = ([%d.]+)")
	local RULE_FOOT, FOOT = num("local RULE_FOOT, FOOT = ([%d.]+)"), num("local RULE_FOOT, FOOT = [%d.]+, ([%d.]+)")
	assert(RIM and BAND and RULE_FOOT and FOOT, "Window.lua's RIM, BAND, RULE_FOOT or FOOT not read")
	local function at(f, point)
		for _, p in ipairs(f.points) do if p[1] == point then return p[#p - 1], p[#p] end end
	end
	local function on(f, point)
		for _, p in ipairs(f.points) do if p[1] == point then return p[2], p[3] end end
	end
	-- the foot: the header's art, its slate on the rim and its rule along the slate's top
	local slate, rule = nil, nil
	for _, t in ipairs(TEXTURES) do
		if t.shown and t.parent == win and type(t.texture) == "string" and t.texture:find("Frame%-TopEdge") then
			if t.coords and math.abs(t.coords[3] - BAND / RULE_FOOT) < 1e-6 and math.abs(t.coords[4] - 1) < 1e-6 then rule = t else slate = t end
		end
	end
	assert(slate and rule, "the foot's slate or rule is missing")
	local sx, sy = at(slate, "BOTTOMLEFT")
	assert(sx == RIM and sy == RIM and slate.h == FOOT, "the foot's slate is not on the rim, the legend's height")
	local r = rule.points[1]
	assert(r[1] == "BOTTOMLEFT" and r[2] == slate and r[3] == "TOPLEFT" and rule.h == RULE_FOOT - BAND,
		"the header's rule is not along the foot's top")
	-- the room and the chat: from the header's rule, border to border, down to the foot's rule
	for name, f in pairs({ room = room, chat = chat }) do
		local x, y = at(f, "TOPLEFT")
		assert(x == RIM and y == -RULE_FOOT, ("the %s does not start on the header's rule at the border (%s, %s)"):format(name, tostring(x), tostring(y)))
		local rel, point = on(f, "BOTTOMRIGHT")
		assert(rel == rule and point == "TOPRIGHT", ("the %s does not end on the foot's rule"):format(name))
		assert(not f.clips, "the " .. name .. " clips")
	end
	for _, t in ipairs(TEXTURES) do
		assert(not (t.parent == room and t.shown), "the room draws a texture of its own")
	end
	assert(page.allPoints == true, "a page is not its room")
	-- the header's art stops at its rule; one shadow under it, the same over the foot's
	local slice = win.NineSlice
	assert(slice.TopLeftCorner.h == RULE_FOOT and slice.TopRightCorner.h == RULE_FOOT, "the header's art does not stop at its rule")
	local head, below = {}, {}
	for _, t in ipairs(TEXTURES) do
		local p = t.points[1]
		if t.shown and p and type(t.texture) == "string" and t.texture:find("ShadowOverlay") then
			if p[1] == "TOPLEFT" and p[#p] == -RULE_FOOT then head[#head + 1] = t
			elseif p[2] == rule and p[3] == "TOPLEFT" then below[#below + 1] = t end
		end
	end
	assert(#head == 1 and #below == 1, ("%d shadows under the header's rule, %d over the foot's"):format(#head, #below))
	assert(head[1].h == below[1].h and head[1].alpha == below[1].alpha, "the two rules' shadows differ")
	-- every page's grounds (its rock, its stone) are the page's own bounds
	local grounds = 0
	for _, t in ipairs(TEXTURES) do
		for _, pg in pairs(win.pages) do
			if t.parent == pg and t.allPoints then grounds = grounds + 1 end
		end
		for _, pg in pairs(win.pages) do
			if t.parent == pg and #t.points > 0 then
				for _, p in ipairs(t.points) do
					assert(not (p[1] == "TOPLEFT" and #p == 3 and (p[2] < 0 or p[3] > 0)), "a page's ground reaches past it")
				end
			end
		end
	end
	assert(grounds >= 2, ("%d page grounds found"):format(grounds))
end
-- a tab added again (its file run again: wow-companion dev-load) is the same tab with a new page,
-- filled anew; the old page hidden for good
do
	local tabs, at = #win.Tabs, nil
	for i, tab in ipairs(win.Tabs) do if tab.Text:GetText() == "Counter" then at = i end end
	local old, filled = win.pages[at], nil
	WC.Companion.AddTab("Counter", function(p) filled = p end)
	assert(#win.Tabs == tabs, "a tab added again made another tab")
	assert(filled and win.pages[at] == filled and filled ~= old, "a tab added again kept its old page")
	assert(not old:IsShown(), "the tab's old page still shows")
end

"""


def check_readings():
    lua = luagame.runtime()
    lua.execute("""
        HIDDEN = {}
        function issecretvalue(v) return v == HIDDEN end
        function time() return 42 end
        WC = { Style = { Count = tostring, QUEST = {log="log"} } }
    """)
    lua.execute(open(os.path.join(CORE, "LiveValue.lua"), encoding="utf-8").read())
    lua.execute("""
        local function read(kind) return WC.LiveValue.Read({kind=kind, id=1, need=3}) end
        local function throws() error("restricted") end
        local function missing(kind)
            local r = read(kind)
            assert(r.status=="unavailable" and r.progress==nil and r.done==nil and not r.state, kind)
        end
        C_CurrencyInfo = { GetCurrencyInfo = throws }
        missing("currency")
        local coin = {}
        C_CurrencyInfo.GetCurrencyInfo = function() return coin end
        missing("currency")
        coin.quantity = HIDDEN
        missing("currency")
        coin.quantity = 0
        local r = read("currency")
        assert(r.value=="0 / 3" and r.progress==0 and r.done==false)

        missing("xp")
        assert(read("xp").label=="XP")
        UnitXP, UnitXPMax, UnitLevel = throws, throws, throws
        missing("xp")
        local level, limit = 12, 100
        UnitLevel = function() return level end
        GetMaxPlayerLevel = function() return 60 end
        UnitXPMax = function() return limit end
        missing("xp")
        UnitXP = function() return 0 end
        r = read("xp")
        assert(r.label=="Level 12" and r.progress==0 and r.value=="0%")
        limit = 0
        missing("xp")
        level = 60
        assert(read("xp").value=="Max")

        C_Reputation = { GetFactionDataByID = throws }
        missing("reputation")
        local rep = {nextReactionThreshold=3}
        C_Reputation.GetFactionDataByID = function() return rep end
        missing("reputation")
        rep.currentStanding = 0
        assert(read("reputation").value=="0" and not read("reputation").progress)
        rep.currentReactionThreshold = 0
        assert(read("reputation").value=="0 / 3" and read("reputation").progress==0)
        rep.nextReactionThreshold = HIDDEN
        assert(read("reputation").value=="0" and not read("reputation").progress)

        C_QuestLog = { IsQuestFlaggedCompleted=function() return false end, GetLogIndexForQuestID=function() return 1 end }
        missing("quest")
        assert(read("quest").mark=="log")
        C_QuestLog.IsComplete = throws
        missing("quest")
        local complete
        C_QuestLog.IsComplete = function() return complete end
        missing("quest")
        complete = HIDDEN
        missing("quest")
        complete = false
        assert(read("quest").state=="accepted" and read("quest").status=="ready")
        complete = true
        assert(read("quest").state=="complete" and read("quest").value=="Ready")
    """)


def main():
    check_readings()
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    luagame.gate(lua)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(CORE, "Motion.lua"),
                 os.path.join(AGENT, "Transcript.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    made = lua.execute(DRAW)
    lua.execute(open(os.path.join(AGENT, "ConvList.lua"), encoding="utf-8").read())
    lua.execute(CONV)

    # Header indicators across all tabs (Chat, Settings, Errands, Counter)
    hl = luagame.runtime()
    luagame.strict(hl)
    hl.execute(HEAD_GAME)
    luagame.gate(hl)
    hl.execute(child.group(0))
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "Nav.lua"),
                 os.path.join(CORE, "Chart.lua"), os.path.join(CORE, "Lines.lua"), os.path.join(CORE, "MapView.lua"), os.path.join(CORE, "ScrollBar.lua"), os.path.join(CORE, "Row.lua"), os.path.join(CORE, "PageChrome.lua"), os.path.join(CORE, "ToolPage.lua"), os.path.join(CORE, "ToolMouse.lua"),
                 os.path.join(MARKET, "Market.lua"), os.path.join(MARKET, "Mail.lua"),
                 os.path.join(CORE, "Motion.lua"),
                 os.path.join(AGENT, "Transcript.lua"), os.path.join(AGENT, "ConvList.lua"), os.path.join(AGENT, "Window.lua"),
                 os.path.join(AGENT, "WindowKeys.lua")):
        hl.execute(open(path, encoding="utf-8").read())
    hl.globals().WINDOW_SRC = open(os.path.join(AGENT, "Window.lua"), encoding="utf-8").read()
    hl.execute(HEAD_CHECK)
    print(f"window frames: {made} made while drawing, none with a parent; header indicators verified across tabs; a tab added again is one tab")
    return 0


if __name__ == "__main__":
    sys.exit(main())
