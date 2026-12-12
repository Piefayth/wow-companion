"""Shared game stand-in harness for Counter / ToolPage / Errands / Mail UI tests."""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402,F401

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
BAGS = os.path.join(ROOT, "addon", "WowCompanion_Bags")

GAME = r"""
REGIONS = {}
-- Dispatch the real surface's mouse scripts, including the macro on its physical release.
function MOUSE_EVENT(marker, event)
	local surface = marker.surface
	local b = surface and surface:IsVisible() and surface or marker
	local function fire(name)
		local f = b:GetScript(name)
		if f then f(b, "LeftButton") end
		for _, hook in ipairs(b.hooks[name] or {}) do hook(b, "LeftButton") end
	end
	if b == surface and event == "OnClick" then
		fire("PreClick")
		local text = b:GetAttribute("macrotext1")
		if text and text ~= "" then assert(loadstring(assert(text:match("^/run (.+)$"))))() end
		fire("PostClick")
	else fire(event) end
end
-- Compare the controller's declarations with the controls painted for this real row.
function CHECK_ROW_INPUT(tool, pad)
	local it = tool:Chosen()
	if not it or tool.formFocus or InCombatLockdown() then return end
	local primary, secondary, more = WC.Row.Action(it), pad.squareLabel(), pad.menu()
	local key, mode = it.key, WC.Mouse
	WC.Mouse = function() return true end
	tool:Draw()
	local row = assert(tool.list:RowOf(key), key)
	assert(row.entry.kind == it.kind, "input changed the row: " .. key)
	if it.kind == "thing" or it.kind == "field" then
		assert(tool.chosen == key, "input changed selection: " .. key)
	else
		-- a door or a command is no selection of the mouse's: unlit until the pointer is on it, then lit
		-- with the pane its own
		assert(tool.chosen == nil and not row.chosen, "the mouse selected a " .. it.kind .. ": " .. key)
		HOVER_ROW(tool, row, true)
		assert(row.chosen and tool.hovered == key and tool.chosen == nil, "pointer on " .. key .. " not lit and shown")
		HOVER_ROW(tool, row, false)
		assert(not row.chosen and tool.hovered == nil, "pointer off " .. key .. " still lit")
	end
	if it.kind == "thing" then
		assert(not (row.surface and row.surface:IsVisible()), "secure surface on thing: " .. key)
		local labels = {}
		for _, v in ipairs(tool.verbs or {}) do labels[v.label] = true end
		if primary then assert(labels[primary.words], key .. " missing " .. tostring(primary.words)) end
		if secondary then assert(labels[secondary], key .. " missing " .. secondary) end
		if it.dest then assert(labels.Open, key .. " missing Open") end
	elseif it.kind == "command" and primary and (primary.secure or primary.hold or primary.macro) then
		assert(row.surface and row.surface:IsVisible() and row.action.label == primary.words, "unnamed command: " .. key)
	end
	local menu, names = MenuUtil, {}
	MenuUtil = { CreateContextMenu = function(_, fill)
		fill(nil, { CreateTitle = function() end, CreateButton = function(_, label)
			names[#names + 1] = label
			return { SetEnabled = function() end }
		end })
	end }
	tool:VerbMenu(row.entry, row)
	MenuUtil = menu
	assert(#more == #names, "menu length: " .. key)
	for i, v in ipairs(more) do assert(v[1] == names[i], key .. " missing " .. v[1]) end
	WC.Mouse = mode
	tool.chosen = key
	tool:Draw()
end
-- the pointer onto a row of the page, or off it, as the game tells it: the row's (or the secure surface
-- over it) OnEnter or OnLeave, then the draw the page asked for
function HOVER_ROW(tool, row, on)
	local b = row.surface and row.surface:IsVisible() and row.surface or row
	HOVER = on and b or nil
	local event = on and "OnEnter" or "OnLeave"
	if b.scripts[event] then b.scripts[event](b) end
	for _, h in ipairs(b.hooks[event] or {}) do h(b) end
	tool:Draw()
end
local Region = {}
local function region(parent, kind)
	local r = setmetatable({ parent = parent, kind = kind, w = 400, h = 300, text = "", shown = true, scripts = {}, hooks = {},
		points = {}, attrs = {} }, Region)
	REGIONS[#REGIONS + 1] = r
	return r
end
local methods = {
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end,
	GetFrameLevel = function() return 1 end, GetEffectiveScale = function() return 1 end,
	GetVerticalScroll = function(s) return s.vs or 0 end, SetVerticalScroll = function(s, v) s.vs = v end,
	GetVerticalScrollRange = function() return 0 end,
	GetStringHeight = function(s)
		local lines = 0
		for line in ((s.text or "") .. "\n"):gmatch("(.-)\n") do
			local wrap = WRAPS and s.wraps and (s.w or 0) > 0
			lines = lines + (wrap and math.max(1, math.ceil(#line * 6 / s.w)) or 1)
		end
		return 12 * lines
	end,
	SetWordWrap = function(s, on) s.wraps = on end,
	GetStringWidth = function(s) return #(s.text or "") * 6 end,
	GetUnboundedStringWidthForText = function(_, t) return #t * 6 end,
	GetText = function(s) return s.text end, SetText = function(s, t) s.text = t end,
	SetTextColor = function(s, r, g, b, a)
		local c = s.textColor
		if not c then c = {} s.textColor = c end
		c[1], c[2], c[3], c[4] = r, g, b, a or 1
	end,
	GetTextColor = function(s) local c = s.textColor if not c then return 1, 1, 1, 1 end return c[1], c[2], c[3], c[4] end,
	SetVertexColor = function(s, r, g, b, a)
		local c = s.vertexColor
		if not c then c = {} s.vertexColor = c end
		c[1], c[2], c[3], c[4] = r, g, b, a or 1
	end,
	SetDesaturated = function(s, on) s.desat = on and true or false end,
	GetAlpha = function(s) return s.alpha or 1 end,
	SetAlpha = function(s, a) s.alpha = a end,
	GetRect = function(s) return 0,0,s.w or 100,s.h or 100 end,
	GetTop = function() return 100 end, GetBottom = function() return 0 end, GetRight = function(s) return s.w end,
	-- the pointer is over a frame and every frame it stands in
	IsMouseOver = function(s)
		local f = HOVER
		while f do
			if f == s then return true end
			f = f.parent
		end
		return false
	end,
	SetPoint = function(s, ...) s.points[#s.points + 1] = { ... } end,
	ClearAllPoints = function(s) s.points = {} end,
	Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
	SetShown = function(s, on) s.shown = on and true or false end,
	IsShown = function(s) return s.shown end,
	IsVisible = function(s) local f = s while f do if not f.shown then return false end f = f.parent end return true end,
	GetParent = function(s) return s.parent end, SetParent = function(s, p) s.parent = p end,
	SetTexture = function(s, t) s.texture = t end, SetAtlas = function(s, a) s.atlas = a end,
	SetColorTexture = function(s, r, g, b, a) s.colour = { r, g, b, a } end,
	CreateTexture = function(s) return region(s, "Texture") end,
	CreateFontString = function(s, n, layer, tpl)
		if n ~= nil and type(n) ~= "string" then error("bad argument #1 to 'CreateFontString' (string expected, got " .. type(n) .. ")", 2) end
		if layer ~= nil and type(layer) ~= "string" then error("bad argument #2 to 'CreateFontString' (string expected, got " .. type(layer) .. ")", 2) end
		if tpl ~= nil and type(tpl) ~= "string" then error("bad argument #3 to 'CreateFontString' (string expected, got " .. type(tpl) .. ")", 2) end
		return region(s, "FontString")
	end,
	CreateLine = function(s) return region(s, "Line") end,
	GetNormalTexture = function(s) return region(s) end, GetPushedTexture = function(s) return region(s) end,
	GetHighlightTexture = function(s) return region(s) end, GetDisabledTexture = function(s) return region(s) end,
	IsEnabled = function() return true end,
	SetScript = function(s, k, f) s.scripts[k] = f end, GetScript = function(s, k) return s.scripts[k] end,
	HookScript = function(s, k, f) s.hooks[k] = s.hooks[k] or {} table.insert(s.hooks[k], f) end,
	SetAttribute = function(s, k, v) s.attrs[k] = v end, GetAttribute = function(s, k) return s.attrs[k] end,
	RegisterForClicks = function(s, ...) s.clicks = { ... } end,
	IsProtected = function(s) return s.template == "SecureActionButtonTemplate" end,
	-- a click as the game makes it (Button:Click, a binding's or /click's): PreClick, then a secure
	-- macro button's macro on the edge it acts on (SecureActionButton_OnClick), else OnClick; PostClick
	Click = function(s, button, down)
		local function each(k, ...)
			if s.scripts[k] then s.scripts[k](s, ...) end
			for _, h in ipairs(s.hooks[k] or {}) do h(s, ...) end
		end
		down = down and true or false
		each("PreClick", button, down)
		if s.template and s.template:find("SecureActionButtonTemplate",1,true) then
			if down == SecureActionButton_ShouldUseOnKeyDown(s) then
				for line in tostring(s.attrs.macrotext1 or s.attrs.macrotext or ""):gmatch("[^\n]+") do
					local run = line:match("^/run (.*)$")
					local name, edge = line:match("^/click (%S+) LeftButton ?(%S*)$")
					if run then assert(loadstring(run))()
					elseif name then _G[name]:Click("LeftButton", edge == "true")
					else error("a macro line the stand-in cannot run: " .. line) end
				end
			end
		else
			each("OnClick", button, down)
		end
		each("PostClick", button, down)
	end,
	SetScrollChild = function(s, c) s.child = c end,
	SetSnapToPixelGrid = function(s, on) s.snapped = on end, SetTexelSnappingBias = function(s, b) s.bias = b end,
	RegisterEvent = function(s, e) s.events = s.events or {} s.events[e] = true end,
}
Region.__index = function(s, k)
	if methods[k] then return methods[k] end
	-- a bare widget answers the client's widget methods; a frame made from a template its mixins' too
	if type(k) == "string" and (Widget(k) or (rawget(s, "template") and Known(k))) then return function() end end
end
function RegisterStateDriver() end
function counterMouseEvent(marker,event)
	local b=assert(marker.surface)
	if event=="OnClick" then b:Click("LeftButton",false);return end
	if b.scripts[event] then b.scripts[event](b,"LeftButton") end
	for _,fn in ipairs(b.hooks[event] or {}) do fn(b,"LeftButton") end
end
function CreateFrame(kind, name, parent, template)
	local f = region(parent, kind)
	f.template = template
	if name then _G[name] = f end
	return f
end
function CreateFont(name) local f = region() _G[name] = f return f end
for _, font in ipairs({ "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall",
	"GameFontNormalLarge", "ChatFontNormal", "GameFontDisableSmall", "GameFontHighlightMed2" }) do
	_G[font] = region()
end
-- the game's tooltip: whose it is and what item it shows
GameTooltip = region()
GameTooltip.shown = false
function GameTooltip:SetOwner(owner) self.owner, self.link, self.points = owner, nil, {} end
function GameTooltip:IsOwned(f) return self.owner == f end
function GameTooltip:SetHyperlink(link) self.link, self.sets = link, (self.sets or 0) + 1 end
-- what the tooltip shows on the row lit (or with the mouse, hovered): its item, else why not
function TIP(row)
	if not GameTooltip.shown then return "hidden" end
	if GameTooltip.owner ~= row then return "not its row's" end
	return GameTooltip.link
end
GRAY_FONT_COLOR = { r = 0.5, g = 0.5, b = 0.5 }
UIParent = region()
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
BreakUpLargeNumbers = function(n)
	local s = tostring(n)
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end
CreateColor = function() return {} end

-- The fit check (both tool tests): the page drawn at a width, and every text of its bands and rows
-- held to the room it is given.
local function width(fs) return #(fs.text or "") * 6 end
function FIT(tool, pageWidth)
	local p = tool.head.parent
	p.w = pageWidth
	-- the header band: the window's width inside its rim less the close button's room
	tool.head.w = pageWidth - 20
	tool.chips.w = pageWidth - 2 * WC.Style.PANEL_PAD
	tool:Draw()
	local bad = {}
	-- a list's views: every chip shown and within its row (Style.Chips lays them on lines)
	local views = tool:Top().views and tool:Top().views(tool)
	if views then
		local shown = 0
		for _, r in ipairs(REGIONS) do
			if r.parent == tool.chips and r.kind == "Button" and r.shown then
				shown = shown + 1
				local pt = r.points[#r.points]
				if pt[4] + r.w > pageWidth then
					bad[#bad + 1] = ("%s at %d: the chip %q ends at %d"):format(tool:TrailWords(), pageWidth, r.text.text, pt[4] + r.w)
				end
			end
		end
		if shown ~= #views.chips then bad[#bad + 1] = ("%s at %d: %d of %d chips shown"):format(tool:TrailWords(), pageWidth, shown, #views.chips) end
	end
	local where = tool:TrailWords() .. " at " .. pageWidth
	-- the trail (Style.Trail): its crumbs shown, the last the title
	local trail = {}
	for _, cb in ipairs(tool.header.trail.buttons) do if cb.shown then trail[#trail + 1] = cb end end
	local titleB = trail[#trail]
	if titleB and width(titleB.text) > titleB.w + 0.5 then bad[#bad + 1] = ("%s: the title %q is cut"):format(where, titleB.text.text) end
	-- each crumb after the one before it
	local function xOf(f) local pt = f.points[#f.points] return pt and pt[4] or 0 end
	for i = 2, #trail do
		if xOf(trail[i]) < xOf(trail[i - 1]) + trail[i - 1].w then
			bad[#bad + 1] = ("%s: crumb %d overlaps the one before"):format(where, i)
		end
	end
	-- header left-to-right non-overlap: indicators -> back chevron -> crumbs -> right state
	local indItems = tool.header.indicators and tool.header.indicators.items or {}
	if #indItems > 0 then
		local lastInd = indItems[#indItems]
		local indMarkRight = lastInd.offset + lastInd.size / 2 + 3.5
		local titleX = trail[1] and xOf(trail[1]) or 0
		if tool.header.back:IsShown() then
			local backPt = tool.header.back.points[#tool.header.back.points]
			local backX = backPt and (type(backPt[2]) == "number" and backPt[2] or backPt[4]) or 0
			if backX < indMarkRight then bad[#bad + 1] = ("%s: back overlaps indicators (%g < %g)"):format(where, backX, indMarkRight) end
			if titleX < backX + tool.header.back.w then bad[#bad + 1] = ("%s: crumbs overlap back (%g < %g)"):format(where, titleX, backX + tool.header.back.w) end
		elseif titleX < indMarkRight then
			bad[#bad + 1] = ("%s: title overlaps indicators (%g < %g)"):format(where, titleX, indMarkRight)
		end
	end
	-- the page's keys in their room in the window's legend (the room's width, less the size grip's
	-- corner): each prompt its glyph's box, its words, the gap between prompts
	local LEGEND = WC.Style.LEGEND
	local room = pageWidth - 26
	local wide, words = -LEGEND.between, {}
	local prompts = tool.Prompts()
	local it = tool:Chosen()
	local sq = (it and it.secondary) or tool:Top().square
	if sq then prompts[#prompts + 1] = { "PAD3", sq.words } end
	if it and it.menu and #it.menu > 0 then prompts[#prompts + 1] = { "PAD4", "Menu" } end
	for i, pr in ipairs(prompts) do
		wide = wide + LEGEND.glyph + LEGEND.gap + #pr[2] * 6 + LEGEND.between
		words[i] = pr[2]
	end
	if wide > room then
		bad[#bad + 1] = ("%s: the legend %q is %d wide in %d"):format(where, table.concat(words, ", "), wide, room)
	end
	-- each row: its name in its room, its value beside it
	for i, row in pairs(tool.list.painted) do
		if row.shown then
			local rw = row.right.shown and width(row.right) or 0
			local lineRoom = tool.page.content.w - (tool:Top().indent or 0)
			if rw + 40 > lineRoom then bad[#bad + 1] = ("%s: row %d's value %q has no room"):format(where, i, row.right.text) end
			local lines = row.inline and 1 or 2
			if width(row.text) > row.text.w * lines then
				bad[#bad + 1] = ("%s: row %d's name %q is %d wide in %d x %d lines"):format(where, i, row.text.text, width(row.text), row.text.w, lines)
			end
		end
	end
	return bad
end
hooksecurefunc = function() end
-- the frames under the pointer, topmost first: the hovered one's
GetMouseFoci = function() return { HOVER } end
-- the game's: a button's own useOnKeyDown, else the CVar (on: keys act as they go down)
KEYDOWN = true
function SecureActionButton_ShouldUseOnKeyDown(s)
	local u = s.attrs and s.attrs.useOnKeyDown
	if u == nil then return KEYDOWN end
	return u
end
-- a press with the mouse on a foot button, held this long: the down edge when it takes one, then the up
function MOUSE(b, seconds)
	for _, c in ipairs(b.clicks or {}) do if c == "LeftButtonDown" then b:Click("LeftButton", true) end end
	CLOCK = (CLOCK or 0) + (seconds or 0)
	b:Click("LeftButton", false)
end
geterrorhandler = function() return function(e) error(e, 0) end end
BROWSES, BROWSED = {}, {}
date, time = os.date, function() return NOW end
NOW = 1800000000
GetCVarBool = function() return true end -- the game's clock set to 24 hours
BASE = 50 -- the game always has a clock: it stands here, moved on by a hold (HOLD_CROSS); a block that walks it sets its own
GetTime = function() return BASE end
debugprofilestop = CPU_MS -- the work done, never the wall clock (luagame.cpu_ms)
GetMoney = function() return GOLD end
GOLD = 100000
UnitName = function() return "Penny", "Fayth" end
GetInventoryItemLink = function() return "worn-belt" end
C_Timer = { After = function() end }
FIGHT = false
InCombatLockdown = function() return FIGHT end
Enum = { ItemClass = { Weapon = 2, Armor = 4 }, AuctionHouseError = { ItemNotFound = 1, NotEnoughMoney = 2 },
	InventoryType = { IndexChestType = 5, IndexWaistType = 6, IndexFingerType = 11, IndexRobeType = 20 },
	TooltipDataLineType = { Blank = 1, SellPrice = 11, ItemName = 22, Separator = 23 } }
-- an item's tooltip: its first line its link, then a blank and its vendor price (never shown: the
-- block leaves them out)
TOOLTIPS = {} -- link -> a tooltip of its own (the panel-layout walk's long ones)
C_TooltipInfo = { GetHyperlink = function(link)
	if TOOLTIPS[link] then return { lines = TOOLTIPS[link] } end
	return { lines = { { leftText = link, type = 22 }, { leftText = "Binds when equipped", type = 20 },
		{ leftText = "Head", rightText = "Cloth", type = 21 }, { leftText = "", type = 1 }, { leftText = "Sell Price:", type = 11 } } }
end }
C_CurrencyInfo = C_CurrencyInfo or { GetCoinTextureString = function(c) return c .. "c" end }
-- the item the panel's block shows (its link), or hidden
function ITEM()
	local l = WC.AuctionBuying.tool.itemBlock.left[1]
	if not (l and l.shown) then return "hidden" end
	return WC.AuctionBuying.tool.itemTip
end
-- a shelf's ask as the house was sent it: each filter "class/sub/inventoryType", ";" between
function ASKED(q)
	local t = {}
	for _, f in ipairs(q and q.filters or {}) do t[#t + 1] = ("%s/%s/%s"):format(tostring(f.classID), tostring(f.subClassID), tostring(f.inventoryType)) end
	return #t > 0 and table.concat(t, ";") or "none"
end
NAMES = { [2318] = "Light Leather", [4234] = "Heavy Leather", [9999] = "Bandit Cinch", [3820] = "Stranglekelp",
	[9998] = "Plate Helm", [9997] = "Silk Gloves", [8888] = "Large Knapsack" }
-- the level an item needs; this character's level and class (the helm is plate: not for it)
NEEDS = { [9999] = 20, [9998] = 10, [9997] = 30 }
UnitLevel = function() return 20 end
GetLocale = function() return LOCALE or "enUS" end

C_PlayerInfo = { CanUseItem = function(id) return id ~= 9998 end }
C_Item = {
	GetItemNameByID=function(id) return C_Item.GetItemInfo(id) end,
	-- a name the client has cached; the whole read's items named once BIG is set
	GetItemInfo = function(id)
		-- a version's link (AuctionBuy's VersionLink): named by its bonus
		if type(id) == "string" then
			local bonus = id:match("^item:%d+:+%d+:(%d+)$")
			if bonus then return "V" .. bonus end
			-- a version's link with its name in it ("item:<id>:<word>": the item ID a link carries) named by its word
			local word = id:match("^item:%d+:(%a[%w-]*)$")
			if word then return word end
			-- an item by "item:<id>", or a listing's own link (a test's word) named by itself
			local plain = tonumber(id:match("^item:(%d+)$") or "")
			if plain then return (C_Item.GetItemInfo(plain)) end
			return id
		end
		local name = NAMES[id] or (BIG and id >= 100000 and ("Bolt of Cloth " .. id)) or nil
		if name then return name, nil, 2, nil, NEEDS[id] or 1 end
	end,
	-- every ask kept: Find must never ask the game per letter
	RequestLoadItemDataByID = function(id) ASKS = (ASKS or 0) + 1 end,
	IsItemDataCachedByID = function(id) return NAMES[id] ~= nil or (BIG and id >= 100000) or false end,
	GetItemIconByID = function() return 134400 end,
	-- class 7 (trade goods) in two kinds, leather (2318, 4234) and the rest; the belt a worn thing
	GetItemInfoInstant = function(id)
		if type(id) == "string" then id = tonumber(id:match("item:(%d+)")) end
		return id, nil, nil, id == 9999 and "INVTYPE_WAIST" or "", nil, NEEDS[id] and 4 or 7, (id == 2318 or id == 4234 or id == 5555) and 6 or 0
	end,
	GetItemSubClassInfo = function(c, s) return s == 6 and "Leather" or "Other" end,
	GetItemCount = function() return 0 end,
	GetItemStats = function(link) return link == "worn-belt" and { ITEM_MOD_AGILITY_SHORT = 2 } or { ITEM_MOD_AGILITY_SHORT = 4 } end,
	GetItemClassInfo = function(c) return c == 7 and "Trade Goods" or "Armor" end,
	GetItemInventoryTypeByID = function() return 6 end,
}
C_AuctionHouse = { GetCancelCost = function() return 12 end,
	GetAuctionItemSubClasses = function(c) return c == 7 and { 6, 0, 5 } or {} end, IsThrottledMessageSystemReady = function() return not THROTTLED end,
	-- a bag item's exact key: a version's (KEYS[bag..":"..slot]: { itemID, itemLevel, itemSuffix }), else its bare one
	GetItemKeyFromItem = function(loc) return KEYS and KEYS[loc[1] .. ":" .. loc[2]] or nil end }
ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag, slot } end }
PRESSED = {}
function WCAuctionPost(key) PRESSED[#PRESSED + 1] = "post " .. tostring(key) end
function WCMarketScan() PRESSED[#PRESSED + 1] = "scan" end
-- the pages call the acts themselves, inside their row's press (Core's gate, loaded for real): here
-- each a stand-in that says whether a press of the player's stood round it
PRESSED_IN = {}
local function act(fn)
	return function(...)
		PRESSED_IN[#PRESSED_IN + 1] = WC.Pressing()
		return fn(...)
	end
end
ACTS = { Bid = act(function(a, amount) PRESSED[#PRESSED + 1] = ("bid %d %d"):format(a, amount) end),
	BuyListing = act(function(a, b) PRESSED[#PRESSED + 1] = ("listing %d %d"):format(a, b) end),
	Buy = act(function(id, n, _, _, _, expect) PRESSED[#PRESSED + 1] = ("price %d %d %s"):format(id, n, tostring(expect)) end),
	Cancel = act(function(a) PRESSED[#PRESSED + 1] = "cancel " .. a end) }

BUS = {}
WowCompanionBagsDB = {}
WowCompanionMarketDB = { trades = {} }
OPEN = "Horde"
SCAN = { taken = NOW - 600, items = {
	[4234] = "12,2148,2;20,3700,2;40,7440,2",   -- 179 x12, 185 x20, 186 x40
	[2318] = "5,500,2;10,1100,2",                -- 100 x5, 110 x10
	[3820] = "3,300,2",
	[9999] = "1,95,2,1001;1,110,2,1001;1,120,2,1002",
	[9998] = "1,80,2",
	[8888] = "2,140,2",                         -- a bag: not gear, and never bought by quantity
	[9997] = "1,70,2",
	[7777] = "4,400,2",                          -- not in the client's cache: named only when the game sends it
	[9996] = "1,0,2;2,0,3",                      -- bid only: no buyout, three up
} }
WC = { 
	House = { Pays = function(total) return math.floor(total * 0.95) end },
	Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {} table.insert(BUS[ev], fn) end } end,
	-- the bus as Engine.lua's: a message to every listener
	Send = function(msg, ...) for _, fn in ipairs(BUS[msg] or {}) do fn(...) end end, Say = function(t) SAID = t end,
	HasAtlas = function() return true end, Mouse = function() return false end, ChatLink = function() return false end, Pointed = function() end,
	MarkFocusable = function(f) if f then f.focusable = true end end,
	AimCursor = function(frame, button) frame.cursor = button end,
	MarkIgnored = function(f) if f then f.ignored = true end end, RereadCursor = function() end,
	HoldCursor = function(f) HELD = f end, SetCursorAnchor = function(f, x, to) CURSOR_ANCHOR = { f, x, to } end,
	AfterCombat = function(f) f() end, Use = function() end, Has = function() end,
	Companion = { LOG_KEEP = 300, AddTab = function(name, fill) TAB = fill end,
		Opens = function(kind, fn) OPENS = OPENS or {} OPENS[kind] = fn end, CanOpen = function() return true end,
		Open = function() end, ShowTab = function(name) SHOWN_TAB = name end },
	Market = {
		Open = function() return OPEN end, Home = function() return "Horde" end,
		Latest = function() return SCAN end, ScanWait = function() return 0 end, Reading = function() return nil end,
		-- the scan's question, as Market's: a refusal planted (CANT.scan), away, a scan being read, the server's wait
		Scan = function() PRESSED_IN[#PRESSED_IN + 1] = WC.Pressing() WCMarketScan() end,
		CanScan = function()
			if CANT.scan then return false, CANT.scan end
			if not OPEN then return false, "Not here" end
			if WC.Market.Reading() then return false, "Reading" end
			local wait = math.ceil(WC.Market.ScanWait())
			if wait > 0 then return false, ("Wait %d:%02d"):format(math.floor(wait / 60), wait % 60) end
			return true
		end,
		Evidence = function(_, id) return id == 3820 and { normal = 200, perDay = 30 } or { normal = 180, sold = 190, perDay = 60 } end,
		-- every item has a history, so each page's chart is drawn (with none, a removed chart method passed, 2026-12-05)
		Reads = function() return { { taken = NOW - 3600, hourly = true, items = 7000 }, { taken = NOW - 7200, hourly = false, items = 6900 }, { taken = NOW - 90000, hourly = false }, { taken = NOW - 91000, hourly = true }, { taken = NOW - 3 * 86400 - 100, hourly = false }, { taken = NOW - 5 * 86400 - 100, hourly = true } } end,
		Series = function() return { { taken = NOW - 2 * 86400, low = 170, gone = 4 }, { taken = NOW - 86400, low = 190, gone = 9 }, { taken = NOW - 3600, low = 180, gone = 2 } } end, Cut = function() return 0.05 end,
	},
}
PLAN = {}
ASK, MARKS = {}, {}
WC.AuctionPlan = function()
	local out = {}
	for _, e in ipairs(PLAN) do
		local c = {}
		for k, v in pairs(e) do c[k] = v end
		c.max = c.max or c.q
		c.q, c.length = UNITS[c.key] or c.q, LASTS[c.key] or c.length or 1
		if c.unpriced and ASK[c.key] then c.unpriced, c.post, c.why = nil, true, nil end
		if MARKS[c.key] == "hold" and c.post then c.post, c.why = false, "you held it back" end
		if MARKS[c.key] == "post" and not c.post then c.post, c.why = true, nil end
		out[#out + 1] = c
	end
	local sorted = {}
	for _, e in ipairs(out) do if e.post then sorted[#sorted + 1] = e end end
	for _, e in ipairs(out) do if not e.post then sorted[#sorted + 1] = e end end
	return sorted
end
WC.AuctionPost = function(key) PRESSED_IN[#PRESSED_IN + 1] = WC.Pressing() WCAuctionPost(key) end
WC.AuctionAsking = function(key, each) if each then ASK[key] = each end return ASK[key] end
BIDS = {}
WC.AuctionBid = function(key, copper) if copper ~= nil then BIDS[key] = copper or nil end return BIDS[key] end
WC.AuctionMark = function(key, how) MARKS[key] = how end
WC.AuctionVisit = function() return {} end
WC.AuctionUnits = function(key, n) if n then UNITS[key] = n end return UNITS[key] end
WC.AuctionLasts = function(key, n) if n then LASTS[key] = n end return LASTS[key] end
UNITS, LASTS, ASKED_LOOKS = {}, {}, {}
local itemReplies = {}
function ANSWER_ITEM(id)
    local replies = assert(itemReplies[id], "no item read for "..id)
    itemReplies[id] = nil
    for _, done in ipairs(replies) do done() end
end
LOOK = nil
PENDING = nil
MAILOPEN = false
WC.Mail = {
	Letters = function() return { { sender = "Bank Alt", subject = "Supplies" }, { sender = "Auction House", subject = "Auction sold" } }, 0 end,
	Open = function() return MAILOPEN end,
	draft = { to = "", subject = "", body = "", money = 0, cod = false },
	Attached = function() return ATTACHED or {} end,
}
-- the mailbox's places (MailPlaces.lua, tools/test_mail_places.py walks them): the Counter's two doors'
WC.MailPlaces = { inbox = { id = "inbox", title = "Inbox", summary = function() return "2 letters" end, items = function() return {} end },
	send = { id = "send", title = "Send", items = function() return {} end } }
WC.Trade = {
	-- a look of an item: the one a Buy page was given; else every item was looked at two minutes ago
	-- (fresh enough to post against, too old to draw as live) until NOLOOKS says the house has not
	-- been asked (Sell's row under the cursor then asks)
	Fresh = function(id, seconds)
		if LOOK and LOOK.id == id then return LOOK end
		if not NOLOOKS and not seconds then return { id = id, rows = {} } end
	end,
	-- (sent at once: it is being read until the test ends it, LOOKING = nil)
	-- (LOOK_ANSWER(): the house's answer, the look ended)
	Look = function(id, done, key)
		LOOKING = key and WC.Trade.As(key) or id
		ASKED_LOOKS[#ASKED_LOOKS + 1] = LOOKING
		LOOK_ANSWER = function() LOOKING, LOOK_ANSWER = nil, nil done() end
	end,
	-- a post's look (its own version's): as one look here, failed when FAILED names the item
	PostLook = function(id, done)
		if not OPEN then return false end
		WC.Trade.Look(id, function() done(FAILED ~= nil and FAILED[id] ~= nil) end)
		return true
	end,
	Stale = function(id) STALED = id if LOOK and LOOK.id == id then LOOK = nil end end,
	Looking = function(id) if id == nil then return LOOKING ~= nil end return LOOKING == id end,
	LookKey = function(id, loc)
		local key = C_AuctionHouse.GetItemKeyFromItem(loc)
		if key then return key, WC.Trade.As(key) end
		return nil, id
	end,
	As = function(key) return WC.ReadModel.As(key) end, -- the real one (ReadModel.lua, loaded after)
	LookFailed = function(id) return FAILED and FAILED[id] end,
	-- an item's look, every version's: as one look here
	LookItem = function(id, done)
        ASKED_LOOKS[#ASKED_LOOKS + 1] = id
        itemReplies[id] = itemReplies[id] or {}
        table.insert(itemReplies[id], done)
    end,
	FreshItem = function(id, seconds) return WC.Trade.Fresh(id, seconds) end,
	LookingItem = function(id) return LOOKING == id or (itemReplies[id] ~= nil and #itemReplies[id] > 0) end,
	FailedItem = function(id) return FAILED and FAILED[id] end,
	-- the house asked what it lists (a kind's place entered, Find's words let go of), and its answers
	Browse = function(q) BROWSES[#BROWSES + 1] = q end,
	Browsed = function() return OPEN and BROWSED or {} end,
	Posting = function() return POSTING end, Posted = function() return POSTED end, PostRefusal = function() return REFUSAL end,
	Listings = function() return LISTINGS or {} end,
	Bid = ACTS.Bid, BuyListing = ACTS.BuyListing, Buy = ACTS.Buy, Cancel = ACTS.Cancel,
	Bids = function() return BIDS_READ end,
	Listed = function() return NOT_LISTED ~= true end,
	OpenBids = function() return { rows = OPEN_BIDS or {}, total = 0 } end,
	AskOwned = function() ASKED_OWNED = (ASKED_OWNED or 0) + 1 end,
	AskBids = function() ASKED_BIDS = (ASKED_BIDS or 0) + 1 end,
	Pending = function() return PENDING end, Refusal = function() return nil end,
	Quote = function(id,n)
		if PENDING and PENDING.id==id and PENDING.n==n and PENDING.state=="priced" then return PENDING.total end
	end,
	CancelPurchase = function(why) CANCELLED = why end,
	Me = function() return "Test Character" end, Record = function() return RECORD or {} end,
	Lengths = function() return { "12 Hours", "24 Hours", "48 Hours" } end,
	-- The presses' questions, as Trade's: a refusal planted (CANT.buy, CANT.post, CANT.cancel: any word,
	-- as any state of the model's would give), else what this stand-in's own state refuses: away, a
	-- press of ours out, the gold
	-- what the game says an item is: gear and the bag one at a time, the rest by quantity; KIND plants
	-- "unknown" (the game has not said yet)
	Commodity = function(id)
		if KIND[id] == "unknown" then return nil end
		if KIND[id] ~= nil then return KIND[id] end
		return true
	end,
	CanBuy = function(id, units, total, cap)
		if cap and total and total > units * cap then return false, "Over limit" end
		if CANT.buy then return false, CANT.buy end
		if not OPEN then return false, "Not here" end
		if (PENDING and PENDING.state == "sent") or POSTING then return false, "Busy" end
		if total and total > GOLD then return false, "Gold" end
		return true
	end,
	CanPost = function(item)
		if CANT.post then return false, CANT.post end
		if not OPEN then return false, "Not here" end
		if POSTING and not (POSTING.state == "warned" and POSTING.link == item) then return false, "Busy" end
		if PENDING and PENDING.state == "sent" then return false, "Busy" end
		return true
	end,
	CanCancel = function(auction)
		if CANT.cancel then return false, CANT.cancel end
		if not OPEN then return false, "Not here" end
		if (PENDING and PENDING.state == "sent") or POSTING then return false, "Busy" end
		for _, a in ipairs(LISTINGS or {}) do
			if a.auction == auction and a.status == "active" then return true, nil, a, C_AuctionHouse.GetCancelCost(auction) end
		end
		return false, "Gone"
	end,
	-- the cancel out at the house: { auction, id, by }
	Cancelling = function() return CANCELLING end,
	Ready = function() return not THROTTLED end,
}
CANT = {}
KIND = { [9999] = false, [9998] = false, [9997] = false, [9996] = false, [8888] = false }
-- the plan's own question, as AuctionPost.lua's
WC.AuctionCanPost = function(e)
	if not e then return false, "Gone" end
	if e.blocked then return false, "Not taken" end
	if not e.post then return false, e.unpriced and "No price" or "Held" end
	local ok, why = WC.Trade.CanPost(e.link)
	if not ok then return false, why end
	return true
end
"""

# Both the errand and the Counter quote against Market's listing from this visit.
with open(os.path.join(ROOT, "addon", "WowCompanion_Market", "Trade.lua"), encoding="utf-8") as trade:
    bid_quote = re.search(r"(?ms)^function T\.BidQuote\(.*?^end$", trade.read())[0]
GAME += r"""
local T = WC.Trade
local reads = { Listed = function(auction)
	if NOT_LISTED or not LOOK then return end
	for _, rows in ipairs({ LOOK.rows or {}, LOOK.bids or {} }) do
		for _, r in ipairs(rows) do
			if r.auctionID == auction then
				return { id = LOOK.id, minBid = r.minBid, buyout = r.each, mine = r.mine, bidder = r.bidder }
			end
		end
	end
end }
""" + bid_quote + "\n" + luagame.focus_lua()


def load():
    """The Counter's tab as the game builds it: the stand-in game (GAME), Market's reads and posting,
    Core's gate and the Counter's files, its page (PAGE) placed in the window's well, unbuilt
    (TAB(PAGE) builds it)."""
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", "ReadModel.lua"), encoding="utf-8").read())
    luagame.gate(lua)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    pointed = re.search(r"(?ms)^(\s*)function WC\.Pointed\(.*?^\1end$", engine)
    if not pointed:
        sys.exit("WC.Pointed not found in Engine.lua")
    lua.execute(pointed.group(0))
    # the errands the Errands tab presses at the house (tools/test_errands_house.py): a bought errand of
    # each shape, a list of items and one item with a count (a list-only reader threw on the one-item
    # one, 2026-12-05), a post that failed and a visit, their state Errands' own (the offers block)
    lua.execute("local E = { Where = function() return nil end } WC.Errands = E "
                "local fixtures = { { id = 1, text = 'a list', done = { bought = { items = { 2318, 2319 }, got = { [2318] = true } } } }, "
                "{ id = 2, text = 'one item', done = { bought = { item = 4234, count = 5, got = 2 } } }, "
                "{ id = 4, text = 'post the leather', done = { posted = { item = 2318, count = 4, got = 1, each = 100, length = 2 } }, failed = { why = 'house busy', at = 0 } }, "
                "{ id = 3, text = 'no purchase', done = { visit = { npc = 5 } } } } function E.List() return fixtures end "
                "function E.Get(id) for _,e in ipairs(E.List()) do if e.id == id then return e end end end function E.Pressing(e) PRESSING = e.id end")
    luagame.errands_offers(lua)
    trade = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "Trade.lua"), encoding="utf-8").read()
    quote = re.search(r"(?ms)^function T\.PostQuote\(.*?^end$", trade).group(0)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", "PostModel.lua"), encoding="utf-8").read())
    lua.execute("""local T = WC.Trade
        local loc = ItemLocation:CreateFromBagAndSlot(0,1)
        local posting = WC.PostModel.New({
            ah = {IsSellItemValid=function() return true end, GetItemCommodityStatus=function() return KIND[2318] == false and 1 or 2 end,
                GetAvailablePostCount=function() return 100 end, SupportsCopperValues=function() return true end,
                CalculateItemDeposit=function() return POST_FEE or 23 end, CalculateCommodityDeposit=function() return POST_FEE or 23 end, IsThrottledMessageSystemReady=T.Ready,
                PostItem=function() return true end,
                ConfirmPostItem=function(where,len,n,bid,each) CONFIRMED={where,len,n,bid,each} end,
                PostCommodity=function(where,len,n,each)
                    assert(where==loc); PRESSED[#PRESSED+1]="L2318:"..n..":"..each..":"..len
                end},
            status={Commodity=2,Item=1}, find=function(item)
                if item==2318 or item=="L2318" then return loc,{itemID=2318,hyperlink="L2318"} end end,
            open=function() return OPEN end, gold=GetMoney, coins=tostring, lengths=T.Lengths, warning=function() return 'Confirm post' end,
            fresh=function(id) return T.Fresh(id) end, now=GetTime, serial=function() return 1 end,
            say=function() end, send=function() end, note=function() end, by=function() return PRESSING end, owned=function() end,
            look=function() error("the commit gesture tried to read") end
        })
        T.Post=posting.Press
        POSTS=posting -- the house's answers to a post, a test's to give (POSTS.Event)
    """ + quote)
    # Market's own reader of a link's version (its bonus IDs), as the game's links are read
    market = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "Market.lua"), encoding="utf-8").read()
    bonuses = re.search(r"(?ms)^local function bonusesOf\(link\).*?^end$", market)
    if not bonuses:
        sys.exit("bonusesOf not found in Market.lua")
    lua.execute(bonuses.group(0) + " WC.Market.Bonuses = bonusesOf")
    lua.execute("WC.Market.Version = function(link) return WC.Market.Bonuses(link) or '' end")
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"), os.path.join(CORE, "Chart.lua"),
                 os.path.join(CORE, "Lines.lua"), os.path.join(CORE, "MapView.lua"),
                 os.path.join(CORE, "Nav.lua"), os.path.join(CORE, "Row.lua"), os.path.join(CORE, "PageChrome.lua"), os.path.join(CORE, "ToolPage.lua"), os.path.join(CORE, "ToolMouse.lua"), os.path.join(CORE, "Typing.lua"),
                 os.path.join(BAGS, "AuctionBuy.lua"), os.path.join(BAGS, "AuctionBuying.lua"),
                 os.path.join(BAGS, "AuctionCounter.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    # money as plain copper, the tests' words for it; Style's own with its coin art kept as STYLE_MONEY
    lua.execute('STYLE_MONEY = WC.Style.Money WC.Style.Money = function(c) return math.floor(c) .. "c" end')
    # Register the two service indicators (as Market.lua and Mail.lua do in game) so every FIT check
    # and band check exercises Counter's header with both indicators present
    lua.execute(r"""
        WC.Style.HeadIndicator({ key = "house", order = 1, icon = function()
                local house = WC.Market.Open() or WC.Market.Home()
                return house == "Neutral" and [[Interface\Icons\INV_Misc_Coin_02]] or [[Interface\Icons\INV_BannerPVP_01]] end,
            state = function() return WC.Market.Open() ~= nil end })
        WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]],
            state = function() return WC.Mail.Open(), (HasNewMail and HasNewMail()) and true or false end })
    """)
    lua.execute("PAGE = CreateFrame('Frame', nil, WELL) PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in page_widths()))
    return lua


def page_widths():
    """The tab page's width at each of the window's sizes (Window.lua's SIZES): the window less its rim
    each side (a page is its room, the rim's gold border to the other)."""
    window = open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "Window.lua"), encoding="utf-8").read()
    sizes = [int(w) for w, _ in re.findall(r"\{ (\d+), (\d+) \}", re.search(r"local SIZES = \{(.*?)\n", window).group(1))]
    rim = int(re.search(r"local RIM = (\d+)", window).group(1))
    return [w - 2 * rim for w in sizes]

