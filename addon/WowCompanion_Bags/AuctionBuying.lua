-- The Counter's Buying door and what it leads to (player/research/ah-browse-buy-design-2026-12-04.md):
-- find from what was read, buy from what is live. Its places are pushed on the Auction tab's stack
-- (AuctionCounter.lua, WC.ToolPage): the front (Find, offered by the fund, wanted, recent, the house's
-- shelves, under usual, most sold, bought this visit), a list of items, and one item's Buy page: a
-- commodity's ladder (up and down buy through a rung, left and right trim one unit; Price n, then
-- Buy n for <the house's sum>) or an item's listings (Take, then Buy for <sum>). The rules are
-- AuctionBuy.lua's (pure); every spend is the player's press through Market's one purchase path
-- (Trade.lua's PurchaseModel: one purchase open, never sent twice, never past the gold).
-- Away from the house every screen is the same and read-only.
local B = WC.AuctionBuy
local X = {}
WC.AuctionBuying = X

local function T() return WC.Trade end
local function Mk() return WC.Market end
local function money(c) return WC.AuctionMoney(c or 0) end
local function ago(t)
	if not t then return "never read" end
	local s = time() - t
	if s < 90 then return "just now" end
	if s < 5400 then return ("%d min ago"):format(math.floor(s / 60 + 0.5)) end
	if s < 172800 then return ("%d h ago"):format(math.floor(s / 3600 + 0.5)) end
	return ("%d days ago"):format(math.floor(s / 86400 + 0.5))
end
X.ago = ago
local function house() return Mk().Open() or Mk().Home() end
local function open() return Mk().Open() ~= nil end
-- an item's name, asked of the game when it has not sent it yet (the page draws again as it arrives)
local function itemName(id)
	local name = C_Item.GetItemInfo(id)
	if not name and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
	return name
end
local WAIT = "..." -- a name the game has not sent yet
X.itemName, X.WAIT = itemName, WAIT
local function itemIcon(id) return C_Item.GetItemIconByID(id) end

-- The catalogue of the house's newest read, built a slice a frame (thousands of items: one frame
-- would freeze): { [id] = { id, up (units listed), low (cheapest each), class, sub } } and the
-- measures read with it, evidence per item (Market.Evidence: normal, perDay). cat.done once built.
local cat = { at = nil, items = {}, order = {}, done = false, n = 0 }
X.cat = cat
local builder = CreateFrame("Frame")
builder:Hide()
local BUDGET = 3 -- milliseconds a frame
local pending -- the read being built: { scan, ids, i }
local function startCatalogue()
	local h = house()
	local scan = h and Mk().Latest(h)
	if not scan then cat.done, cat.at = true, nil return end
	if cat.at == scan.taken and (cat.done or pending) then return end
	cat.at, cat.done, cat.items, cat.order, cat.n = scan.taken, false, {}, {}, 0
	local ids = {}
	for id in pairs(scan.items) do ids[#ids + 1] = id end
	table.sort(ids)
	pending = { scan = scan, ids = ids, i = 1, h = h }
	builder:Show()
end
builder:SetScript("OnUpdate", function(self)
	local p = pending
	if not p then return self:Hide() end
	if InCombatLockdown() then return end -- a fight's frames are the player's: it waits
	local t0 = debugprofilestop()
	while p.i <= #p.ids and debugprofilestop() - t0 < BUDGET do
		local id = p.ids[p.i]
		local up, low = 0, nil
		for count, buyout in (p.scan.items[id] or ""):gmatch("([^,;]+),([^,;]+),[^;]*") do
			count, buyout = tonumber(count), tonumber(buyout)
			if count and buyout and count > 0 and buyout > 0 then
				up = up + count
				local each = math.floor(buyout / count)
				if not low or each < low then low = each end
			end
		end
		if up > 0 then
			local _, _, _, _, _, class, sub = C_Item.GetItemInfoInstant(id)
			local ev = Mk().Evidence(p.h, id)
			cat.items[id] = { id = id, up = up, low = low, class = class, sub = sub,
				normal = ev and ev.normal, perDay = ev and ev.perDay }
			cat.order[#cat.order + 1] = id
		end
		p.i = p.i + 1
		cat.n = p.i - 1
	end
	if p.i > #p.ids then
		pending, cat.done = nil, true
		self:Hide()
		WC.Send("AUCTION_PLAN_CHANGED")
	end
end)
-- built ahead, so Find and the lists are ready when opened: once the world is entered and at each
-- scan kept (a page that opens while it builds shows the bar)
local warm = CreateFrame("Frame")
warm:RegisterEvent("PLAYER_ENTERING_WORLD")
warm:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_ENTERING_WORLD")
	startCatalogue()
end)
function X.Reading()
	startCatalogue()
	if cat.done then return nil end
	return cat.n, pending and #pending.ids or 0
end

-- what was bought this visit (the trade record's, since the house last opened), newest first
local visitAt = 0
local ev = CreateFrame("Frame")
ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:SetScript("OnEvent", function() visitAt = time() end)
local function boughtThisVisit()
	local out = {}
	local list = T().Record()
	for i = #list, 1, -1 do
		local t = list[i]
		if t.at < visitAt then break end
		if t.ev == "bought" then out[#out + 1] = t end
	end
	return out
end

-- the items whose Buy page was last opened, newest first (derived from what the player did; never
-- added to by hand: no favourites)
local function recent()
	WowCompanionBagsDB.recent = WowCompanionBagsDB.recent or {}
	return WowCompanionBagsDB.recent
end
local function remember(id)
	local r = recent()
	for i = #r, 1, -1 do if r[i] == id then table.remove(r, i) end end
	table.insert(r, 1, id)
	for i = #r, 15, -1 do r[i] = nil end
end

-- the fund's open plans with room left: offered (the fund's own gold; its buys must fit its plan)
local function offered()
	local out = {}
	local fund = T().Fund()
	if not fund or fund ~= T().Me() then return out end
	for _, p in ipairs(WC.TradeLedger.Positions(T().Record())) do
		local room = (p.plan.units or 0) - ((p.facts and p.facts.bought) or 0)
		if not p.closed and room > 0 and p.plan.limit then
			out[#out + 1] = { id = p.id, units = room, limit = p.plan.limit, target = p.plan.target, why = p.why }
		end
	end
	return out
end
-- every open errand that is a purchase, with what is left of it (the shopping list)
local function wanted()
	local out = {}
	local E = WC.Errands
	if not E then return out end
	for _, e in ipairs(E.List()) do
		local b = e.done and e.done.bought
		if b and b.item then
			local left = (b.count or 1) - (E.BoughtOf and E.BoughtOf(b) or 0)
			if left > 0 then out[#out + 1] = { id = b.item, units = left, text = e.plan or e.text } end
		end
	end
	return out
end

-- A list of items (Find, a shelf, under usual, most sold, all recent): its rows, each an item to buy
local function itemRow(id, detail, right, place)
	return { key = "item:" .. id, name = itemName(id) or WAIT, detail = detail,
		right = right, icon = itemIcon(id), go = X.BuyPlace(id), from = place }
end
local MAX = 100 -- rows a list shows: the first hundred in its order
-- the read being built, as a bar under the band
local function progress()
	local n, total = X.Reading()
	-- no bar before its first step: an empty "0 of N" read as stuck (visual critique r3)
	if n and n > 0 then return n, total, ("Reading the house's scan: %s of %s"):format(WC.Style.Count(n), WC.Style.Count(total)) end
end
local function away() if not open() then return "Away from the house: read-only, every sum what it would be" end end
-- the newest read's age, said once ("read 56 min ago"; "never read")
local function readAge()
	local scan = Mk().Latest(house())
	return scan and ("read " .. ago(scan.taken)) or "never read"
end
local function listPlace(id, title, set)
	return { id = id, title = title, head = readAge, progress = progress,
	items = function()
		if X.Reading() then return {} end
		local out = {}
		for _, row in ipairs(set()) do
			if #out >= MAX then break end
			out[#out + 1] = row
		end
		return out
	end, empty = "Nothing in the house's read matches.", panel = function(tool, item)
		X.Preview(tool, item and item.key and tonumber(item.key:match("^item:(%d+)$")))
	end }
end

-- The search: the front's first row is a field, and cross makes it a box in place (UIParent's, laid
-- over the row, never a child of the protected window: Simple Controller: Keyboard refuses a box
-- inside a protected frame, and names this one safe). Cross focuses it, nothing more: the player
-- types with what types into a focused box (the keyboard addon's own key, or the keys). Each letter
-- puts the read's named items it matches (exact word starts, AuctionBuy.Match) in the front's rows
-- under the field, on the same page; circle clears the words, the front's own rows back. The box
-- lets go of the focus at Enter, Escape, a click away, or the keyboard addon closing on it (a
-- focused box keeps the pad's buttons).
X.query = ""
local box = CreateFrame("EditBox", "WowCompanionAuctionFindBox", UIParent, "InputBoxTemplate")
box:SetAutoFocus(false)
box:SetMaxLetters(60)
box:Hide()
X.box = box
local function letGo()
	if not box:IsShown() then return end
	box:ClearFocus()
	box:Hide()
	if X.tool then X.tool:Later() end
end
box:SetScript("OnTextChanged", function(self)
	if not self:IsShown() then return end
	X.query = (self:GetText() or ""):match("^%s*(.-)%s*$")
	if X.tool then X.tool:Later() end
end)
box:SetScript("OnEnterPressed", letGo)
box:SetScript("OnEscapePressed", letGo)
box:HookScript("OnEditFocusLost", letGo)
if SimpleControllerKeyboard and SimpleControllerKeyboard.OnClosed then
	SimpleControllerKeyboard.OnClosed(function(served) if served == box then letGo() end end)
end
-- typing is possible: the keys with the mouse, the keyboard addon with the pad; never in a fight
local function canType() return not InCombatLockdown() and (WC.Mouse() or SimpleControllerKeyboard ~= nil) end
local function focus(tool)
	if not canType() or box:IsShown() then return end
	local row
	for _, r in ipairs(tool.list.rows) do if r:IsShown() and r.entry and r.entry.key == "find" then row = r end end
	if not row then return end
	local w = WC.Companion and WC.Companion.window and WC.Companion.window()
	if w then
		box:SetScale(w:GetEffectiveScale() / UIParent:GetEffectiveScale())
		box:SetFrameStrata(w:GetFrameStrata())
		box:SetFrameLevel(w:GetFrameLevel() + 40)
	end
	box:ClearAllPoints()
	box:SetPoint("LEFT", row, "LEFT", 14, 0)
	box:SetPoint("RIGHT", row, "RIGHT", -40, 0)
	box:SetHeight(22)
	box:SetText(X.query)
	box:Show()
	box:SetFocus()
	box:SetCursorPosition(#X.query)
end
-- the read's named items the words match, in AuctionBuy's order, as rows
local function matches()
	local q, found = X.query, {}
	for _, id in ipairs(cat.order) do
		local it = cat.items[id]
		local name = itemName(id)
		local m = name and B.Match(name, q)
		if m then found[#found + 1] = { id = id, name = name, match = m, perDay = it.perDay or 0, it = it } end
	end
	table.sort(found, B.Before)
	local out = {}
	for _, f in ipairs(found) do
		if #out >= MAX then break end
		out[#out + 1] = itemRow(f.id, ("%s up"):format(WC.Style.Count(f.it.up)), money(f.it.low))
	end
	return out
end
local underPlace = listPlace("under", "Under usual", function()
	local found = {}
	for _, id in ipairs(cat.order) do
		local it = cat.items[id]
		if it.normal and it.low and it.low < it.normal then found[#found + 1] = it end
	end
	table.sort(found, function(a, b) return a.low / a.normal < b.low / b.normal end)
	local out = {}
	for _, it in ipairs(found) do out[#out + 1] = itemRow(it.id, ("usual %s"):format(money(it.normal)), money(it.low)) end
	return out
end)
local soldPlace = listPlace("sold", "Most sold", function()
	local found = {}
	for _, id in ipairs(cat.order) do
		local it = cat.items[id]
		if (it.perDay or 0) > 0 then found[#found + 1] = it end
	end
	table.sort(found, function(a, b) return a.perDay > b.perDay end)
	local out = {}
	for _, it in ipairs(found) do
		out[#out + 1] = itemRow(it.id, ("about %s a day"):format(WC.Style.Count(it.perDay)), money(it.low))
	end
	return out
end)
local recentPlace = listPlace("recent", "Recent", function()
	local out = {}
	for _, id in ipairs(recent()) do
		local it = cat.items[id]
		out[#out + 1] = itemRow(id, it and ("%s up"):format(WC.Style.Count(it.up)) or "none up at the read",
			it and money(it.low) or nil)
	end
	return out
end)
-- the shelves: Blizzard's item classes, in its order; a shelf opens its items as a list
local function shelfName(class) return (C_Item.GetItemClassInfo and C_Item.GetItemClassInfo(class)) or ("Class " .. class) end
local shelvesPlace = listPlace("shelves", "Shelves", function()
	local count = {}
	for _, id in ipairs(cat.order) do
		local c = cat.items[id].class
		if c then count[c] = (count[c] or 0) + 1 end
	end
	local classes = {}
	for c in pairs(count) do classes[#classes + 1] = c end
	table.sort(classes, B.ShelfOrder)
	local out = {}
	for _, c in ipairs(classes) do
		local name = shelfName(c)
		out[#out + 1] = { key = "shelf:" .. c, name = name, right = WC.Style.Count(count[c]),
			go = listPlace("shelf:" .. c, name, function()
				local found = {}
				for _, id in ipairs(cat.order) do
					local it = cat.items[id]
					if it.class == c then found[#found + 1] = it end
				end
				table.sort(found, function(a, b) return (itemName(a.id) or "~") < (itemName(b.id) or "~") end)
				local rows = {}
				for _, it in ipairs(found) do rows[#rows + 1] = itemRow(it.id, ("%s up"):format(WC.Style.Count(it.up)), money(it.low)) end
				return rows
			end) }
	end
	return out
end)
shelvesPlace.panel = function(tool, item)
	tool:Lines({ { text = item and ("Opens the %s the read holds."):format(item.name) or "", kind = "dim" } })
end

-- An item's picture: its chart over the read's top rungs
function X.Preview(tool, id)
	if not id then return tool:Lines({}) end
	local h = house()
	local reads = {}
	for _, r in ipairs(Mk().Series(h, id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
	tool:ShowChart(#reads > 0)
	if #reads > 0 then
		tool.chart:Plot(reads, nil)
		tool.chart:Range(14 * 86400, time(), false)
	end
	local scan = Mk().Latest(h)
	local rungs = B.FromScan(scan and scan.items[id])
	local lines = { { text = itemName(id) or WAIT, kind = "title" } }
	for i = 1, math.min(3, #rungs) do
		lines[#lines + 1] = { text = ("%s   x%s"):format(money(rungs[i].each), WC.Style.Count(rungs[i].count)) }
	end
	if #rungs > 3 then lines[#lines + 1] = { text = ("%d more prices"):format(#rungs - 3), kind = "dim" } end
	local e = Mk().Evidence(h, id)
	if e and e.normal then lines[#lines + 1] = { text = "Usual", value = money(e.normal) } end
	if e and e.perDay and e.perDay > 0 then lines[#lines + 1] = { text = ("Leaves about %s a day"):format(WC.Style.Count(e.perDay)) } end
	local have = C_Item.GetItemCount(id, true)
	if have > 0 then lines[#lines + 1] = { text = ("%s in your bags and bank"):format(WC.Style.Count(have)) } end
	lines[#lines + 1] = { text = ("Read %s"):format(ago(scan and scan.taken)), kind = "dim" }
	tool:Lines(lines)
end

-- One item's Buy page ---------------------------------------------------------------------------
-- The ladder or the listings: live when a look at the house answered in the last minute, else the
-- read's (dimmed, its age said). opts: { units (opened at that many), limit (a plan's: the ladder
-- stops there, the fund's gold) }
local looking = {} -- id -> true while a look is out
local function live(id)
	local l = open() and T().Fresh(id, 60)
	if l then return l end
	if open() and not looking[id] then
		looking[id] = true
		T().Look(id, function()
			looking[id] = nil
			if X.tool then X.tool:Later() end
		end)
	end
end
local function isGear(id)
	local _, _, _, _, _, class = C_Item.GetItemInfoInstant(id)
	return class == Enum.ItemClass.Weapon or class == Enum.ItemClass.Armor
end

-- what a listing changes against what is worn in its slot, in stat words
local function against(link)
	local out = {}
	local slot = link and C_Item.GetItemInventoryTypeByID and C_Item.GetItemInventoryTypeByID(link)
	local worn = slot and GetInventoryItemLink("player", ({ [1] = 1, [2] = 2, [3] = 3, [5] = 5, [6] = 6, [7] = 7, [8] = 8,
		[9] = 9, [10] = 10, [16] = 15, [20] = 5 })[slot] or 0)
	local a = link and C_Item.GetItemStats(link) or {}
	local b = worn and C_Item.GetItemStats(worn) or {}
	local keys = {}
	for k in pairs(a) do keys[k] = true end
	for k in pairs(b) do keys[k] = true end
	for k in pairs(keys) do
		local diff = (a[k] or 0) - (b[k] or 0)
		if diff ~= 0 then out[#out + 1] = ("%+d %s"):format(diff, _G[k] or k) end
	end
	table.sort(out)
	return out, worn
end

local MINE, BRONZE = WC.Style.GOLD, WC.Style.BRONZE_LIT -- yours; a rung bought through
local REFUSED_NAMES = {}
for k, v in pairs(Enum.AuctionHouseError or {}) do REFUSED_NAMES[v] = k end

function X.BuyPlace(id, opts)
	opts = opts or {}
	local sel -- the commodity's choice { r, k }
	local taken -- the item listing taken: { auctionID, each }
	local place = { id = "buy:" .. id, title = itemName(id) or WAIT, enter = function() remember(id) end, note = away, upDown = "Through",
		icon = function() return itemIcon(id) end }
	local function leave()
		local p = T().Pending()
		if p and p.id == id and p.state ~= "sent" then T().CancelPurchase("left") end
		taken = nil
	end
	place.leave, place.hidden = leave, leave
	local function state()
		local l = live(id)
		local scan = Mk().Latest(house())
		return l, scan
	end
	place.head = function()
		local l, scan = state()
		local gold = money(GetMoney())
		if l then return ("live   %s"):format(gold) end
		return ("read %s   %s"):format(ago(scan and scan.taken), gold)
	end
	place.items = function(tool)
		local l, scan = state()
		place.title = itemName(id) or place.title
		local gear = (l and not l.commodity) or (not l and isGear(id))
		if gear then
			local rows = {}
			for i, r in ipairs(l and l.rows or {}) do
				local mine = r.mine and "yours" or nil
				rows[#rows + 1] = { key = "listing:" .. (r.auctionID or i), name = money(r.each), detail = mine or r.link,
					listing = r, label = i == 1 and "BUYOUT" or nil }
			end
			if not l then
				for i, v in ipairs(B.Versions(scan and scan.items[id])) do
					rows[#rows + 1] = { key = "version:" .. i, name = money(v.cheapest), detail = ("%d up at the read, %s"):format(v.count,
						v.bonus == "" and "plain" or "a version"), label = i == 1 and ("ON THE HOUSE  " .. ago(scan and scan.taken)) or nil, dim = true }
				end
			end
			for _, r in ipairs(rows) do
				local lr = r.listing
				if lr and not lr.mine and lr.auctionID and open() then
					local can = GetMoney() >= lr.each
					if taken and taken.auctionID == lr.auctionID then
						r.press = { words = ("Buy for %s"):format(money(lr.each)), secure = true, fn = function()
							WCAHBuyListing(lr.auctionID, lr.each, id)
						end }
					elseif can then
						r.press = { words = "Take", fn = function() taken = { auctionID = lr.auctionID, each = lr.each } end }
					end
				end
			end
			rows[#rows + 1] = { key = "about", name = "About " .. (itemName(id) or "this item"), label = "ABOUT",
				press = WC.Companion and WC.Companion.CanOpen and WC.Companion.CanOpen("thing") and { words = "Its page", fn = function()
					WC.Companion.Open("thing", "item:" .. id, { key = "buy:" .. id, tab = "Auction", trail = { "Auction", "Buying" },
						back = function() if X.tool then WC.Companion.ShowTab("Auction") end end })
				end } or nil }
			return rows
		end
		-- a commodity: the ladder
		local rungs = l and B.FromLook(l.rows) or B.FromScan(scan and scan.items[id])
		local last = opts.limit and B.Upto(rungs, opts.limit) or #rungs
		if not sel then sel = B.ForUnits(rungs, opts.units or 1, last) end
		local rows = {}
		local pend = T().Pending()
		local quoted = pend and pend.id == id and pend.state == "priced" and pend.total
		local n, total = B.Sum(rungs, sel)
		local most = 1
		for i = 1, last do most = math.max(most, rungs[i].count) end
		for i = 1, (last > 0 and last or 0) do
			local r = rungs[i]
			local through = sel and i <= sel.r
			local row = { key = "rung:" .. i, name = ("%s   x%s"):format(money(r.each), WC.Style.Count(r.count)), inline = true,
				right = (sel and i == sel.r) and ("<  %d of %d  >"):format(sel.k, r.count) or (r.mine and "yours" or nil),
				bar = r.count / most, mark = r.mine and MINE or through and BRONZE or nil,
				label = i == 1 and "ON THE HOUSE" or nil,
				dim = sel and i > sel.r }
			row.step = function(dir) sel = B.Trim(rungs, sel, dir, last) end
			row.stepWords = "Fewer / more"
			row.onChosen = function() sel = B.Through(rungs, i, last) end
			if open() and l and n > 0 then
				if quoted then
					row.press = { words = ("Buy %d for %s"):format(n, money(quoted)), secure = true,
						fn = function() WCAHPrice(id, n, opts.limit) end }
				elseif total <= GetMoney() and not (pend and pend.state == "sent") then
					row.press = { words = ("Price %d"):format(n), secure = true, fn = function() WCAHPrice(id, n, opts.limit) end }
				end
			end
			rows[i] = row
		end
		if opts.limit and last < #rungs then
			rows[#rows + 1] = { key = "plan-stops", name = "The plan stops here", dim = true }
		end
		rows[#rows + 1] = { key = "about", name = "About " .. (itemName(id) or "this item"), label = "ABOUT",
			press = WC.Companion and WC.Companion.CanOpen and WC.Companion.CanOpen("thing") and { words = "Its page", fn = function()
				WC.Companion.Open("thing", "item:" .. id, { key = "buy:" .. id, tab = "Auction", trail = { "Auction", "Buying" },
					back = function() WC.Companion.ShowTab("Auction") end })
			end } or nil }
		place.rungs, place.sel, place.n, place.total, place.quoted = rungs, sel, n, total, quoted
		return rows
	end
	place.panel = function(tool, item)
		local l = live(id)
		-- the cursor's rung is what is bought through
		if item and item.onChosen and not (place.sel and item.key == "rung:" .. place.sel.r) then
			item.onChosen()
			return tool:Draw()
		end
		local lines = {}
		-- the chart: the item's prices, the price bought through on it
		local reads = {}
		for _, r in ipairs(Mk().Series(house(), id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
		tool:ShowChart(#reads > 0)
		if #reads > 0 then
			local at = place.sel and place.rungs and place.rungs[place.sel.r]
			tool.chart:Plot(reads, item and item.listing and item.listing.each or at and at.each or nil)
			tool.chart:Range(14 * 86400, time(), false)
		end
		if item and item.listing then
			local r = item.listing
			local diffs, worn = against(r.link)
			lines[#lines + 1] = { text = r.link or itemName(id) or WAIT, kind = "title" }
			if isGear(id) then
				lines[#lines + 1] = { text = worn and ("Against what you wear: " .. (#diffs > 0 and table.concat(diffs, ", ") or "the same"))
					or "Nothing worn in its slot" }
			end
			lines[#lines + 1] = { text = "Buyout", value = money(r.each) }
			if r.bid then lines[#lines + 1] = { text = "Bid", value = money(r.bid) } end
			lines[#lines + 1] = { text = "You have", value = money(GetMoney()) }
			if GetMoney() < r.each then lines[#lines + 1] = { text = "Short by", value = money(r.each - GetMoney()), kind = "bad" } end
		elseif place.rungs then
			local n, total = place.n or 0, place.total or 0
			local verb = (open() and l) and "for" or "would be"
			lines[#lines + 1] = { text = ("%d %s"):format(n, verb), value = money(place.quoted or total), kind = "title" }
			if n > 0 then lines[#lines + 1] = { text = "Each", value = money(math.floor((place.quoted or total) / n)) } end
			if place.quoted and place.quoted > total then
				lines[#lines + 1] = { text = ("%s more than shown"):format(money(place.quoted - total)), kind = "bad" }
			end
			local e = Mk().Evidence(house(), id)
			if e and e.normal then lines[#lines + 1] = { text = "Usual", value = money(e.normal) } end
			lines[#lines + 1] = { text = "You have", value = money(GetMoney()) }
			if total > GetMoney() then lines[#lines + 1] = { text = "Short by", value = money(total - GetMoney()), kind = "bad" } end
			if opts.limit then lines[#lines + 1] = { text = ("The plan: up to %d at %s or under"):format(opts.units or 0, money(opts.limit)) } end
		end
		local refused = T().Refusal()
		if refused and refused.id == id and refused.at and time() - refused.at < 60 then
			lines[#lines + 1] = { text = B.Refused(refused.err, REFUSED_NAMES), kind = "bad" }
		end
		tool:Lines(lines)
	end
	return place
end

-- The Buying front ----------------------------------------------------------------------------------
X.front = { id = "buying", title = "Buying", layout = "full", empty = "never read",
	head = function() return ("%s   %s"):format(readAge(), money(GetMoney())) end, progress = progress,
	clear = function(tool)
		if X.query == "" then return end
		return { words = "Clear", fn = function()
			X.query = ""
			box:SetText("")
			tool:Draw()
		end }
	end,
	icon = function() return [[Interface\Icons\INV_Misc_Bag_10]] end }
function X.front.items(tool)
	X.tool = tool
	startCatalogue()
	local out = {}
	out[#out + 1] = { key = "find", name = X.query ~= "" and X.query or "Search", dim = X.query == "", field = true,
		press = canType() and { words = "Search", fn = function() focus(tool) end } or nil }
	if X.query ~= "" then
		if X.Reading() then return out end
		local found = matches()
		for i, row in ipairs(found) do
			row.label = i == 1 and ("%d FOUND"):format(#found) or nil
			out[#out + 1] = row
		end
		return out
	end
	for i, o in ipairs(offered()) do
		out[#out + 1] = { key = "offer:" .. o.id, name = itemName(o.id) or WAIT, detail = ("up to %d at %s"):format(o.units, money(o.limit)),
			icon = itemIcon(o.id), go = X.BuyPlace(o.id, { units = o.units, limit = o.limit }),
			label = i == 1 and "OFFERED BY THE FUND" or nil }
	end
	for i, w in ipairs(wanted()) do
		out[#out + 1] = { key = "want:" .. w.id, name = itemName(w.id) or WAIT, detail = ("%d still wanted, for %s"):format(w.units, w.text),
			icon = itemIcon(w.id), go = X.BuyPlace(w.id, { units = w.units }), label = i == 1 and "WANTED" or nil }
	end
	local r = recent()
	for i = 1, math.min(5, #r) do
		out[#out + 1] = { key = "recent:" .. r[i], name = itemName(r[i]) or WAIT, icon = itemIcon(r[i]),
			go = X.BuyPlace(r[i]), label = i == 1 and "RECENT" or nil }
	end
	if #r > 5 then out[#out + 1] = { key = "recent:all", name = ("All %d recent"):format(#r), go = recentPlace } end
	-- the house's doors, each with an icon so every name starts on one edge
	out[#out + 1] = { key = "shelves", name = "Shelves", detail = "the house's own kinds", go = shelvesPlace, label = "THE HOUSE",
		icon = [[Interface\Icons\INV_Misc_Bag_10]] }
	out[#out + 1] = { key = "under", name = "Under usual", detail = "listed under the price they usually stand at", go = underPlace,
		icon = [[Interface\Icons\INV_Misc_Coin_02]] }
	out[#out + 1] = { key = "sold", name = "Most sold", detail = "by units leaving a day", go = soldPlace,
		icon = [[Interface\Icons\INV_Scroll_03]] }
	return out
end
function X.front.panel(tool, item)
	local lines = {}
	local got = boughtThisVisit()
	lines[#lines + 1] = { text = "BOUGHT THIS VISIT", kind = "head" }
	if #got == 0 then lines[#lines + 1] = { text = "Nothing yet", kind = "dim" } end
	for i = 1, math.min(8, #got) do
		local t = got[i]
		-- a name the game has not sent yet: the icon and the count alone, the name arriving in place
		local name = itemName(t.id)
		lines[#lines + 1] = { text = name and ("%s x%d"):format(name, t.units or 1) or ("x%d"):format(t.units or 1), value = money(t.total), icon = itemIcon(t.id) }
	end
	tool:Lines(lines)
end

-- the purchase's answers and the house's reads redraw the page in view
local M = WC.Module("AuctionBuying")
M:On("AH_BUY", function() if X.tool then X.tool:Later() end end)
M:On("AUCTION_PLAN_CHANGED", function() if X.tool then X.tool:Later() end end)
M:On("MARKET_SCAN", function() startCatalogue() end)
