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
local function ago(t) return t and WC.Style.Ago(t) or "never read" end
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
-- would freeze): { [id] = { id, up (units listed), low (cheapest each), class, sub, name, words } }
-- and the measures read with it, evidence per item (Market.Evidence: normal, perDay). cat.done once
-- built. An item's name (and its words, AuctionBuy.Words, what Find matches) is the game's: most of
-- a read's items are not in the client's cache (5,388 of 7,115 on 2026-12-05), so each is asked
-- once as the catalogue is built and filled in as it arrives (ITEM_DATA_LOAD_RESULT); cat.unnamed
-- holds those still coming, cat.unloadable those the game said it cannot load, cat.named every named
-- item's ID in the order it became one (what Find matches among). Find never asks the game per
-- letter: it matched only the names cached at that moment, a different subset each time.
local cat = { at = nil, items = {}, order = {}, done = false, n = 0, unnamed = {}, waiting = 0, unloadable = 0, named = {}, version = 0 }
X.cat = cat
local function named(it, name)
	it.name, it.words = name, B.Words(name)
	cat.named[#cat.named + 1] = it.id
end
local names = CreateFrame("Frame")
names:RegisterEvent("ITEM_DATA_LOAD_RESULT")
names:SetScript("OnEvent", function(_, _, id, success)
	if not cat.unnamed[id] then return end
	local it = cat.items[id]
	local name = C_Item.GetItemInfo(id)
	if name then named(it, name)
	elseif success then return -- loaded but not yet readable: the game says again
	else cat.unloadable = cat.unloadable + 1 end
	cat.unnamed[id], cat.waiting = nil, cat.waiting - 1
	if X.query ~= "" and X.tool then X.tool:Later() end
end)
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
	cat.unnamed, cat.waiting, cat.unloadable, cat.named, cat.version = {}, 0, 0, {}, cat.version + 1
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
			local it = { id = id, up = up, low = low, class = class, sub = sub,
				normal = ev and ev.normal, perDay = ev and ev.perDay }
			cat.items[id] = it
			cat.order[#cat.order + 1] = id
			local name = C_Item.GetItemInfo(id)
			if name then named(it, name)
			else
				cat.unnamed[id], cat.waiting = true, cat.waiting + 1
				C_Item.RequestLoadItemDataByID(id)
			end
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

-- A list of items (Find, a shelf, under usual, most sold, all recent): its rows, each an item to buy,
-- its name the catalogue's when it has one (asked of the game only for a row made, never for a list)
local function itemRow(id, detail, right, place)
	local it = cat.items[id]
	return { key = "item:" .. id, name = (it and it.name) or itemName(id) or WAIT, detail = detail,
		right = right, icon = itemIcon(id), go = X.BuyPlace(id), from = place }
end
local MAX = 100 -- rows a list shows: the first hundred in its order, the only ones made
-- the read being built, as a bar under the band
local function progress()
	local n, total = X.Reading()
	-- no bar before its first step: an empty "0 of N" read as stuck (visual critique r3)
	if n and n > 0 then return n, total, ("%s of %s"):format(WC.Style.Count(n), WC.Style.Count(total)) end
end
-- the newest read's age, said once ("56 min ago"; "never read")
local function readAge()
	local scan = Mk().Latest(house())
	return scan and ago(scan.taken) or "never read"
end
local function listPlace(id, title, set)
	return { id = id, title = title, head = function() return money(GetMoney()), readAge() end, progress = progress,
	items = function()
		if X.Reading() then return {} end
		local out = {}
		for _, row in ipairs(set()) do
			if #out >= MAX then break end
			out[#out + 1] = row
		end
		return out
	end, empty = "No matches", panel = function(tool, item)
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
-- One box for every row of the tab that is typed into (Find's words, a Sell page's price and
-- quantity): X.Type(tool, key, text, change) lays it over the row whose key that is, holding text;
-- change(text) at each letter; a fifth argument, cell(row) -> a money field's cell, lays it over
-- that cell instead (the coin being typed). X.CanType() whether anything can type now.
X.query = ""
local typing -- { key, change } while the box is over a row
-- the box is the shared field box (Style.FieldBox: no art of its own, in place of the row's word;
-- InputBoxTemplate's border sat inside the field over its hint, "[earch", 2026-12-05)
local box = WC.Style.FieldBox("WowCompanionAuctionFindBox")
box:SetMaxLetters(60)
X.box = box
local function letGo()
	if not box:IsShown() then return end
	box:ClearFocus()
	box:Hide()
	if X.tool then X.tool:Later() end
end
box:SetScript("OnTextChanged", function(self)
	if not (self:IsShown() and typing) then return end
	typing.change((self:GetText() or ""):match("^%s*(.-)%s*$"))
	if X.tool then X.tool:Later() end
end)
box:SetScript("OnEnterPressed", letGo)
box:SetScript("OnEscapePressed", letGo)
box:HookScript("OnEditFocusLost", letGo)
-- the box lives while its row does: the row gone from the screen (the window closed, another tab
-- or place, the row scrolled or redrawn as another, a fight's hide) lets it go, asked each frame
-- the box is shown (it stood alone over the world when the window closed, 2026-12-05)
box:SetScript("OnUpdate", function()
	local row = X.boxRow
	if not (typing and row and row:IsVisible() and row.entry and row.entry.key == typing.key) then letGo() end
end)
if SimpleControllerKeyboard and SimpleControllerKeyboard.OnClosed then
	SimpleControllerKeyboard.OnClosed(function(served) if served == box then letGo() end end)
end
-- typing is possible: the keys with the mouse, the keyboard addon with the pad; never in a fight
local function canType() return not InCombatLockdown() and (WC.Mouse() or SimpleControllerKeyboard ~= nil) end
X.CanType = canType
function X.Type(tool, key, text, change, cell)
	if not canType() or box:IsShown() then return end
	local row
	for _, r in ipairs(tool.list.rows) do if r:IsShown() and r.entry and r.entry.key == key then row = r end end
	if not row then return end
	typing = { key = key, change = change }
	local w = WC.Companion and WC.Companion.window and WC.Companion.window()
	if w then
		box:SetScale(w:GetEffectiveScale() / UIParent:GetEffectiveScale())
		box:SetFrameStrata(w:GetFrameStrata())
		box:SetFrameLevel(w:GetFrameLevel() + 40)
	end
	local over = cell and cell(row)
	if over then box:OverCell(over) else box:Over(row, row.text, 40) end
	X.boxRow = row
	box:SetText(text)
	box:Show()
	box:SetFocus()
	box:SetCursorPosition(#text)
end
local function focus(tool) X.Type(tool, "find", X.query, function(text) X.query = text end) end
-- The read's named items the words match, in AuctionBuy's order: the first MAX as rows, and how many
-- match in all. Matched a slice a frame (a job, the finder below; a first letter matches most of a
-- read: 7,000 matched in one frame were 9 to 20 ms a letter), the rows of the last words shown whole
-- until the new ones are done, the page drawn again then. Its work is bounded by what changed: words
-- that only narrow the last ones (B.Narrows: a letter or a word more) are matched among the last
-- matches and the items named since (cat.named past shown.n), never the whole read again; the first
-- MAX kept in a bounded heap as they match (B.Before's worst at its root), never a sort of every match.
local shown = { version = -1, words = {}, query = nil, ids = nil, n = 0, rows = {}, total = 0 }
local job
local function worse(a, b) return B.Before(b, a) end
local function keep(h, rec)
	if #h < MAX then
		h[#h + 1] = rec
		local i = #h
		while i > 1 do
			local p = math.floor(i / 2)
			if not worse(h[i], h[p]) then break end
			h[p], h[i] = h[i], h[p]
			i = p
		end
	elseif B.Before(rec, h[1]) then
		h[1] = rec
		local i, n = 1, #h
		while true do
			local l, r, w = 2 * i, 2 * i + 1, i
			if l <= n and worse(h[l], h[w]) then w = l end
			if r <= n and worse(h[r], h[w]) then w = r end
			if w == i then break end
			h[w], h[i] = h[i], h[w]
			i = w
		end
	end
end
local finder = CreateFrame("Frame")
finder:Hide()
finder:SetScript("OnUpdate", function(self)
	local j = job
	if not j then return self:Hide() end
	local t0, list, q, heap, probe = debugprofilestop(), j.list, j.words, j.heap, j.probe
	while j.i <= #list and debugprofilestop() - t0 < BUDGET do
		local id = list[j.i]
		j.i = j.i + 1
		local it = cat.items[id]
		local m = it and it.words and B.Match(it.words, q)
		if m then
			j.ids[#j.ids + 1] = id
			-- weighed against the heap's worst in one reused record, a new one made only when kept
			probe.id, probe.name, probe.match, probe.perDay = id, it.name, m, it.perDay or 0
			if #heap < MAX or B.Before(probe, heap[1]) then
				keep(heap, { id = id, name = it.name, match = m, perDay = probe.perDay, it = it })
			end
		end
	end
	if j.i <= #list then return end
	table.sort(heap, B.Before)
	local rows = {}
	for _, f in ipairs(heap) do
		rows[#rows + 1] = itemRow(f.id, ("%s up"):format(WC.Style.Count(f.it.up)), money(f.it.low))
	end
	shown.version, shown.words, shown.query, shown.ids, shown.n = j.version, q, j.query, j.ids, j.n
	shown.rows, shown.total = rows, #j.ids
	job = nil
	self:Hide()
	if X.tool then X.tool:Later() end
end)
-- the rows for the words typed (those shown until the new ones are matched), their count, and
-- whether the words' own are still being matched
local function matches()
	local all = cat.named
	if shown.query == X.query and shown.version == cat.version and shown.n == #all then return shown.rows, shown.total, false end
	-- a job under way for these words runs to its end: names arriving meanwhile are the next one's
	if not (job and job.query == X.query and job.version == cat.version) then
		local q = B.Words(X.query)
		local list = {}
		if shown.ids and shown.version == cat.version and B.Narrows(shown.words, q) then
			for _, id in ipairs(shown.ids) do list[#list + 1] = id end
			for i = shown.n + 1, #all do list[#list + 1] = all[i] end
		else
			for i = 1, #all do list[i] = all[i] end
		end
		job = { query = X.query, words = q, version = cat.version, n = #all, list = list, i = 1, ids = {}, heap = {}, probe = {} }
		finder:Show()
	end
	return shown.rows, shown.total, true
end
local underPlace = listPlace("under", "Under usual", function()
	local found = {}
	for _, id in ipairs(cat.order) do
		local it = cat.items[id]
		if it.normal and it.low and it.low < it.normal then found[#found + 1] = it end
	end
	table.sort(found, function(a, b) return a.low / a.normal < b.low / b.normal end)
	local out = {}
	for i = 1, math.min(#found, MAX) do
		local it = found[i]
		out[#out + 1] = itemRow(it.id, ("usual %s"):format(money(it.normal)), money(it.low))
	end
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
	for i = 1, math.min(#found, MAX) do
		local it = found[i]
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
				table.sort(found, function(a, b)
					if (a.name or "~") ~= (b.name or "~") then return (a.name or "~") < (b.name or "~") end
					return a.id < b.id
				end)
				local rows = {}
				for i = 1, math.min(#found, MAX) do
					local it = found[i]
					rows[#rows + 1] = itemRow(it.id, ("%s up"):format(WC.Style.Count(it.up)), money(it.low))
				end
				return rows
			end) }
	end
	return out
end)


-- An item's picture: its chart over the read's top rungs
function X.Preview(tool, id)
	if not id then return tool:Lines({}) end
	local h = house()
	local reads = {}
	for _, r in ipairs(Mk().Series(h, id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
	tool:ShowChart(#reads > 0)
	if #reads > 0 then
		tool.chart:Plot(reads, nil, nil, 14 * 86400, time(), false)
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
	if e and e.perDay and e.perDay > 0 then lines[#lines + 1] = { text = "Leaving a day", value = WC.Style.Count(e.perDay) } end
	local have = C_Item.GetItemCount(id, true)
	if have > 0 then lines[#lines + 1] = { text = "You have", value = WC.Style.Count(have) } end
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
	local since = time() -- the page's own purchases are those from its opening on
	local place = { id = "buy:" .. id, title = itemName(id) or WAIT, upDown = "Through",
		enter = function()
			since = time()
			remember(id)
		end,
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
		return gold, ago(scan and scan.taken)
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
			-- an exact number: triangle types it on the rung under the cursor
			if canType() then
				row.more = { words = "Type", fn = function()
					X.Type(tool, row.key, "", function(text)
						local n = tonumber(text)
						if not (n and n >= 1) then return end
						-- the cursor goes to the rung that many reach: the cursor's rung is what is bought through
						sel = B.ForUnits(rungs, math.floor(n), last)
						tool.chosen = "rung:" .. sel.r
					end)
				end }
			end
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
			rows[#rows + 1] = { key = "plan-stops", name = "Plan's limit", dim = true }
		elseif l and l.full == false then
			-- the house has dearer rungs than were read (Trade.lua reads a few batches)
			rows[#rows + 1] = { key = "more-up", name = "More up", dim = true,
				right = l.total and WC.Style.Count(l.total) or nil }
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
			tool.chart:Plot(reads, item and item.listing and item.listing.each or at and at.each or nil, nil, 14 * 86400, time(), false)
		end
		if item and item.listing then
			local r = item.listing
			local diffs, worn = against(r.link)
			lines[#lines + 1] = { text = r.link or itemName(id) or WAIT, kind = "title" }
			if isGear(id) then
				lines[#lines + 1] = { text = worn and ("Against worn: " .. (#diffs > 0 and table.concat(diffs, ", ") or "the same"))
					or "Nothing worn in its slot" }
			end
			lines[#lines + 1] = { text = "Buyout", value = money(r.each) }
			if r.bid then lines[#lines + 1] = { text = "Bid", value = money(r.bid) } end
			if (r.units or 1) > 1 then lines[#lines + 1] = { text = "Alike", value = WC.Style.Count(r.units) } end
			local band = r.left and _G["AUCTION_TIME_LEFT" .. (r.left + 1)]
			if band then lines[#lines + 1] = { text = "Left", value = band } end
			if r.owner then
				lines[#lines + 1] = { text = "Seller", value = (r.owners or 1) > 1 and ("%s +%d"):format(r.owner, r.owners - 1) or r.owner }
			end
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
			if opts.limit then lines[#lines + 1] = { text = ("Plan: %d"):format(opts.units or 0), value = "under " .. money(opts.limit) } end
		end
		if place.quoted and C_AuctionHouse.GetQuoteDurationRemaining then
			lines[#lines + 1] = { text = "Price held", value = ("%d s"):format(C_AuctionHouse.GetQuoteDurationRemaining()) }
		end
		-- what was bought here since the page opened: the purchase's own answer, on the page
		local units, paid = 0, 0
		local record = T().Record()
		for i = #record, 1, -1 do
			local t = record[i]
			if t.at < since then break end
			if t.ev == "bought" and t.id == id then units, paid = units + (t.units or 1), paid + (t.total or 0) end
		end
		if units > 0 then lines[#lines + 1] = { text = ("Bought %d"):format(units), value = money(paid), kind = "good" } end
		local refused = T().Refusal()
		if refused and refused.id == id and refused.at and time() - refused.at < 60 then
			lines[#lines + 1] = { text = B.Refused(refused.err, REFUSED_NAMES), kind = "bad" }
		end
		tool:Lines(lines)
	end
	return place
end

X.offered, X.wanted = offered, wanted -- the Counter's Buying door says them beside it
-- The Buying front ----------------------------------------------------------------------------------
X.front = { id = "buying", title = "Buying", layout = "full", empty = "never read",
	head = function() return money(GetMoney()), readAge() end, progress = progress,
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
	-- the names the game has still to send, what Find cannot match yet, said on the field
	out[#out + 1] = { key = "find", name = X.query ~= "" and X.query or "Search", dim = X.query == "", field = true,
		right = cat.waiting > 0 and ("%s unnamed"):format(WC.Style.Count(cat.waiting)) or nil,
		press = canType() and { words = "Search", fn = function() focus(tool) end } or nil }
	if X.query ~= "" then
		if X.Reading() then return out end
		local found, total = matches()
		for i, row in ipairs(found) do
			row.label = i == 1 and ("%s FOUND"):format(WC.Style.Count(total)) or nil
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
	out[#out + 1] = { key = "shelves", name = "Shelves", go = shelvesPlace, label = "THE HOUSE",
		icon = [[Interface\Icons\INV_Misc_Bag_10]] }
	out[#out + 1] = { key = "under", name = "Under usual", go = underPlace,
		icon = [[Interface\Icons\INV_Misc_Coin_02]] }
	out[#out + 1] = { key = "sold", name = "Most sold", go = soldPlace,
		icon = [[Interface\Icons\INV_Scroll_03]] }
	-- what was bought this visit: rows as the rest are, each the door to its item
	local got = boughtThisVisit()
	for i = 1, math.min(8, #got) do
		local t = got[i]
		out[#out + 1] = { key = "bought:" .. i, name = ("%s x%d"):format(itemName(t.id) or WAIT, t.units or 1), right = money(t.total),
			icon = itemIcon(t.id), go = X.BuyPlace(t.id), label = i == 1 and "BOUGHT THIS VISIT" or nil }
	end
	return out
end
-- the purchase's answers and the house's reads redraw the page in view
local M = WC.Module("AuctionBuying")
M:On("AH_BUY", function() if X.tool then X.tool:Later() end end)
M:On("AUCTION_PLAN_CHANGED", function() if X.tool then X.tool:Later() end end)
M:On("MARKET_SCAN", function() startCatalogue() end)
