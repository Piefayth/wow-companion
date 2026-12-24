function GetPhysicalScreenSize() return UIParent._pw, UIParent._ph end
function RegisterStateDriver(frame, state, condition)
 frame.drivers=frame.drivers or {}
 frame.drivers[state]=condition
end
function SecureHandlerSetFrameRef(frame, label, ref)
	frame._frameRefs = frame._frameRefs or {}
	frame._frameRefs[label] = ref
end
function SecureHandlerWrapScript(frame, script, header, preBody, postBody)
	frame._wrappedScripts = frame._wrappedScripts or {}
	frame._wrappedScripts[script] = { header = header, pre = preBody, post = postBody }
end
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
	AfterCombat = function(f) f() end, Has = function() end,
	-- the last price known of a kind: its planned one, as the scan has it
	Use = function(what)
		if what == "price" then
			return { last = function(link)
				for _, e in ipairs(PLAN) do if e.link == link and e.p then return e.p, SCAN.taken end end
			end }
		end
	end,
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
		Catalogue = function() end, KeepCatalogue = function() end,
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
		c.priceState = "ready"
		-- as the real plan: with no live look a kind is not posted, a price of the player's or not
		if OPEN and (c.post or c.unpriced) then
			local as = c.id
			if c.bag then as = select(2, WC.Trade.LookKey(c.id, ItemLocation:CreateFromBagAndSlot(c.bag, c.slot))) end
			c.priceState = WC.Trade.Looking(as) and "reading" or WC.Trade.LookFailed(as) and "failed" or WC.Trade.Fresh(as) and "ready" or "unchecked"
			if c.priceState ~= "ready" then
				c.p, c.post, c.unpriced = nil, nil, nil
				c.why = ({ reading = "reading", failed = "no answer", unchecked = "not checked" })[c.priceState]
				c.checking, c.failed, c.unchecked = c.priceState == "reading", c.priceState == "failed", c.priceState == "unchecked"
			end
		end
		if c.unpriced and ASK[c.key] then c.unpriced, c.post, c.why = nil, true, nil end
		if MARKS[c.key] == "hold" and c.post then c.post, c.why, c.held = false, "held by you", true end
		if MARKS[c.key] == "post" and not c.post and not (c.checking or c.failed or c.unchecked) then c.post, c.why = true, nil end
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
		if LOOK and LOOK.id == id then
			if not LOOK.total then
				LOOK.total = 0
				for _, r in ipairs(LOOK.rows) do LOOK.total = LOOK.total + (r.units or 1) end
			end
			return LOOK
		end
		if NOLOOKS and ANSWERED and ANSWERED[id] then return ANSWERED[id] end
		if not NOLOOKS and not seconds then return { id = id, full = true, total = 0, rows = {} } end
	end,
	Look = function(id, done, key)
		LOOKING = key and WC.Trade.As(key) or id
		ASKED_LOOKS[#ASKED_LOOKS + 1] = LOOKING
		-- an answered look is fresh, as the read model keeps it (ANSWERED: reset with NOLOOKS)
		LOOK_ANSWER = function()
			if NOLOOKS and ANSWERED then ANSWERED[LOOKING] = { id = LOOKING, full = true, total = 0, rows = {} } end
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
