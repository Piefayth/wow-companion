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
MARKET = os.path.join(ROOT, "addon", "WowCompanion_Market")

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


# Service indicators (AH & Mail) in every tab's header band (Style.HeadIndicators, registered by
# Market.lua and Mail.lua): present at the exact same place on Chat, Settings, Errands and Counter;
# state follows house/mailbox open & close and pending mail immediately whatever tab is shown;
# textures only (never a cursor stop, no hover, no click, no parented frame while drawing); no
# overlap with title, crumbs, age, banner, gold, status or conversation buttons at any window width.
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
	ClearAllPoints = function(s) s.point, s.points = nil, {} end,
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
	CreateTexture = function(s) return region(s, "Texture") end,
	CreateFontString = function(s) return region(s, "FontString") end,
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
	if template and template:find("PanelTopTabButtonTemplate", 1, true) then
		f.Text = f:CreateFontString()
		if parent then
			parent.Tabs = parent.Tabs or {}
			parent.Tabs[#parent.Tabs + 1] = f
		end
	end
	if template and template:find("ButtonFrameTemplate", 1, true) then
		f.NineSlice = region(f, "Frame")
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
C_Item = { GetItemInfo = function() return nil end, GetItemIconByID = function() return 134400 end }
C_TooltipInfo = { GetHyperlink = function() return nil end }
C_CurrencyInfo = { GetCoinTextureString = function(c) return tostring(c) .. "c" end }
PanelTemplates_SetNumTabs = function(f, n) f.numTabs = n end
PanelTemplates_SetTab = function(f, id) f.selectedTab = id end
WowCompanionAgentDB = {}
WowCompanionMarketDB = {}
WowCompanion_IsUp = function() return true end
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
	MarkFocusable = function() end, MarkIgnored = function() end, HoldCursor = function() end,
	MarkTextScroll = function() end, RereadCursor = function() end,
	HidePanel = function() end,
	House = { Here = function() return "Horde" end, Cut = function() return 0.05 end, Pays = function(t) return t end },
	Stats = { Middle = function() return 0 end },
	Trade = { Me = function() return "Me" end, Record = function() return {} end, Mine = function() return {}, {} end },
	MailModel = { Read = function() return { rows = {} } end, Waiting = function() return { rows = {}, money = 0 } end },
	Conversations = { list = { "", "l1", "l2", "r1", "r2", "quick" },
		Label = function(k) return k == "" and "Main" or ("Conv " .. k) end, Wire = function(k) return k end },
	Pad = { Chord = function(k) return k == "" and { "PADSOCIAL" } or { "PAD" .. k } end },
	Companion = { LOG_KEEP = 300, modules = function() return {} end, clear = function() end },
	SettingsPage = { Add = function() end, ShowIn = function() end },
	FocusArt = { Dress = function() end },
	Window = { KeyGlyph = function(p) return p:CreateTexture() end, AimPage = function() end,
		FightReady = function() end, Menu = function() end, StepConversation = function() end },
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
	local planPlace = { id = "plan:run", title = "Orgrimmar Run",
		head = function() return "1 of 3 stops" end, items = function() return {} end }
	local home = { id = "plans", title = "Plans", items = function() return { { key = "p1", name = "Orgrimmar Run", go = planPlace } } end }
	errandsTool = WC.ToolPage(p, home, "Errands", {}, {})
	errandsTool._plan = planPlace
end)
WC.Companion.AddTab("Counter", function(p)
	local sellPlace = { id = "sell:1", title = "Heavy Leather",
		head = function() return "100g 00s 00c", "10 min ago", [[Interface\Icons\INV_BannerPVP_01]] end,
		items = function() return {} end }
	local home = { id = "counter", title = "Counter",
		head = function() return "100g 00s 00c", "10 min ago", [[Interface\Icons\INV_BannerPVP_01]] end,
		items = function() return { { key = "s1", name = "Sell", go = sellPlace } } end }
	counterTool = WC.ToolPage(p, home, "Counter", {}, {})
	counterTool._sell = sellPlace
end)
-- Settings page is always the last tab in win.pages
local settingsPage = win.pages[#win.pages]
local chatBar = win.headIndicators
local settingsBar = settingsPage.headIndicators
local errandsBar = errandsTool.indicators
local counterBar = counterTool.indicators
local bars = { Chat = chatBar, Settings = settingsBar, Errands = errandsBar, Counter = counterBar }

-- 1. Both indicators present on every tab at the exact same place and size; pure textures (no button, no hover/click)
local refOffset1, refOffset2, refSize
for name, bar in pairs(bars) do
	assert(bar ~= nil, name .. " tab has no Style.HeadIndicators bar")
	assert(#bar.items == 2, name .. " tab has " .. tostring(#bar.items) .. " indicators, wanted 2")
	local ah, mail = bar.items[1], bar.items[2]
	assert(ah.key == "house" and ah.tex.texture == [[Interface\Icons\INV_Hammer_15]],
		name .. " tab AH indicator icon mismatch: " .. tostring(ah.tex.texture))
	assert(mail.key == "mail" and mail.tex.texture == [[Interface\Icons\INV_Letter_15]],
		name .. " tab Mail indicator icon mismatch: " .. tostring(mail.tex.texture))
	for _, it in ipairs({ ah, mail }) do
		assert(it.tex.kind == "Texture", name .. ": indicator must be a Texture, not " .. tostring(it.tex.kind))
		assert(not it.tex.scripts.OnClick and not it.tex.scripts.OnEnter, name .. ": indicator must have no hover/click")
		assert(it.tex.point[1] == "CENTER" and it.tex.point[3] == "RIGHT" and it.tex.point[5] == 0,
			name .. ": indicator not anchored CENTER to head RIGHT, y=0")
	end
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

-- 3. No overlap with any tab's other header content at all 3 window widths (Small, Medium, Large)
local function rightOf(pt, W)
	-- point { "RIGHT", parent, "RIGHT", -offset, y } -> x from left edge
	assert(pt and pt[1] == "RIGHT", "expected RIGHT anchor")
	return W + pt[4]
end
local function centerOf(pt, W)
	assert(pt and pt[1] == "CENTER" and pt[3] == "RIGHT", "expected CENTER-to-RIGHT anchor")
	return W + pt[4]
end
for _, winW in ipairs({ 560, 760, 980 }) do
	local bandW = winW - 6 - (6 + 6 + 14) -- RIM + (RIM + 2*CLOSE_PAD + CLOSE)
	local indLeft = bandW - (refOffset1 + refSize / 2)

	-- Chat
	win.SelectTab(1)
	chatBar.head:SetSize(bandW, 28)
	for _, h in ipairs(chatBar.head.hooks.OnSizeChanged or {}) do h(chatBar.head) end
	local titleRight = 27 + win.convTitle:GetWidth()
	for key, b in pairs(win.convButtons) do
		local bx = b.point[4]
		assert(bx >= titleRight, ("Chat at %d: conv %s overlaps title (%d < %d)"):format(winW, key, bx, titleRight))
		assert(bx + b:GetWidth() <= indLeft,
			("Chat at %d: conv %s overlaps indicators (%d > %d)"):format(winW, key, bx + b:GetWidth(), indLeft))
	end

	-- Settings
	win.SelectTab(#win.pages)
	settingsBar.head:SetSize(bandW, 28)
	for _, h in ipairs(settingsBar.head.hooks.OnSizeChanged or {}) do h(settingsBar.head) end
	if settingsBar.head.scripts.OnUpdate then settingsBar.head.scripts.OnUpdate(settingsBar.head, 2) end
	local stTitle, stState = settingsPage.headTitle, settingsPage.headState
	local stStateRight = rightOf(stState.point, bandW)
	local stStateLeft = stStateRight - stState:GetStringWidth()
	assert(stStateRight <= indLeft, ("Settings at %d: state overlaps indicators (%d > %d)"):format(winW, stStateRight, indLeft))
	assert(27 + stTitle:GetWidth() <= stStateLeft,
		("Settings at %d: title overlaps state (%d > %d)"):format(winW, 27 + stTitle:GetWidth(), stStateLeft))

	-- Counter (deep place: crumbs + title + age + banner + gold + indicators)
	win.SelectTab(3) -- Counter (or find by tool)
	counterTool.head:SetSize(bandW, 28)
	counterTool.head.parent:SetSize(bandW, 400)
	if counterTool:Top() ~= counterTool._sell then counterTool:Push(counterTool._sell) end
	counterTool:Draw()
	local goldRight = rightOf(counterTool.state.point, bandW)
	local goldLeft = goldRight - counterTool.state:GetStringWidth()
	local markCenter = centerOf(counterTool.mark.point, bandW)
	local markRight, markLeft = markCenter + counterTool.mark:GetWidth() / 2, markCenter - counterTool.mark:GetWidth() / 2
	local ageRight = rightOf(counterTool.age.point, bandW)
	local ageLeft = ageRight - counterTool.age:GetStringWidth()
	local titleEnd = counterTool.title.point[4] + counterTool.title:GetWidth()
	assert(goldRight <= indLeft, ("Counter at %d: gold overlaps indicators (%d > %d)"):format(winW, goldRight, indLeft))
	assert(markRight <= goldLeft, ("Counter at %d: banner overlaps gold (%d > %d)"):format(winW, markRight, goldLeft))
	assert(ageRight <= markLeft, ("Counter at %d: age overlaps banner (%d > %d)"):format(winW, ageRight, markLeft))
	assert(titleEnd <= ageLeft, ("Counter at %d: title overlaps age (%d > %d)"):format(winW, titleEnd, ageLeft))

	-- Errands (inside a plan: crumbs + title + stops + indicators)
	win.SelectTab(2)
	errandsTool.head:SetSize(bandW, 28)
	errandsTool.head.parent:SetSize(bandW, 400)
	if errandsTool:Top() ~= errandsTool._plan then errandsTool:Push(errandsTool._plan) end
	errandsTool:Draw()
	local eStateRight = rightOf(errandsTool.state.point, bandW)
	local eStateLeft = eStateRight - errandsTool.state:GetStringWidth()
	local eTitleEnd = errandsTool.title.point[4] + errandsTool.title:GetWidth()
	assert(eStateRight <= indLeft, ("Errands at %d: state overlaps indicators (%d > %d)"):format(winW, eStateRight, indLeft))
	assert(eTitleEnd <= eStateLeft, ("Errands at %d: title overlaps state (%d > %d)"):format(winW, eTitleEnd, eStateLeft))
end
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

    # Header indicators across all tabs (Chat, Settings, Errands, Counter)
    hl = luagame.runtime()
    luagame.strict(hl)
    hl.execute(HEAD_GAME)
    luagame.gate(hl)
    hl.execute(child.group(0))
    for path in (os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "Nav.lua"),
                 os.path.join(CORE, "Chart.lua"), os.path.join(CORE, "ScrollBar.lua"), os.path.join(CORE, "ToolPage.lua"),
                 os.path.join(MARKET, "Market.lua"), os.path.join(MARKET, "Mail.lua"),
                 os.path.join(AGENT, "Transcript.lua"), os.path.join(AGENT, "ConvList.lua"), os.path.join(AGENT, "Window.lua")):
        hl.execute(open(path, encoding="utf-8").read())
    hl.execute(HEAD_CHECK)
    print(f"window frames: {made} made while drawing, none with a parent; header indicators verified across tabs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
