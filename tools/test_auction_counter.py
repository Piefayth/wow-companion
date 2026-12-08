"""The Counter tab, from its design (python -I tools/test_auction_counter.py; needs lupa).

player/research/window-information-design-2026-12-04.md (section 3) and
ah-browse-buy-design-2026-12-04.md: loads the real Style.lua, ScrollBar.lua, Chart.lua, Nav.lua and
ToolPage.lua (Core) and AuctionBuy.lua, AuctionBuying.lua and AuctionCounter.lua (Bags) on a stand-in
of the game's frames (luagame.strict: a method no frame has reads nil) and of Market's reads and
presses, then walks the jobs with the pad as the window would press it:
  - the Counter: its doors in a visit's order under "AT THE HOUSE" and "AT THE MAILBOX" labels, never
    a label as a stop; cross on a door goes in, the trail names where, circle names the Counter;
  - post my stuff: on Sell cross is the secure post press of the row lit (WCAuctionPost with its
    kind), left and right move the price along the ladder of the other sellers, square holds a row
    back, a held row's cross only puts it back (never posts);
  - one cursor: a row that leaves gives the choice to the row now at its place, never the first;
  - buy N of X: a commodity's Buy page, a buy panel: Quantity (stepped, typed) and one Buy press,
    the ladder beside them; a dearer quote held on the row; no press past the gold;
  - a gear buy: its listings each a row, one Buy press on that very listing (WCAHBuyListing);
  - an item's tooltip on the lit row (a listing's own link) and, with the mouse, the hovered row's;
  - Posts: a cancel is held, a tap does nothing;
  - the mailbox's doors (Inbox, Send) and the house's: each dim where its service is not here, never hidden;
  - away from the house: no press anywhere, the sums say "would be";
  - the cursor held on the page's one stop (WC.HoldCursor) and no raw IDs in any text; a row's words
    stop short of its value.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
BAGS = os.path.join(ROOT, "addon", "WowCompanion_Bags")

GAME = r"""
REGIONS = {}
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
	-- one line; words that wrap in a width (WRAPS: the panel-layout walk's) as many lines as they take
	GetStringHeight = function(s)
		if WRAPS and s.wraps and (s.w or 0) > 0 then return 12 * math.max(1, math.ceil(#(s.text or "") * 6 / s.w)) end
		return 12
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
	CreateTexture = function(s) return region(s, "Texture") end, CreateFontString = function(s) return region(s, "FontString") end,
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
		elseif s.scripts.OnClick then
			s.scripts.OnClick(s, button, down)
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
	tool.head.w = pageWidth + 2 * WC.Style.PAGE_X + 14 - 20
	tool.chips.w = pageWidth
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
	if width(tool.title) > tool.title.w then bad[#bad + 1] = ("%s: the title %q is cut"):format(where, tool.title.text) end
	-- header left-to-right non-overlap: indicators -> back chevron -> crumbs -> title -> right state
	local indItems = tool.indicators and tool.indicators.items or {}
	if #indItems > 0 then
		local lastInd = indItems[#indItems]
		local indMarkRight = lastInd.offset + lastInd.size / 2 + 3.5
		local titlePt = tool.title.points[#tool.title.points]
		local titleX = titlePt and titlePt[4] or 0
		if tool.back:IsShown() then
			local backPt = tool.back.points[#tool.back.points]
			local backX = backPt and (type(backPt[2]) == "number" and backPt[2] or backPt[4]) or 0
			local crumbPt = tool.crumbs.points[#tool.crumbs.points]
			local crumbX = crumbPt and crumbPt[4] or 0
			if backX < indMarkRight then bad[#bad + 1] = ("%s: back overlaps indicators (%g < %g)"):format(where, backX, indMarkRight) end
			if crumbX < backX + tool.back.w then bad[#bad + 1] = ("%s: crumbs overlap back (%g < %g)"):format(where, crumbX, backX + tool.back.w) end
			if titleX < crumbX + width(tool.crumbs) then bad[#bad + 1] = ("%s: title overlaps crumbs (%g < %g)"):format(where, titleX, crumbX + width(tool.crumbs)) end
		elseif titleX < indMarkRight then
			bad[#bad + 1] = ("%s: title overlaps indicators (%g < %g)"):format(where, titleX, indMarkRight)
		end
	end
	-- the page's keys in their room in the window's legend (the well's width, less the size grip's
	-- corner): each prompt its glyph's box, its words, the gap between prompts
	local LEGEND = WC.Style.LEGEND
	local room = pageWidth + 2 * WC.Style.PAGE_X - 26
	local wide, words = -LEGEND.between, {}
	local prompts = tool.Prompts()
	local it = tool:Chosen()
	local sq = (it and it.square) or tool:Top().square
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
function WCAHPrice(id, n, limit, expect) PRESSED[#PRESSED + 1] = ("price %d %d %s"):format(id, n, tostring(expect)) end
function WCAHBuyListing(a, b, id) PRESSED[#PRESSED + 1] = ("listing %d %d"):format(a, b) end
function WCAHBid(a, amount, id) PRESSED[#PRESSED + 1] = ("bid %d %d"):format(a, amount) end
function WCAHCancel(a) PRESSED[#PRESSED + 1] = "cancel " .. a end
function WCMarketScan() PRESSED[#PRESSED + 1] = "scan" end
-- the pages call the acts themselves, inside their row's press (Core's gate, loaded for real): here
-- each is the stand-in above, and says whether a press of the player's stood round it
PRESSED_IN = {}
local function act(fn)
	return function(...)
		PRESSED_IN[#PRESSED_IN + 1] = WC.Pressing()
		return fn(...)
	end
end
ACTS = { Bid = act(function(a, amount, id) WCAHBid(a, amount, id) end),
	BuyListing = act(function(a, b, id) WCAHBuyListing(a, b, id) end),
	Buy = act(function(id, n, limit, _, _, expect) WCAHPrice(id, n, limit, expect) end),
	Cancel = act(function(a) WCAHCancel(a) end) }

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
	Send = function() end, Say = function(t) SAID = t end,
	HasAtlas = function() return true end, Mouse = function() return false end, ChatLink = function() return false end, Pointed = function() end,
	MarkFocusable = function(f) if f then f.focusable = true end end,
	MarkIgnored = function(f) if f then f.ignored = true end end, RereadCursor = function() end,
	HoldCursor = function(f) HELD = f end, SetCursorAnchor = function(f, x, to) CURSOR_ANCHOR = { f, x, to } end,
	AfterCombat = function(f) f() end, Use = function() end, Has = function() end,
	AuctionMoney = function(c) return math.floor(c) .. "c" end,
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
	Stale = function(id) STALED = id if LOOK and LOOK.id == id then LOOK = nil end end,
	Looking = function(id) return LOOKING == id end,
	LookKey = function(id, loc)
		local key = C_AuctionHouse.GetItemKeyFromItem(loc)
		if key then return key, WC.Trade.As(key) end
		return nil, id
	end,
	As = function(key)
		if (key.itemLevel or 0) == 0 and (key.itemSuffix or 0) == 0 then return key.itemID end
		return ("%d:%d:%d"):format(key.itemID, key.itemLevel or 0, key.itemSuffix or 0)
	end,
	LookFailed = function(id) return FAILED and FAILED[id] end,
	-- an item's look, every version's: as one look here
	LookItem = function(id, done)
        ASKED_LOOKS[#ASKED_LOOKS + 1] = id
        itemReplies[id] = itemReplies[id] or {}
        table.insert(itemReplies[id], done)
    end,
	FreshItem = function(id, seconds) return WC.Trade.Fresh(id, seconds) end,
	LookingItem = function(id) return LOOKING == id end,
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

WALK = r"""
-- cross held on the chosen row for seconds, then let go: the hold button's press and its release
function HOLD_CROSS(seconds)
	local hb = _G.WCToolHoldCounter
	hb.scripts.PreClick(hb, "LeftButton", true)
	BASE = BASE + seconds
	hb.scripts.PreClick(hb, "LeftButton", false)
	WCToolRelease("Counter")
end
TAB(PAGE)
local pad = PAGE.pad
local function show() for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end end
show()
local tool = WC.AuctionBuying.tool
-- the panel as tall as the window's Large size leaves it: every part of a panel has its room
tool.detail:SetHeight(560)
local out = {}
-- The one rule (ToolPage's cant + dim), held at every draw of every place this walk shows: a dim
-- row has no press, is never under the cursor or lit by the lamp, is inert to the mouse, and any
-- action row with cant and no `go` is dim; `scroll` stays shown as Blizzard's valid controller stop
out.rule = ""
do
	local draw = tool.Draw
	tool.Draw = function(self, ...)
		draw(self, ...)
		if not self.page.scroll:IsShown() then out.rule = out.rule .. self:Top().id .. ":scroll-hidden " end
		for _, row in pairs(self.list.painted) do
			local it = row.entry
			if it and row.shown ~= false then
				local press, cant = self.PressOf(it), self.CantOf(it)
				if (row.dim and press) or (cant and not it.go and not row.dim)
					or (row.dim and (self.chosen == it.key or row.chosen or row.lamp:IsShown() or not row.inert)) then
					out.rule = out.rule .. self:Top().id .. ":" .. tostring(it.key) .. " "
				end
			end
		end
	end
end
-- a run of rows never holds pictures and glyphs both (Style.IconKind): every place drawn is asked
out.mixed = ""
do
	local lay = tool.list.Lay
	tool.list.Lay = function(self, ...)
		local y = lay(self, ...)
		if self.mixed then out.mixed = out.mixed .. tool:Top().id .. " " end
		return y
	end
end
local function rows()
	local t = {}
	for _, it in ipairs(tool.items) do t[#t + 1] = it.key end
	return table.concat(t, ",")
end
local function prompt(key)
	for _, p in ipairs(pad.prompts()) do if p[1] == key then return p[2] end end
end
local function header() return tool:TrailWords() end
-- the Counter
out.counter = rows()
-- a chart's axis makes the room its widest label needs: prices in the thousands of gold widen the
-- gutter left of the plot (a label past its room ran out of the chart's frame)
do
	local chart = tool.chart
	chart:Plot({ { t = NOW - 7200, low = 131700000 }, { t = NOW - 3600, low = 99000000 }, { t = NOW - 60, low = 120000000 } }, nil, nil, 86400, NOW, false)
	out.gutter_wide = chart.gutter
	chart:Plot({ { t = NOW - 7200, low = 130 }, { t = NOW - 60, low = 90 } }, nil, nil, 86400, NOW, false)
	out.gutter_narrow = chart.gutter
end
-- every run's container is whole: inside the rows' content, its foot at its last row's foot (no row
-- across it), its four lines shown with a thickness
do
	local faults = {}
	local list = tool.list
	-- every entry laid and the whole list in view (the rest is laid on later frames)
	list:Through()
	list.lo = nil
	list:View(0, 2000)
	local shown = 0
	for _, box in ipairs(list.boxes or {}) do
		if box.stone.shown then
			shown = shown + 1
			local p = box.stone.points[1]
			local top, h = p[5], box.stone.h
			if -top < 0 or -top + h > -list.y then faults[#faults + 1] = "a container runs out of the rows laid" end
			for i = 1, 4 do
				local line = box.hair[i]
				if not line.shown or ((i <= 2 and line.h or line.w) or 0) <= 0 then faults[#faults + 1] = "a container's line " .. i .. " is not drawn" end
				-- a hairline is never snapped to the pixel grid (snapped, the game draws some not at all
				-- and some two pixels: tools/hairlines.py) and is one screen pixel thick
				if line.snapped ~= false or line.bias ~= 0 then faults[#faults + 1] = "a container's line " .. i .. " is snapped to the pixel grid" end
				if (i <= 2 and line.h or line.w) ~= WC.Style.Pixel(box.stone.parent) then faults[#faults + 1] = "a container's line " .. i .. " is not one pixel" end
			end
			local foot, ends = -top + h, false
			for _, row in pairs(list.painted) do
				local rp = row.points[1]
				local rt = -rp[#rp]
				if rt < foot and rt + row.h > foot then faults[#faults + 1] = "a row lies across a container's foot" end
				if rt + row.h == foot then ends = true end
			end
			if not ends then faults[#faults + 1] = "no row ends at a container's foot" end
		end
	end
	if shown ~= 3 then faults[#faults + 1] = "the Counter's three runs have " .. shown .. " containers" end
	-- the doors are buttons with a line under their name: none is banded (Style.Band)
	for i, row in pairs(list.painted) do
		if row.band.shown then faults[#faults + 1] = "door " .. i .. " is banded" end
	end
	out.containers = table.concat(faults, "; ")
end
for _, it in ipairs(tool.items) do if it.key == "buying" then out.buying_door = it.detail end end
local wants = {}
for _, w in ipairs(WC.AuctionBuying.wanted()) do wants[#wants + 1] = w.id .. "x" .. w.units end
out.wanted = table.concat(wants, ",")
local labels = {}
for _, it in ipairs(tool.items) do if it.label then labels[#labels + 1] = it.label end end
out.labels = table.concat(labels, ",")
out.held = HELD == tool.page.scroll
out.counter_back = prompt("PAD2")
-- the words shown on screen now, among those asked for (a label the draw's second Lay dropped is absent)
local function onScreen(...)
	local found = {}
	for _, want in ipairs({ ... }) do
		for _, r in ipairs(REGIONS) do
			if r.kind == "FontString" and r.text == want and r:IsVisible() then found[#found + 1] = want break end
		end
	end
	return table.concat(found, ",")
end
-- into Sell
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "2318", id = 2318, link = "L2318", name = "Light Leather", q = 10, p = 110, post = true, deposit = 6 },
	{ key = "3820", id = 3820, link = "L3820", name = "Stranglekelp", q = 3, p = 100, post = true, deposit = 2 },
	{ key = "9", id = 9, name = "Old Boots", q = 1, p = 50, post = false, why = "keep: worn" },
}
tool:Draw()
pad.move(0, 1) -- down to Sell
out.selling_prompt = prompt("PAD1")
pad.cross()
out.trail = header()
out.back = prompt("PAD2")
out.sell_rows = rows()
out.sell_labels_shown = onScreen("TO POST", "HELD BACK")
out.sell_button = pad.crossButton()
out.sell_words = prompt("PAD1")
-- a post is held, as a buy and a cancel are: a tap posts nothing
local p0 = #PRESSED
HOLD_CROSS(0.3)
out.post_tapped = #PRESSED - p0
HOLD_CROSS(1)
out.pressed1 = PRESSED[#PRESSED]
-- the price along the ladder: Heavy Leather at 185, others at 179, 185, 186: up is under 186, i.e. 185? the
-- place over 185 is 189? (the usual band's top 190): the next place up is 190 - no: under 186 is 185, the
-- asking 185 is that place; up from it is the band's top 190
pad.move(1, 0)
out.up = WC.AuctionAsking("4234")
pad.move(-1, 0)
pad.move(-1, 0)
out.down = WC.AuctionAsking("4234")
-- one cursor: choose the second row, then it leaves
pad.move(0, 1)
out.chosen_before = tool.chosen
table.remove(PLAN, 2)
tool:Draw()
out.chosen_after = tool.chosen
-- and it is the row lit, the only one, and a press is its own
local lit = {}
for _, r in pairs(tool.list.painted) do if r.chosen then lit[#lit + 1] = r.entry.key end end
out.lit_after = table.concat(lit, ",")
-- square holds the row back; then its cross only puts it back
pad.square()
tool:Draw()
out.held_key = MARKS["3820"]
local heldRow
for _, it in ipairs(tool.items) do if it.key == "sell:3820" then heldRow = it end end
tool.chosen = "sell:3820"
tool:Draw()
out.held_button = pad.crossButton()
local n = #PRESSED
pad.cross()
out.held_posted = #PRESSED ~= n
out.put_back = MARKS["3820"]
-- A post's states are the row's own (the press is a quiet one: nothing in chat). Only the row under
-- the cursor asks the house for its listings, and has no press until they are in
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "2318", id = 2318, link = "L2318", name = "Light Leather", q = 10, p = 110, post = true, deposit = 6 },
	{ key = "77", id = 77, link = "L77", name = "Odd Trinket", q = 1, unpriced = true, why = "no price" },
	-- a gear version the read has none of (the bag's real link shape: one bonus, then a modifier)
	{ key = "9999:1003", id = 9999, link = "item:9999::::::::60:1484:::1:1003:1:28:7569:::::", name = "Bandit Cinch of the Owl",
		q = 1, unpriced = true, why = "no price" },
}
MARKS, ASK = {}, {}
local function rowOf(key) for _, it in ipairs(tool.items) do if it.key == key then return it end end end
NOLOOKS, ASKED_LOOKS = true, {}
-- this visit's posts: each named as a row to post is (its name, how many; its price at its right, or
-- refused); dim so the cursor never lands on it, while hovering with the mouse shows its item in the panel
WC.AuctionVisit = function() return { { link = "item:2318", q = 3, each = 40, ok = true }, { link = "item:4234", q = 1, each = 90, ok = false } } end
tool.chosen = "posted:1"
tool:Draw()
out.posted_skipped = tool.chosen ~= "posted:1" and tool.list:RowOf("posted:1").dim == true
out.posted = ("%s|%s|%s|%s"):format(rowOf("posted:1").name, tostring(rowOf("posted:1").detail), tostring(rowOf("posted:1").right ~= nil and rowOf("posted:1").right ~= "refused"), rowOf("posted:2").right)
do
	local wasMouse = WC.Mouse
	WC.Mouse = function() return true end
	HOVER = tool.list:RowOf("posted:1")
	tool.hovered = "posted:1"
	tool:Draw()
	out.posted_item = ITEM()
	HOVER, tool.hovered = nil, nil
	WC.Mouse = wasMouse
	tool:Draw()
end
-- the item block laid again with other lines: nothing of the last lay stays (a right side made for a
-- line that had one, the next line none, stayed over the panel: the player's photo, 2026-12-06)
do
	local block = WC.Style.TipBlock(CreateFrame("Frame"))
	block:Set({ { left = "a", right = "r1" }, { left = "b" }, { left = "c", right = "r3" } }, 0, 0, 300)
	block:Set({ { left = "a" }, { left = "b" } }, 0, 0, 300)
	local stale = {}
	for _, set in ipairs({ block.left, block.right }) do
		for _, fs in pairs(set) do if fs.shown and fs.text ~= "a" and fs.text ~= "b" then stale[#stale + 1] = fs.text end end
	end
	out.tip_relaid = #stale == 0 and "clean" or table.concat(stale, ",")
end
out.posted_floats = GameTooltip.shown and "shown" or "hidden"
WC.AuctionVisit = function() return {} end
-- the row's bag item a version (its exact item key): its look is that key's (the buy search of that
-- version), kept as its own
PLAN[1].bag, PLAN[1].slot = 0, 1
KEYS = { ["0:1"] = { itemID = 4234, itemLevel = 0, itemSuffix = 7 } }
tool.chosen = "sell:4234"
tool:Draw()
out.reading_right = rowOf("sell:4234").right
out.reading_button = pad.crossButton()
out.reading_other = rowOf("sell:2318").right
out.reading_asked = table.concat(ASKED_LOOKS, ",")
-- its look read nothing (the house never answered): said, never asked again at each draw; Refresh asks
FAILED = { ["4234:0:7"] = { why = "LOOK 4234:0:7: the house did not answer in 5 s." } }
LOOKING = nil
local asked1 = #ASKED_LOOKS
tool:Draw()
tool:Draw()
out.failed_right = rowOf("sell:4234").right
out.failed_reasked = #ASKED_LOOKS - asked1
FAILED = nil
NOLOOKS = nil
tool:Draw()
out.ready_words = prompt("PAD1")
POSTING = { link = "L4234", state = "sent" }
tool:Draw()
out.posting_right, out.posting_button = rowOf("sell:4234").right, pad.crossButton()
tool.chosen = "sell:2318"
tool:Draw()
out.waiting_right, out.waiting_button = rowOf("sell:2318").right, tool.PressOf(rowOf("sell:2318"))
out.waiting_says = tool.CantOf(rowOf("sell:2318"))
out.waiting_skipped = tool.chosen ~= "sell:2318" and tool.list:RowOf("sell:2318").dim == true
tool.chosen = "sell:4234"
POSTING = { link = "L4234", state = "warned" }
tool:Draw()
out.warned_right, out.warned_words, out.warned_button = rowOf("sell:4234").right, prompt("PAD1"), pad.crossButton()
POSTING, THROTTLED = nil, true
tool:Draw()
out.busy_right, out.busy_button = rowOf("sell:4234").right, pad.crossButton()
THROTTLED = nil
-- a refusal is the panel's line, while it is news
REFUSAL = { item = "L4234", text = "The deposit is more than you have", at = NOW }
tool:Draw()
local refused
for _, r in ipairs(REGIONS) do
	if r.kind == "FontString" and r.text == REFUSAL.text and r:IsVisible() then refused = true end
end
out.refusal_shown = refused or false
REFUSAL = nil
-- triangle on a row: its Sell page, the post's own values each a row
tool:Draw()
out.more_words = prompt("PAD4")
pad.triangle()
out.sell_trail = header()
out.sell_page = rows()
out.sell_page_item = ITEM()
-- an item sold a listing at a time has a Starting bid on its Sell page: none unless set; right sets it
-- to the buyout, left none again; set coin by coin it is never over the buyout
do
	local kept = PLAN
	PLAN = { { key = "g1", id = 9999, link = "cinch-owl", name = "Bandit Cinch of the Owl", q = 1, p = 500, post = true, commodity = false } }
	tool:Home()
	tool:Push(tool.items[2].go)
	tool.chosen = "sell:g1"
	tool:Draw()
	pad.triangle()
	local keys = {}
	for _, it in ipairs(tool.items) do keys[#keys + 1] = it.key end
	local function bidRow() for _, it in ipairs(tool.items) do if it.key == "bid" then return it end end end
	local said = { table.concat(keys, ","), bidRow().right }
	tool.chosen = "bid"
	tool:Draw()
	pad.move(1, 0)
	said[#said + 1] = tostring(BIDS.g1) .. "=" .. bidRow().right
	pad.cross()
	pad.move(0, 1)
	local fewer = tostring(BIDS.g1)
	pad.move(0, -1)
	pad.move(0, -1)
	said[#said + 1] = fewer .. ">" .. tostring(BIDS.g1)
	pad.circle()
	pad.move(-1, 0)
	said[#said + 1] = tostring(BIDS.g1) .. "=" .. bidRow().right
	out.sell_bid = table.concat(said, "|")
	BIDS = {}
	PLAN = kept
	tool:Home()
	tool:Push(tool.items[2].go)
	tool.chosen = "sell:4234"
	tool:Draw()
	pad.triangle()
end
out.sell_first = tool.chosen
pad.move(1, 0) -- the price, a place up the ladder
out.page_up = WC.AuctionAsking("4234")
-- the price set coin by coin: cross on Price makes its value the money field and the d-pad the row's
-- own (the price 1s 90c: the silver is chosen, its largest coin; up a silver more, right to the
-- copper, down a copper fewer); circle is done, never out of the page; then the row's keys are back
out.set_words = prompt("PAD1")
pad.cross()
out.edit_keys = ("%s|%s|%s"):format(tostring(prompt("PAD2")), tostring(prompt("DIRPADHORIZONTAL")), tostring(prompt("DIRPADVERTICAL")))
local function field() return rowOf("price").money end
out.edit_field = field() and ("%d,%d"):format(field().copper, field().active)
pad.move(0, -1)
pad.move(1, 0)
pad.move(0, 1)
out.coin_steps = WC.AuctionAsking("4234")
out.edit_stays = tool.chosen
local depth2 = tool.nav:Depth()
pad.circle()
out.edit_done = (tool.editing == nil) and tool.nav:Depth() == depth2 and rowOf("price").money == nil
out.edit_back = prompt("PAD2")
tool.chosen = "units"
tool:Draw()
pad.move(-1, 0)
pad.move(-1, 0)
out.page_units = UNITS["4234"]
out.page_units_right = rowOf("units").right
pad.move(0, 1) -- Length
pad.move(1, 0)
out.page_length = LASTS["4234"]
out.page_length_right = rowOf("length").right
pad.move(0, 1) -- Post
out.page_post_button = pad.crossButton()
out.page_post_words = prompt("PAD1")
HOLD_CROSS(1)
out.page_pressed = PRESSED[#PRESSED]
-- a typed coin: in the money field cross is the box over the chosen coin's cell, its number that
-- coin's (the price 2s 89c here: 20 typed on the silver is 20s 89c, then left to the gold, 1 typed:
-- 1g 20s 89c; words that are no number change nothing)
SimpleControllerKeyboard = { Edit = function() end }
local after2 = C_Timer.After
C_Timer.After = function(_, fn) fn() end
local pb = _G.WowCompanionToolBox
local function typeCoin(text)
	pad.cross()
	pb:SetText(text)
	pb.scripts.OnTextChanged(pb)
	pb.scripts.OnEnterPressed(pb)
	tool:Draw()
end
tool.chosen = "price"
tool:Draw()
pad.cross() -- Set
out.type_words = prompt("PAD1")
pad.cross()
out.type_shown = pb.shown
pb.scripts.OnEnterPressed(pb)
tool:Draw()
typeCoin("20")
pad.move(-1, 0)
typeCoin("1")
out.typed = WC.AuctionAsking("4234")
typeCoin("x5")
out.typed_bad = WC.AuctionAsking("4234")
pad.circle()
tool:Pop()
-- what the reads have no price for: a row of its own run, cross into its Sell page; no post until a price
out.unpriced_label = rowOf("sell:77").label
out.unpriced_plain = tostring(rowOf("sell:77").detail)
out.version_row = tostring(rowOf("sell:9999:1003").right)
-- its Sell page: Other versions, a level; each version a row, cross prices this one at its cheapest
do
	local depth = tool.nav:Depth()
	tool.chosen = "sell:9999:1003"
	tool:Draw()
	pad.cross()
	tool.chosen = "versions"
	tool:Draw()
	pad.cross()
	local t = {}
	for _, it in ipairs(tool.items) do t[#t + 1] = tostring(it.name) .. "=" .. tostring(it.right) end
	out.version_panel = table.concat(t, "|")
	tool.chosen = "version:1002"
	tool:Draw()
	pad.cross()
	out.version_priced = WC.AuctionAsking("9999:1003")
	out.version_back = tool:Top().id
	while tool.nav:Depth() > depth do tool:Pop() end
	PLAN[#PLAN] = nil -- the version priced now: out of the rest of the walk
end
-- a gear version's ladder is that version's alone: its price is that version's, other versions' rungs
-- beside it read as its competition (the player, 2026-12-06: Celestial Crown of the Owl at 16g beside
-- 2g79s of other versions)
do
	PLAN[#PLAN + 1] = { key = "9999:1001", id = 9999, link = "item:9999::::::::60:1484:::1:1001:1:28:7569:::::",
		name = "Bandit Cinch of the Monkey", q = 1, p = 95, post = true, deposit = 2 }
	local real, said = tool.Lines, nil
	tool.Lines = function(self, lines) said = lines return real(self, lines) end
	tool.chosen = "sell:9999:1001"
	tool:Draw()
	tool.Lines = real
	local t = {}
	for _, l in ipairs(said or {}) do if l.count and l.count ~= "yours" then t[#t + 1] = l.text .. l.count end end
	out.version_ladder = table.concat(t, ",")
	PLAN[#PLAN] = nil
end
tool.chosen = "sell:77"
tool:Draw()
out.unpriced_button = pad.crossButton()
pad.cross()
out.unpriced_trail = header()
tool.chosen = "post"
tool:Draw()
out.unpriced_post = pad.crossButton()
tool.chosen = "price"
tool:Draw()
pad.cross() -- Set: with no price, the copper is chosen
typeCoin("85")
pad.circle()
out.unpriced_typed = WC.AuctionAsking("77")
tool.chosen = "post"
tool:Draw()
out.priced_post, out.priced_words = pad.crossButton(), prompt("PAD1")
SimpleControllerKeyboard = nil
C_Timer.After = after2
-- the frame after: the draw the typing asked for is made
for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
-- back to the Counter, into Buy, a commodity's Buy page
tool:Home()
tool.chosen = "buying"
tool:Draw()
pad.cross()
out.buy_trail = header()
local front = rows()
out.front_labels_shown = onScreen("RECENT", "THE HOUSE")
out.front_first = tool.items[1] and tool.items[1].key
-- A commodity's Buy page: a buy panel. Its stops are Quantity and Buy; the ladder is information
-- beside them. Quantity steps with left and right and is typed with cross; Buy is one press, the
-- secure one, asking the house for that many with the sum the page showed (the model buys when the
-- quote is within it)
LOOK = { id = 4234, commodity = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 }, { each = 186, units = 40 } } }
local function shown(want)
	for _, r in ipairs(REGIONS) do
		if r.kind == "FontString" and r.text == want and r:IsVisible() then return true end
	end
	return false
end
-- A one-unit capped errand suggests this item, but opens the unrestricted market.
do
	local e = WC.Errands.Get(2)
	local cmd, got, fresh = e.press.macro, e.done.bought.got, LOOK
	e.press.macro, e.done.bought.got, LOOK = "/run WCAHBuy(4234,1,1)", 4, nil
	tool:Draw()
	tool.chosen = "want:2:4234"
	tool:Draw()
	pad.cross()
	assert(tool:Top().id == "buy:4234")
	local function pose()
		local field = tool.list:RowOf("units").number
		local pt = field.points[#field.points]
		assert(pt[1] == "RIGHT" and pt[3] == "RIGHT" and -pt[4] >= 15)
		return field, pt[4]
	end
	local field, offset = pose()
	assert(rowOf("units").detail == "Checking stock" and rowOf("buy").cant)
	LOOK = fresh
	ANSWER_ITEM(4234)
	tool:Draw()
	local ready, x = pose()
	assert(ready == field and x == offset and rowOf("units").detail == "72 available")
	pad.move(1, 0)
	assert(rowOf("units").number.text == "2" and not rowOf("buy").cant)
	LOOK = nil
	tool:Draw()
	assert(rowOf("units").number.text == "2" and rowOf("buy").cant)
	FAILED = {[4234]={why="no answer"}}
	ANSWER_ITEM(4234)
	tool:Draw()
	local failed, fx = pose()
	assert(failed == field and fx == offset and rowOf("units").detail == "Read failed" and rowOf("buy").cant)
	FAILED, LOOK, e.press.macro, e.done.bought.got = nil, fresh, cmd, got
	tool:Draw()
	pad.move(-1, 0)
end
out.ladder = rows()
out.buy_page_item = ITEM()
-- its ladder in a panel with fewer lines than rungs: the far ones one counted line
do
	local real, said = tool.Lines, nil
	tool.Lines = function(self, lines) said = lines return real(self, lines) end
	local high = tool.detail:GetHeight()
	tool:Draw()
	local whole = #said
	tool.detail:SetHeight(72)
	tool:Draw()
	out.buy_ladder_low = ("%s of %d: %s"):format(tostring(#said < whole), #said, tostring(said[#said].text))
	tool.detail:SetHeight(high)
	tool.Lines = real
	tool:Draw()
end
out.buy_first = tool.chosen
out.qty_stock = rowOf("units").detail
out.qty_number = rowOf("units").number.text
pad.move(1, 0)
pad.move(1, 0)
out.qty_stepped = rowOf("units").number.text
SimpleControllerKeyboard = { Edit = function() end }
local after3 = C_Timer.After
C_Timer.After = function(_, fn) fn() end
tool:Draw()
out.qty_words = prompt("PAD1")
pad.cross()
local qb = _G.WowCompanionToolBox
qb:SetText("32")
qb.scripts.OnTextChanged(qb)
qb.scripts.OnEnterPressed(qb)
tool:Draw()
out.qty_typed = rowOf("units").number.text
qb:SetText("9999")
SimpleControllerKeyboard = nil
C_Timer.After = after3
-- the ladder beside the rows: the rungs 32 reach lit (179 x12 and 185 x20), the third not
out.ladder_shown = table.concat({ tostring(shown("179c")), tostring(shown("x12")), tostring(shown("186c")) }, ",")
tool.chosen = "buy"
tool:Draw()
out.buy_sum = rowOf("buy").right
out.price_words = prompt("PAD1")
out.price_button = pad.crossButton()
-- held, never a tap: a tap buys nothing, a hold its time buys on the release
local n0 = #PRESSED
HOLD_CROSS(0.3)
out.price_tapped = #PRESSED - n0
HOLD_CROSS(1)
out.pressed_price = PRESSED[#PRESSED]
-- the tab's tap press never does a held row's thing
local t0 = #PRESSED
WCToolPress("Counter")
out.price_tap_press = #PRESSED - t0
-- the house asked more than was shown: the row's sum is the house's, with the seconds it is held;
-- cross still buys (the next press)
C_AuctionHouse.GetQuoteDurationRemaining = function() return 12 end
PENDING = { id = 4234, n = 32, state = "priced", total = 5920 }
tool:Draw()
out.held_right = rowOf("buy").right
out.buy_words = prompt("PAD1")
out.quoted_button = pad.crossButton()
-- sent: no press until the house answers
PENDING = { id = 4234, n = 32, state = "sent", total = 5920 }
tool:Draw()
out.sent_right, out.sent_button = rowOf("buy").right, pad.crossButton()
out.sent_prompt = (function()
	for _, p in ipairs(pad.prompts()) do
		if p[1] == "PAD1" then return p[2] .. (p.dim and " dim" or "") .. (p.shown and " shown" or "") end
	end
end)()
out.sent_light = tostring((tool.list:RowOf("buy").charge:State(GetTime() + 1))) -- a second on: past the release's own beat
-- bought: the row says so for a moment
PENDING = nil
RECORD = { { ev = "bought", id = 4234, units = 32, total = 5920, at = NOW } }
tool:Draw()
out.bought_right, out.bought_button = rowOf("buy").right, pad.crossButton()
-- the answer come: one flash, over within a second, the row saying so still
local landed = tool.list:RowOf("buy")
out.bought_light = tostring((landed.charge:State(GetTime() + 0.5))) .. (landed.charge:Draw(GetTime() + 0.5) and " moving" or " still") .. (landed.charge:Draw(GetTime() + 2) and " moving" or " still")
RECORD = nil
-- short of gold: the Buy row dim, no press
GOLD = 100
tool:Draw()
out.poor_dim, out.poor_button = tool.list:RowOf("buy").dim, pad.crossButton()
GOLD = 100000
PENDING = { id = 4234, n = 32, state = "priced", total = 5920 }
tool:Pop()
PENDING = nil
out.cancelled = CANCELLED
-- an item that is not a commodity: its actual listings, each a row with what is its own; one press
-- buys the one chosen
AUCTION_TIME_LEFT3 = "Long"
LOOK = { id = 9999, commodity = false, rows = { { each = 95, units = 3, auctionID = 501, link = "cinch-monkey", left = 2, owner = "Grukk", owners = 2 },
	{ each = 110, units = 1, auctionID = 502, link = "cinch-bear", left = 2 } },
	bids = { { auctionID = 601, minBid = 50, bid = 45, units = 1, left = 2, link = "cinch-owl" } } }
tool:Push(WC.AuctionBuying.BuyPlace(9999))
ANSWER_ITEM(9999)
out.gear_rows = rows()
out.gear_tip = ITEM()
-- one name: the panel's item block names the item, no line of the panel names it again (a shelf's
-- row, a listing, a Bid page)
function NAMED_AGAIN()
	local real, twice = tool.Lines, "no"
	tool.Lines = function(self, lines)
		for _, l in ipairs(lines) do
			if self.itemTip and l.text and (l.text == self.itemTip or l.text == C_Item.GetItemInfo(self.itemTip)) then twice = l.text end
		end
		return real(self, lines)
	end
	tool:Draw()
	tool.Lines = real
	return ("%s %s"):format(ITEM() ~= "hidden" and "named" or "unnamed", twice)
end
out.listing_named = NAMED_AGAIN()
-- another panel laid after the item's (the doors', Scan's READS): nothing of the item block stays
-- shown over it (its right sides, made only for lines that have one, stayed: the player's photos,
-- 2026-12-06, "Cloth" over READS' counts and a fact's "23 h")
do
	local was = tool:Top()
	tool:Home()
	tool:Draw()
	local stale = {}
	for _, set in ipairs({ tool.itemBlock.left, tool.itemBlock.right }) do
		for _, fs in pairs(set) do if fs.shown then stale[#stale + 1] = fs.text end end
	end
	out.tip_left_behind = #stale == 0 and "clean" or table.concat(stale, ",")
	tool:Push(was)
	ANSWER_ITEM(9999)
	tool.chosen = "listing:501"
	tool:Draw()
end
out.bid_row = ("%s|%s"):format(rowOf("bid:601").name, tostring(rowOf("bid:601").label))
out.gear_row = ("%s|%s|%s"):format(rowOf("listing:501").name, tostring(rowOf("listing:501").detail), tostring(rowOf("listing:501").right))
out.gear_buy_words = prompt("PAD1")
out.gear_button = pad.crossButton()
local g0 = #PRESSED
HOLD_CROSS(0.3)
out.listing_tapped = #PRESSED - g0
HOLD_CROSS(1)
out.pressed_listing = PRESSED[#PRESSED]
-- An item that is neither gear nor a commodity (a bag), bought from its listings by a held press: the
-- page is its listings whatever look it holds. The purchase drops the look (Trade's Stale) and the
-- page reads the house again; meanwhile, and whenever a look has aged out, it showed the commodity's
-- Quantity and Buy (the player, 2026-12-06: "sends me to a different menu while I release, and the
-- buy executes"): what an item is was guessed from the look in hand, and with none, from its class
do
	local look0 = LOOK
	LOOK = { id = 8888, commodity = false, rows = { { each = 70, units = 5, auctionID = 801, link = "knapsack", left = 2, owner = "Gretatty", owners = 4 },
		{ each = 75, units = 1, auctionID = 802, link = "knapsack", left = 2 } }, bids = {} }
	tool:Push(WC.AuctionBuying.BuyPlace(8888))
	local place, before = tool:Top(), rows()
	tool.chosen = "listing:801"
	tool:Draw()
	local hb = _G.WCToolHoldCounter
	hb.scripts.PreClick(hb, "LeftButton", true)
	BASE = BASE + 1
	tool:Draw()
	local held = rows()
	hb.scripts.PreClick(hb, "LeftButton", false)
	WCToolRelease("Counter")
	-- the house's answer: bought, the look dropped, the page drawn again while the house is read anew
	WC.Trade.Stale(8888)
	RECORD = { { ev = "bought", id = 8888, units = 1, total = 70, at = NOW, auction = 801 } }
	tool:Draw()
	out.bag_bought = ("%s, %s then %s, the same place %s, then %s %s"):format(before, held, tostring(PRESSED[#PRESSED]),
		tostring(tool:Top() == place), rows(), tostring(select(2, place.head())))
	RECORD = nil
	-- the new look in: its listings again, the one bought gone
	LOOK = { id = 8888, commodity = false, rows = { { each = 75, units = 1, auctionID = 802, link = "knapsack", left = 2 } }, bids = {} }
	tool:Draw()
	out.bag_read_again = rows()
	-- a look aged out under a hold (the page open a minute): the listings stand while the house is read
	-- again, and the release buys the listing held; that read giving nothing, the read's prices
	tool.chosen = "listing:802"
	tool:Draw()
	local n = #PRESSED
	hb.scripts.PreClick(hb, "LeftButton", true)
	LOOK = nil
	tool:Draw()
	BASE = BASE + 1
	hb.scripts.PreClick(hb, "LeftButton", false)
	WCToolRelease("Counter")
	out.bag_aged = ("%s, %s"):format(rows(), tostring(PRESSED[#PRESSED]))
	FAILED = { [8888] = { why = "no answer" } }
	tool:Draw()
	out.bag_aged = out.bag_aged .. ", no answer: " .. rows()
	FAILED = nil
	ANSWER_ITEM(8888)
	-- what the game has not said yet is never drawn as a commodity: the read's prices, no press
	KIND[8888] = "unknown"
	tool:Draw()
	out.bag_unknown = rows()
	KIND[8888] = false
	LOOK, STALED = look0, nil
	tool:Pop()
end
-- a bid: a bid-only auction's row opens its Bid page: the bid from the least the house takes, set coin
-- by coin; the bid held as a buy is; a tap bids nothing
do
	local depth = tool.nav:Depth()
	tool.chosen = "bid:601"
	tool:Draw()
	pad.cross()
	local keys = {}
	for _, it in ipairs(tool.items) do keys[#keys + 1] = it.key .. "=" .. tostring(it.right) end
	out.bid_page = keys and table.concat(keys, ",")
	out.bid_page_item = ITEM()
	out.bid_named = NAMED_AGAIN()
	tool.chosen = "place"
	tool:Draw()
	out.bid_button = pad.crossButton()
	local b0 = #PRESSED
	HOLD_CROSS(0.3)
	out.bid_tapped = #PRESSED - b0
	HOLD_CROSS(1)
	out.bid_pressed = PRESSED[#PRESSED]
	-- up one silver: 50c + 1s
	tool.chosen = "amount"
	tool:Draw()
	pad.cross()
	pad.move(-1, 0) -- to the silver
	pad.move(0, -1) -- one more
	pad.circle()
	tool.chosen = "place"
	tool:Draw()
	HOLD_CROSS(1)
	out.bid_raised = PRESSED[#PRESSED]
	-- the least bid risen under the hold (another's bid read while the key is held): the release does
	-- nothing, never a bid of a sum the row did not show as the hold began; held again, it bids that sum.
	-- And the hold waits on the house taking a message (its press's ready)
	do
		local hb = _G.WCToolHoldCounter
		local n = #PRESSED
		hb.scripts.PreClick(hb, "LeftButton", true)
		local ready = tool.hold and tool.hold.ready ~= nil
		LOOK.bids[1].minBid = 900
		tool:Draw()
		BASE = BASE + 1
		hb.scripts.PreClick(hb, "LeftButton", false)
		WCToolRelease("Counter")
		local under = #PRESSED - n
		HOLD_CROSS(1)
		out.bid_under_hold = ("%d then %s, waits on the house %s"):format(under, tostring(PRESSED[#PRESSED]), tostring(ready))
		LOOK.bids[1].minBid = 50
		tool:Draw()
	end
	-- an auction this visit's search has not read (the look kept from before the house was shut, or a
	-- reload): no bid on it, the house read again first
	do
		local looks0 = #ASKED_LOOKS
		NOT_LISTED = true
		tool:Draw()
		local row
		for _, it in ipairs(tool.items) do if it.key == "place" then row = it end end
		local n = #PRESSED
		HOLD_CROSS(1)
		out.bid_unread = ("%s, %d pressed, asked again %s"):format(tostring(row.cant), #PRESSED - n, tostring(#ASKED_LOOKS > looks0 or LOOKED_ITEM == 9999))
		-- its look read nothing: said, and asked again by Refresh (square) alone, never at every draw
		ANSWER_ITEM(9999)
		FAILED = { [9999] = { why = "no answer" } }
		local looks1 = #ASKED_LOOKS
		tool:Draw()
		tool:Draw()
		for _, it in ipairs(tool.items) do if it.key == "place" then row = it end end
		local drawn = #ASKED_LOOKS - looks1
		tool:Top().square.fn()
		out.bid_unanswered = ("%s, %d asked by draws, %d by %s"):format(tostring(row.cant), drawn, #ASKED_LOOKS - looks1 - drawn, tool:Top().square.words)
		FAILED = nil
		NOT_LISTED = nil
		tool:Draw()
	end
	-- the high bid already yours, or a least bid of none: no bid (Blizzard's own rule)
	UnitGUID = function() return "Player-1" end
	LOOK.bids[1].bidder = "Player-1"
	tool:Draw()
	out.bid_highest = tostring(tool.list:RowOf("place").dim) .. " " .. tostring(tool.PressOf(rowOf("place")) ~= nil)
	LOOK.bids[1].bidder = nil
	LOOK.bids[1].minBid = 0
	tool:Draw()
	out.bid_none = tostring(tool.list:RowOf("place").dim)
	LOOK.bids[1].minBid = 50
	-- the house read again: the auction as last read kept, never "gone"; a fresh look without it, gone
	local kept = LOOK
	LOOK = nil
	tool:Draw()
	out.bid_kept = #tool.items
	LOOK = kept
	ANSWER_ITEM(9999)
	local bids = LOOK.bids
	LOOK.bids = {}
	tool:Draw()
	out.bid_gone = #tool.items
	LOOK.bids = bids
	tool:Draw()
	while tool.nav:Depth() > depth do tool:Pop() end
	-- a listing that also takes bids: triangle is its Bid page; one whose least bid is none, none
	LOOK.rows[2].minBid = 100
	tool:Draw()
	tool.chosen = "listing:502"
	tool:Draw()
	out.listing_more = tostring(rowOf("listing:502").more and rowOf("listing:502").more.words)
	LOOK.rows[2].minBid = 0
	tool:Draw()
	out.listing_no_bid = tostring(rowOf("listing:502").more)
	LOOK.rows[2].minBid = nil
end
-- square at the house: the house asked again now, the listings shown kept meanwhile
out.refresh_words = tool:Top().square and tool:Top().square.words
local looked = #ASKED_LOOKS
pad.square()
out.refreshed = ("%s %s"):format(tostring(STALED), tostring(ASKED_LOOKS[#ASKED_LOOKS] ~= nil and #ASKED_LOOKS > looked and ASKED_LOOKS[#ASKED_LOOKS]))
out.refresh_kept = rows()
LOOKING = 9999
tool:Draw()
out.refresh_band = select(2, tool:Top().head(tool))
LOOKING = nil
OPEN = nil
tool:Draw()
out.refresh_away = tool:Top().square == nil
OPEN = "Horde"
tool:Home()
for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
-- the Counter's column beside Posts is a table: an item once with its listings under it and their
-- sums, the sum of all that is up, then what sold and what it pays, summed apart; Posts lists the
-- sold under their own label with no cancel
LISTINGS = { { auction = 1, id = 4234, units = 10, each = 180, total = 1800, status = "active", left = 7000 },
	{ auction = 2, id = 3820, units = 5, each = 40, total = 200, status = "active", left = 7000 },
	{ auction = 3, id = 4234, units = 4, each = 190, total = 760, status = "active", left = 7000 },
	{ auction = 4, id = 4234, units = 2, each = 500, total = 1000, status = "sold", left = 1500 } }
do
	local real, said = tool.Lines, nil
	tool.Lines = function(self, lines) said = lines return real(self, lines) end
	-- a panel tall enough for the whole table, then one too short for it
	local fit = tool.TableFit
	tool.TableFit = function() return 30, 0.36 end
	tool:Home()
	tool.chosen = "yours"
	tool:Draw()
	local whole = said
	tool.TableFit = function() return 12, 0.36 end
	tool:Draw()
	local cut = {}
	for _, l in ipairs(said or {}) do if l.kind == "dim" or l.kind == "title" then cut[#cut + 1] = tostring(l.text) .. (l.value and "=" .. l.value or "") end end
	out.up_cut = table.concat(cut, "|")
	said = whole
	tool.TableFit = fit
	tool.Lines = real
	local t = {}
	local function said1(c) if type(c) == "table" then return c[1] .. "*" end return tostring(c) end
	for _, l in ipairs(said or {}) do
		t[#t + 1] = (l.rule and "_" or "") .. (l.band and "#" or "") .. tostring(l.text)
			.. (l.cells and ("[" .. said1(l.cells[1]) .. " " .. said1(l.cells[2]) .. " " .. said1(l.cells[3]) .. " " .. said1(l.cells[4]) .. "]") or "")
			.. (l.value and "=" .. l.value or "")
	end
	local sides = {}
	for _, c in ipairs(said and said.cols or {}) do sides[#sides + 1] = c.title .. (c.side == "left" and "<" or ">") end
	out.up_cols = table.concat(sides, " ")
	out.up_table = table.concat(t, "|")
	out.yours_door = rowOf("yours").detail
	-- every door has its line of state (one without stood shorter than the rest): Send's is its
	-- draft, none, or who it is to and what it carries; after our own Send succeeds (kept = true,
	-- recipient remembered for next mail's To field), the Send door reads "none"
	out.send_door = rowOf("send").detail
	local was = MAILOPEN
	MAILOPEN, ATTACHED, WC.Mail.draft.to = true, { {}, {} }, "Ana"
	tool:Draw()
	out.send_draft = rowOf("send").detail
	ATTACHED, WC.Mail.draft.kept = {}, true
	tool:Draw()
	out.send_after_sent = rowOf("send").detail .. "|" .. WC.Mail.draft.to
	ATTACHED = { {} }
	tool:Draw()
	out.send_after_attach = rowOf("send").detail
	MAILOPEN, ATTACHED, WC.Mail.draft.to, WC.Mail.draft.kept = was, nil, "", nil
	tool:Draw()
	local bare = {}
	for _, it in ipairs(tool.items) do if not it.detail then bare[#bare + 1] = it.key end end
	out.doors_bare = table.concat(bare, ",")
	-- a row's divider is a hairline as a container's lines are: never snapped (snapped, the one
	-- under the first door was not drawn), one pixel
	local snapped = 0
	for _, row in pairs(tool.list.painted) do
		local r = row.rule
		if r.snapped ~= false or r.bias ~= 0 or math.abs(r:GetHeight() - WC.Style.Pixel(row)) > 1e-6 then snapped = snapped + 1 end
	end
	out.rules_snapped = snapped
	-- the lit row's light is our own art in three bands: its two lines' bands a pixel a pixel (8 and
	-- 16 of the screen's, whatever the row's height), never snapped, the wash between them
	local lit
	for _, row in pairs(tool.list.painted) do if row.lamp:IsShown() then lit = row end end
	local px, bands = WC.Style.Pixel(lit), lit.lamp.bands
	local faults = {}
	for i, t in ipairs(bands) do
		if not tostring(t.texture):find("Lamp%-3$") then faults[#faults + 1] = "band " .. i .. " is " .. tostring(t.texture) end
		if t.snapped ~= false or t.bias ~= 0 then faults[#faults + 1] = "band " .. i .. " is snapped" end
		if not t:IsShown() then faults[#faults + 1] = "band " .. i .. " is hidden" end
	end
	if math.abs(bands[1]:GetHeight() - 8 * px) > 1e-6 or math.abs(bands[3]:GetHeight() - 16 * px) > 1e-6 then
		faults[#faults + 1] = ("the lines' bands are %s and %s, not 8 and 16 pixels"):format(bands[1]:GetHeight(), bands[3]:GetHeight())
	end
	out.lamp_faults = table.concat(faults, "; ")
	pad.cross()
	tool:Draw()
	local labels = {}
	for _, it in ipairs(tool.items) do labels[#labels + 1] = (it.label or "") .. ":" .. it.name .. ":" .. tostring(it.right) .. ":" .. tostring(it.press and it.press.words) end
	out.yours_rows = table.concat(labels, "|")
	tool:Home()
	-- a panel's label stands over nothing too; Scan's panel is the house's reads, newest first; the
	-- band says the house by its banner and, away from it, its newest read's age; the tab's lights
	-- say where the player stands
	local function panelOf(key)
		local real, said = tool.Lines, nil
		tool.Lines = function(self, lines) said = lines return real(self, lines) end
		tool.chosen = key
		tool:Draw()
		tool.Lines = real
		local t = {}
		local function one(v) return type(v) == "table" and v[1] or v or "-" end
		local function four(c) return ("%s,%s,%s,%s"):format(one(c[1]), one(c[2]), one(c[3]), one(c[4])) end
		for _, l in ipairs(said or {}) do
			t[#t + 1] = tostring(l.text) .. (l.value and "=" .. l.value or "") .. (l.cells and "[" .. four(l.cells) .. "]" or "")
				.. (type(l.cols) == "table" and "{" .. four(l.cols) .. "}" or "")
		end
		local sides = {}
		for _, c in ipairs(said and said.cols or {}) do sides[#sides + 1] = (c.side == "left" and "<" or ">") .. (c.align == "left" and "words" or "figures") end
		return table.concat(t, "|"), table.concat(sides, " ")
	end
	-- every door's panel that lists items is the one table part: its columns named, each line an
	-- item with its picture, its units and its money as cells, banded, in a container
	local function tableOf(key)
		local real, said = tool.Lines, nil
		tool.Lines = function(self, lines) said = lines return real(self, lines) end
		tool.chosen = key
		tool:Draw()
		tool.Lines = real
		local t = { (said.striped and "striped" or "plain") .. " " .. (said.cols and (said.cols[1].title .. (said.cols[2] and ("," .. said.cols[2].title) or "")) or "no columns") }
		for _, l in ipairs(said) do
			t[#t + 1] = (l.icon and "@" or "") .. tostring(l.text) .. (l.cells and ("[" .. tostring(l.cells[1]) .. " " .. tostring(l.cells[2]) .. "]") or "")
				.. (l.value and "=" .. l.value or "")
		end
		return table.concat(t, "|")
	end
	-- another addon's offer (X.Offer) stands over what errands want; a source with none is left out,
	-- and one offered again replaces itself (an agent's step run twice stacks nothing)
	WC.AuctionBuying.Offer("ON OFFER", function() return { { id = 2318, units = 9 } } end)
	WC.AuctionBuying.Offer("NOTHING", function() return {} end)
	WC.AuctionBuying.Offer("ON OFFER", function() return { { id = 2318, units = 4, limit = 150 } } end)
	out.sell_table, out.buy_table, out.collect_table = tableOf("selling"), tableOf("buying"), tableOf("inbox")
	-- the Bids door: the house's list of the player's bids as last read (a row with no item named left out)
	do
		local function door() for _, it in ipairs(tool.items) do if it.key == "bids" then return it end end end
		tool:Draw()
		out.bids_none = ("%s|%s"):format(door().detail, tostring(door().right))
		AUCTION_TIME_LEFT3 = "Long"
		BIDS_READ = { at = NOW - 120, rows = {
			{ auctionID = 503, id = 2318, bid = 90, minBid = 95, mine = false },
			{ auctionID = 501, id = 9999, link = "cinch-owl", bid = 120, minBid = 125, buyout = 900, left = 2, mine = true },
			{ auctionID = 504, bid = 5, mine = true },
			{ auctionID = 502, id = 4234, bid = 300, minBid = 305, mine = true } } }
		-- the record's open bids: one the list names (shown as the list says), one it does not (not
		-- seen), one over, one at another house
		OPEN_BIDS = { { auction = 501, id = 9999, total = 120, at = NOW - 300, house = "Horde" },
			{ auction = 600, id = 2318, total = 70, at = NOW - 3600, house = "Horde" },
			{ auction = 601, id = 2318, total = 80, at = NOW - 99999, house = "Horde", over = true },
			{ auction = 602, id = 2318, total = 85, at = NOW - 300, house = "Neutral" } }
		tool:Draw()
		out.bids_door = ("%s|%s"):format(door().detail, tostring(door().right))
		out.bids_behind = tableOf("bids")
		tool:Push(door().go)
		local rows = {}
		for _, it in ipairs(tool.items) do
			rows[#rows + 1] = ("%s%s %s %s"):format(it.key, it.label and ("[" .. it.label .. "]") or "", it.name, tostring(it.right))
		end
		out.bids_rows = table.concat(rows, ",") .. "|" .. tostring(select(2, tool:Top().head(tool)))
		local function beside(key)
			local real, said = tool.Lines, {}
			tool.Lines = function(self, lines)
				for _, l in ipairs(lines) do said[#said + 1] = tostring(l.text) .. (l.value and ("=" .. l.value) or "") end
				return real(self, lines)
			end
			tool.chosen = key
			tool:Draw()
			tool.Lines = real
			return table.concat(said, "|")
		end
		out.bids_panel = beside("bid:501") .. "|" .. tostring(ITEM())
		out.bids_panel_outbid = beside("bid:503")
		out.bids_panel_unseen = beside("bid:600")
		ASKED_BIDS = 0
		tool:Top().square.fn()
		out.bids_refresh = ("%s %d"):format(tool:Top().square.words, ASKED_BIDS)
		tool.chosen = "bid:501"
		tool:Draw()
		pad.cross()
		out.bids_go = tool:Top().id
		tool:Home()
		BIDS_READ, OPEN_BIDS = nil, nil
		tool:Draw()
	end
	-- a read moved a price under the rule: nothing is to post, and the door and its panel say what Sell
	-- holds and why (the door said "none" over two rows held back: the player, 2026-12-06, "sellable item
	-- in bags but nothing on Sell or To post"); on Sell every bag item is a row under a heading
	do
		local kept = PLAN
		PLAN = { { key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 1, p = 88, why = "under +25%" },
			{ key = "78", id = 77, link = "L78", name = "Odd Trinket", q = 1, unpriced = true, why = "no price" } }
		tool:Draw()
		local door
		for _, it in ipairs(tool.items) do if it.key == "selling" then door = it end end
		out.sell_door_held = door.detail
		out.sell_table_held = tableOf("selling")
		tool:Push(door.go)
		local rows = {}
		for _, it in ipairs(tool.items) do rows[#rows + 1] = ("%s[%s]%s"):format(it.key, tostring(it.label), it.detail and (" " .. it.detail) or "") end
		out.sell_rows_held = table.concat(rows, ",")
		tool:Pop()
		-- the plan's own order (post, worth, value) puts a blocked kind with no price among the unpriced:
		-- each row is under its own heading all the same
		PLAN = { { key = "a", id = 4234, link = "La", name = "A", q = 1, unpriced = true, why = "no price" },
			{ key = "b", id = 4234, link = "Lb", name = "B", q = 1, blocked = "no deposit named", why = "no deposit named" },
			{ key = "c", id = 4234, link = "Lc", name = "C", q = 1, unpriced = true, why = "no price" } }
		tool:Draw()
		tool:Push(door.go)
		rows = {}
		for _, it in ipairs(tool.items) do rows[#rows + 1] = ("%s%s%s"):format(it.key, it.label and ("[" .. it.label .. "]") or "", it.detail and (" " .. it.detail) or "") end
		out.sell_grouped = table.concat(rows, ",")
		tool:Pop()
		-- many to post and many not, in a panel of every height from the Small window's up: what the
		-- panel shows (the words laid in it, never the lines handed to it) has both runs, nothing under
		-- its foot, and each run cut says how many more
		PLAN = {}
		for i = 1, 12 do
			PLAN[#PLAN + 1] = { key = "p" .. i, id = 4234, link = "Lp" .. i, name = "Post " .. i, q = 1, p = 100 + i, post = true }
			PLAN[#PLAN + 1] = { key = "h" .. i, id = 4234, link = "Lh" .. i, name = "Held " .. i, q = 1, p = 5, why = "under +25%" }
		end
		local detail, high0, faults = tool.detail, tool.detail:GetHeight(), {}
		local plan, built = WC.AuctionPlan, 0
		WC.AuctionPlan = function() built = built + 1 return plan() end
		-- from the panel the window's least size leaves (180 high: about 60) up
		for high = 60, 640, 20 do
			detail:SetHeight(high)
			tool.chosen = "selling"
			built = 0
			tool:Draw()
			if high == 240 then out.front_plans = built end
			local lowest, seen, shownPosts, shownHeld, mores = 0, {}, 0, 0, {}
			for _, r in ipairs(REGIONS) do
				if r.parent == detail and r.kind == "FontString" and r.shown and r.points[1] and r.points[1][2] == detail and (r.text or "") ~= "" then
					local y = r.points[1][5] or 0
					if y - 16 < -high then faults[#faults + 1] = ("%d: %s under the foot"):format(high, r.text) end
					seen[r.text] = true
					if r.text:find("^%d+ more$") then mores[#mores + 1] = r.text end
					if r.text:find("^Post %d") then shownPosts = shownPosts + 1 end
					if r.text:find("^Held %d") then shownHeld = shownHeld + 1 end
				end
			end
			-- each run cut says its own count: a "more" a run (two of the same words when both leave as
			-- many out), or, in a panel too low for lines under labels, each label with how many it holds
			table.sort(mores)
			local want = {}
			if shownPosts < 12 then want[#want + 1] = (12 - shownPosts) .. " more" end
			if shownHeld < 12 then want[#want + 1] = (12 - shownHeld) .. " more" end
			table.sort(want)
			local folded = #mores == 0 and seen["12"]
			if not seen["TO POST"] then faults[#faults + 1] = high .. ": TO POST not in sight" end
			if not seen["NOT TO POST"] then faults[#faults + 1] = high .. ": NOT TO POST not in sight" end
			if not folded and table.concat(mores, ",") ~= table.concat(want, ",") then
				faults[#faults + 1] = ("%d: says %s, leaves out %s"):format(high, table.concat(mores, ","), table.concat(want, ","))
			end
			if folded and (shownPosts > 0 or shownHeld > 0) then faults[#faults + 1] = high .. ": counts on the labels and lines under them" end
			if high >= 400 and (shownPosts == 0 or shownHeld == 0) then faults[#faults + 1] = high .. ": a run with none shown in a tall panel" end
		end
		WC.AuctionPlan = plan
		out.sell_panel_seen = #faults == 0 and "held" or table.concat(faults, "; ", 1, math.min(6, #faults))
		-- the same part behind every door: long runs behind Buy, the Inbox and Errands, at every height,
		-- lay no word under the panel's foot, show each run's label, and say what a cut run leaves out
		local others = {}
		local letters, atHouse = WC.Mail.Letters, WC.Errands.AtHouse
		local many = {}
		for i = 1, 24 do many[i] = { sender = "From", subject = "Letter " .. i } end
		WC.Mail.Letters = function() return many, 0 end
		WC.AuctionBuying.Offer("MANY", function()
			local rows = {}
			for i = 1, 12 do rows[i] = { id = 2318, units = i } end
			return rows
		end)
		local errs = {}
		-- an errand's words long enough to wrap in the panel, were they let
		for i = 1, 12 do errs[i] = { id = 100 + i, text = ("Errand %d %s"):format(i, ("and more of it "):rep(8)), done = { bought = { item = 4234, count = 5, got = 2 } } } end
		WRAPS = true
		WC.Errands.AtHouse = function() return errs end
		for _, door in ipairs({ { "buying", { "MANY", "WANTED" } }, { "inbox", { "INBOX" } }, { "errands", { "OPEN" } } }) do
			for high = 60, 640, 20 do
				detail:SetHeight(high)
				tool.chosen = door[1]
				tool:Draw()
				local seen, more, labels = {}, 0, {}
				for _, r in ipairs(REGIONS) do
					if r.parent == detail and r.kind == "FontString" and r.shown and r.points[1] and r.points[1][2] == detail and (r.text or "") ~= "" then
						-- each word's own height as laid (wrapped words are taller than a line)
						if (r.points[1][5] or 0) - math.max(16, r:GetStringHeight()) < -high then
							others[#others + 1] = ("%s %d: %s under the foot"):format(door[1], high, r.text:sub(1, 20))
						end
						seen[r.text] = true
						labels[r.text] = (labels[r.text] or 0) + 1
						if r.text:find("^%d+ more$") then more = more + 1 end
					end
				end
				for _, label in ipairs(door[2]) do
					if high >= 240 and not seen[label] then others[#others + 1] = ("%s %d: %s not in sight"):format(door[1], high, label) end
					if (labels[label] or 0) > 1 then others[#others + 1] = ("%s %d: %s is %d runs"):format(door[1], high, label, labels[label]) end
				end
				-- the Inbox in a panel too low for lines: each kind its label and all it holds
				if door[1] == "inbox" and high == 60 and not (seen["INBOX"] and (seen["24"] or seen["24 more"])) then
					others[#others + 1] = "inbox 60: did not account for all 24 letters"
				end
				if high == 240 and more == 0 then others[#others + 1] = door[1] .. ": a low panel cut nothing, or did not say so" end
			end
		end
		WRAPS = nil
		WC.Mail.Letters, WC.Errands.AtHouse = letters, atHouse
		WC.AuctionBuying.Offer("MANY", nil)
		out.door_panels_seen = #others == 0 and "held" or table.concat(others, "; ", 1, math.min(6, #others))
		detail:SetHeight(high0)
		PLAN = kept
		tool:Draw()
	end
	tool:Draw()
	for _, it in ipairs(tool.items) do if it.key == "buying" then out.buying_door_offered = it.detail end end
	local kept = LISTINGS
	LISTINGS = {}
	out.up_empty = panelOf("yours")
	LISTINGS = kept
	out.scan_panel, out.scan_cols = panelOf("scan")
	-- an age is said to the nearest; a time of day as the game's clock is set
	out.clock12 = (function()
		local real = GetCVarBool
		GetCVarBool = function() return false end
		local said = WC.Style.Clock(NOW - 7200)
		GetCVarBool = real
		return said
	end)()
	local ages = {}
	for _, s in ipairs({ 89, 5399, 27360, 30240, 34200, 250560 }) do ages[#ages + 1] = WC.Style.Ago(time() - s) end
	out.ages = table.concat(ages, "|")
	-- a panel too short for every earlier day: the rest are one line, their reads summed
	local fit = tool.TableFit
	tool.TableFit = function() return 9.5, 0.3 end
	out.scan_short = panelOf("scan")
	-- and one today's reads have filled: no EARLIER begun with no room for a line of it
	tool.TableFit = function() return 5.5, 0.3 end
	out.scan_full = panelOf("scan")
	tool.TableFit = fit
	-- a line's cells go with it: the next panel shows none of this one's figures (a line with no
	-- first cell kept its later ones on screen under the next door's panel, seen live)
	panelOf("scan")
	local had = shown("7,000")
	panelOf("yours")
	out.scan_gone = tostring(had) .. " " .. tostring(shown("7,000") or shown("6,900"))
	local function band()
		tool:Draw()
		local _, age, picture = tool:Top().head(tool)
		local l = tool.indicators.items
		return tostring(age) .. " " .. picture .. " " .. tostring(l[1].on) .. " " .. tostring(l[2].on)
	end
	local wasOpen, wasMail = OPEN, MAILOPEN
	OPEN, MAILOPEN = "Horde", false
	out.band_house = band()
	OPEN, MAILOPEN = nil, true
	out.band_mail = band()
	OPEN, MAILOPEN = nil, false
	out.band_neither = band()
	OPEN, MAILOPEN = wasOpen, wasMail
	tool:Home()
end
-- Posts: a cancel is held, never a tap. Cross is the hold button; the press notes the time, the
-- release cancels only when the hold lasted; the legend's prompt says it is a hold. With the mouse
-- the button is held on the row as long
LISTINGS = { { auction = 7, id = 4234, units = 20, each = 185, status = "active", left = 7000 } }
local realTime = GetTime
CLOCK = 100
GetTime = function() return CLOCK end
tool:Home()
tool.chosen = "yours"
tool:Draw()
pad.cross()
tool:Draw()
out.cancel_button = pad.crossButton()
local holdPrompt
for _, p in ipairs(pad.prompts()) do if p[1] == "PAD1" then holdPrompt = p end end
out.cancel_prompt = holdPrompt and (holdPrompt[2] .. (holdPrompt[3] and " held" or "")) or nil
local hb, n0 = _G.WCToolHoldCounter, #PRESSED
-- the hold shows on its row (Style.Charge), drawn from the hold's record and the clock: holding,
-- let go early it unwinds to rest; held its time it is full, let go then it is spent (the lamp off)
-- and at rest again a beat later
local held = tool.list:RowOf(tool:Chosen().key)
local function tick(dt)
	CLOCK = CLOCK + dt
	for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, dt) end end
	return tostring(held.held)
end
local seen = {}
hb.scripts.PreClick(hb, "LeftButton", true)
seen[#seen + 1] = tick(0.3)
WCToolRelease("Counter")
seen[#seen + 1] = tick(0.05)
seen[#seen + 1] = tick(0.2)
out.cancel_tapped = #PRESSED - n0
hb.scripts.PreClick(hb, "LeftButton", true)
seen[#seen + 1] = tick(1)
-- held its time: Release where the key is said (lit), never a word on the row (its value stays); let go, the key's word back
local function said()
	for _, p in ipairs(pad.prompts()) do
		if p[1] == "PAD1" then return p[2] .. (p.lit and " lit" or "") .. (p[3] and " held" or "") end
	end
end
local cue = { said(), tostring(held.release == nil), tostring(held.right:GetAlpha()) }
-- full is come to by a swell: the even tone from its steady strength up a third and back, in 0.4 s
local sw = held.charge
-- and it is the whole row, solid: a tone of the charge's covers the row from edge to edge at full
local solid = "none"
for _, r in ipairs(REGIONS) do
	local p = r.kind == "Texture" and r.parent == held and r:IsShown() and r.points
	if p and #p == 2 and p[1][1] == "TOPLEFT" and p[1][3] == 0 and p[2][1] == "BOTTOMRIGHT" and p[2][3] == 0 then solid = "whole" end
end
out.hold_solid = solid
-- and the lamp is its two lines alone then, each band its line's own pixels (4), no wash beside them
local lb, lpx = held.lamp.bands, WC.Style.Pixel(held)
out.hold_lamp = ("%s %.0f %.0f"):format(tostring(lb[2]:IsShown()), lb[1]:GetHeight() / lpx, lb[3]:GetHeight() / lpx)
out.hold_swell = ("%.2f %.2f %.2f %.2f"):format(sw:Swell(0), sw:Swell(0.12), sw:Swell(0.26), sw:Swell(0.4))
WCToolRelease("Counter")
seen[#seen + 1] = tick(0.01) .. (held.lamp:IsShown() and " lit" or " dark")
seen[#seen + 1] = tick(0.5) .. (held.lamp:IsShown() and " lit" or " dark")
cue[#cue + 1] = said()
out.hold_cue = table.concat(cue, ", ")
out.hold_seen = table.concat(seen, ", ")
-- a hold whose release never comes is let go where it cannot be finished: a fight begun, the page
-- hidden, the place left; each unwinds to rest, and a release after it cancels nothing
local lost, c0 = {}, #PRESSED
local function begun()
	hb.scripts.PreClick(hb, "LeftButton", true)
	return tick(1)
end
lost[#lost + 1] = begun()
for _, r in ipairs(REGIONS) do
	if r.events and r.events.PLAYER_REGEN_DISABLED and r.scripts.OnEvent then r.scripts.OnEvent(r, "PLAYER_REGEN_DISABLED") end
end
lost[#lost + 1] = tick(0.05)
lost[#lost + 1] = tick(0.2)
WCToolRelease("Auction")
lost[#lost + 1] = begun()
for _, h in ipairs(PAGE.hooks.OnHide or {}) do h(PAGE) end
lost[#lost + 1] = tick(0.05) .. " " .. tick(0.2)
WCToolRelease("Auction")
lost[#lost + 1] = begun()
tool:Pop()
lost[#lost + 1] = tostring(tool.hold.upAt ~= nil and not tool.hold.done)
WCToolRelease("Auction")
lost[#lost + 1] = tostring(#PRESSED - c0)
out.hold_lost = table.concat(lost, ", ")
tool.chosen = "yours"
tool:Draw()
pad.cross()
tool:Draw()
out.cancel_held = PRESSED[#PRESSED]
WCToolRelease("Counter") -- a release with no press before it
out.cancel_once = #PRESSED - n0
GetTime = realTime
LISTINGS = nil
for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
tool:Home()
-- Posts at the house: the listing beside the rows (lit, or under the pointer) has its item's exact
-- version looked at, one look at a time; the last read stands with its age and the band says reading
-- until the answer replaces it; a look that read nothing is asked again only by square; away, none
do
	if LOOK_ANSWER then LOOK_ANSWER() end -- a look of the tests before still out: answered
	local kept = { LOOK = LOOK, NOLOOKS = NOLOOKS, mouse = WC.Mouse, open = OPEN }
	OPEN = "Horde"
	LISTINGS = { { auction = 7, id = 4234, key = { itemID = 4234, itemLevel = 0, itemSuffix = 7 }, units = 20, each = 185, status = "active", left = 7000 },
		{ auction = 8, id = 2318, key = { itemID = 2318, itemLevel = 0, itemSuffix = 0 }, units = 10, each = 110, status = "active", left = 7000 },
		{ auction = 9, id = 3820, key = { itemID = 3820, itemLevel = 0, itemSuffix = 0 }, units = 1, each = 90, status = "active", left = 7000 } }
	ASKED_LOOKS, LOOKING, FAILED, LOOK, NOLOOKS = {}, nil, nil, nil, true
	-- the panel's age of the house, and the band's word, as a draw leaves them
	local function seen()
		local real, said = tool.Lines, nil
		tool.Lines = function(self, lines) said = lines return real(self, lines) end
		tool:Draw()
		tool.Lines = real
		local age
		for _, l in ipairs(said or {}) do if l.text == "ON THE HOUSE" then age = l.value end end
		return ("%s %s"):format(tostring(age == "live" and "live" or age and "aged"), select(2, tool:Top().head(tool)))
	end
	tool.chosen = "yours"
	tool:Draw()
	pad.cross()
	out.posts_entered = table.concat(ASKED_LOOKS, ",") -- the row the page opens on
	if LOOK_ANSWER then LOOK_ANSWER() end
	ASKED_LOOKS = {}
	tool.chosen = "auction:7"
	local lit = seen()
	out.posts_lit = ("%s|%s"):format(table.concat(ASKED_LOOKS, ","), lit)
	-- another lit while it is out: nothing more asked
	tool.chosen = "auction:8"
	tool:Draw()
	tool.chosen = "auction:7"
	out.posts_one_out = table.concat(ASKED_LOOKS, ",")
	LOOK = { id = "4234:0:7", rows = { { each = 180, units = 5 } } }
	if LOOK_ANSWER then LOOK_ANSWER() end
	out.posts_answered = ("%s|%d"):format(seen(), #ASKED_LOOKS)
	-- a look that read nothing: said in the band, not asked again by a draw; square asks
	tool.chosen = "auction:8"
	tool:Draw()
	FAILED = { [2318] = { why = "LOOK 2318: the house did not answer in 5 s." } }
	if LOOK_ANSWER then LOOK_ANSWER() end
	local n = #ASKED_LOOKS
	tool:Draw()
	out.posts_failed = ("%s|%d|%s"):format(seen(), #ASKED_LOOKS - n, tostring(pad.squareLabel()))
	pad.square()
	out.posts_refresh = table.concat(ASKED_LOOKS, ",")
	FAILED = nil
	if LOOK_ANSWER then LOOK_ANSWER() end
	-- A hover after switching to mouse is not a listing selection or query.
	WC.Mouse = function() return true end
	local beforeHover = #ASKED_LOOKS
	HOVER = tool.list:RowOf("auction:9")
	tool.hovered = "auction:9"
	tool:Draw()
	out.posts_hover = #ASKED_LOOKS - beforeHover
	if LOOK_ANSWER then LOOK_ANSWER() end
	HOVER, tool.hovered, WC.Mouse = nil, nil, kept.mouse
	-- away: nothing asked
	OPEN = nil
	n = #ASKED_LOOKS
	tool.chosen = "auction:9"
	tool:Draw()
	out.posts_away = #ASKED_LOOKS - n
	OPEN = kept.open
	LOOK, NOLOOKS, LISTINGS = kept.LOOK, kept.NOLOOKS, nil
	tool:Home()
end
-- the shelves are levels: the classes, then a class's kinds where it has more than one (a level with
-- one group is passed over: Armor's one belt opens as its items), then the items by name; away from
-- the house, the read's alone
local openWas = OPEN
OPEN = nil
tool:Home()
tool.chosen = "buying"
tool:Draw()
pad.cross()
tool.chosen = "shelves"
tool:Draw()
pad.cross()
out.shelf_classes = rows()
tool.chosen = "shelves:7"
tool:Draw()
pad.cross()
out.shelf_kinds = rows()
out.shelf_trail = header()
tool.chosen = "shelves:7:6"
tool:Draw()
pad.cross()
out.shelf_items = rows()
out.shelf_tip = ITEM()
out.shelf_named = NAMED_AGAIN()
out.shelf_floats = GameTooltip.shown and "shown" or "hidden"
-- with the mouse: the row under the pointer's item, and the lit row's again as the pointer leaves
WC.Mouse = function() return true end
HOVER = tool.list:RowOf("item:2318")
tool.hovered = "item:2318"
tool:Draw()
out.hover_tip = ITEM()
-- the pointer from the row across the gap beside the rows and onto the item's area: that row's item
-- stays all the way (to be scrolled); gone from the body, none hovered
do
	local row = tool.list:RowOf("item:2318")
	HOVER = tool.body
	row.scripts.OnLeave(row)
	tool:Draw()
	local gap = tostring(tool.hovered) .. "=" .. tostring(ITEM())
	HOVER = tool.itemArea
	tool:Draw()
	local kept = tostring(tool.hovered)
	-- off the body from the item's area, and straight from the gap: the body says so, none hovered
	HOVER = nil
	tool.body.scripts.OnLeave(tool.body)
	local left = tostring(tool.hovered)
	tool.hovered, HOVER = "item:2318", tool.body
	tool:Draw()
	HOVER = nil
	tool.body.scripts.OnLeave(tool.body)
	out.hover_area = gap .. " " .. kept .. " " .. left .. " " .. tostring(tool.hovered)
	HOVER = row
end
tool.hovered = nil
tool:Draw()
HOVER = nil
out.left_tip = ITEM()
WC.Mouse = function() return false end
tool:Pop()
tool:Pop()
tool.chosen = "shelves:4"
tool:Draw()
pad.cross()
out.shelf_one = rows()
-- a list's views: gear opens on Usable; left and right step them; each a whole way of reading the list
local function chipsSaid()
	local v = tool:Top().views(tool)
	local t = {}
	for _, c in ipairs(v.chips) do t[#t + 1] = (c.key == v.chosen and "*" or "") .. c.name .. (c.dim and "-" or "")
		.. (c.key == v.chosen and v.reversed and "^" or "") end
	return table.concat(t, ",")
end
out.views_chips = chipsSaid()
out.views_word = prompt("DIRPADHORIZONTAL")
pad.move(1, 0)
out.views_level = rows()
pad.move(1, 0)
out.views_cheap = rows()
pad.move(1, 0)
out.views_needs = rows()
pad.move(1, 0)
out.views_up = rows()
-- square turns the list round: every view's order backwards, the chips naming it
out.reverse_words = tool:Top().square and tool:Top().square.words
pad.square()
out.views_up_back = rows()
out.views_back_chips = chipsSaid()
pad.square()
out.views_up_again = rows()
-- Style.Chips never hides a chip, however narrow its row
do
	local bar = WC.Style.Chips(PAGE)
	bar.w = 120
	local chips = {}
	for i = 1, 7 do chips[i] = { key = i, name = "Chip " .. i } end
	chips[8] = { key = 8, name = "A chip whose word is wider than the whole row" }
	local h = bar:Set(chips, 3, function() end, true)
	local shown, past = 0, 0
	for _, r in ipairs(REGIONS) do
		if r.parent == bar and r.kind == "Button" and r.shown then
			shown = shown + 1
			local pt = r.points[#r.points]
			if pt[4] + r.w > bar.w then past = past + 1 end
		end
	end
	out.chips_shown = ("%d shown, %d past the row, %d lines"):format(shown, past, h / WC.Style.CHIP_H)
end
do
	local B = WC.AuctionBuy
	local function seq(ids, unknown)
		local at, t = B.Backwards(ids, unknown), {}
		for i = 1, #ids do t[i] = ids[at(i)] end
		return table.concat(t, ",")
	end
	local unknown = function(id) return id > 3 end
	out.backwards = seq({ 1, 2, 3, 4, 5 }, unknown) .. "|" .. seq({ 1, 2, 3 }, unknown) .. "|" .. seq({ 1, 2, 3, 4, 5 }, nil)
end
pad.move(1, 0)
pad.move(1, 0)
out.views_name = rows()
pad.move(1, 0)
out.views_round = chipsSaid()
-- at the house: Blizzard's classes and a class's kinds whatever the read held; a kind entered asks
-- the house for its items, and what the house answers joins the lists (an item the read never held,
-- an item's units and cheapest as listed now)
OPEN = openWas
local function frames(n) for _ = 1, n do for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end end
tool:Home()
tool.chosen = "buying"
tool:Draw()
pad.cross()
tool.chosen = "shelves"
tool:Draw()
pad.cross()
-- a list made again (the house opened) is made behind the rows shown, on the frames after
frames(10)
out.house_classes = rows()
local classAsked = #BROWSES
tool.chosen = "shelves:7"
tool:Draw()
pad.cross()
frames(10)
out.house_kinds = rows()
out.house_class_asked = #BROWSES - classAsked == 1 and ASKED(BROWSES[#BROWSES]) or "none"
local asked0 = #BROWSES
tool.chosen = "shelves:7:6"
tool:Draw()
pad.cross()
local q = BROWSES[#BROWSES]
out.house_asked = #BROWSES - asked0 == 1 and ASKED(q) or "none"
-- a slot's ask: its inventory type; a chest's takes the robe's too, and a robe is shelved as a chest
local B = WC.AuctionBuy
out.slot_asked = ASKED({ filters = B.Filters({ class = 4, sub = 2, slot = "INVTYPE_FINGER" }, Enum.InventoryType) })
out.chest_asked = ASKED({ filters = B.Filters({ class = 4, sub = 2, slot = B.SlotKey("INVTYPE_ROBE") }, Enum.InventoryType) })
out.front_asked = tostring(B.Filters({}, Enum.InventoryType))
pad.move(-1, 0) -- the Name view
NAMES[5555] = "Thick Leather"
BROWSED[5555] = { up = 7, low = 42, at = 1 }
BROWSED[2318] = { up = 3, low = 99, at = 1 }
for _, fn in ipairs(BUS.AH_BROWSED or {}) do fn() end
frames(20)
tool:Draw()
out.house_items = rows()
local said
for _, it in ipairs(tool.items) do if it.key == "item:2318" then said = it.detail .. " " .. it.right end end
out.house_said = said
BROWSED[5555], BROWSED[2318] = nil, nil
tool:Home()
-- the mailbox's doors: away Inbox opens to read (normal stop), Send can do nothing (dim, no go);
-- at a mailbox both are normal stops
local function door(key) for _, it in ipairs(tool.items) do if it.key == key then return it end end end
tool:Push({ id = "dummy", title = "x", items = function() return {} end })
tool:Home()
out.box_away = tostring(tool.list:RowOf("inbox").dim) .. "," .. tostring(tool.list:RowOf("send").dim) .. "," .. tostring(door("send").go ~= nil)
out.box_label = door("inbox").label
tool.chosen = "inbox"
tool:Draw()
pad.cross()
out.inbox_away = tool:Top().id
MAILOPEN = true
tool:Home()
out.box_here = tostring(tool.list:RowOf("inbox").dim) .. "," .. tostring(tool.list:RowOf("send").dim)
tool.chosen = "send"
tool:Draw()
pad.cross()
out.send_here = tool:Top().id
MAILOPEN = false
tool:Home()
-- away from every service a fresh Counter rests on its first usable door (Sell), never dim Scan,
-- and walking up/down skips dim Scan and Send while stopping on every readable door
do
	local was, errands = OPEN, WC.Errands
	OPEN, WC.Errands = nil, nil
	tool:Home()
	tool.chosen = nil
	tool.list:Reset()
	tool:Draw()
	local it
	for _, x in ipairs(tool.items) do if x.key == tool.chosen then it = x end end
	out.away_cursor = tostring(tool.chosen) .. ":" .. tostring(it and it.go ~= nil)
	OPEN, WC.Errands = was, errands
	tool:Home()
	tool:Draw()
end
-- the house's doors: at the house all normal; away only Scan is dim (Sell/Posts/Bids/Buy open to read)
do
	local function dims() local t = {} for _, k in ipairs({ "scan", "selling", "yours", "bids", "buying" }) do t[#t + 1] = tostring(tool.list:RowOf(k).dim) end return table.concat(t, ",") end
	out.house_here = dims()
	local was = OPEN
	OPEN = nil
	tool:Draw()
	out.house_away = dims()
	OPEN = was
	tool:Draw()
end
-- away from the house: no press anywhere
OPEN = nil
tool.chosen = "selling"
tool:Draw()
pad.cross()
out.away_button = pad.crossButton()
out.away_words = prompt("PAD1")
tool:Home()
tool:Push(WC.AuctionBuying.BuyPlace(4234))
out.away_buy = prompt("PAD1")
-- away from the house a gear item's rows are the read's versions, each its own version's tooltip
tool:Push(WC.AuctionBuying.BuyPlace(9999))
local vtips = {}
for _, it in ipairs(tool.items) do vtips[#vtips + 1] = tostring(it.tip) end
out.version_tips = table.concat(vtips, ",")
-- a gear item of several versions is a level: each version named, its cheapest and how many up; cross
-- is that version's prices alone
local vrows = {}
for _, it in ipairs(tool.items) do vrows[#vrows + 1] = ("%s=%s/%s"):format(it.name, tostring(it.right), tostring(it.detail)) end
out.version_level = table.concat(vrows, ",")
tool.chosen = "version:1001"
tool:Draw()
pad.cross()
local prices = {}
for _, it in ipairs(tool.items) do prices[#prices + 1] = it.name .. "x" .. tostring(it.right) end
out.version_prices = ("%s|%s"):format(tool:Top().title, table.concat(prices, ","))
tool:Pop()
OPEN = "Horde"
-- live: a look's listings grouped by their versions the same way, each version's listings its own
LOOK = { id = 9999, commodity = false, rows = {
	{ each = 95, units = 1, auctionID = 701, link = "item:9999::::::::60:1484:::1:1001:::::", left = 2 },
	{ each = 99, units = 1, auctionID = 702, link = "item:9999::::::::60:1484:::1:1002:::::", left = 2 },
	{ each = 130, units = 1, auctionID = 703, link = "item:9999::::::::60:1484:::1:1001:::::", left = 2 } }, bids = {} }
tool:Push(WC.AuctionBuying.BuyPlace(9999))
local lrows = {}
for _, it in ipairs(tool.items) do lrows[#lrows + 1] = it.key end
out.live_versions = table.concat(lrows, ",")
tool.chosen = "version:1001"
tool:Draw()
pad.cross()
local lk = {}
for _, it in ipairs(tool.items) do lk[#lk + 1] = it.key end
out.live_version_rows = table.concat(lk, ",")
tool:Pop()
tool:Pop()
LOOK = nil
-- the Errands door, last: the open errands done at the house, each its own press there and its state
-- or why its last press failed; away, no press
tool:Home()
tool.chosen = "errands"
tool:Draw()
pad.cross()
local erows = {}
for _, it in ipairs(tool.items) do
	erows[#erows + 1] = ("%s[%s~%s~%s]"):format(it.key, tostring(it.detail), tostring(it.press and it.press.macro), tostring(it.go ~= nil))
end
out.errands = table.concat(erows, ",")
-- The remaining quantity crosses price levels. Selection and a tap spend nothing.
LOOK={id=4234, commodity=true,rows={{each=100,units=1},{each=105,units=4}}}
tool.chosen = "errand:2"
tool:Draw()
local before = #PRESSED
HOLD_CROSS(0.1)
out.errand_review = tool:Top().id
out.errand_review_spent = #PRESSED - before
local h=WCToolHoldCounter
h.scripts.PreClick(h,"LeftButton",true);BASE=BASE+1
LOOK.rows[1].each=101 -- no redraw between the two edges
h.scripts.PreClick(h,"LeftButton",false);WCToolRelease("Counter")
assert(#PRESSED==before,"changed book spent on the old hold")
tool:Draw();HOLD_CROSS(1)
assert(#PRESSED==before+1 and PRESSING==2 and PRESSED_IN[#PRESSED_IN],"no direct held purchase")
do
	local E, e = WC.Errands, WC.Errands.Get(2)
	local cmd=e.press.macro
	e.press.macro="/run WCAHBuy(4234,5,105)"
	local p,terms=E.PressOf(e)
	assert(p and terms:find("3 x",1,true) and terms:find("cap "..WC.Style.Money(315).." total",1,true) and p.expect:find(":3:311:105:"),"exact remaining book and cap")
	LOOK.rows[2].each=106; assert(not E.PressOf(e),"over-cap depth enabled")
	LOOK.rows[2].each=105
	PENDING={id=4234,n=3,state="priced",total=319}; assert(not E.PressOf(e),"higher server quote ignored cap")
	PENDING={id=4234,n=3,state="asking"}; assert(not E.PressOf(e),"outstanding request armed twice");PENDING=nil
	local old=#PRESSED
	e.done.bought.got=3;p.fn();assert(#PRESSED==old,"stale quantity submitted")
	e.done.bought.got=2
	LOOK={id=4234,commodity=false,rows={{each=1,auctionID=10,mine=true},{each=99,auctionID=20,link="specific version"}}}
	p,terms=E.PressOf(e); assert(p and terms:find("specific version",1,true),"wrong listing")
	LOOK.rows[2].auctionID=21;p.fn();assert(#PRESSED==old,"retargeted listing")
	e.press.macro="/run custom_a()"
	tool:Draw();h.scripts.PreClick(h,"LeftButton",true);BASE=BASE+1
	e.press.macro="/run custom_b()"
	tool:Draw();h.scripts.PreClick(h,"LeftButton",false)
	assert(h:GetAttribute("macrotext")=="","a hold authorized a different errand instruction")
	h.scripts.PostClick(h)
	e.press.macro=cmd
end
LOOK=nil
-- beside a row, its item's chart and ladder (the page is split: a full one hid the panel)
out.errands_layout = tostring(tool.layout)
tool:Home()
for _, it in ipairs(tool.items) do if it.key == "errands" then out.errands_door = it.detail end end
do
	local real, said = tool.Lines, nil
	tool.Lines = function(self, lines) said = lines return real(self, lines) end
	tool.chosen = "errands"
	tool:Draw()
	tool.Lines = real
	local t = {}
	for _, l in ipairs(said or {}) do t[#t + 1] = tostring(l.text) .. (l.value and "=" .. l.value or "") end
	out.errands_behind = table.concat(t, "|")
end
tool.chosen = "errands"
tool:Draw()
pad.cross()
OPEN = nil
tool:Draw()
local away = 0
for _, it in ipairs(tool.items) do if tool.PressOf(it) then away = away + 1 end end
out.errands_away = away
OPEN = "Horde"
tool:Home()
local misfits = {}
local function fits(push)
	for _, w in ipairs(PAGE_WIDTHS) do
		tool:Home()
		if push then push() end
		for _, b in ipairs(FIT(tool, w)) do misfits[#misfits + 1] = b end
	end
end
fits(nil)
fits(function() tool:Push(tool.items[2].go) end)
fits(function() tool:Push(WC.AuctionBuying.front) end)
fits(function() tool:Push(WC.AuctionBuying.BuyPlace(4234)) end)
-- a shelf of items, with its views
local function into(key)
	for _, it in ipairs(tool.items) do if it.key == key and it.go then return tool:Push(it.go) end end
end
fits(function()
	tool:Push(WC.AuctionBuying.front)
	into("shelves")
	into("shelves:4")
	VIEWS_SEEN = tool:Top().views and tool:Top().views(tool) ~= nil
end)
out.views_fitted = VIEWS_SEEN
out.misfits = table.concat(misfits, "\n")
local texts = {}
for _, r in ipairs(REGIONS) do
	if r.kind == "FontString" and r.shown and r.text and r.text ~= "" then texts[#texts + 1] = r.text end
end
out.texts = table.concat(texts, "\n")
-- the Scan door's countdown: its words each second, no Draw for them; ready at zero (one Draw then,
-- for its press)
tool:Home()
local WAIT = 754
WC.Market.ScanWait = function() return WAIT end
tool:Draw()
local function scanSays()
	for i, it in ipairs(tool.items) do
		if it.key == "scan" then return tool.list.painted[i].detail.text, it.press ~= nil end
	end
end
local function second()
	for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 1.0) end end
end
out.count_first = scanSays()
local cdraws, cdraw = 0, tool.Draw
tool.Draw = function(self) cdraws = cdraws + 1 return cdraw(self) end
WAIT = 753
second()
out.count_next = scanSays()
out.count_draws = cdraws
WAIT = 0
second()
second()
local words, press = scanSays()
out.count_ready, out.count_press = words, press
tool.Draw = cdraw
WC.Market.ScanWait = function() return 0 end
-- a scan being read: the house's events and the bus fire hundreds of times a frame (6 to 8 s frames,
-- every one a whole Draw, 2026-12-04); every one of them asks for one Draw on the next frame
tool:Home()
local draws, draw = 0, tool.Draw
tool.Draw = function(self) draws = draws + 1 return draw(self) end
for _ = 1, 500 do
	for _, fns in pairs(BUS) do for _, fn in ipairs(fns) do fn() end end
	for _, r in ipairs(REGIONS) do
		local on = r.scripts.OnEvent
		if on then on(r, "AUCTION_HOUSE_SHOW") on(r, "OWNED_AUCTIONS_UPDATED") end
	end
end
out.draws_before_frame = draws
for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
out.draws_in_frame = draws
tool.Draw = draw
-- The search: Buy's first row a field; cross makes it a box of UIParent's in place (the keyboard
-- addon refuses a box inside the protected window) and focuses it, nothing more (our code never
-- calls the keyboard addon to open: a stand-in whose Edit is a problem); its words put their matches
-- under the field on the same page, no place pushed; letting it go keeps the words; circle clears
-- them and the front's own rows come back
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
-- the frames a search takes to show its matches: the draw asking, the matching's slice, the draw
local function settle() for _ = 1, 4 do frame() end end
local after = C_Timer.After
C_Timer.After = function(_, fn) fn() end
SimpleControllerKeyboard = { Edit = function() EDITED = true end }
tool:Home()
tool.chosen = "buying"
tool:Draw()
pad.cross()
tool.chosen = "find"
tool:Draw()
local depth = tool.nav:Depth()
pad.cross()
local fb = _G.WowCompanionToolBox
out.kb_called = EDITED == true
out.kb_parent = fb.parent == UIParent
out.kb_shown = fb.shown
out.kb_pushed = tool.nav:Depth() ~= depth
fb:SetText("Heavy")
fb.scripts.OnTextChanged(fb)
out.kb_query = WC.AuctionBuying.query
settle()
local keys = {}
for _, it in ipairs(tool.items) do keys[#keys + 1] = it.key end
out.kb_rows = table.concat(keys, ",")
-- a letter more: the game asked nothing; the uncached item's name arrives and Find holds it
local asks = ASKS or 0
fb:SetText("Heav")
fb.scripts.OnTextChanged(fb)
settle()
fb:SetText("Heavy")
fb.scripts.OnTextChanged(fb)
settle()
out.kb_asks_typing = (ASKS or 0) - asks
NAMES[7777] = "Heavy Hide"
for _, r in ipairs(REGIONS) do
	if r.scripts.OnEvent and r.events and r.events.ITEM_DATA_LOAD_RESULT then r.scripts.OnEvent(r, "ITEM_DATA_LOAD_RESULT", 7777, true) end
end
settle()
keys = {}
for _, it in ipairs(tool.items) do keys[#keys + 1] = it.key end
out.kb_rows_named = table.concat(keys, ",")
-- a match opened away from the house: its ladder opens on its cheapest rung, never on its last row
local open0 = OPEN
OPEN = nil
tool.chosen = "item:4234"
tool:Draw()
tool:Press()
out.kb_opened_on = tool.chosen
tool:Pop()
OPEN = open0
tool.chosen = "find"
tool:Draw()
local b0 = #BROWSES
-- the window closed with the box up: the box goes with its row
local shown = PAGE.shown
PAGE.shown = false
settle()
out.kb_gone_with_window = not fb.shown
PAGE.shown = shown
pad.cross()
tool.chosen = "find"
tool:Draw()
pad.cross()
fb.scripts.OnEnterPressed(fb)
out.kb_hidden = not fb.shown
out.kb_asked = #BROWSES - b0 == 1 and tostring(BROWSES[#BROWSES].words) or "none"
out.kb_kept = WC.AuctionBuying.query
local words
for _, p in ipairs(tool.Prompts()) do if p[1] == "PAD2" then words = p[2] end end
out.kb_circle_words = words
pad.circle()
out.kb_cleared = WC.AuctionBuying.query
local back
for _, it in ipairs(tool.items) do if it.key == "shelves" then back = true end end
out.kb_back = back or false
SimpleControllerKeyboard, EDITED = nil, nil
C_Timer.After = after
-- the catalogue is built ahead: a scan kept starts it with no page asking, a slice a frame, never in a fight
local cat = WC.AuctionBuying.cat
SCAN = { taken = NOW - 30, items = SCAN.items }
FIGHT = true
for _, fn in ipairs(BUS.MARKET_SCAN or {}) do fn() end
out.warm_started = cat.at == SCAN.taken
frame()
out.warm_fight = cat.n
FIGHT = false
for _ = 1, 5 do frame() end
out.warm_done = cat.done
-- a whole house read (7,000 items, a ladder each) and a big bag: every place's Draw within a frame's room
local big = { taken = NOW - 60, items = {} }
for id = 100000, 107000 do big.items[id] = "5,500,2;10,1100,2;20,2400,1" end
for id, v in pairs(SCAN.items) do big.items[id] = v end
SCAN = big
for i = 1, 120 do PLAN[#PLAN + 1] = { key = tostring(100000 + i), id = 100000 + i, name = "Thing " .. i, q = 5, p = 100, post = i % 3 > 0, deposit = 2 } end
local slow, took = {}, {}
local function timed(name, push)
	tool:Home()
	if push then push() end
	draw(tool)
	local t = debugprofilestop()
	draw(tool)
	local ms = debugprofilestop() - t
	took[#took + 1] = ("%s %.1f"):format(name, ms)
	if ms > 8 then slow[#slow + 1] = ("%s %.1f ms"):format(name, ms) end
end
timed("Counter", nil)
timed("Sell", function() tool:Push(tool.items[2].go) end)
timed("Buy", function() tool:Push(WC.AuctionBuying.front) end)
timed("Buy page", function() tool:Push(WC.AuctionBuying.BuyPlace(4234)) end)
-- the catalogue of the whole read, built ahead: no frame of its slices over the room (every item
-- named, as the game's cache holds them once their names have come)
BIG = true
for _, fn in ipairs(BUS.MARKET_SCAN or {}) do fn() end
local worst, frames = 0, 0
while not cat.done and frames < 5000 do
	local t = debugprofilestop()
	for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
	worst = math.max(worst, debugprofilestop() - t)
	frames = frames + 1
end
out.cat_worst, out.cat_done = worst, cat.done
-- typing a name letter by letter over the whole read: each letter's Draw within a frame's room, and
-- the rows the whole ranked result (its count the whole count)
tool:Home()
tool:Push(WC.AuctionBuying.front)
local typing = {}
for _, q in ipairs({ "b", "bo", "bol", "bolt", "bolt o", "bolt of", "bolt of c", "bolt of cloth 10000" }) do
	WC.AuctionBuying.query = q
	local t = debugprofilestop()
	draw(tool)
	local ms = debugprofilestop() - t
	if ms > 8 then typing[#typing + 1] = ("%q's draw %.1f ms"):format(q, ms) end
	-- its matching, a slice a frame, each frame within the room, until its rows are drawn
	for f = 1, 50 do
		t = debugprofilestop()
		for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
		ms = debugprofilestop() - t
		if ms > 8 then typing[#typing + 1] = ("%q's frame %d %.1f ms"):format(q, f, ms) end
	end
end
out.typing_slow = table.concat(typing, ", ")
local label
for _, it in ipairs(tool.items) do if it.label then label = it.label end end
out.typing_found = label
WC.AuctionBuying.query = ""
-- the sort a slice at a time: any list, any slice, sorted and stable
do
	local B = WC.AuctionBuy
	local bad = {}
	for n = 0, 40 do
		local list = {}
		for i = 1, n do list[i] = { v = (i * 7919) % 13, i = i } end
		local job = B.Sorting(list, function(a, b) return a.v < b.v end)
		local guard = 0
		while not B.SortSome(job, 1 + n % 5) do guard = guard + 1 if guard > 10000 then break end end
		for i = 2, #(job.out or {}) do
			local a, b = job.out[i - 1], job.out[i]
			if a.v > b.v or (a.v == b.v and a.i > b.i) then bad[#bad + 1] = n break end
		end
		if #(job.out or {}) ~= n then bad[#bad + 1] = n end
	end
	out.sort_bad = table.concat(bad, ",")
end
-- no cut: a shelf of the whole read is one list, every item a row, frames only for its view; each
-- place's Draw and each frame laying it on within a frame's room; the cursor walked to its end
local function frames(n, what)
	for f = 1, n do
		local t = debugprofilestop()
		for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
		local ms = debugprofilestop() - t
		if ms > 8 then slow[#slow + 1] = ("%s frame %d %.1f ms"):format(what, f, ms) end
	end
end
tool:Home()
tool:Push(WC.AuctionBuying.front)
frames(200, "orders")
local function into(key)
	tool.chosen = key
	local t = debugprofilestop()
	tool:Press()
	local ms = debugprofilestop() - t
	if ms > 8 then slow[#slow + 1] = ("into %s %.1f ms"):format(key, ms) end
	frames(30, key)
end
into("shelves")
local classes = {}
for _, it in ipairs(tool.items) do classes[#classes + 1] = it.key end
out.whole_classes = table.concat(classes, ",")
into("shelves:7")
local kinds = {}
for _, it in ipairs(tool.items) do kinds[#kinds + 1] = it.key .. "=" .. tostring(it.right) end
out.whole_kinds = table.concat(kinds, ",")
into("shelves:7:0")
out.whole_rows = #tool.items
-- the rest of the shelf is laid a slice a frame, each frame within its room (frames() names a slow
-- one), in however many frames this machine's speed takes
for _ = 1, 600 do
	if (tool.list.laid or 0) >= #tool.items then break end
	frames(1, "laying")
end
out.whole_laid = tool.list.laid
out.whole_frames = #tool.list.rows
local last = tool.items[#tool.items].key
local t = debugprofilestop()
tool:Move(#tool.items)
out.whole_end_ms = debugprofilestop() - t
out.whole_end = tool.chosen == last and tool.list:RowOf(last) ~= nil
-- each draw there (a press, a name come) within a frame's room: the list laid is kept
local worstEnd = 0
for _ = 1, 10 do
	local t1 = debugprofilestop()
	tool:Draw()
	worstEnd = math.max(worstEnd, debugprofilestop() - t1)
end
out.whole_end_draw = worstEnd
-- the panel's item on the controller's path: the lit row's at the shelf's end (an item the game has
-- not sent: none yet), shown as it arrives
-- (another's arrival draws nothing); a place with no items left
out.whole_tip = ITEM()
local arrivals
for _, r in ipairs(REGIONS) do if r.events and r.events.GET_ITEM_INFO_RECEIVED and r.scripts.OnEvent then arrivals = r end end
local lastID = tonumber(last:match("%d+"))
if arrivals then
	local before = ITEM()
	NAMES[lastID] = "Late Ware"
	arrivals.scripts.OnEvent(arrivals, "GET_ITEM_INFO_RECEIVED", lastID + 1, true)
	frames(2, "arrival")
	local other = ITEM()
	arrivals.scripts.OnEvent(arrivals, "GET_ITEM_INFO_RECEIVED", lastID, true)
	frames(2, "arrival")
	out.arrived_tip = ("%s %s %s"):format(before, other, ITEM())
else
	out.arrived_tip = "nothing hears an item arrive"
end
tool:Pop()
out.left_place_tip = ITEM()
into("shelves:7:0")
tool:Move(1)
out.again_tip = ITEM() ~= "hidden"
tool:Home()
tool:Push(WC.AuctionBuying.front)
local recentKey
for _, it in ipairs(tool.items) do if not recentKey and it.key:match("^recent:%d") then recentKey = it.key end end
tool.chosen = recentKey
tool:Draw()
out.front_tip = recentKey and TIP(tool.list:RowOf(recentKey)) or "no recent row"
do
	local sets = GameTooltip.sets
	tool:Draw()
	tool.list:Paint()
	tool:Draw()
	out.front_tip_again = ("%d %s"):format(GameTooltip.sets - sets, recentKey and TIP(tool.list:RowOf(recentKey)) or "none")
end
-- the floating tooltip goes as its row does: a scroll that takes the lit row from the view, the page hidden
do
	local sc = tool.page.scroll
	local function scrolled(to)
		sc.vs = to
		for _, h in ipairs(sc.hooks.OnVerticalScroll or {}) do h(sc, to) end
	end
	-- just past its row's foot: the row out of sight and still painted (a view's height each way is)
	local row, at = tool.list:RowOf(recentKey), nil
	for i, r in pairs(tool.list.painted) do if r == row then at = tool.list.tops[i] end end
	scrolled(-at.y + at.h + 1)
	out.scrolled_tip = ("%s, its row %s"):format(GameTooltip.shown and "shown" or "hidden", tool.list:RowOf(recentKey) == row and row.shown and "still painted" or "gone")
	scrolled(-at.y + at.h - 1)
	out.scrolled_back_tip = recentKey and TIP(tool.list:RowOf(recentKey)) or "no recent row"
	scrolled(100000)
	out.scrolled_far_tip = GameTooltip.shown and "shown" or "hidden"
	scrolled(0)
	tool:Draw()
	for _, h in ipairs(PAGE.hooks.OnHide or {}) do h(PAGE) end
	out.hidden_page_tip = GameTooltip.shown and "shown" or "hidden"
	show()
	tool:Draw()
	-- and a place with a panel and fewer rows shown over it (a full place left for one with a panel):
	-- the row that owned the tooltip is painted no more, and its tooltip goes with it
	local was = TIP(tool.list:RowOf(recentKey))
	tool:Push({ id = "short", title = "Short", items = function() return { { key = "one", name = "One" } } end })
	out.tip_under_place = ("%s then %s"):format(tostring(was ~= "hidden"), GameTooltip.shown and "shown" or "hidden")
	tool:Pop()
end
tool.chosen = "shelves"
tool:Draw()
out.no_item_tip = GameTooltip.shown and "shown" or "hidden"
-- a list made again (the house's answers joined, names come) is made behind the rows shown: no bar,
-- never an empty page, once the list has rows (ten bars on one shelf, the player, 2026-12-06)
tool:Home()
tool:Push(WC.AuctionBuying.front)
into("shelves")
into("shelves:7")
into("shelves:7:0")
for _ = 1, 600 do
	if tool:Top().progress(tool) == nil and #tool.items > 0 then break end
	frames(1, "settle")
end
local ordered0 = cat.ordered
for i = 1, 3 do
	BROWSED[tool.items[i].id] = { up = 5, low = 10, at = NOW + i }
	for _, fn in ipairs(BUS.AH_BROWSED or {}) do fn() end
	frames(2, "joined")
end
local bars, emptied = 0, 0
for _ = 1, 600 do
	frames(1, "joined")
	if tool:Top().progress(tool) then bars = bars + 1 end
	if #tool.items == 0 then emptied = emptied + 1 end
end
out.remade = ("%d bars, %d empty, sorted again %s, rows %s"):format(bars, emptied, tostring(cat.ordered > ordered0), tostring(#tool.items > 0))
-- the house's answers joined while the orders are being sorted: the sort begun again on the items as
-- they are, never finished over items changed under it (an item's cheapest may now be none)
do
	local o0 = cat.ordered
	BROWSED[tool.items[1].id] = { up = 4, low = 11, at = NOW + 10 }
	for _, fn in ipairs(BUS.AH_BROWSED or {}) do fn() end
	frames(1, "joined")
	local under = cat.orders and cat.orders.live == cat.live and "finished in a frame" or "under way"
	BROWSED[tool.items[2].id] = { up = 4, at = NOW + 11 }
	for _, fn in ipairs(BUS.AH_BROWSED or {}) do fn() end
	for _ = 1, 600 do
		if cat.orders and cat.orders.live == cat.live then break end
		frames(1, "joined")
	end
	out.join_mid_sort = ("%s, sorted %d times"):format(under, cat.ordered - o0)
end
-- another view chosen the first time: the rows shown stand, never a bar that moves the page, until its
-- own are made (the player: "it needs to be very stable")
local viewBars, viewEmpty, firstRows = 0, 0, tool.items
PAGE.pad.move(1, 0)
local changed = false
for _ = 1, 300 do
	if tool:Top().progress(tool) then viewBars = viewBars + 1 end
	if #tool.items == 0 then viewEmpty = viewEmpty + 1 end
	if tool.items ~= firstRows and #tool.items > 0 then changed = true end
	frames(1, "view")
end
out.view_switch = ("%d bars, %d empty, %s"):format(viewBars, viewEmpty, changed and "the new view's rows came" or "the rows never changed")
BROWSED = {}
out.whole_frames_end = #tool.list.rows
tool:Home()
tool:Push(WC.AuctionBuying.front)
into("sold")
out.sold_rows = #tool.items
-- the packed answer (WowCompanion_Items) names an item the game has not sent, asking nothing; a client
-- in another language, or an item it lacks, asks the game
WowCompanionItems = { Get = function(id)
	if id == 6666 then return "Packed Pelt", 3, 12 end
	if id == 4234 then return "Packed Leather", 1, 1 end
end }
-- the game's answer wins where it holds the item: 4234 is "Heavy Leather" in the game's cache
out.packed_game_first = WC.AuctionBuying.itemName(4234)
local asks0 = ASKS or 0
out.packed_name = WC.AuctionBuying.itemName(6666)
out.packed_asks = (ASKS or 0) - asks0
out.packed_lacks = tostring(WC.AuctionBuying.itemName(6665))
LOCALE = "deDE"
out.packed_locale = tostring(WC.AuctionBuying.itemName(6666))
out.packed_asks_after = (ASKS or 0) - asks0
LOCALE, WowCompanionItems = nil, nil
out.slow = table.concat(slow, ", ")
out.took = table.concat(took, ", ")
-- bid only in the read: in the catalogue with no price, last by cheapest and said so; its Buy page away
-- a row counting them; its preview saying how many
do
	local X = WC.AuctionBuying
	local it = X.cat.items[9996]
	out.bid_cat = it and ("%d %s"):format(it.up, tostring(it.low)) or "not in the catalogue"
	local rows = X.viewRows("cheap", function(i) return i.class == 7 and i.sub == 0 end)
	local last = rows[#rows]
	out.bid_last = last and ("%s %s"):format(last.key, tostring(last.right)) or "none"
	OPEN = nil
	tool:Home()
	tool:Push(X.BuyPlace(9996))
	local keys = {}
	for _, r in ipairs(tool.items) do keys[#keys + 1] = r.key .. "=" .. tostring(r.right) end
	out.bid_away = table.concat(keys, ",")
	local real, said = tool.Lines, nil
	tool.Lines = function(self, lines) said = lines return real(self, lines) end
	X.Preview(tool, 9996)
	tool.Lines = real
	local t = {}
	for _, l in ipairs(said or {}) do if l.text == "Bid only" then t[#t + 1] = l.value end end
	out.bid_preview = table.concat(t, ",")
	OPEN = "Horde"
end
-- The panel's parts by what they measure (the player's photo, 2026-12-06: a pattern's tooltip on Sell,
-- "big tooltips explode your layout"): with the longest tooltips the game has (a pattern: the recipe's
-- lines and its product's; a set piece: its set's pieces and bonuses; a long Use text) and with none,
-- at every height a panel has, the lines said and the chart are the same as with no item, nothing lies
-- under the panel's foot, and the item is whole or scrolled to its end within its own area.
do
	local function words(n) return ("word "):rep(n) end
	TOOLTIPS.pattern = { { leftText = "Pattern: Earthenweave Crown", type = 22 }, { leftText = "", type = 1 },
		{ leftText = "Earthenweave Crown" }, { leftText = "Binds when equipped" }, { leftText = "Head", rightText = "Cloth" },
		{ leftText = "64 Armor" }, { leftText = "+18 Spirit" },
		{ leftText = "Equip: Increases healing done by up to 40 and damage done by up to 14 for all magical spells and effects." },
		{ leftText = "Requires Level 56" }, { leftText = "You haven't collected this appearance" },
		{ leftText = "Use: Teaches you how to craft Earthenweave Crown." },
		{ leftText = "Bolt of Runecloth (6), Essence of Earth (3), Rune Thread" }, { leftText = "Requires Tailoring (260)" } }
	TOOLTIPS.setpiece = { { leftText = "Lawbringer Chestguard", type = 22 }, { leftText = "Binds when picked up" },
		{ leftText = "Chest", rightText = "Plate" }, { leftText = "749 Armor" }, { leftText = "+8 Strength" }, { leftText = "+26 Stamina" },
		{ leftText = "+21 Intellect" }, { leftText = "+13 Spirit" }, { leftText = "+7 Fire Resistance" }, { leftText = "Durability 165 / 165" },
		{ leftText = "Classes: Paladin" }, { leftText = "Requires Level 60" },
		{ leftText = "Equip: Increases damage and healing done by magical spells and effects by up to 9." },
		{ leftText = "Equip: Improves your chance to get a critical strike with spells by 1%." }, { leftText = "", type = 1 },
		{ leftText = "Lawbringer Armor (0/8)" }, { leftText = "Lawbringer Belt" }, { leftText = "Lawbringer Boots" },
		{ leftText = "Lawbringer Bracers" }, { leftText = "Lawbringer Chestguard" }, { leftText = "Lawbringer Gauntlets" },
		{ leftText = "Lawbringer Helm" }, { leftText = "Lawbringer Legplates" }, { leftText = "Lawbringer Spaulders" }, { leftText = "", type = 1 },
		{ leftText = "(3) Set: Increases the chance of triggering a Judgement of Light heal by 20%." },
		{ leftText = "(5) Set: Improves your chance to get a critical strike with spells by 1%." },
		{ leftText = "(8) Set: Gives the Paladin a chance on every melee hit to heal your party for 189 to 211." } }
	TOOLTIPS.longuse = { { leftText = "Tome of Many Words", type = 22 }, { leftText = "Unique" },
		{ leftText = "Use: " .. words(120) }, { leftText = "\"" .. words(60) .. "\"" } }
	TOOLTIPS.plain = { { leftText = "Heavy Leather", type = 22 } }
	local detail = tool.detail
	local was = detail:GetHeight()
	local kept = { PLAN = PLAN, LISTINGS = LISTINGS, visit = WC.AuctionVisit, hovered = tool.hovered }
	WC.AuctionVisit = function() return {} end
	WRAPS = true
	-- what the panel says and where: its lines' words in order, its chart, the lowest top of anything shown in it
	local function laid()
		local said, lowest = {}, 0
		local real = tool.Lines
		tool.Lines = function(self, lines)
			for _, l in ipairs(lines) do said[#said + 1] = tostring(l.text) .. "=" .. tostring(l.count or l.value) end
			return real(self, lines)
		end
		tool:Draw()
		tool.Lines = real
		for _, r in ipairs(REGIONS) do
			if r.parent == detail and r.kind == "FontString" and r.shown and r.points[1] and r.points[1][2] == detail then
				lowest = math.min(lowest, r.points[1][5] or 0)
			end
		end
		return table.concat(said, "|"), tool.chart:IsShown() and tool.chart:GetHeight() or nil, lowest
	end
	local faults, seen = {}, { whole = 0, scrolled = 0, none = 0 }
	local function fault(...) if #faults < 8 then faults[#faults + 1] = table.concat({ ... }, " ") end end
	local function walk(where, key, link)
		for high = 140, 640, 20 do
			detail:SetHeight(high)
			local at = ("%s %s %d:"):format(where, link, high)
			-- with no item: the panel's own parts
			local itemTip = WC.Style.ItemTip
			WC.Style.ItemTip = function() return {} end
			tool.chosen = key
			local bare, bareChart = laid()
			WC.Style.ItemTip = itemTip
			local said, chart, lowest = laid()
			if (chart ~= nil) ~= (bareChart ~= nil) then fault(at, "the chart", chart and "came" or "went", "with the item") end
			if chart and chart < 110 then fault(at, "the chart under its least") end
			local area, block = tool.itemArea, tool.itemBlock
			local whole = WC.Style.TipHeight(WC.Style.ItemTip(link), tool.detailWidth - 6)
			if area.shown then
				local top = area.points[1][5]
				if top - area.h < -high then fault(at, "the item's area runs under the panel's foot") end
				-- under the panel's last line (one line of words, 16 with the 8 under it) by the item's gap
				if top > lowest - 16 - 8 - 12 then fault(at, "the item's area over the panel's lines or against them") end
				if chart and top > -chart then fault(at, "the item's area over the chart") end
				if area.h == whole then
					seen.whole = seen.whole + 1
					if tool.itemMore.shown then fault(at, "whole, and shaded as if more were under it") end
				else
					seen.scrolled = seen.scrolled + 1
					if area.h > whole then fault(at, "the item's area taller than the item") end
					if not tool.itemMore.shown then fault(at, "more under it and no shade") end
					-- the wheel reaches its last line, and no further
					for _ = 1, 200 do area.scripts.OnMouseWheel(area, -1) end
					if area:GetVerticalScroll() ~= whole - area.h then fault(at, "the wheel ends", tostring(area:GetVerticalScroll()), "of", tostring(whole - area.h)) end
					if tool.itemMore.shown then fault(at, "at its end and still shaded") end
					-- the same item drawn again keeps its place; another begins at its top
					tool:Draw()
					if area:GetVerticalScroll() ~= whole - area.h then fault(at, "a draw lost its place") end
				end
				if not (block.left[1] and block.left[1].shown) then fault(at, "its area with no lines") end
			else
				seen.none = seen.none + 1
				if block.left[1] and block.left[1].shown then fault(at, "its lines with no area") end
				if chart ~= bareChart then fault(at, "no item, and the chart not as with none") end
			end
		end
	end
	tool:Home()
	for _, link in ipairs({ "pattern", "setpiece", "longuse", "plain" }) do
		PLAN = { { key = "k", id = 4234, link = link, name = link, q = 20, p = 185, post = true, deposit = 12 } }
		LISTINGS = { { auction = 7, id = 4234, link = link, units = 20, each = 185, status = "active", left = 7000 } }
		tool:Home()
		for _, it in ipairs(tool.items) do if it.key == "selling" then tool:Push(it.go) end end
		walk("Sell", "sell:k", link)
		tool:Home()
		for _, it in ipairs(tool.items) do if it.key == "yours" then tool:Push(it.go) end end
		walk("Posts", "auction:7", link)
	end
	-- another item begins at its top
	detail:SetHeight(560)
	PLAN = { { key = "a", id = 4234, link = "setpiece", name = "a", q = 1, p = 185, post = true }, { key = "b", id = 4234, link = "pattern", name = "b", q = 1, p = 185, post = true } }
	tool:Home()
	for _, it in ipairs(tool.items) do if it.key == "selling" then tool:Push(it.go) end end
	tool.chosen = "sell:a"
	tool:Draw()
	tool.itemArea.scripts.OnMouseWheel(tool.itemArea, -1)
	local moved = tool.itemArea:GetVerticalScroll()
	tool.chosen = "sell:b"
	tool:Draw()
	out.item_scroll_next = ("%s then %s"):format(tostring(moved > 0), tostring(tool.itemArea:GetVerticalScroll()))
	out.panel_layout = #faults == 0 and "held" or table.concat(faults, "; ")
	out.panel_layout_seen = ("%s %s %s"):format(tostring(seen.whole > 0), tostring(seen.scrolled > 0), tostring(seen.none > 0))
	WRAPS = nil
	PLAN, LISTINGS, WC.AuctionVisit = kept.PLAN, kept.LISTINGS, kept.visit
	detail:SetHeight(was)
	tool:Home()
end
return out
"""


# With the keyboard and mouse (WC.Mouse()): a click on a row chooses it and opens the level it names,
# and never spends, posts, cancels or buys; the row under the pointer is what the reason reads; every
# key the legend would say is a button in the window's foot (WindowKeys.lua's, loaded here) clicking
# what its key clicks: the post, the buy, a listing's buy, an errand's own macro (its errand named
# first), a cancel held on its button its time; a value to step is two arrows; a right click is
# triangle (the bus's PAGE_MENU); a row with nothing to do takes no light.
RULE = r"""
-- The one rule ("dim means can't act now", whole-row disabled look, dim rows are not cursor stops,
-- doors/rows that open to read are usable stops): for each press of the tab, each refusing state
-- planted: an action row without `go` is dim, inert, has no press, is skipped by cursor walk (cursor
-- moves off it to the nearest usable row, or nil with `scroll` shown if none), ignores mouse clicks
-- and shows no hover light; unplanted, it is usable again.
do
	local faults = {}
	local function itemBy(key)
		for _, it in ipairs(tool.items) do if it.key == key then return it end end
	end
	local function at(key)
		tool.chosen = key
		tool:Draw()
		return itemBy(key), tool.list:RowOf(key)
	end
	-- walk every usable row top-to-bottom and back bottom-to-top: must never stop on any dim row
	-- and must visit every non-dim row
	local function checkWalk(tag)
		local n = #tool.items
		local want, visited = {}, {}
		for _, it in ipairs(tool.items) do
			if not tool.IsDim(it) then want[#want + 1] = it.key end
		end
		tool:Move(-math.max(1, n))
		local function record()
			if tool.chosen then
				local it = tool:Chosen()
				local row = tool.list:RowOf(tool.chosen)
				if tool.IsDim(it) or (row and row.dim) then
					faults[#faults + 1] = tag .. ": cursor landed on dim row " .. tostring(tool.chosen)
				end
				visited[tool.chosen] = true
			end
		end
		record()
		for _ = 1, n + 2 do pad.move(0, 1) record() end
		for _ = 1, n + 2 do pad.move(0, -1) record() end
		if #want == 0 then
			if tool.chosen ~= nil then faults[#faults + 1] = tag .. ": chose " .. tostring(tool.chosen) .. " with no usable row" end
			if not (pad.first() == tool.page.scroll and tool.page.scroll:IsShown()) then
				faults[#faults + 1] = tag .. ": no valid shown stop for Blizzard cursor"
			end
		else
			for _, k in ipairs(want) do
				if not visited[k] then faults[#faults + 1] = tag .. ": walk missed usable row " .. k end
			end
		end
	end
	local function holds(name, key, plant, word, unplant)
		plant()
		local it, row = at(key)
		if not it then faults[#faults + 1] = name .. ": no row " .. key return unplant() end
		if not (row and row.dim) then faults[#faults + 1] = name .. ": its row is not dim" end
		if tool.PressOf(it) then faults[#faults + 1] = name .. ": its row still has a press" end
		if tool.CantOf(it) ~= word then faults[#faults + 1] = ("%s: cant is %s, wanted %s"):format(name, tostring(tool.CantOf(it)), word) end
		if tool.chosen == key or (row and (row.chosen or row.lamp:IsShown())) then
			faults[#faults + 1] = name .. ": cursor stayed on dim row"
		end
		if row and not row.inert then faults[#faults + 1] = name .. ": dim row not inert" end
		-- with mouse: no hover light, click ignored
		local wasMouse = WC.Mouse
		WC.Mouse = function() return true end
		for _, fn in ipairs(BUS.INPUT_MODE or {}) do fn(true) end
		if row and row.hoverLight and row.hoverLight:IsShown() then faults[#faults + 1] = name .. ": dim row has hover light" end
		local n0, before = #PRESSED, tool.chosen
		if row and row.scripts.OnClick then row.scripts.OnClick(row, "LeftButton") end
		if tool.chosen ~= before or #PRESSED ~= n0 then faults[#faults + 1] = name .. ": mouse click on dim row acted" end
		WC.Mouse = wasMouse
		for _, fn in ipairs(BUS.INPUT_MODE or {}) do fn(false) end
		checkWalk(name)
		unplant()
		it, row = at(key)
		if not (it and tool.PressOf(it)) or (row and row.dim) or tool.chosen ~= key then
			faults[#faults + 1] = name .. ": unplanted, not usable again"
		end
	end
	local function plant(what, word) return function() CANT[what] = word end, word, function() CANT[what] = nil end end
	PLAN = { { key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 32, p = 185, post = true },
		{ key = "2318", id = 2318, link = "L2318", name = "Light Leather", q = 15, p = 110, post = true } }
	MARKS, ASK, UNITS, LASTS, NOLOOKS, FAILED, LOOKING, POSTING, PENDING, THROTTLED = {}, {}, {}, {}, nil, nil, nil, nil, nil, nil
	LISTINGS = { { auction = 7, id = 4234, units = 20, each = 185, total = 3700, status = "active", left = 7000 } }
	OPEN, GOLD = "Horde", 100000
	tool:Home()
	-- the Counter's Scan: away, a scan being read, the server's wait, and any word of Market's
	holds("scan, planted", "scan", plant("scan", "Busy"))
	holds("scan, away", "scan", function() OPEN = nil end, "Not here", function() OPEN = "Horde" end)
	local reading, wait = WC.Market.Reading, WC.Market.ScanWait
	holds("scan, one being read", "scan", function() WC.Market.Reading = function() return 0 end end, "Reading", function() WC.Market.Reading = reading end)
	holds("scan, the server's wait", "scan", function() WC.Market.ScanWait = function() return 125 end end, "Wait 2:05", function() WC.Market.ScanWait = wait end)
	-- Counter front away from every service, and with 0 errands: readable doors stay stops, Scan/Send/Errands skipped
	do
		local wasOpen, wasMail, wasAt = OPEN, MAILOPEN, WC.Errands.AtHouse
		OPEN, MAILOPEN = nil, false
		tool:Draw()
		checkWalk("counter away")
		WC.Errands.AtHouse = function() return {} end
		tool:Draw()
		if not (tool.list:RowOf("errands").dim and tool.chosen ~= "errands") then faults[#faults + 1] = "counter: empty errands not dim" end
		checkWalk("counter away, 0 errands")
		MAILOPEN = true
		tool:Draw()
		if tool.list:RowOf("send").dim then faults[#faults + 1] = "counter: send dim at mailbox" end
		checkWalk("counter at mailbox")
		OPEN, MAILOPEN, WC.Errands.AtHouse = wasOpen, wasMail, wasAt
		tool:Draw()
	end
	-- Sell: busy/planted at house are dim & skipped; away from house TO POST opens Sell page (normal stop),
	-- while Post inside Sell page is dim & skipped
	local function into(key) tool:Home() tool.chosen = key tool:Draw() pad.cross() end
	into("selling")
	holds("sell, planted", "sell:4234", plant("post", "Busy"))
	holds("sell, a purchase out", "sell:4234", function() PENDING = { id = 1, n = 1, state = "sent" } end, "Busy", function() PENDING = nil end)
	holds("sell, another post out", "sell:4234", function() POSTING = { link = "L2318", state = "sent" } end, "Busy", function() POSTING = nil end)
	OPEN = nil
	local awaySell, awaySellRow = at("sell:4234")
	if not (awaySell and awaySell.go and not awaySellRow.dim and not tool.PressOf(awaySell) and tool.chosen == "sell:4234") then
		faults[#faults + 1] = "sell, away: TO POST should open Sell page as a usable stop"
	end
	checkWalk("sell away")
	OPEN = "Horde"
	-- a row that is not the cursor's is dim with it (its question asked as it is drawn)
	CANT.post = "Busy"
	at("sell:4234")
	if not tool.list:RowOf("sell:2318").dim then faults[#faults + 1] = "sell: a row not under the cursor stood lit while it could not post" end
	CANT.post = nil
	at("sell:4234")
	if tool.list:RowOf("sell:2318").dim then faults[#faults + 1] = "sell: a row not under the cursor stayed dim" end
	-- a held-back row acts (Put back): never dim, its word "held"
	MARKS["2318"] = "hold"
	local held, heldRow = at("sell:2318")
	if heldRow.dim or not tool.PressOf(held) or held.right ~= "held" then faults[#faults + 1] = "sell: a held-back row is dim, or has no Put back, or no word" end
	MARKS["2318"] = nil
	tool.chosen = "sell:4234"
	tool:Draw()
	pad.triangle()
	holds("the Sell page's post, planted", "post", plant("post", "Gold"))
	holds("the Sell page's post, away", "post", function() OPEN = nil end, "Not here", function() OPEN = "Horde" end)
	-- Posts: at house Cancel can be dim/skipped; away from house Posts rows are readable stops (no Cancel press)
	into("yours")
	holds("cancel, planted", "auction:7", plant("cancel", "Gold"))
	holds("cancel, a purchase out", "auction:7", function() PENDING = { id = 1, n = 1, state = "sent" } end, "Busy", function() PENDING = nil end)
	OPEN = nil
	local awayPost, awayPostRow = at("auction:7")
	if not (awayPost and not awayPostRow.dim and not tool.PressOf(awayPost) and tool.chosen == "auction:7") then
		faults[#faults + 1] = "posts, away: active row should be a readable stop with no Cancel"
	end
	checkWalk("posts away")
	OPEN = "Horde"
	-- Buy: a commodity's Buy, a listing's, a bid; and non-commodity away (0 usable rows: valid scroll stop)
	LOOK = { id = 4234, commodity = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 } } }
	tool:Home()
	tool:Push(WC.AuctionBuying.BuyPlace(4234))
	holds("buy, planted", "buy", plant("buy", "Busy"))
	holds("buy, away", "buy", function() OPEN = nil end, "Not here", function() OPEN = "Horde" end)
	holds("buy, short of gold", "buy", function() GOLD = 1 end, "Gold", function() GOLD = 100000 end)
	holds("buy, a post out", "buy", function() POSTING = { link = "L2318", state = "sent" } end, "Busy", function() POSTING = nil end)
	holds("buy, none up", "buy", function() LOOK.rows = {} end, "None up", function() LOOK.rows = { { each = 179, units = 12 } } end)
	-- non-commodity away from the house: all rows dim (0 usable rows), cursor nil, scroll shown & held
	LOOK = nil
	OPEN = nil
	tool:Home()
	tool:Push(WC.AuctionBuying.BuyPlace(8888))
	checkWalk("non-commodity buy away (all dim)")
	if not (HELD == tool.page.scroll and tool.page.content.ignored == true) then
		faults[#faults + 1] = "page one-stop: scroll must be held and content ignored"
	end
	OPEN = "Horde"
	LOOK = { id = 9999, commodity = false, rows = { { each = 95, units = 1, auctionID = 501, link = "cinch-monkey", left = 2, minBid = 40 },
		{ each = 120, units = 1, auctionID = 502, link = "cinch-monkey", left = 2 } },
		bids = { { minBid = 50, auctionID = 601, link = "cinch-monkey", left = 2, mine = true },
			{ minBid = 60, auctionID = 602, link = "cinch-monkey", left = 2 } } }
	tool:Home()
	tool:Push(WC.AuctionBuying.BuyPlace(9999))
	if not tool.list:RowOf("bid:601").dim or tool.list:RowOf("bid:602").dim then
		faults[#faults + 1] = "bid-only listing: own must be dim, other usable"
	end
	checkWalk("gear listings with own bid")
	holds("a listing, planted", "listing:501", plant("buy", "Busy"))
	holds("a listing, short of gold", "listing:501", function() GOLD = 1 end, "Gold", function() GOLD = 100000 end)
	-- one listing being bought: every other is dim while it is out, its own row waits (never dim)
	PENDING = { id = 9999, n = 1, state = "sent", auctionID = 501 }
	at("listing:502")
	local other = tool.list:RowOf("listing:502")
	local mine = tool.list:RowOf("listing:501")
	if not other.dim or mine.dim or tool.PressOf(mine.entry) or tool.chosen == "listing:502" then
		faults[#faults + 1] = "a purchase out: the other listing lit or chosen, or its own row dim or pressing"
	end
	PENDING = nil
	at("listing:501")
	pad.triangle()
	holds("a bid, planted", "place", plant("buy", "Busy"))
	holds("a bid, short of gold", "place", function() GOLD = 1 end, "Gold", function() GOLD = 100000 end)
	-- Neither an absent auctioneer nor combat can turn an errand into a shopping shortcut.
	into("errands")
	local wasCount = C_Item.GetItemCount
	C_Item.GetItemCount = function(id) return id == 2318 and 3 or wasCount(id) end
	holds("an errand, away", "errand:4", function() OPEN = nil end, "Not here", function() OPEN = "Horde" end)
	C_Item.GetItemCount = wasCount
	FIGHT = true
	local buyErr = at("errand:2")
	assert(not buyErr.go and not tool.PressOf(buyErr),"fight armed a buy or redirected to the shop")
	checkWalk("errands in fight")
	FIGHT = false
	-- Whole-row disabled look check (Style.List's applyRowDim): every element of a row greyed/desaturated
	-- when dim (never gold/bronze), and cleanly restored when dim is removed
	do
		local parent = CreateFrame("Frame")
		parent:SetSize(400, 300)
		local l = WC.Style.List(parent, function() end, function() end)
		local coins = WC.Style.Money(10203)
		local entries = { { key = "a", name = "Item " .. coins, detail = "Detail " .. coins, right = coins,
			icon = 134400, chevron = true, bar = 0.5, mark = { 1, 0.82, 0 },
			money = { copper = 10203, active = 1 }, number = { text = "5" }, field = "search" } }
		local function fill(row, e)
			row:SetLines(e.name, e.detail)
			row:SetIcon(e.icon)
			row:SetRight(e.right)
			row:SetChevron(true)
			row:SetBar(e.bar)
			row:SetMark(e.mark)
			row:SetMoney(e.money)
			row:SetNumber(e.number)
			row:SetField(e.field)
			row:SetChosen(true)
			row:SetDim(e.dim)
		end
		local function eqRGB(c, r, g, b)
			return c and math.abs(c[1] - r) < 0.01 and math.abs(c[2] - g) < 0.01 and math.abs(c[3] - b) < 0.01
		end
		local gr, gg, gb = GRAY_FONT_COLOR.r, GRAY_FONT_COLOR.g, GRAY_FONT_COLOR.b
		entries[1].dim = true
		l:Lay(entries, 0, 0, 0, false, fill, true)
		l:View(0, 300)
		local r = l.painted[1]
		if not (r.icon.desat and r.icon:GetAlpha() < 0.7) then faults[#faults + 1] = "dim look: icon not desaturated and dimmed" end
		if not eqRGB(r.text.textColor, gr, gg, gb) then faults[#faults + 1] = "dim look: name not GRAY_FONT_COLOR" end
		if not eqRGB(r.detail.textColor, gr, gg, gb) then faults[#faults + 1] = "dim look: detail not GRAY_FONT_COLOR" end
		if not eqRGB(r.right.textColor, gr, gg, gb) then faults[#faults + 1] = "dim look: right not GRAY_FONT_COLOR" end
		if not (r.right.text:find(":128:128:128|t", 1, true) and r.text.text:find(":128:128:128|t", 1, true)) then
			faults[#faults + 1] = "dim look: inline coins not dimmed"
		end
		if not (r.chevron.desat and eqRGB(r.chevron.vertexColor, gr, gg, gb) and (r.chevron.vertexColor[4] or 1) < 0.7) then
			faults[#faults + 1] = "dim look: chevron not greyed and dimmed"
		end
		if r.lamp:IsShown() then faults[#faults + 1] = "dim look: lamp shown on dim row" end
		if not (eqRGB(r.rule.vertexColor, gr, gg, gb) and (r.rule.vertexColor[4] or 1) < 0.14) then
			faults[#faults + 1] = "dim look: hairline not quieter grey"
		end
		if r.band:GetAlpha() >= 1 then faults[#faults + 1] = "dim look: band not quieter" end
		if not (eqRGB(r.bar.vertexColor, gr, gg, gb) and (r.bar.vertexColor[4] or 1) < 0.28) then
			faults[#faults + 1] = "dim look: bar not quieter grey"
		end
		if not (eqRGB(r.mark.vertexColor, gr, gg, gb) and (r.mark.vertexColor[4] or 1) < 1) then
			faults[#faults + 1] = "dim look: mark not quieter grey"
		end
		for i, c in ipairs(r.money.cells) do
			if not (eqRGB(c.n.textColor, gr, gg, gb) and c.icon.desat and eqRGB(c.icon.vertexColor, gr, gg, gb)) then
				faults[#faults + 1] = "dim look: money cell " .. i .. " not greyed"
			end
		end
		if not (eqRGB(r.number.n.textColor, gr, gg, gb) and r.number.back:GetAlpha() < 1) then
			faults[#faults + 1] = "dim look: number cell not greyed"
		end
		if not r.inert then faults[#faults + 1] = "dim look: row not inert" end
		-- remove dim on the exact same pooled row: every element restores cleanly
		entries[1].dim = false
		r:SetDim(false)
		if r.icon.desat or r.icon:GetAlpha() ~= 1 then faults[#faults + 1] = "undim look: icon did not restore" end
		if eqRGB(r.text.textColor, gr, gg, gb) then faults[#faults + 1] = "undim look: name stayed grey" end
		if eqRGB(r.detail.textColor, gr, gg, gb) then faults[#faults + 1] = "undim look: detail stayed grey" end
		if eqRGB(r.right.textColor, gr, gg, gb) then faults[#faults + 1] = "undim look: right stayed grey" end
		if r.right.text ~= coins or r.text.text ~= entries[1].name then faults[#faults + 1] = "undim look: inline coins not restored" end
		if r.chevron.desat or eqRGB(r.chevron.vertexColor, gr, gg, gb) then faults[#faults + 1] = "undim look: chevron stayed grey" end
		if r.band:GetAlpha() ~= 1 then faults[#faults + 1] = "undim look: band did not restore" end
		for i, c in ipairs(r.money.cells) do
			if c.icon.desat or eqRGB(c.icon.vertexColor, gr, gg, gb) then faults[#faults + 1] = "undim look: money coin " .. i .. " stayed grey" end
		end
		if r.inert then faults[#faults + 1] = "undim look: row stayed inert" end
	end
	-- Refresh (square) is gone while a look is out
	LOOK = { id = 3820, commodity = true, rows = { { each = 179, units = 12 } } }
	tool:Home()
	tool:Push(WC.AuctionBuying.BuyPlace(3820))
	tool:Draw()
	assert(pad.squareLabel() == nil, "no duplicate read during entry")
	ANSWER_ITEM(3820)
	tool:Draw()
	local before = pad.squareLabel()
	pad.square()
	tool:Draw()
	if before ~= "Refresh" or pad.squareLabel() ~= nil then faults[#faults + 1] = ("Refresh: %s then %s, wanted Refresh then none"):format(tostring(before), tostring(pad.squareLabel())) end
	ANSWER_ITEM(3820)
	tool:Draw()
	if pad.squareLabel() ~= "Refresh" then faults[#faults + 1] = "Refresh: not back once the look ended" end
	-- a post's hold waits on the house's throttle: held its time it is not yet to be let go, and let
	-- go then it posts nothing; ready, it says Release and posts
	LOOK = nil
	into("selling")
	at("sell:4234")
	local hb = _G.WCToolHoldCounter
	local n = #PRESSED
	THROTTLED = true
	hb.scripts.PreClick(hb, "LeftButton", true)
	BASE = BASE + 1
	local waiting = prompt("PAD1")
	THROTTLED = nil
	local ready = prompt("PAD1")
	THROTTLED = true
	hb.scripts.PreClick(hb, "LeftButton", false)
	WCToolRelease("Counter")
	THROTTLED = nil
	out.throttle_hold = ("%s|%s|%d"):format(tostring(waiting), tostring(ready), #PRESSED - n)
	out.rule_faults = table.concat(faults, "; ")
	tool:Home()
end
"""

MOUSE_WALK = r"""
local tool = WC.AuctionBuying.tool
local pad = PAGE.pad
local out = {}
WC.Mouse = function() return true end
local sent = {}
WC.Send = function(msg, ...)
	sent[#sent + 1] = msg
	for _, fn in ipairs(BUS[msg] or {}) do fn(...) end
end
local realTime = GetTime
CLOCK = 100
GetTime = function() return CLOCK end
OPEN = "Horde"
local function parts() return WC.Window.KeyPrompts(WINDOW) end
local function foot() return WC.Window.FootFor(WINDOW, parts()) end
local function footWords()
	local t = {}
	for _, b in ipairs(foot()) do t[#t + 1] = b:GetText() end
	return table.concat(t, "|")
end
local function crossWords()
	for _, p in ipairs(parts()) do if p[1] == "PAD1" then return p[2] end end
end
local function press(words, seconds)
	for _, b in ipairs(foot()) do if b:GetText() == words and b.template then return MOUSE(b, seconds) end end
	error("no foot press " .. tostring(words) .. " in " .. footWords())
end
local function click(key, button)
	local row = tool.list:RowOf(key)
	assert(row, "no row " .. key .. " painted")
	row.scripts.OnMouseDown(row,button or "LeftButton")
	row.scripts.OnClick(row, button or "LeftButton")
end
-- A hover is visual, including after refresh. It cannot select, navigate, or submit.
local function probe(key, lit)
	local r=assert(tool.list:RowOf(key),key)
	local chosen,place,n=tool.chosen,tool:Top(),#PRESSED
	HOVER=r; r.scripts.OnEnter(r); tool:Draw()
	for _,v in pairs(tool.list.painted) do
		assert(not v.hoverLight and (not not v.chosen)==(v==r and lit), "wrong lamp: "..key)
	end
	HOVER=nil; r.scripts.OnLeave(r)
	assert(not r.chosen and chosen==tool.chosen and place==tool:Top() and n==#PRESSED,key)
end
local function into(key)
	tool.chosen = key
	tool:Draw()
	pad.cross()
end
-- every row of the place clicked: what it pressed (a row opening a place is entered and left again)
local function clickEvery()
	local n0, top = #PRESSED, tool:Top()
	local keys = {}
	for _, it in ipairs(tool.items) do keys[#keys + 1] = it.key end
	for _, key in ipairs(keys) do
		if tool.list:RowOf(key) then click(key) end
		if tool:Top() ~= top then tool:Pop() end
	end
	return #PRESSED - n0
end
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "2318", id = 2318, link = "|Hitem:2318:0|h[Light Leather]|h", name = "Light Leather", q = 10, p = 110, post = true, deposit = 6 },
	{ key = "3820", id = 3820, link = "L3820", name = "Stranglekelp", q = 3, p = 100, post = true, deposit = 2 },
	{ key = "9", id = 9, name = "Old Boots", q = 1, p = 50, post = false, why = "keep: worn" },
}
-- a door clicked is entered
tool:Home()
for _,key in ipairs({"selling","yours","bids","buying","inbox","errands"}) do probe(key,true) end
OPEN_BIDS={{auction=888,id=4234,total=15,at=NOW,house="Horde"}}
click("bids"); probe("bid:888",true); tool:Pop(); OPEN_BIDS=nil
click("selling")
out.door = tool:Top().id
-- Inspecting stock opens its order without submitting. Only the named button commits.
out.sell_clicks = clickEvery()
click("sell:2318")
out.sell_chosen = tool:Top().id
out.sell_foot = footWords()
local function saleButton(key)
	for _, f in ipairs(REGIONS) do
		if f.item and f.item.key == key and f.place == tool:Top() and f:IsShown() then return f end
	end
	error("missing local sale control " .. key)
end
local function submit(b)
	b.scripts.OnMouseDown(b,"LeftButton")
	b.scripts.OnClick(b,"LeftButton")
end
local function cell(key)
	for _,it in ipairs(tool.items) do if it.key == key then return it end end
end
local post=saleButton("post")
-- Only the control acts: resting over its row must not paint a second target.
local terms=tool.list:RowOf("length")
assert(terms and not terms.chosen and not terms.hoverLight,"mouse form inherited the controller cursor")
HOVER=terms; terms.scripts.OnEnter(terms)
assert(not terms.chosen and not terms.hoverLight,"mouse lamp on static form row")
assert(not cell("price").money.active,"mouse coin field retained a controller cursor")
HOVER=nil; terms.scripts.OnLeave(terms)
assert(post.token and not out.sell_foot:find("Post"),"prepared sale needs a local commit, not a footer hold")
local before=#PRESSED
post.scripts.OnMouseDown(post,"LeftButton")
PLAN[2].deposit = 9
post.scripts.OnClick(post,"LeftButton")
assert(#PRESSED==before and cell("state") and cell("state").name, "changed deposit accepted")
post.scripts.OnMouseDown(post,"LeftButton")
for _,hook in ipairs(post.hooks.OnLeave or {}) do hook(post) end
post.scripts.OnClick(post,"LeftButton")
assert(#PRESSED==before,"release outside accepted")
submit(post);out.sell_posted=PRESSED[#PRESSED]
assert(#PRESSED==before+1 and PRESSED_IN[#PRESSED_IN],"one click one gated post")
POSTING={link=PLAN[2].link,state="sent"};tool:Draw()
submit(post);assert(#PRESSED==before+1 and not post.token,"pending sale posted twice")
POSTING={link=PLAN[2].link,state="warned"};tool:Draw()
assert(post:GetText()=="Post anyway" and post.token,"missing separate house warning")
POSTING=nil;tool:Draw()
local was = WC.AuctionAsking("2318")
cell("price").money.onWheel(3,1)
out.price_stepped = WC.AuctionAsking("2318") ~= was
local edit,editOld
local realType=WC.ToolType
WC.ToolType=function(t,key,old,change) edit,editOld=change,old end
cell("units").number.onClick()
for _,bad in ipairs({"", "abc", "1.5", "0", "999"}) do
	edit(bad)
	submit(post)
	assert(#PRESSED==before+1,"invalid edit submitted before redraw: "..bad)
	tool:Draw()
	assert(not post.token and cell("state") and cell("state").name,"invalid quantity enabled post: "..bad)
end
PLAN[2].max=5
edit("8");tool:Draw();assert(not post.token and cell("units").number.text=="8","stale editor accepted 8 of 5")
PLAN[2].max=1;tool:Draw()
assert(cell("units").number and not post.token,"invalid quantity lost its correction path at one")
edit("1");tool:Draw();assert(post.token,"correct single unit didn't enable post")
PLAN[2].max=10
edit("2");tool:Draw();assert(post.token and cell("units").number.text=="2")
cell("price").money.onCell(2);edit("109");tool:Draw()
assert(not post.token and cell("state") and cell("state").name,"invalid silver enabled post")
edit("7");tool:Draw();assert(post.token)
WC.ToolType=realType
-- Real edit box: switching coins moves focus to the clicked coin without a second click.
local price=cell("price")
price.money.onCell(1)
local box=WowCompanionToolBox
assert(box:IsShown(),"gold editor didn't open")
price.money.onCell(3)
assert(box:IsShown() and box.covers == tool.list:RowOf("price").money.cells[3].n,"switching coins closed editor")
box:SetText("x");box.scripts.OnTextChanged(box)
submit(post); assert(#PRESSED==before+1,"visible invalid copper submitted stale terms")
box:SetText("5");box.scripts.OnTextChanged(box);box.scripts.OnEnterPressed(box);tool:Draw()
assert(post.token,"corrected copper didn't restore Post")
for _,w in ipairs({560,740,960}) do
	local issues=FIT(tool,w)
	local top=tool.list.tops
	for i,it in ipairs(tool.items) do
		if it.money then
			assert(it.label and it.name=="" and tool.page.content:GetWidth() >= 216+16 and top[i].h>=26,"coin fields overlap label or clip")
		elseif it.key=="post" then
			assert(top[i].h>=post:GetHeight() and post:GetWidth()+16<=tool.page.content:GetWidth(),"Post doesn't fit")
		end
	end
end
local choices={}
local oldMenu=MenuUtil
MenuUtil={CreateContextMenu=function(owner,make) make(owner,{CreateRadio=function(_,label,isSet,fn) choices[#choices+1]=fn end}) end}
submit(saleButton("length"));assert(#choices==3)
choices[2](); assert(LASTS["2318"]==2)
MenuUtil=oldMenu
tool:Pop()
-- the reason follows the row under the pointer, and the chosen one again as it leaves
local panel = tool:Top().panel
local read
tool:Top().panel = function(t, it) read = it and it.key return panel(t, it) end
local hover = tool.list:RowOf("sell:3820")
HOVER = hover
hover.scripts.OnEnter(hover)
tool:Draw()
local selected = tool.list:RowOf("sell:2318")
assert(hover.chosen and not selected.chosen and not hover.hoverLight,"Sell must light only the pointed door, with its pad art")
WC.Mouse=function() return false end
for _,fn in ipairs(BUS.INPUT_MODE) do fn(false) end
assert(selected.chosen and not hover.chosen,"controller cursor was not restored")
WC.Mouse=function() return true end
for i=#BUS.INPUT_MODE,1,-1 do BUS.INPUT_MODE[i](true) end
assert(not selected.chosen and hover.chosen and not hover.hoverLight,"input switch brought back a second light")
out.hover_panel = read .. " " .. tool.chosen
HOVER = tool.body
hover.scripts.OnLeave(hover)
assert(not hover.chosen and not selected.chosen and tool.chosen == "sell:2318","leaving a Sell row must douse the lamp without moving selection")
HOVER = nil
tool:Draw()
out.left_panel = read
-- rows dealt anew under a still pointer (a scroll) fire no OnEnter: the row now under it is read
HOVER = tool.list:RowOf("sell:3820")
for _, h in ipairs(tool.page.scroll.hooks.OnVerticalScroll or {}) do h(tool.page.scroll, 0) end
local underScroll = tostring(tool.hovered)
HOVER = nil
for _, h in ipairs(tool.page.scroll.hooks.OnVerticalScroll or {}) do h(tool.page.scroll, 0) end
out.rehover = underScroll .. " " .. tostring(tool.hovered)
tool:Top().panel = panel
-- Holding back is an explicit item command on the order.
click("sell:4234")
out.menu_opened=tool:Top().id
submit(saleButton("inclusion"))
out.held_back_up=MARKS["4234"]
submit(saleButton("inclusion")); assert(MARKS["4234"]=="post","Put back didn't restore the order")
MARKS["4234"]=nil
tool:Pop()
-- shift held, a click puts the row's link in the chat box the player has open (Engine's WC.ChatLink,
-- loaded here) and chooses nothing; with no box open, or no shift, nothing goes in
local linkWas = WC.ChatLink
WC.ChatLink = CHATLINK
local box = { focus = true, shown = true, said = {} }
function box:HasFocus() return self.focus end
function box:IsVisible() return self.shown end
function box:Insert(t) self.said[#self.said + 1] = t end
ChatFrameUtil = { GetActiveWindow = function() return box end }
C_Item.GetItemInfo = (function(real) return function(id, ...)
	if type(id) == "number" and id == 2318 then return "Light Leather", "|Hitem:2318|h[Light Leather]|h" end
	if id == "item:2318" then return "Light Leather", "|Hitem:2318|h[Light Leather]|h" end
	if id == "item:9999::::::::::::1:1003" then return "Bandit Cinch", "|Hitem:9999::1003|h[Bandit Cinch]|h" end
	return real(id, ...)
end end)(C_Item.GetItemInfo)
SHIFT = true
IsModifiedClick = function(what) return what == "CHATLINK" and SHIFT end
click("sell:2318")
out.shift_click = (box.said[1] or "nothing") .. " " .. tool.chosen
box.focus = false
click("sell:2318")
out.shift_no_box = #box.said .. " " .. tool:Top().id
box.focus, SHIFT = true, false
out.plain_link = tostring(WC.ChatLink("item:2318")) .. " " .. #box.said
SHIFT = true
WC.ChatLink("item:2318")
out.item_link = tostring(box.said[2])
WC.ChatLink("item:9999::::::::::::1:1003")
out.version_link = tostring(box.said[3])
SHIFT = false
WC.ChatLink = linkWas
-- Copy the chosen version's price while remaining in the same order; no post.
do
    local keep=PLAN
    PLAN={{key="9999:1003", id=9999, link="item:9999::::::::::::1:1003", name="Bandit Cinch", q=1, p=500, post=true, commodity=false, deposit=7}}
    tool:Home(); click("selling"); click("sell:9999:1003")
    assert(not cell("versions") and cell("which") and cell("version:1001") and cell("version:1002"))
    local page=tool:Top()
    local n=#PRESSED
    click("version:1002"); assert(WC.AuctionAsking("9999:1003")==120 and tool:Top()==page and #PRESSED==n)
    tool:Home(); PLAN=keep
end
-- Inspecting, hovering, and a stale fee cannot cancel. One named click cancels only the selected auction.
LISTINGS = { { auction = 7, id = 4234, units = 20, each = 185, deposit=6, status = "active", left = 7000 },
             { auction = 8, id = 4234, units = 20, each = 185, status = "active", left = 7000 } }
tool:Home(); click("yours")
local n0 = #PRESSED
probe("auction:7",true)
out.yours_clicks = clickEvery()
click("auction:7")
do
    local fire=counterMouseEvent
    local b=assert(tool.detailAction)
    assert(b:IsShown() and b:GetText()=="Cancel auction" and not footWords():find("Cancel",1,true))
    local get=C_AuctionHouse.GetCancelCost
    fire(b,"OnMouseDown","LeftButton")
    C_AuctionHouse.GetCancelCost=function() return 21 end
    fire(b,"OnClick","LeftButton")
    assert(#PRESSED==n0,"stale cancellation fee accepted")
    C_AuctionHouse.GetCancelCost=get; tool:Draw()
    fire(b,"OnMouseDown","LeftButton"); fire(b,"OnLeave"); fire(b,"OnClick","LeftButton")
    assert(#PRESSED==n0,"dragging off cancelled a post")
    HOVER=tool.list:RowOf("auction:8")
    HOVER.scripts.OnEnter(HOVER); tool:Draw()
    HOVER=nil
    fire(b,"OnMouseDown","LeftButton"); fire(b,"OnClick","LeftButton")
    assert(#PRESSED==n0+1 and PRESSED[#PRESSED]=="cancel 7" and PRESSED_IN[#PRESSED_IN],"cancel retargeted or not a player press")
    fire(b,"OnMouseDown","LeftButton")
    table.remove(LISTINGS,1)
    fire(b,"OnClick","LeftButton")
    assert(#PRESSED==n0+1,"disappeared auction cancelled")
end
LISTINGS = nil
-- Inspection never buys. Only the button on the selected listing commits,
-- on an ordinary mouse click (and not on a release dragged off the target).
local function clickOrder(b, dragOff)
	assert(b and b.action and not b.action.disabled and b:IsVisible(), "no available order button")
	counterMouseEvent(b,"OnMouseDown")
	if dragOff then counterMouseEvent(b,"OnLeave") end
	counterMouseEvent(b,"OnClick")
end
LOOK = { id = 9999, commodity = false, rows = { { each = 95, units = 3, auctionID = 501, link = "cinch-monkey", left = 2 },
	{ each = 110, units = 1, auctionID = 502, link = "cinch-bear", left = 2 }, { each = 130, units = 1, auctionID = 503, link = "cinch-owl", left = 2, mine = true } } }
tool:Home()
tool:Push(WC.AuctionBuying.BuyPlace(9999))
probe("listing:502",true); probe("listing:503",false)
local beforeGear=#PRESSED
click("listing:501")
click("listing:502")
out.gear_clicks=#PRESSED-beforeGear
n0 = #PRESSED
local named
for _,b in ipairs(REGIONS) do
	if type(b.action)=="table" and b.action.label=="Buy for 110c" and b:IsVisible() then named=b end
end
clickOrder(named,true)
out.gear_dragged = #PRESSED - n0
clickOrder(named)
out.gear_bought = PRESSED[#PRESSED]
local mine = tool.list:RowOf("listing:503")
out.mine_inert = ("%s %s"):format(tostring(mine.inert), tostring(not not mine.hoverLight))
do
	LOOK.rows[1].minBid=42
	click("listing:501")
	local coins
	for _,f in ipairs(REGIONS) do
		if type(f.cells)=="table" and f.cells[1] and type(f.cells[1].edit)=="table" and f:IsVisible() then coins=f.cells end
	end
	assert(coins and coins[3].edit:GetText()=="42","bid not in own gold/silver/copper inputs")
	local function typeCoin(i,text)
		local edit=coins[i].edit
		edit:SetText(text); edit.scripts.OnTextChanged(edit,true); tool:Draw()
		assert(edit:GetText()==text and edit:IsVisible(),"redraw replaced the entered coin value")
	end
	local function action(label)
		for _,b in ipairs(REGIONS) do
			if type(b.action)=="table" and b.action.label==label and b:IsVisible() then return b end
		end
	end
	local before=#PRESSED
	typeCoin(3,"125")
	local bad=assert(action("Bid"),"missing invalid bid")
	assert(bad.action.disabled and not bad.token)
	counterMouseEvent(bad,"OnMouseDown");counterMouseEvent(bad,"OnClick"); assert(#PRESSED==before,"invalid copper spent")
	typeCoin(3,"65"); assert(#PRESSED==before,"editing bid submitted")
	clickOrder(assert(action("Bid 65c")))
	assert(#PRESSED==before+1 and PRESSED[#PRESSED]:find("501") and PRESSED_IN[#PRESSED_IN],"bid not tied to exact auction and gesture")
	typeCoin(2,"1"); assert(action("Buy for 95c") and not action("Bid 165c"),"crossed buyout still called Bid")
end
-- Editing quantity and inspecting the total do not submit a commodity order.
LOOK = { id = 4234, commodity = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 } } }
tool:Home()
tool:Push(WC.AuctionBuying.BuyPlace(4234))
out.buy_clicks = clickEvery()
n0 = #PRESSED
clickOrder(tool.detailAction,true)
out.buy_dragged = #PRESSED - n0
clickOrder(tool.detailAction)
out.buy_bought = PRESSED[#PRESSED]
LOOK = nil
-- Mouse actions are named controls, never cloned pad prompts.
local function down(b) counterMouseEvent(b,"OnMouseDown") end
local function release(b) counterMouseEvent(b,"OnClick") end
tool:Home()
local before=#PRESSED
do
	local r=tool.list:RowOf("selling")
	local was=r.entry
	r.scripts.OnMouseDown(r,"LeftButton")
	r.entry=tool.list:RowOf("scan").entry
	r.scripts.OnClick(r,"LeftButton")
	r.entry=was
	assert(#PRESSED==before,"recycled row scanned on release")
end
click("scan")
assert(#PRESSED==before+1 and PRESSED_IN[#PRESSED_IN] and footWords()=="", "scan needs only a row click")
click("errands")
probe("errand:2",true)
PRESSING=nil
before=#PRESSED
click("errand:2")
out.errand_review=tool:Top().id
assert(#PRESSED==before and tool:Top().id=="errands","selecting an errand navigated or spent")
LOOK={id=4234,commodity=true,rows={{each=179,units=12}}}
tool:Draw()
local function errandButton(label)
	for _,r in ipairs(REGIONS) do if type(r.action)=="table" and r.action.label==label and r:IsVisible() then return r end end
	error("no errand action "..label)
end
local buyErr=errandButton("Buy")
down(buyErr);release(buyErr)
out.errand_by=PRESSING
assert(#PRESSED==before+1 and PRESSING==2,"buy once with the intended errand")
tool:Home()
click("errands")
LOOK, NOLOOKS, LOOKING=nil,true,nil
before=#PRESSED
local savedCount = C_Item.GetItemCount
C_Item.GetItemCount = function(id) return id == 2318 and 3 or savedCount(id) end
click("errand:4")
assert(LOOKING and #PRESSED==before, "cold post must read, not post")
NOLOOKS=nil
LOOK_ANSWER()
tool:Draw()
local post=errandButton("Post")
down(post);POST_FEE=24;release(post)
assert(#PRESSED==before,"changed deposit submitted")
tool:Draw();post=errandButton("Post")
down(post);release(post)
assert(#PRESSED==before+1 and PRESSED[#PRESSED]=="L2318:3:100:2" and PRESSING==4,"one click on the repriced post")
C_Item.GetItemCount = savedCount
-- A custom errand has no unrestricted item order. Its existing macro is armed
-- only on the matching physical release, never when the row or button appears.
do
	local e=WC.Errands.Get(2)
	local saved=e.press
	e.press={label="Fixture errand",macro="/run fixture_only()"}
	tool:Draw()
	click("errand:2")
	local surface
	for _,r in ipairs(REGIONS) do if r:IsVisible() and type(r.action)=="table" and r.action.errandMacro then surface=r.surface end end
	assert(surface and not surface:GetAttribute("macrotext1") and tool:Top().id=="errands")
	-- Mock frames do not resolve anchors: supply the two visible rectangles.
	surface.scroll.GetRect=function() return 10,20,180,150 end
	surface.marker.GetRect=function() return 18,50,145,28 end
	surface:Position()
	local pre,post=surface.scripts.PreClick,surface.scripts.PostClick
	down(surface.marker)
	e.press.macro="/run changed_fixture_only()"
	pre(surface,"LeftButton")
	assert(not surface:GetAttribute("macrotext1"),"a different errand instruction was armed")
	tool:Draw()
	down(surface.marker); pre(surface,"LeftButton")
	assert(surface:GetAttribute("macrotext1")==e.press.macro and PRESSING==2)
	post(surface)
	assert(not surface:GetAttribute("macrotext1"))
	e.press=saved
end
GetTime = realTime
WC.Mouse = function() return false end
tool:Home()
return out
"""


def page_widths():
    """The tab page's width at each of the window's sizes (Window.lua's SIZES): the window less its rim
    and gap each side, less the page's own inset (Style.PAGE_X)."""
    window = open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "Window.lua"), encoding="utf-8").read()
    style = open(os.path.join(CORE, "Style.lua"), encoding="utf-8").read()
    sizes = [int(w) for w, _ in re.findall(r"\{ (\d+), (\d+) \}", re.search(r"local SIZES = \{(.*?)\n", window).group(1))]
    rim = int(re.search(r"local RIM, TOP = (\d+)", window).group(1))
    gap = int(re.search(r"local GAP = (\d+)", window).group(1))
    page_x = int(re.search(r"Style\.PAGE_X, Style\.PAGE_Y = (\d+)", style).group(1))
    return [w - 2 * (rim + gap) - 2 * page_x for w in sizes]


def main():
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
    # the errands Buy reads: a bought errand of each shape, a list of items and one item with a
    # count, read by Errands' own functions (a list-only reader threw on the one-item one, 2026-12-05)
    errands = open(os.path.join(ROOT, "addon", "WowCompanion_Errands", "Errands.lua"), encoding="utf-8").read()
    lua.execute("local E = {} WC.Errands = E "
                "local fixtures = { { id = 1, text = 'a list', done = { bought = { items = { 2318, 2319 }, got = { [2318] = true } } } }, "
                "{ id = 2, text = 'one item', done = { bought = { item = 4234, count = 5, got = 2 } }, press = { label = 'Buy', macro = '/run WCAHBuy(4234, 3)' } }, "
                "{ id = 4, text = 'post the leather', done = { posted = { item = 2318, count = 4, got = 1 } }, failed = { why = 'house busy', at = 0 }, "
                "press = { label = 'Post', macro = '/run WCAHPost(2318,3,100,2)' } }, "
                "{ id = 3, text = 'no purchase', done = { visit = { npc = 5 } } } } function E.List() return fixtures end "
                "function E.Get(id) for _,e in ipairs(E.List()) do if e.id == id then return e end end end function E.Pressing(e) PRESSING = e.id end")
    for name in ("BuyOffer", "PostOffer", "BuyOptions", "Wanted", "BoughtOf", "FailedWhy", "FailedWords", "PressOf", "CanPress", "AtHouse", "Progress"):
        fn = re.search(r"(?ms)^function E\.%s\(.*?^end$" % name, errands)
        if not fn:
            sys.exit("E.%s not found in Errands.lua" % name)
        lua.execute("local E, reading = WC.Errands, {} " + fn.group(0))
    trade = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "Trade.lua"), encoding="utf-8").read()
    quote = re.search(r"(?ms)^function T\.PostQuote\(.*?^end$", trade).group(0)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", "PostModel.lua"), encoding="utf-8").read())
    lua.execute("""local T = WC.Trade
        local loc = ItemLocation:CreateFromBagAndSlot(0,1)
        local posting = WC.PostModel.New({
            ah = {IsSellItemValid=function() return true end, GetItemCommodityStatus=function() return 2 end,
                GetAvailablePostCount=function() return 100 end, SupportsCopperValues=function() return true end,
                CalculateCommodityDeposit=function() return POST_FEE or 23 end, IsThrottledMessageSystemReady=T.Ready,
                PostCommodity=function(where,len,n,each)
                    assert(where==loc); PRESSED[#PRESSED+1]="L2318:"..n..":"..each..":"..len
                end},
            status={Commodity=2,Item=1}, find=function(item)
                if item==2318 or item=="L2318" then return loc,{itemID=2318,hyperlink="L2318"} end end,
            open=function() return OPEN end, gold=GetMoney, coins=tostring, lengths=T.Lengths,
            fresh=function(id) return T.Fresh(id) end, now=GetTime, serial=function() return 1 end,
            say=function() end, send=function() end, note=function() end, by=function() return PRESSING end,
            look=function() error("the commit gesture tried to read") end
        })
        T.Post=posting.Press
    """ + quote)
    # Market's own reader of a link's version (its bonus IDs), as the game's links are read
    market = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "Market.lua"), encoding="utf-8").read()
    bonuses = re.search(r"(?ms)^local function bonusesOf\(link\).*?^end$", market)
    if not bonuses:
        sys.exit("bonusesOf not found in Market.lua")
    lua.execute(bonuses.group(0) + " WC.Market.Bonuses = bonusesOf")
    lua.execute("WC.Market.Version = function(link) return WC.Market.Bonuses(link) or '' end")
    for path in (os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"), os.path.join(CORE, "Chart.lua"),
                 os.path.join(CORE, "Nav.lua"), os.path.join(CORE, "ToolPage.lua"), os.path.join(CORE, "Typing.lua"),
                 os.path.join(BAGS, "AuctionBuy.lua"), os.path.join(BAGS, "AuctionBuying.lua"),
                 os.path.join(BAGS, "CounterMouse.lua"), os.path.join(BAGS, "AuctionCounter.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    # Register the two service indicators (as Market.lua and Mail.lua do in game) so every FIT check
    # and band check exercises Counter's header with both indicators present
    lua.execute(r"""
        WC.Style.HeadIndicator({ key = "house", order = 1, icon = [[Interface\Icons\INV_Hammer_15]],
            state = function() return WC.Market.Open() ~= nil end })
        WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]],
            state = function() return WC.Mail.Open(), (HasNewMail and HasNewMail()) and true or false end })
    """)
    lua.execute("PAGE = CreateFrame('Frame') PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in page_widths()))
    o = lua.execute(WALK.replace("\nreturn out", RULE + "\nreturn out"))
    # the window's keys and foot (WindowKeys.lua), the page the window shows
    lua.execute("WC.Window = {} "
                "WINDOW = { currentTab = 2, pages = { [2] = PAGE } } "
                "WC.Companion.window = function() return WINDOW end "
                "WC.Perf = { Wrap = function(_, fn) return fn end } "
                "function WCAHBuy(id, n) PRESSED[#PRESSED + 1] = ('errand buy %d %d'):format(id, n) end")
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "WindowKeys.lua"), encoding="utf-8").read())
    link = re.search(r"(?ms)^(\s*)function WC\.ChatLink\(.*?^\1end$", open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read())
    if not link:
        sys.exit("WC.ChatLink not found in Engine.lua")
    lua.execute("local WC = { } " + link.group(0) + " CHATLINK = WC.ChatLink")
    mo = lua.execute(MOUSE_WALK)
    # every act a page made in both walks (a post, a buy, a listing's buy, a bid, a cancel, a scan) stood
    # inside a press of the player's (Core's gate, the real one, opened by the tool page's own entries)
    acted = list(lua.eval("PRESSED_IN").values())
    if len(acted) < 10 or not all(acted):
        print("FAIL the pages' acts inside a press of the player's: %d acts, %d outside one" % (len(acted), acted.count(False)))
        return 1
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s: %r, wanted %r" % (name, got, expect))

    for m in str(o["misfits"] or "").splitlines():
        problems.append("fit: " + m)
    want("the Counter's doors, in a visit's order, Errands last", o["counter"], "scan,selling,yours,bids,buying,inbox,send,errands")
    want("the Bids door with no list read: none", o["bids_none"], "none|nil")
    want("the Bids door: how many lead, how many are outbid, the gold on those that lead", o["bids_door"], "2 leading, 1 outbid, 1 not seen|420c")
    want("a bid of the record the house's list does not name: its sum, its age, its outcome not seen (never guessed ended)",
         o["bids_panel_unseen"], "Your bid=70c|Made=60 min ago|Outcome=not seen")
    want("square asks the house for its list again", o["bids_refresh"], "Refresh 1")
    want("behind it: each run, the leading's total", o["bids_behind"],
         "striped bid|LEADING|@cinch-owl[120c nil]|@Heavy Leather[300c nil]|Total=420c|OUTBID|@Light Leather[90c nil]|NOT SEEN|@Light Leather[70c nil]")
    want("its page: the leading, then the outbid, each its item and high bid, its age in the band", o["bids_rows"],
         "bid:501[LEADING] cinch-owl 120c,bid:502 Heavy Leather 300c,bid:503[OUTBID] Light Leather 90c,bid:600[NOT SEEN] Light Leather 70c|2 min ago")
    want("beside a bid: whose it is, the least next, the buyout, the time left; its item in the block", o["bids_panel"],
         "High bid=120c|Yours|Least bid=125c|Buyout=900c|Left=Long|cinch-owl")
    want("beside one outbid: another's", o["bids_panel_outbid"], "High bid=90c|Another's|Least bid=95c")
    want("cross on a bid is its item's Buy page", o["bids_go"], "buy:9999")
    want("the Counter's labels", o["labels"], "AT THE HOUSE,AT THE MAILBOX,ERRANDS")
    want("Errands: the house's errands, each its state or why it failed, its own press", o["errands"],
         "errand:1[1 of 2 bought~nil~false],errand:2[2 of 5 bought~nil~false],"
         "errand:4[|cffff806bFailed: house busy|r~nil~false]")
    want("Errands' rows have their panel beside them", o["errands_layout"], "split")
    want("the Errands door counts the open and the failed apart", o["errands_door"], "2 open, 1 failed")
    want("behind the Errands door, each with its state or why it failed", o["errands_behind"],
         "OPEN|a list=1 of 2 bought|one item=2 of 5 bought|post the leather=house busy")
    want("Errands away from the house: no press", o["errands_away"], 0)
    want("tap stays on the errand without spending", (o["errand_review"], o["errand_review_spent"]), ("errands", 0))
    want("the tap press refuses a held row", o["price_tap_press"], 0)
    want("circle at the Counter closes the window", o["counter_back"], "Close")
    want("each run's container whole", o["containers"], "")
    # the stand-in's letters are 6 wide: "13,170g" is 42, plus its clearances 12; "1s" fits the least room
    if not (o["gutter_wide"] and o["gutter_wide"] >= 54 and o["gutter_narrow"] == 44):
        problems.append("the chart's gutter is %r for prices in the thousands of gold and %r for silver" % (o["gutter_wide"], o["gutter_narrow"]))
    want("what errands still want, a list's and one item's", o["wanted"], "2319x1,4234x3")
    want("the Buy door's count", o["buying_door"], "2 wanted")
    # the picked table: units at the left and money at the right; an item a header (its sum only when
    # it is up at several prices, a rule over every header but the first), each price a full row,
    # banded afresh under each header (#), "first" marked (*); SOLD apart
    want("beside Posts, too short for every item: what is left out is counted, and still in the total", o["up_cut"], "1 more|Total=2760c")
    want("beside Posts: the table's columns, units left, money right", o["up_cols"], "up< ahead< each> asking>")
    want("beside Posts: an item a header, each price a banded row under it, the totals apart", o["up_table"],
         "UP|Heavy Leather=2560c|#[10 12 180c 1800c]|[4 72 190c 760c]|_Stranglekelp|#[5 first* 40c 200c]|Total=2760c|SOLD=pays|Heavy Leather|#[2 nil nil 950c]")
    want("the Posts door counts what sold", o["yours_door"], "3 up, 1 sold")
    want("Send's door says its draft: none", o["send_door"], "none")
    want("and who it is to and what it carries", o["send_draft"], "Ana   2 attached")
    want("after our own Send succeeds the Send door reads none though recipient is kept", o["send_after_sent"], "none|Ana")
    want("attaching an item to the next mail shows the remembered recipient again", o["send_after_attach"], "Ana   1 attached")
    want("no door without its line of state", o["doors_bare"], "")
    want("every row's divider is an unsnapped one-pixel hairline", o["rules_snapped"], 0)
    want("the lit row's light: our art in three bands, its lines' bands a pixel a pixel", o["lamp_faults"], "")
    stretched = [os.path.relpath(os.path.join(d, f), ROOT) for d, _, fs in os.walk(os.path.join(ROOT, "addon")) for f in fs
                 if f.endswith(".lua") and '"Options_List_Active"' in open(os.path.join(d, f), encoding="utf-8", errors="replace").read()]
    want("no row of ours is lit by the game's stretched Options_List_Active", stretched, [])
    want("a panel's label over nothing", o["up_empty"], "UP|none")
    want("nothing to post: the Sell door says what it holds", o["sell_door_held"], "1 no price, 1 held back")
    want("and its panel each with why", o["sell_table_held"],
         "striped units,asking|TO POST|none|NOT TO POST|@Heavy Leather=under +25%|@Odd Trinket=no price")
    want("the front builds the auction plan once a draw (the door and the panel's runs share it)", o["front_plans"], 1)
    want("a blocked kind with no price is under HELD BACK, never among the unpriced", o["sell_grouped"],
         "sell:a[NO PRICE],sell:c,sell:b[HELD BACK] no deposit named")
    want("beside Sell, in a panel of any height: both runs in sight, nothing under its foot, a run cut says how many more",
         o["sell_panel_seen"], "held")
    want("the same behind Buy, the Inbox and Errands (the one part)", o["door_panels_seen"], "held")
    want("on Sell each is a row under its heading with its reason", o["sell_rows_held"],
         "sell:78[NO PRICE],sell:4234[HELD BACK] under +25%")
    want("beside Sell: the one table part (columns, pictures, cells, bands), the total on its rule", o["sell_table"],
         "striped units,asking|TO POST|@Heavy Leather[18 217602c]|@Light Leather[10 1100c]|@Odd Trinket[1 85c]|Total=218787c")
    want("beside Buy: the same part for what another addon offers and what errands want", o["buy_table"],
         "striped units,limit|ON OFFER|@Light Leather[4 150c]|WANTED|@...[1 nil]|@Heavy Leather[3 nil]")
    want("the Buy door counts what is offered", o["buying_door_offered"], "1 offered, 2 wanted")
    want("beside the Inbox: the same part for what waits in the mail", o["collect_table"],
         "striped from|INBOX|Supplies[Bank Alt nil]|Auction sold[Auction House nil]")
    # Scan's panel: today's reads each on a line (when, whose, how many items), the earlier ones by
    # their calendar day with how many reads of each kind, never by an age's words (two reads 25 hours old and one
    # three days old: whichever local days those are here)
    import time as clock
    now = 1800000000
    made = [(now - 3600, True, "7,000"), (now - 7200, False, "6,900"), (now - 90000, False, None), (now - 91000, True, None),
            (now - 3 * 86400 - 100, False, None), (now - 5 * 86400 - 100, True, None)]

    def day(t):
        return (t + clock.localtime(t).tm_gmtoff) // 86400
    today, lines, groups = day(now), ["TODAY{-,-,-,items}"], []
    for t, hourly, items in made:
        if day(t) == today:
            words = clock.strftime("%H:%M", clock.localtime(t))
            lines.append("[%s,%s,-,%s]" % (words, "hourly" if hourly else "scan", items or "-"))
        else:
            if not (groups and groups[-1][0] == day(t)):
                groups.append([day(t), t, 0, 0])
            groups[-1][2 if hourly else 3] += 1
    if len(lines) == 1:
        lines.append("none")
    today_lines = list(lines)
    if groups:
        lines.append("EARLIER{-,-,hourly,scans}")

    def label(d, t):
        back = today - d
        return "Yesterday" if back == 1 else clock.strftime("%A" if back < 7 else "%b %d", clock.localtime(t))
    for d, t, hourly, scans in groups:
        lines.append("[%s,-,%s,%s]" % (label(d, t), hourly or "-", scans or "-"))

    def cut(fits):
        """The panel with room for `fits` table rows: the earlier days it has lines for, the rest one line."""
        out, room = list(today_lines), fits - (len(today_lines) + 1) - 3
        if not groups or room < 1:
            return out
        out.append("EARLIER{-,-,hourly,scans}")
        for i, (d, t, hourly, scans) in enumerate(groups, 1):
            if i >= room and i < len(groups):
                rest = groups[i - 1:]
                out.append("[%s to %s,-,%s,%s]" % (clock.strftime("%b %d", clock.localtime(rest[-1][1])), clock.strftime("%b %d", clock.localtime(t)),
                                                    sum(g[2] for g in rest) or "-", sum(g[3] for g in rest) or "-"))
                break
            out.append("[%s,-,%s,%s]" % (label(d, t), hourly or "-", scans or "-"))
        return out
    want("Scan's panel: today's reads, then the earlier ones by calendar day, each fact in its column", o["scan_panel"], "|".join(lines))
    want("an age is said to the nearest minute, hour, day", o["ages"], "just now|90 min ago|8 h ago|8 h ago|10 h ago|3 d ago")
    want("a time of day by the 12-hour clock when the game's is", o["clock12"],
         clock.strftime("%I:%M %p", clock.localtime(now - 7200)).lstrip("0"))
    want("the reads' figures leave with their panel", o["scan_gone"], "true false")
    want("its columns: when and whose as words from the left, the counts as figures from the right", o["scan_cols"],
         "<words <words >figures >figures")
    want("too short for every day: the rest one line, their reads summed, none left out", o["scan_short"], "|".join(cut(9)))
    want("today's reads filling the panel: no EARLIER begun under them", o["scan_full"], "|".join(cut(5)))
    want("the band at the house: its banner, the house's light on", o["band_house"], "nil Interface\\Icons\\INV_BannerPVP_01 true false")
    want("the band at the mailbox: the read's age and the banner, the mailbox's light on", o["band_mail"], "10 min ago Interface\\Icons\\INV_BannerPVP_01 false true")
    want("the band at neither: both lights off", o["band_neither"], "10 min ago Interface\\Icons\\INV_BannerPVP_01 false false")
    want("Posts: the sold under their own label, what each pays, no cancel", o["yours_rows"],
         "BEATEN:Heavy Leather x10:180c:Cancel|:Heavy Leather x4:190c:Cancel|FIRST IN LINE:Stranglekelp x5:40c:Cancel|SOLD:Heavy Leather x2:950c:nil")
    want("Sell's headings on screen", o["sell_labels_shown"], "TO POST,HELD BACK")
    want("no run of rows mixes pictures and glyphs", o["mixed"], "")
    want("Buy's headings on screen", o["front_labels_shown"], "THE HOUSE")
    want("the cursor held on the page's one stop", o["held"], True)
    want("cross on Sell names it", o["selling_prompt"], "Sell")
    want("the trail in Sell", o["trail"], "Counter  >  Sell")
    want("circle in Sell names the Counter", o["back"], "Counter")
    want("Sell's rows", o["sell_rows"], "sell:4234,sell:2318,sell:3820,sell:9")
    want("a row to post: cross is the secure button", o["sell_button"], "WCToolHoldCounter")
    want("a tap posts nothing: a post is held", o["post_tapped"], 0)
    if not str(o["sell_words"]).startswith("Post for "):
        problems.append("a row to post: cross says %r, wanted 'Post for <sum>'" % o["sell_words"])
    want("the post press posts the row lit", o["pressed1"], "post 4234")
    want("right: the next place up the ladder (the usual band's top)", o["up"], 190)
    want("left twice: a copper under the next seller down", o["down"], 184)
    want("one cursor: the chosen row before it leaves", o["chosen_before"], "sell:2318")
    want("one cursor: the row now at its place, never the first", o["chosen_after"], "sell:3820")
    want("one cursor: the row lit is that row alone", o["lit_after"], "sell:3820")
    want("square holds the row back", o["held_key"], "hold")
    want("a held row's cross is no secure press", o["held_button"], None)
    want("a held row's cross never posts", o["held_posted"], False)
    want("a held row's cross puts it back", o["put_back"], "post")
    want("the row under the cursor with no look: reading, no press", (o["reading_right"], o["reading_button"]), ("Reading", None))
    want("another row says its price meanwhile", o["reading_other"], "110c")
    want("one look asked, the cursor's row's, its bag item's exact key", o["reading_asked"], "4234:0:7")
    if not str(o["ready_words"]).startswith("Post for "):
        problems.append("the look in: cross says %r, wanted 'Post for <sum>'" % o["ready_words"])
    want("a post outstanding: its row says so, no press", (o["posting_right"], o["posting_button"]), ("Posting", None))
    want("another row meanwhile cannot post: its price kept, no press, dim & skipped",
         (o["waiting_right"], o["waiting_button"], o["waiting_says"], o["waiting_skipped"]), ("110c", None, "Busy", True))
    want("the house's warning: the row says so", o["warned_right"], "House warns")
    want("the house's warning: cross is the secure press again", o["warned_button"], "WCToolHoldCounter")
    if not str(o["warned_words"]).startswith("Post anyway for "):
        problems.append("the house's warning: cross says %r, wanted 'Post anyway for <sum>'" % o["warned_words"])
    want("the house throttled: no row follows it (it is not ready under a second after every message)",
         (o["busy_right"], o["busy_button"]), ("185c", "WCToolHoldCounter"))
    want("a post's hold waits on the throttle: held its time not yet Release, let go then nothing posted",
         o["throttle_hold"], "Post for 5920c|Release|0")
    want("the one rule at every draw of the walk: no dim row presses, no row that cannot act is lit", o["rule"], "")
    want("each press of the tab, each refusing state planted: dim, no press, why where cross is said", o["rule_faults"], "")
    want("a press that sent nothing: why, on the panel", o["refusal_shown"], True)
    want("triangle on a row names its Sell page", o["more_words"], "Set up")
    want("the trail in a Sell page", o["sell_trail"], "Counter  >  Sell  >  Heavy Leather")
    want("a Sell page's rows", o["sell_page"], "price,units,length,post")
    want("an item's Sell page: a Starting bid, none (right sets none); set by coin, always under the buyout; left none again", o["sell_bid"],
         "price,bid,length,post|none|nil=none|400>499|nil=none")
    want("a page of one item names its own for the panel: a kind's Sell page its bag item's link", o["sell_page_item"], "L4234")
    want("a commodity's Buy page its item", o["buy_page_item"], "item:4234")
    want("its ladder in a low panel: the far rungs one counted line", o["buy_ladder_low"], "true of 2: 2 more prices")
    want("a Bid page its auction's own link", o["bid_page_item"], "cinch-owl")
    want("a Bid page names its item once, in the block", o["bid_named"], "named no")
    want("a listing's panel names its item once", o["listing_named"], "named no")
    want("a shelf's row's panel names its item once", o["shelf_named"], "named no")
    want("cross on Price sets it", o["set_words"], "Set")
    want("the money field's keys", o["edit_keys"], "Done|Coin|Fewer / more")
    want("the money field: the price, its largest coin chosen", o["edit_field"], "190,2")
    want("up a silver more, right, down a copper fewer", o["coin_steps"], 289)
    want("the d-pad stays the row's own", o["edit_stays"], "price")
    want("circle is done with the field, never out of the page", o["edit_done"], True)
    want("then circle names the place behind again", o["edit_back"], "Sell")
    want("a Sell page opens on its price", o["sell_first"], "price")
    want("right on Price: the next place up the ladder", o["page_up"], 190)
    want("left twice on Quantity", (o["page_units"], o["page_units_right"]), (18, "18 of 20"))
    want("right on Length", (o["page_length"], o["page_length_right"]), (2, "24 hours"))
    want("the Post row's cross is the secure press", o["page_post_button"], "WCToolHoldCounter")
    if not str(o["page_post_words"]).startswith("Post for "):
        problems.append("the Post row: cross says %r, wanted 'Post for <sum>'" % o["page_post_words"])
    want("the Post row posts its kind", o["page_pressed"], "post 4234")
    want("cross in the money field types the coin", (o["type_words"], o["type_shown"]), ("Type", True))
    want("typed coins are the asking price", o["typed"], 12089)
    want("words that are no number change nothing", o["typed_bad"], 12089)
    want("an unpriced kind's run", o["unpriced_label"], "NO PRICE")
    want("an unpriced plain item says nothing of versions", o["unpriced_plain"], "nil")
    want("an unpriced gear version says none of it is up", o["version_row"], "none up")
    want("its Sell page's Other versions: every other version, each its cheapest", o["version_panel"], "V1001=95c|V1002=120c")
    want("cross on a version prices this one at its cheapest", o["version_priced"], 120)
    want("and goes back to the Sell page", o["version_back"], "sell:9999:1003")
    want("a gear version's ladder: that version's rungs alone", o["version_ladder"], "95cx1,110cx1")
    want("an unpriced row's cross is no secure press", o["unpriced_button"], None)
    want("an unpriced row's cross opens its Sell page", o["unpriced_trail"], "Counter  >  Sell  >  Odd Trinket")
    want("no post with no price", o["unpriced_post"], None)
    want("a price typed: the post is pressable", o["priced_post"], "WCToolHoldCounter")
    want("a coin typed on an unpriced kind is its price", o["unpriced_typed"], 85)
    want("a cancel's cross is the hold button", o["cancel_button"], "WCToolHoldCounter")
    want("the legend says the cancel is held", o["cancel_prompt"], "Cancel held")
    want("a tap cancels nothing", o["cancel_tapped"], 0)
    want("held its time, the release cancels", o["cancel_held"], "cancel 7")
    want("one cancel a hold", o["cancel_once"], 1)
    want("Posts: the page opens with its first row's item asked", bool(o["posts_entered"]), True)
    want("Posts at the house: the lit listing's exact version asked; the last read with its age, the band reading",
         o["posts_lit"], "4234:0:7|aged reading")
    want("Posts: no second look while one is out", o["posts_one_out"], "4234:0:7")
    want("Posts: the answer replaces the read, nothing asked again", o["posts_answered"], "live live|1")
    want("Posts: a look that read nothing said, not asked again by a draw; square asks", o["posts_failed"], "aged no answer|0|Refresh")
    want("Posts: square asks the failed look again", o["posts_refresh"], "4234:0:7,2318,2318")
    want("Posts with the mouse: hover alone does not change which listing is inspected", o["posts_hover"], 0)
    want("Posts away: nothing asked", o["posts_away"], 0)
    want("the hold shows on its row: holding, unwinding, rest; full, spent, rest", o["hold_seen"],
         "holding, unwind, nil, full, spent dark, nil lit")
    want("a hold that cannot be finished is let go: a fight, the page hidden, the place left; none cancels", o["hold_lost"],
         "full, unwind, nil, full, unwind nil, full, true, 0")
    want("held its time, the key's prompt says Release and the row keeps its value, no word on it; let go, the key's word is back", o["hold_cue"],
         "Release lit held, true, 1, Cancel held")
    want("at full the tone covers the whole row, top to foot", o["hold_solid"], "whole")
    want("at full the lamp is its two lines alone", o["hold_lamp"], "false 4 4")
    want("full swells: from the steady tone to a third over it and back", o["hold_swell"], "1.00 1.30 1.15 1.00")
    want("a buy sent: its key's word stays, dim, a prompt and no button", o["sent_prompt"], "Buy dim shown")
    want("a buy sent: its row waits", o["sent_light"], "waiting")
    want("a buy answered: its row lands, one flash", o["bought_light"], "landed moving still")

    want("the shelves: the classes, Blizzard's order", o["shelf_classes"], "shelves:4,shelves:7")
    want("a class's kinds", o["shelf_kinds"], "shelves:7:6,shelves:7:0")
    want("the trail in a class", o["shelf_trail"], "Counter  >  Buy  >  Shelves  >  Trade Goods")
    want("a kind's items, by name", o["shelf_items"], "item:4234,item:2318")
    want("the lit search row's item is in the panel", o["shelf_tip"], "item:4234")
    want("a place with a panel floats no tooltip", o["shelf_floats"], "hidden")
    want("with the mouse, the hovered row's item is in the panel", o["hover_tip"], "item:2318")
    want("with the mouse, the pointer gone: the lit row's item again", o["left_tip"], "item:4234")
    want("a class of one kind opens as its items, gear on what this character can use", o["shelf_one"], "item:9999")
    want("with the mouse, a door clicked is entered", mo["door"], "selling")
    want("with the mouse, no click on a Sell row posts", mo["sell_clicks"], 0)
    want("with the mouse, a click opens the exact item order", mo["sell_chosen"], "sell:2318")
    want("the local Post button submits the prepared item", mo["sell_posted"], "post 2318")
    want("with the mouse, the coin cell wheel changes its own value", mo["price_stepped"], True)
    want("with the mouse, the reason reads the row under the pointer", mo["hover_panel"], "sell:3820 sell:2318")
    want("with the mouse, the reason reads the chosen row as the pointer leaves", mo["left_panel"], "sell:2318")
    want("the stock row opens its own form", mo["menu_opened"], "sell:4234")
    want("the item form can hold its stock back", mo["held_back_up"], "hold")
    want("a shift-click puts the row's link in the open chat box, choosing nothing", mo["shift_click"], "|Hitem:2318:0|h[Light Leather]|h sell:4234")
    want("a shift-click with no chat box open puts nothing in and chooses the row", mo["shift_no_box"], "1 sell:2318")
    want("with no shift a link goes nowhere", mo["plain_link"], "false 1")
    want("an item's ID shift-clicked goes in as the game's link for it", mo["item_link"], "|Hitem:2318|h[Light Leather]|h")
    want("a version's item string shift-clicked goes in as its link", mo["version_link"], "|Hitem:9999::1003|h[Bandit Cinch]|h")
    want("the reason reads the row a scroll dealt under a still pointer, none once it is off", mo["rehover"], "sell:3820 nil")
    want("with the mouse, no click on a listing of yours cancels", mo["yours_clicks"], 0)
    want("with the mouse, no click on a listing buys", mo["gear_clicks"], 0)
    want("drag-off a listing's Buy spends nothing", mo["gear_dragged"], 0)
    want("clicking the selected listing's Buy buys that auction", mo["gear_bought"], "listing 502 110")
    want("with the mouse, a listing of yours does nothing and takes no light", mo["mine_inert"], "true false")
    want("with the mouse, no click on a Buy page buys", mo["buy_clicks"], 0)
    want("drag-off the commodity Buy spends nothing", mo["buy_dragged"], 0)
    want("clicking the named commodity Buy asks the house", (mo["buy_bought"] or "")[:9], "price 423")
    want("mouse stays in the errand queue", mo["errand_review"], "errands")
    want("the named Buy click retains its errand", mo["errand_by"], 2)
    want("at the house: Blizzard's classes in its order", o["house_classes"], "shelves:2,shelves:4,shelves:1,shelves:0,shelves:7,shelves:6,shelves:9,shelves:12,shelves:15")
    want("at the house: a class's kinds, Blizzard's", o["house_kinds"], "shelves:7:6,shelves:7:0,shelves:7:5")
    want("a class entered at the house asks the house for it", o["house_class_asked"], "7/nil/nil")
    want("a kind entered at the house asks the house for it", o["house_asked"], "7/6/nil")
    want("a slot's ask names its inventory type", o["slot_asked"], "4/2/11")
    want("a chest's ask takes the robe's too, a robe shelved as a chest", o["chest_asked"], "4/2/5;4/2/20")
    want("the shelves' front asks nothing", o["front_asked"], "nil")
    want("what the house answers joins the kind's list", o["house_items"], "item:4234,item:2318,item:5555")
    want("an item's units and cheapest as the house lists them now", o["house_said"], "3 up " + "99c")
    want("the fit test reached a list with views", o["views_fitted"], True)
    want("every chip shown within its row, on lines, however narrow it is", o["chips_shown"], "8 shown, 0 past the row, 5 lines")
    want("a list's views, gear's on Usable", o["views_chips"], "*Usable,My level,Cheapest,Level,Most up,Most sold,Name")
    want("Level: the level each needs, lowest first", o["views_needs"], "item:9998,item:9999,item:9997")
    want("Most up: most units up first", o["views_up"], "item:9999,item:9998,item:9997")
    want("square on a list of items is Reverse", o["reverse_words"], "Reverse")
    want("reversed: the order backwards", o["views_up_back"], "item:9997,item:9998,item:9999")
    want("reversed: the chips' words stay, the chosen one marked", o["views_back_chips"],
         "Usable,My level,Cheapest,Level,*Most up^,Most sold,Name")
    want("backwards, what an order cannot place stays last", o["backwards"], "3,2,1,4,5|3,2,1|5,4,3,2,1")
    want("square again: the order as it was", o["views_up_again"], "item:9999,item:9998,item:9997")
    want("left and right are the views", o["views_word"], "View")
    want("My level: usable and needing this level", o["views_level"], "item:9999")
    want("Cheapest: all, cheapest first", o["views_cheap"], "item:9997,item:9998,item:9999")
    want("Name: all, by name", o["views_name"], "item:9999,item:9998,item:9997")
    want("the views turn round", o["views_round"], "*Usable,My level,Cheapest,Level,Most up,Most sold,Name")
    want("the trail in Buy", o["buy_trail"], "Counter  >  Buy")
    want("Buy opens on Find", o["front_first"], "find")
    want("a commodity's Buy page: how many, and the buy", o["ladder"], "units,buy")
    want("the cursor starts on Quantity", o["buy_first"], "units")
    want("Quantity: one of all that are up", (o["qty_number"], o["qty_stock"]), ("1", "72 available"))
    want("right twice on Quantity", o["qty_stepped"], "3")
    want("cross on Quantity types", o["qty_words"], "Type")
    want("a typed quantity", o["qty_typed"], "32")
    want("the ladder beside the rows", o["ladder_shown"], "true,true,true")
    want("Buy says the sum for 32 (179 x12 and 185 x20)", o["buy_sum"], "5848c")
    want("cross on Buy says Buy", o["price_words"], "Buy")
    want("Buy is held", o["price_button"], "WCToolHoldCounter")
    want("a tap on Buy buys nothing", o["price_tapped"], 0)
    want("the press asks the house for 32 with the sum shown", o["pressed_price"], "price 4234 32 5848")
    want("the house asked more: its sum and the seconds it is held", o["held_right"], "12 s   5920c")
    want("held: cross still buys, held", (o["buy_words"], o["quoted_button"]), ("Buy", "WCToolHoldCounter"))
    want("sent: the row says so, no press", (o["sent_right"], o["sent_button"]), ("Buying", None))
    want("bought: the row says so, no press", (o["bought_right"], o["bought_button"]), ("Bought 32   5920c", None))
    want("short of gold: the Buy row dim, no press", (o["poor_dim"], o["poor_button"]), (True, None))
    want("a gear item's rows are its listings, its bid-only auctions after them", o["gear_rows"], "listing:501,listing:502,bid:601")
    want("a bid-only auction's row: the least next bid, its run labelled", o["bid_row"], "50c|BID ONLY")
    want("away, each version row's tooltip is that version", o["version_tips"], "item:9999::::::::::::1:1001,item:9999::::::::::::1:1002")
    want("a gear item's versions are a level, each named with its cheapest and how many up", o["version_level"],
         "V1001=95c/2 up,V1002=120c/1 up")
    want("cross on a version: its prices alone, the page named for it", o["version_prices"], "V1001|95cx1,110cx1")
    want("live: the look's listings grouped by version", o["live_versions"], "version:1001,version:1002")
    want("live: a version's listings alone, each its own row", o["live_version_rows"], "listing:701,listing:703")
    want("the lit listing's item in the panel is its own link", o["gear_tip"], "cinch-monkey")
    want("a listing's row: what differs, its price, how many alike, its seller, its time left; never the item named a row each",
         o["gear_row"], "95c|x3  Grukk +1|Long")
    want("a listing: one held press buys", (o["gear_buy_words"], o["gear_button"]), ("Buy", "WCToolHoldCounter"))
    want("a bag's listing held and bought: its listings throughout, never a commodity's Quantity and Buy", o["bag_bought"],
         "listing:801,listing:802, listing:801,listing:802 then listing 801 70, the same place true, then listing:802,bought reading")
    want("the house read again: the bag's listings, the bought one gone", o["bag_read_again"], "listing:802")
    want("a look aged out under a hold: its listings stand, the held one bought; no answer, the read's prices", o["bag_aged"],
         "listing:802, listing 802 75, no answer: read:1")
    want("an item the game has not named a commodity is never drawn as one", o["bag_unknown"], "read:1")
    want("a tap on a listing buys nothing", o["listing_tapped"], 0)
    want("the buy is that very listing", o["pressed_listing"], "listing 501 95")
    want("a posted row named as a row to post is, its price at its right", o["posted"], "Light Leather x3|nil|true|refused")
    want("the panel's parts by what they measure: long tooltips move no line and no chart, the item whole or scrolled in its own area",
         o["panel_layout"], "held")
    want("the walk met an item whole, one scrolled and a panel with no room for one", o["panel_layout_seen"], "true true true")
    want("a scrolled item's place is its own: the next item begins at its top", o["item_scroll_next"], "true then 0")
    want("the pointer on the item's area keeps the hovered row's item; gone from it, none", o["hover_area"], "item:2318=item:2318 item:2318 nil nil")
    want("the item block laid again: nothing of the last lay stays", o["tip_relaid"], "clean")
    want("another panel laid after the item's: nothing of its block stays", o["tip_left_behind"], "clean")
    want("a posted row is dim and skipped; hovered with mouse its item shows in panel, no tooltip floating",
         (o["posted_skipped"], o["posted_item"], o["posted_floats"]), (True, "item:2318", "hidden"))
    want("answers joined mid-sort: the sort begun again, never finished over changed items", o["join_mid_sort"], "under way, sorted 1 times")
    want("a bid-only auction's Bid page: the bid from the least the house takes, then the bid", o["bid_page"], "amount=50c,place=50c")
    want("the bid is held", o["bid_button"], "WCToolHoldCounter")
    want("a tap bids nothing", o["bid_tapped"], 0)
    want("an auction not read this visit: no bid, the house read again", o["bid_unread"], "Reading, 0 pressed, asked again true")
    want("its look unanswered: said, asked again by Refresh alone", o["bid_unanswered"], "No answer, 0 asked by draws, 1 by Refresh")
    want("the least bid risen under the hold: the release bids nothing; held again, the sum then shown", o["bid_under_hold"],
         "0 then bid 601 900, waits on the house true")
    want("held, the bid is placed at its sum", o["bid_pressed"], "bid 601 50")
    want("the sum set coin by coin: a silver more", o["bid_raised"], "bid 601 150")
    want("the high bid already yours: no bid", o["bid_highest"], "true false")
    want("a least bid of none: no bid", o["bid_none"], "true")
    want("the house read again: the auction as last read kept", o["bid_kept"], 2)
    want("a fresh look without it: gone", o["bid_gone"], 0)
    want("a listing whose least bid is none has no Bid page", o["listing_no_bid"], "nil")
    want("a listing that takes bids: triangle is its Bid page", o["listing_more"], "Bid")
    want("bid only in the read: in the catalogue, every unit up, no price", o["bid_cat"], "3 nil")
    want("bid only: last by cheapest, said so", o["bid_last"], "item:9996 bid only")
    want("bid only: its Buy page away counts them", o["bid_away"], "bidonly=3")
    want("bid only: its preview says how many", o["bid_preview"], "x3")
    want("square on a Buy page at the house refreshes it", o["refresh_words"], "Refresh")
    want("Refresh asks the house again, dropping nothing", o["refreshed"], "nil 9999")
    want("the listings stay while the house is asked again", o["refresh_kept"], "listing:501,listing:502,bid:601")
    want("the band says the listings shown are being read again", o["refresh_band"], "reading")
    want("a look that read nothing: the row says so", o["failed_right"], "No answer")
    want("a look that read nothing is not asked again at each draw", o["failed_reasked"], 0)
    want("no Refresh away from the house", o["refresh_away"], True)
    want("away, Inbox is normal (opens to read), Send is dim and opens nothing", (o["box_away"], o["box_label"]),
         ("false,true,false", "AT THE MAILBOX"))
    want("away, the Inbox still opens, read as last read", o["inbox_away"], "inbox")
    want("at a mailbox both normal, Send opening its page", (o["box_here"], o["send_here"]), ("false,false", "send"))
    want("away from every service the cursor rests on a door that shows something", (o["away_cursor"] or "").split(":")[1:] + [(o["away_cursor"] or "").startswith("scan")], ["true", False])
    want("the house's doors: all normal at house; away only Scan is dim (Sell/Posts/Bids/Buy open to read)",
         (o["house_here"], o["house_away"]), ("false,false,false,false,false", "true,false,false,false,false"))
    want("away: no secure press on Sell", o["away_button"], None)
    if o["away_words"] and str(o["away_words"]).startswith("Post"):
        problems.append("away from the house Sell still offers %r" % o["away_words"])
    if o["away_buy"] and re.match(r"(Price|Buy)", str(o["away_buy"])):
        problems.append("away from the house the Buy page still offers %r" % o["away_buy"])
    want("the Scan door counts down", o["count_first"], "10 min ago   next in 12:34")
    want("a second later, a second less", o["count_next"], "10 min ago   next in 12:33")
    want("the countdown's seconds draw nothing", o["count_draws"], 0)
    want("at zero, ready", o["count_ready"], "10 min ago")
    want("at zero the door presses", o["count_press"], True)
    want("the events and the bus draw nothing in the frame they fire", o["draws_before_frame"], 0)
    want("however many asked, one Draw on the next frame", o["draws_in_frame"], 1)
    want("the search never calls the keyboard addon to open", o["kb_called"], False)
    want("the search's box is UIParent's, outside the protected window", o["kb_parent"], True)
    want("cross makes the field a box", o["kb_shown"], True)
    want("the search pushes no place", o["kb_pushed"], False)
    want("the box's words are the query", o["kb_query"], "Heavy")
    if not str(o["kb_rows"]).startswith("find,item:"):
        problems.append("the search's matches are not under the field: %s" % o["kb_rows"])
    want("typing asks the game for nothing", o["kb_asks_typing"], 0)
    if "item:7777" not in str(o["kb_rows_named"]):
        problems.append("a name arriving while words are asked is not matched: %s" % o["kb_rows_named"])
    want("the box goes when the window closes", o["kb_gone_with_window"], True)
    want("a match's Buy page opens on its Quantity away from the house", o["kb_opened_on"], "units")
    want("Enter lets the box go", o["kb_hidden"], True)
    want("the words let go of at the house ask the house, once", o["kb_asked"], "Heavy")
    want("letting the box go keeps the words", o["kb_kept"], "Heavy")
    want("circle's word with words asked", o["kb_circle_words"], "Clear")
    want("circle clears the words", o["kb_cleared"], "")
    want("the front's own rows come back", o["kb_back"], True)
    want("a scan kept starts the catalogue with no page asking", o["warm_started"], True)
    want("the catalogue waits out a fight", o["warm_fight"], 0)
    want("the catalogue is built a few frames on", o["warm_done"], True)
    want("the whole read's catalogue is built", o["cat_done"], True)
    if o["cat_worst"] and o["cat_worst"] > 8:
        problems.append("a catalogue frame took %.1f ms" % o["cat_worst"])
    want("each letter typed over a whole read draws within a frame", o["typing_slow"], "")
    want("the found count is the whole count", o["typing_found"], "10 FOUND")
    want("the sliced sort sorts, stable, at any size", o["sort_bad"], "")
    want("the whole read's classes, at the house Blizzard's", o["whole_classes"], "shelves:2,shelves:4,shelves:1,shelves:0,shelves:7,shelves:6,shelves:9,shelves:12,shelves:15")
    if "shelves:7:0=7,00" not in str(o["whole_kinds"]):
        problems.append("Trade Goods' kinds: %s" % o["whole_kinds"])
    if (o["whole_rows"] or 0) < 7000:
        problems.append("a shelf of the whole read is cut: %s rows" % o["whole_rows"])
    want("the whole shelf is laid, a slice a frame", o["whole_laid"], o["whole_rows"])
    want("the game's answer wins where it holds the item", o["packed_game_first"], "Heavy Leather")
    want("the packed answer names an item at once", o["packed_name"], "Packed Pelt")
    want("a packed name asks the game nothing", o["packed_asks"], 0)
    want("an item the pack lacks waits on the game", o["packed_lacks"], "nil")
    want("another language waits on the game's own", o["packed_locale"], "nil")
    want("the two not packed asked the game, once each", o["packed_asks_after"], 2)
    if (o["whole_frames_end"] or 99) > 60:
        problems.append("a shelf of %s rows made %s row frames" % (o["whole_rows"], o["whole_frames_end"]))
    want("the cursor walks to the shelf's last row, painted", o["whole_end"], True)
    want("the lit row at the shelf's end: an item the game has not sent, none yet", o["whole_tip"], "hidden")
    want("an item arriving: shown as it comes, another's arrival draws nothing", str(o["arrived_tip"]).split(" ")[:2], ["hidden", "hidden"])
    want("an item arriving: shown as it comes", str(o["arrived_tip"]).split(" ")[2].startswith("item:"), True)
    want("a place with no items left: no item in the panel", o["left_place_tip"], "hidden")
    want("the panel's item back on a row of the shelf", o["again_tip"], True)
    want("a recent row on Buy's front has its item's tooltip", o["front_tip"], "item:" + str(o["front_tip"]).split(":")[-1])
    want("the cursor on a row with no item: no tooltip", o["no_item_tip"], "hidden")
    want("draws and a repaint that change nothing set the tooltip no more times", o["front_tip_again"], "0 " + str(o["front_tip"]))
    want("a scroll taking the front's lit row just out of sight takes its tooltip", o["scrolled_tip"], "hidden, its row still painted")
    want("a pixel of it back in sight, the tooltip is its row's again", o["scrolled_back_tip"], o["front_tip"])
    want("scrolled far off, none", o["scrolled_far_tip"], "hidden")
    want("the page hidden: its tooltip gone", o["hidden_page_tip"], "hidden")
    want("a place with a panel shown over the row that held the tooltip: gone", o["tip_under_place"], "true then hidden")
    want("a list made again behind its rows: no bar, never empty", o["remade"], "0 bars, 0 empty, sorted again true, rows true")
    want("another view chosen: no bar, never empty, then its rows", o["view_switch"], "0 bars, 0 empty, the new view's rows came")
    if o["whole_end_draw"] > 8:
        problems.append("a draw at the end of the shelf took %.1f ms" % o["whole_end_draw"])
    if o["whole_end_ms"] > 8:
        problems.append("the cursor to the end of the shelf took %.1f ms" % o["whole_end_ms"])
    if (o["sold_rows"] or 0) < 7000:
        problems.append("most sold is cut: %s rows" % o["sold_rows"])
    print("Draw ms on a whole house read:", o["took"], "| catalogue's worst frame %.1f ms" % (o["cat_worst"] or 0))
    if o["slow"]:
        problems.append("a Draw over 8 ms on a whole house read: %s" % o["slow"])
    raw = re.findall(r"\b(?:item|quest|npc) \d+", str(o["texts"]))
    if raw:
        problems.append("raw IDs shown: %s" % raw[:3])
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("auction counter: doors, Sell, one cursor, held rows, the buy panel's one press, a listing's buy, a held cancel, the doors' dims and away all held")
    return 0


if __name__ == "__main__":
    sys.exit(main())
