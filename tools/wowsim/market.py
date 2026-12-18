"""Market, Auction Counter, Mail Places, and Errands test runtimes on WoWSim's base VM."""
from __future__ import annotations

import re
from pathlib import Path
from typing import Any

import luagame
from wowsim.client import DEFAULT_ADDON_ROOT, STYLE_FILES, load_addon_files, spawn_base_vm

MARKET = DEFAULT_ADDON_ROOT / "WowCompanion_Market"

CORE_TOOL_FILES = (
    "WowCompanion/ItemNames.lua", "WowCompanion/Background.lua", *STYLE_FILES,
    "WowCompanion/Motion.lua", "WowCompanion/ScrollBar.lua", "WowCompanion/Chart.lua",
    "WowCompanion/Lines.lua", "WowCompanion/MapView.lua", "WowCompanion/Nav.lua",
    "WowCompanion/Row.lua", "WowCompanion/PageChrome.lua",
    "WowCompanion_ToolPage/ToolPage.lua", "WowCompanion_ToolPage/ToolMouse.lua",
    "WowCompanion_ToolPage/Typing.lua",
    "WowCompanion_Counter/AuctionBuy.lua", "WowCompanion_Counter/AuctionBuying.lua",
)

COUNTER_GAME = r"""
REGIONS = FRAMES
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
function HOVER_ROW(tool, row, on)
	local b = row.surface and row.surface:IsVisible() and row.surface or row
	HOVER = on and b or nil
	local event = on and "OnEnter" or "OnLeave"
	TRIGGER(b, event)
	tool:Draw()
end
function TIP(row)
	if not GameTooltip.shown then return "hidden" end
	if GameTooltip.owner ~= row then return "not its row's" end
	return GameTooltip.link
end
local function width(fs) return #(fs.text or "") * 6 end
function FIT(tool, pageWidth)
	local p = tool.head.parent
	p.w = pageWidth
	tool.head.w = pageWidth - 20
	tool.chips.w = pageWidth - 2 * WC.Style.PANEL_PAD
	tool:Draw()
	local bad = {}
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
	local trail = {}
	for _, cb in ipairs(tool.header.trail.buttons) do if cb.shown then trail[#trail + 1] = cb end end
	local titleB = trail[#trail]
	if titleB and width(titleB.text) > titleB.w + 0.5 then bad[#bad + 1] = ("%s: the title %q is cut"):format(where, titleB.text.text) end
	local function xOf(f) local pt = f.points[#f.points] return pt and pt[4] or 0 end
	for i = 2, #trail do
		if xOf(trail[i]) < xOf(trail[i - 1]) + trail[i - 1].w then
			bad[#bad + 1] = ("%s: crumb %d overlaps the one before"):format(where, i)
		end
	end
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
GetMouseFoci = function() return { HOVER } end
function MOUSE(b, seconds)
	BUTTON_EVENT(b, "LeftButton", true, false)
	CLOCK = (CLOCK or 0) + (seconds or 0)
	BUTTON_EVENT(b, "LeftButton", false, false)
end
geterrorhandler = function() return function(e) error(e, 0) end end
BROWSES, BROWSED = {}, {}
NOW, BASE, GOLD, FIGHT = 1800000000, 50, 100000, false
time = function() return NOW end
GetCVarBool = function() return true end
GetTime = function() return BASE end
GetMoney = function() return GOLD end
UnitName = function() return "Penny", "Fayth" end
GetInventoryItemLink = function() return "worn-belt" end
InCombatLockdown = function() return FIGHT end
Enum.TooltipDataLineType = { Blank = 1, SellPrice = 11, ItemName = 22, Separator = 23 }
TOOLTIPS = {}
C_TooltipInfo.GetHyperlink = function(link)
	if TOOLTIPS[link] then return { lines = TOOLTIPS[link] } end
	return { lines = { { leftText = link, type = 22 }, { leftText = "Binds when equipped", type = 20 },
		{ leftText = "Head", rightText = "Cloth", type = 21 }, { leftText = "", type = 1 }, { leftText = "Sell Price:", type = 11 } } }
end
function ITEM()
	local tool = WC.AuctionBuying.Tool()
	local l = tool.itemBlock.left[1]
	if not (l and l.shown) then return "hidden" end
	return tool.itemTip
end
function ASKED(q)
	local t = {}
	for _, f in ipairs(q and q.filters or {}) do t[#t + 1] = ("%s/%s/%s"):format(tostring(f.classID), tostring(f.subClassID), tostring(f.inventoryType)) end
	return #t > 0 and table.concat(t, ";") or "none"
end
NAMES = { [2318] = "Light Leather", [4234] = "Heavy Leather", [9999] = "Bandit Cinch", [3820] = "Stranglekelp",
	[9998] = "Plate Helm", [9997] = "Silk Gloves", [8888] = "Large Knapsack" }
NEEDS = { [9999] = 20, [9998] = 10, [9997] = 30 }
UnitLevel = function() return 20 end
GetLocale = function() return LOCALE or "enUS" end
C_PlayerInfo.CanUseItem = function(id) return id ~= 9998 end
C_Item.GetItemNameByID = function(id) return C_Item.GetItemInfo(id) end
C_Item.GetItemInfo = function(id)
	if type(id) == "string" then
		local bonus = id:match("^item:%d+:+%d+:(%d+)$")
		if bonus then return "V" .. bonus end
		local word = id:match("^item:%d+:(%a[%w-]*)$")
		if word then return word end
		local plain = tonumber(id:match("^item:(%d+)$") or "")
		if plain then return (C_Item.GetItemInfo(plain)) end
		return id
	end
	local name = NAMES[id] or (BIG and id >= 100000 and ("Bolt of Cloth " .. id)) or nil
	if name then return name, nil, 2, nil, NEEDS[id] or 1 end
end
C_Item.RequestLoadItemDataByID = function() ASKS = (ASKS or 0) + 1 end
C_Item.IsItemDataCachedByID = function(id) return NAMES[id] ~= nil or (BIG and id >= 100000) or false end
C_Item.GetItemInfoInstant = function(id)
	if type(id) == "string" then id = tonumber(id:match("item:(%d+)")) end
	return id, nil, nil, id == 9999 and "INVTYPE_WAIST" or "", nil, NEEDS[id] and 4 or 7, (id == 2318 or id == 4234 or id == 5555) and 6 or 0
end
C_Item.GetItemSubClassInfo = function(c, s) return s == 6 and "Leather" or "Other" end
C_Item.GetItemStats = function(link) return link == "worn-belt" and { ITEM_MOD_AGILITY_SHORT = 2 } or { ITEM_MOD_AGILITY_SHORT = 4 } end
C_Item.GetItemClassInfo = function(c) return c == 7 and "Trade Goods" or "Armor" end
C_Item.GetItemInventoryTypeByID = function() return 6 end
C_AuctionHouse.GetCancelCost = function() return 12 end
C_AuctionHouse.GetAuctionItemSubClasses = function(c) return c == 7 and { 6, 0, 5 } or {} end
C_AuctionHouse.IsThrottledMessageSystemReady = function() return not THROTTLED end
C_AuctionHouse.GetItemKeyFromItem = function(loc) return KEYS and KEYS[loc.bagID .. ":" .. loc.slotIndex] or nil end
PRESSED, PRESSED_IN = {}, {}
function WCAuctionPost(key) PRESSED[#PRESSED + 1] = "post " .. tostring(key) end
function WCMarketScan() PRESSED[#PRESSED + 1] = "scan" end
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
WowCompanionCounterDB = {}
WowCompanionMarketDB = { trades = {} }
OPEN = "Horde"
SCAN = { taken = NOW - 600, items = {
	[4234] = "12,2148,2;20,3700,2;40,7440,2",
	[2318] = "5,500,2;10,1100,2",
	[3820] = "3,300,2",
	[9999] = "1,95,2,1001;1,110,2,1001;1,120,2,1002",
	[9998] = "1,80,2",
	[8888] = "2,140,2",
	[9997] = "1,70,2",
	[7777] = "4,400,2",
	[9996] = "1,0,2;2,0,3",
} }
WC = {
	Perf = { Wrap = function(_, fn) return fn end },
	House = { Pays = function(total) return math.floor(total * 0.95) end },
	Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {} table.insert(BUS[ev], fn) end } end,
	Send = function(msg, ...) for _, fn in ipairs(BUS[msg] or {}) do fn(...) end end, Say = function(t) SAID = t end,
	HasAtlas = function() return true end, Mouse = function() return false end, ChatLink = function() return false end, Pointed = function() end,
	MarkFocusable = function(f) if f then f.focusable = true end end,
	AimCursor = function(frame, button) frame.cursor = button end,
	MarkIgnored = function(f) if f then f.ignored = true end end, RereadCursor = function() end,
	HoldCursor = function(f) HELD = f end, SetCursorAnchor = function(f, x, to) CURSOR_ANCHOR = { f, x, to } end,
	AfterCombat = function(f) f() end, Use = function() end, Has = function() end,
	Window = { AddTab = function(name, fill) TAB = fill end, Get = function() return WINDOW end, Built = function() return WINDOW end },
	Pages = { Opens = function(kind, fn) OPENS = OPENS or {} OPENS[kind] = fn end, CanOpen = function() return true end,
		Open = function() end, ShowTab = function(name) SHOWN_TAB = name end, CanShowTab = function() return true end },
	Companion = { LOG_KEEP = 300, AddTab = function(name, fill) TAB = fill end,
		Opens = function(kind, fn) OPENS = OPENS or {} OPENS[kind] = fn end, CanOpen = function() return true end,
		Open = function() end, ShowTab = function(name) SHOWN_TAB = name end },
	Market = {
		Open = function() return OPEN end, Home = function() return "Horde" end,
		Latest = function() return SCAN end, ScanWait = function() return 0 end, Reading = function() return nil end,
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
		Reads = function() return { { taken = NOW - 3600, hourly = true, items = 7000 }, { taken = NOW - 7200, hourly = false, items = 6900 }, { taken = NOW - 90000, hourly = false }, { taken = NOW - 91000, hourly = true }, { taken = NOW - 3 * 86400 - 100, hourly = false }, { taken = NOW - 5 * 86400 - 100, hourly = true } } end,
		Series = function() return { { taken = NOW - 2 * 86400, low = 170, gone = 4 }, { taken = NOW - 86400, low = 190, gone = 9 }, { taken = NOW - 3600, low = 180, gone = 2 } } end, Cut = function() return 0.05 end,
	},
}
PLAN, ASK, MARKS, BIDS, UNITS, LASTS, ASKED_LOOKS = {}, {}, {}, {}, {}, {}, {}
WC.AuctionPlan = function()
	local out = {}
	for _, e in ipairs(PLAN) do
		local c = {}
		for k, v in pairs(e) do c[k] = v end
		c.max = c.max or c.q
		c.q, c.length = UNITS[c.key] or c.q, LASTS[c.key] or c.length or 1
		if c.unpriced and ASK[c.key] then c.unpriced, c.post, c.why = nil, true, nil end
		if MARKS[c.key] == "hold" and c.post then c.post, c.why, c.held = false, "held by you", true end
		if MARKS[c.key] == "post" and not c.post then c.post, c.why = true, nil end
		out[#out + 1] = c
	end
	return out
end
WC.AuctionPost = function(key) PRESSED_IN[#PRESSED_IN + 1] = WC.Pressing() WCAuctionPost(key) end
WC.AuctionAsking = function(key, each) if each then ASK[key] = each end return ASK[key] end
WC.AuctionBid = function(key, copper) if copper ~= nil then BIDS[key] = copper or nil end return BIDS[key] end
WC.AuctionMark = function(key, how) MARKS[key] = how end
WC.AuctionVisit = function() return {} end
WC.AuctionUnits = function(key, n) if n then UNITS[key] = n end return UNITS[key] end
WC.AuctionLasts = function(key, n) if n then LASTS[key] = n end return LASTS[key] end
local itemReplies = {}
function ANSWER_ITEM(id)
	local replies = assert(itemReplies[id], "no item read for " .. id)
	itemReplies[id] = nil
	for _, done in ipairs(replies) do done() end
end
LOOK, LOOKING, FAILED, PENDING, MAILOPEN = nil, nil, nil, nil, false
WC.Mail = {
	Letters = function() return { { sender = "Bank Alt", subject = "Supplies" }, { sender = "Auction House", subject = "Auction sold" } }, 0 end,
	Open = function() return MAILOPEN end,
	draft = { to = "", subject = "", body = "", money = 0, cod = false },
	Attached = function() return ATTACHED or {} end,
}
WC.MailPlaces = { inbox = { id = "inbox", title = "Inbox", summary = function() return "2 letters" end, items = function() return {} end },
	send = { id = "send", title = "Send", items = function() return {} end, summary = function()
		if not WC.Mail.Open() then return "At a mailbox" end
		local d, draft = WC.Mail.draft, {}
		local carried = #WC.Mail.Attached()
		local started = d and (not d.kept or d.subject ~= "" or d.body ~= "" or d.money > 0 or carried > 0)
		if started and d.to ~= "" then draft[#draft + 1] = d.to end
		if carried > 0 then draft[#draft + 1] = ("%d attached"):format(carried) end
		return #draft > 0 and table.concat(draft, "   ") or "none"
	end } }
WC.Trade = {
	Fresh = function(id, seconds)
		if LOOK and LOOK.id == id then return LOOK end
		if NOLOOKS and ANSWERED and ANSWERED[id] then return ANSWERED[id] end
		if not NOLOOKS and not seconds then return { id = id, rows = {} } end
	end,
	Look = function(id, done, key)
		LOOKING = key and WC.Trade.As(key) or id
		ASKED_LOOKS[#ASKED_LOOKS + 1] = LOOKING
		-- an answered look is fresh, as the read model keeps it (ANSWERED: reset with NOLOOKS)
		LOOK_ANSWER = function()
			if NOLOOKS and ANSWERED then ANSWERED[LOOKING] = { id = LOOKING, rows = {} } end
			LOOKING, LOOK_ANSWER = nil, nil
			done()
		end
	end,
	PostLook = function(id, done)
		if not OPEN then return false end
		WC.Trade.Look(id, function() done(FAILED ~= nil and FAILED[id] ~= nil) end)
		return true
	end,
	Looking = function(id) if id == nil then return LOOKING ~= nil end return LOOKING == id end,
	LookKey = function(id, loc)
		local key = C_AuctionHouse.GetItemKeyFromItem(loc)
		if key then return key, WC.Trade.As(key) end
		return nil, id
	end,
	As = function(key) return WC.ReadModel.As(key) end,
	LookFailed = function(id) return FAILED and FAILED[id] end,
	LookItem = function(id, done)
		ASKED_LOOKS[#ASKED_LOOKS + 1] = id
		itemReplies[id] = itemReplies[id] or {}
		table.insert(itemReplies[id], done)
	end,
	FreshItem = function(id, seconds) return WC.Trade.Fresh(id, seconds) end,
	LookingItem = function(id) return LOOKING == id or (itemReplies[id] ~= nil and #itemReplies[id] > 0) end,
	FailedItem = function(id) return FAILED and FAILED[id] end,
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
	Quote = function(id, n)
		if PENDING and PENDING.id == id and PENDING.n == n and PENDING.state == "priced" then return PENDING.total end
	end,
	CancelPurchase = function(why) CANCELLED = why end,
	Me = function() return "Test Character" end, Record = function() return RECORD or {} end,
	Lengths = function() return { "12 Hours", "24 Hours", "48 Hours" } end,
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
	Cancelling = function() return CANCELLING end,
	Ready = function() return not THROTTLED end,
}
CANT = {}
KIND = { [9999] = false, [9998] = false, [9997] = false, [9996] = false, [8888] = false }
WC.AuctionCanPost = function(e)
	if not e then return false, "Gone" end
	if e.blocked then return false, "Not taken" end
	if not e.post then return false, e.unpriced and "No price" or "Held" end
	local ok, why = WC.Trade.CanPost(e.link)
	if not ok then return false, why end
	return true
end
"""

_TRADE_SRC = (MARKET / "Trade.lua").read_text(encoding="utf-8")
_BID_QUOTE = re.search(r"(?ms)^function T\.BidQuote\(.*?^end$", _TRADE_SRC)[0]
_POST_QUOTE = re.search(r"(?ms)^function T\.PostQuote\(.*?^end$", _TRADE_SRC)[0]
_MARKET_SRC = (MARKET / "Market.lua").read_text(encoding="utf-8")
_BONUSES_OF = re.search(r"(?ms)^local function bonusesOf\(link\).*?^end$", _MARKET_SRC)[0]

COUNTER_GAME += r"""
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
""" + _BID_QUOTE + "\n" + luagame.focus_lua()


def page_widths() -> list[int]:
    window = (DEFAULT_ADDON_ROOT / "WowCompanion_Window" / "Window.lua").read_text(encoding="utf-8")
    sizes = [int(w) for w, _ in re.findall(r"\{ (\d+), (\d+) \}", re.search(r"local SIZES = \{(.*?)\n", window).group(1))]
    rim = int(re.search(r"local RIM = (\d+)", window).group(1))
    return [w - 2 * rim for w in sizes]


def _finish_tool_page(lua: Any) -> Any:
    lua.execute('STYLE_MONEY = WC.Style.Money WC.Style.Money = function(c) return math.floor(c) .. "c" end')
    lua.execute("PAGE = CreateFrame('Frame', nil, WELL) PAGE.host = { head = CreateFrame('Frame', nil, PAGE), setAnchor = function(x, to) CURSOR_ANCHOR = { to and to.parent, x, to } end }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in page_widths()))
    return lua


def load_counter(addon_root: Path = DEFAULT_ADDON_ROOT) -> Any:
    """Auction Counter UI runtime on WoWSim's base VM."""
    import work_budget

    lua = spawn_base_vm()
    lua.execute(COUNTER_GAME)
    work_budget.install_clock(lua)
    load_addon_files(lua, ("WowCompanion_Market/ReadModel.lua",), addon_root=addon_root)
    luagame.gate(lua)
    luagame.engine(lua, "ChildFrame", "Pointed")
    lua.execute(
        "local E = { Where = function() return nil end } WC.Errands = E "
        "local fixtures = { { id = 1, text = 'a list', done = { bought = { items = { 2318, 2319 }, got = { [2318] = true } } } }, "
        "{ id = 2, text = 'one item', done = { bought = { item = 4234, count = 5, got = 2 } } }, "
        "{ id = 4, text = 'post the leather', done = { posted = { item = 2318, count = 4, got = 1, each = 100, length = 2 } }, failed = { why = 'house busy', at = 0 } }, "
        "{ id = 3, text = 'no purchase', done = { visit = { npc = 5 } } } } function E.List() return fixtures end "
        "function E.Get(id) for _,e in ipairs(E.List()) do if e.id == id then return e end end end function E.Pressing(e) PRESSING = e.id end"
    )
    luagame.errands_offers(lua)
    load_addon_files(lua, ("WowCompanion_Market/PostModel.lua",), addon_root=addon_root)
    lua.execute("Market = {}")
    queue_src = (addon_root / "WowCompanion_Market" / "HouseQueue.lua").read_text(encoding="utf-8")
    lua.execute(queue_src, "Market", lua.globals().Market)
    lua.execute(
        """local T = WC.Trade
        local loc = ItemLocation:CreateFromBagAndSlot(0,1)
        local ah = {IsSellItemValid=function() return true end, GetItemCommodityStatus=function() return KIND[2318] == false and 1 or 2 end,
                GetAvailablePostCount=function() return 100 end, SupportsCopperValues=function() return true end,
                CalculateItemDeposit=function() return POST_FEE or 23 end, CalculateCommodityDeposit=function() return POST_FEE or 23 end, IsThrottledMessageSystemReady=T.Ready,
                PostItem=function() return true end,
                ConfirmPostItem=function(where,len,n,bid,each) CONFIRMED={where,len,n,bid,each} end,
                PostCommodity=function(where,len,n,each)
                    assert(where==loc); PRESSED[#PRESSED+1]="L2318:"..n..":"..each..":"..len
                end}
        local queue = Market.queue
        queue.Connect(ah, function() return OPEN end)
        T.Hold = queue.Hold
        local posting = WC.PostModel.New({
            queue = queue, ah = ah,
            status={Commodity=2,Item=1}, find=function(item)
                if item==2318 or item=="L2318" then return loc,{itemID=2318,hyperlink="L2318"} end end,
            open=function() return OPEN end, gold=GetMoney, coins=tostring, lengths=T.Lengths, warning=function() return 'Confirm post' end,
            fresh=function(id) return T.Fresh(id) end, now=GetTime, serial=function() return 1 end,
            say=function() end, send=function() end, note=function() end, by=function() return PRESSING end, owned=function() end,
            look=function() error("the commit gesture tried to read") end
        })
        T.Post=posting.Press
        POSTS=posting
        """
        + _POST_QUOTE
    )
    lua.execute(_BONUSES_OF + " WC.Market.Bonuses = bonusesOf WC.Market.Version = function(link) return WC.Market.Bonuses(link) or '' end")
    load_addon_files(lua, (*CORE_TOOL_FILES, "WowCompanion_Counter/AuctionCounter.lua"), addon_root=addon_root)
    lua.execute(r"""
        WC.Style.HeadIndicator({ key = "house", order = 1, icon = function()
                local house = WC.Market.Open() or WC.Market.Home()
                return house == "Neutral" and [[Interface\Icons\INV_Misc_Coin_02]] or [[Interface\Icons\INV_BannerPVP_01]] end,
            state = function() return WC.Market.Open() ~= nil end })
        WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]],
            state = function() return WC.Mail.Open(), (HasNewMail and HasNewMail()) and true or false end })
    """)
    return _finish_tool_page(lua)


MAIL = r"""
local module = WC.Module
WC.Module = function(...) local m = module(...) m.Event = m.On return m end
GetInboxItemLink = function(index, slot) return ("inbox:%d:%d"):format(index, slot) end
GetSendMailItemLink = function(slot)
	for _, it in ipairs(ATTACHED) do if it.slot == slot then return it.link or ("item:" .. it.id) end end
end
MAILOPEN, CALLS = false, {}
local function call(s) CALLS[#CALLS + 1] = s end
function TAKECALLS() local s = table.concat(CALLS, " | ") CALLS = {} return s end
INBOX = {
	{ sender = "Horde Auction House", subject = "Auction successful: Light Leather", money = 1045, cod = 0, days = 29.5,
		invoice = "seller", name = "Light Leather", count = 10, house = true, items = {}, canDelete = true, icon = 1,
		other = "Buyer Bo", bid = 1100, deposit = 20, cut = 55 },
	{ sender = "Horde Auction House", subject = "Auction won: Heavy Leather", money = 0, cod = 0, days = 29.5,
		invoice = "buyer", name = "Heavy Leather", count = 20, house = true, canDelete = true, icon = 1, other = "Seller Sam", bid = 4000,
		items = { { slot = 1, id = 4234, n = 20, name = "Heavy Leather", icon = 2 } } },
	{ sender = "Horde Auction House", subject = "Auction expired: Stranglekelp", money = 0, cod = 0, days = 29.5,
		returned = true, house = true, canDelete = true, icon = 1,
		items = { { slot = 1, id = 3820, n = 3, name = "Stranglekelp", icon = 3 } } },
	{ sender = "Trader Joe", subject = "Your belt", money = 0, cod = 500, days = 2.5, canDelete = false, icon = 1,
		items = { { slot = 1, id = 9999, n = 1, name = "Bandit Cinch", icon = 4 } } },
	{ sender = "Game Master", subject = "Restored", money = 0, cod = 0, days = 0.5, gm = true, canDelete = false, icon = 1,
		items = { { slot = 1, id = 9998, n = 1, name = "Plate Helm", icon = 5 } } },
	{ sender = "Bank Alt", subject = "gold", money = 300, cod = 0, days = 30, canDelete = false, icon = 1, body = "for the auction house",
		items = { { slot = 2, id = 2318, n = 5, name = "Light Leather", icon = 2 }, { slot = 7, id = 9997, n = 1, name = "Silk Gloves", icon = 6 } } },
}
FREE, MORE = 10, 0
C_Container.CalculateTotalNumberOfFreeBagSlots = function() return FREE end
INBOX_ALL = {}
for i, m in ipairs(INBOX) do INBOX_ALL[i] = m end
ANSWER, MAIL_REVISION, ATTACHED, CANT, POSTAGE, ON_CURSOR, NOW = nil, 0, {}, {}, 30, false, 0
WC.Mail = {
	Revision = function() return MAIL_REVISION end, Open = function() return MAILOPEN end,
	Inbox = function() local out = {} for i, m in ipairs(INBOX) do m.index = i out[i] = m end return out, MORE, MORE > 0 and #out < 100 end,
	Taking = function() return TAKING end,
	CanCollect = function() if CANT.collect then return false, CANT.collect end if not MAILOPEN then return false, "Not here" end return true end,
	CanTake = function(m, it) if CANT.take then return false, CANT.take end if not MAILOPEN then return false, "Not here" end if it and m.cod > GOLD then return false, "Gold" end return true end,
	CanAct = function() if CANT.act then return false, CANT.act end if not MAILOPEN then return false, "Not here" end return true end,
	CanSend = function() if CANT.send then return false, CANT.send end if not MAILOPEN then return false, "Not here" end if WC.Mail.draft.to == "" then return false, "No name" end if WC.Mail.Postage() + (WC.Mail.draft.cod and 0 or WC.Mail.draft.money) > GOLD then return false, "Gold" end return true end,
	CanClick = function() if CANT.slot then return false, CANT.slot end if not MAILOPEN then return false, "Not here" end return true end,
	CollectLetter = function(m) call("letter " .. m.index) end,
	Collect = function(pick) call(pick and "collect some" or "collect all") end,
	Take = function(m, it) call(("take %s %s"):format(m.subject, it and it.id or "money")) if ANSWER then return false, ANSWER end return true end,
	Return = function(m) call("return " .. m.subject) if ANSWER then return false, ANSWER end return true end,
	Delete = function(m) call("delete " .. m.subject) if ANSWER then return false, ANSWER end return true end,
	draft = { to = "", subject = "", body = "", money = 0, cod = false },
	Attached = function() return ATTACHED end,
	Click = function(i) local ok, why = WC.Mail.CanClick() if not ok then return false, why end call("click " .. i) return true end,
	Postage = function() return POSTAGE end, Composing = function(on) COMPOSING = on end,
	Characters = function() return { "Bank Alt", "Crafter Two" } end,
	Send = function() call("send " .. WC.Mail.draft.to .. " " .. WC.Mail.draft.money .. (WC.Mail.draft.cod and " cod" or "")) return true end,
	Sending = function() return nil end,
	Letters = function() if MAILOPEN then if CANT.collect ~= "Loading mail" then return INBOX, MORE end return end return { { sender = "Bank Alt", subject = "Supplies" } }, 0, 0 end,
	Text = function(m) m.opened = true return m.body end,
}
CursorHasItem = function() return ON_CURSOR end
GetCursorInfo = function() if ON_CURSOR then return "item", 2318, "item:2318" end end
ATTACHMENTS_MAX_SEND = 12
C_Mail = { IsCODEnabled = function() return true end }
WowCompanionItems = { Named = function(name) return name == "Light Leather" and { 2318 } or name == "Twin" and { 1, 2 } or {} end }
GetTime = function() return NOW end
GetCVarBool = function() return false end
"""


def load_mail() -> Any:
    """Mailbox places (MailPlaces.lua) on WoWSim's base VM."""
    lua = spawn_base_vm()
    lua.execute(COUNTER_GAME)
    lua.execute(MAIL)
    luagame.gate(lua)
    luagame.engine(lua, "ChildFrame", "Pointed")
    load_addon_files(lua, (*CORE_TOOL_FILES, "WowCompanion_Counter/MailPlaces.lua"))
    return _finish_tool_page(lua)


# ---- Errands Route & Errand Kinds fixtures on spawn_base_vm() ----

ERRANDS_ROUTE = r"""
C_Map.GetPlayerMapPosition = function() return { x = 0.5, y = 0.6 } end
GetPlayerFacing = function() return 1 end
InCombatLockdown = function() return false end
local MAP_ART = { new = function() return {
	Draw = function() return { layerWidth = 1002, layerHeight = 668 } end, Layout = function() end, Shade = function() end } end }
WC.Has = function(cap) return cap == "mapArt" end
WC.Use = function(cap) return cap == "mapArt" and MAP_ART or nil end
local function place(name, map, x, y, npc) return { name = name, map = map, x = x, y = y, npc = npc } end
local A, B, C, D, F = place("Smith", 1454, 40, 50, 1), place("Innkeeper", 1454, 45, 55, 2), place("Mailbox", 1454, 52, 60, 3),
	place("Auction house", 1454, 60, 48, 4), place("Trak'gen", 1411, 30, 30, 5)
STEPS = {}
for i, s in ipairs({ { A, true }, { B, true }, { C }, { C }, { D }, { F } }) do
	STEPS[i] = { id = i, step = i, plan = "Town run", text = ("Step %d at %s"):format(i, s[1].name),
		place = { npc = s[1].npc }, at = s[1], done = {}, doneAt = s[2] and 1 or nil, added = 0 }
end
STEPS[4].done = { collected = { source = "auction" } }
STEPS[5].done = { bought = { item = 3730, count = 200, got = 0 } }
STEPS[5].failed = { why = "200 quoted at 1s77c each, limit 1s49c", at = 0 }
STANDING = { id = 9, text = "Scan the Orgrimmar house", place = { nearest = "auction" }, at = D, done = {}, added = 1 }
AIMED = nil
function RegisterStateDriver(button, name, condition)
	assert(name == "fight" and condition == "[combat] combat; free")
	ERRAND_ACTION = button
end
WC.Errands = {
	Plan = function(name) return name == "Town run" and STEPS or {} end,
	List = function()
		local out = {}
		for _, e in ipairs(STEPS) do if not e.doneAt then out[#out + 1] = e end end
		out[#out + 1] = STANDING
		return out
	end,
	Where = function(e) return e.at end, Measured = function(id) return { yards = 35 * id } end,
	Following = function() return "Town run" end, TrackerHidden = function() return false end,
	Aim = function(e) AIMED = e.id return true end,
	Pressing = function(e) PRESSING = e.id end,
	CurrentStep = function(plan)
		for _, e in ipairs(STEPS) do if e.plan == plan and not e.doneAt then return e end end
	end,
	Get = function(id)
		for _, e in ipairs(STEPS) do if e.id == id then return e end end
		if STANDING.id == id then return STANDING end
	end,
	HaveOf = function(c) return 0, c.items[1] end, SkillRank = function() return 0 end, ZoneName = function() return "A zone" end,
}
MAILOPEN = true
WC.Mail.CanCollect = function() return true end
WC.Mail.CanCompose = function() return true end
WC.Mail.House = function() end
COLLECTED = nil
WC.Mail.Collect = function(pick)
	assert(WC.Pressing() and pick == WC.Mail.House)
	COLLECTED = (COLLECTED or 0) + 1
end
"""


def load_errands_route() -> Any:
    """ErrandsRoute.lua UI runtime on WoWSim's base VM."""
    lua = spawn_base_vm()
    lua.execute(COUNTER_GAME)
    load_addon_files(lua, ("WowCompanion_Market/ReadModel.lua",))
    luagame.gate(lua)
    lua.execute(ERRANDS_ROUTE)
    luagame.engine(lua, "ChildFrame")
    luagame.errands_offers(lua)
    load_addon_files(lua, (*CORE_TOOL_FILES[:-3], "WowCompanion_Errands/ErrandsRoute.lua"))
    lua.execute("local make = WC.ToolPage function WC.ToolPage(...) TOOL = make(...) return TOOL end")
    lua.execute("PAGE = CreateFrame('Frame', nil, WELL) PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in page_widths()))
    return lua
