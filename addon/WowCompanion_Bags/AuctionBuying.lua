-- The Counter's catalogue and item market. Browse reads are built in bounded slices.
-- The pad commits with its existing hold; mouse selection inspects an exact auction,
-- and a separately labelled click accepts only the terms shown. Both use WC.Trade.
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
-- the packed answer (WowCompanion_Items: the game's own, in English) on a client in English
local function packed(id)
	local locale = GetLocale()
	if WowCompanionItems and (locale == "enUS" or locale == "enGB") then return WowCompanionItems.Get(id) end
end
-- an item's name, quality and the level it needs: the game's answer when it holds the item (asked
-- with nothing sent to the server), else the packed one, else what the game says now (its asking the
-- server for it, as an uncached item's GetItemInfo does; nil until it has sent it)
local function nameOf(id)
	if C_Item.IsItemDataCachedByID(id) then
		local name, _, quality, _, level = C_Item.GetItemInfo(id)
		if name then return name, quality, level end
	end
	local name, quality, level = packed(id)
	if name then return name, quality, level end
	local asked, _, askedQuality, _, askedLevel = C_Item.GetItemInfo(id)
	return asked, askedQuality, askedLevel
end
-- an item's name; one the game has not sent is asked for, and the page drawn again when it arrives (a
-- listing's stayed "..." beside its named twin until something else drew the page, 2026-12-05)
local asked = {}
local function itemName(id)
	local name = nameOf(id)
	if not name and C_Item.RequestLoadItemDataByID then
		asked[id] = true
		C_Item.RequestLoadItemDataByID(id)
	end
	return name
end
local WAIT = "..." -- a name the game has not sent yet
X.itemName, X.WAIT = itemName, WAIT
local function itemIcon(id) return C_Item.GetItemIconByID(id) end
-- a gear version's name ("Spinel Ring of the Monkey"; bonus as the reads key it, "" the plain one): the
-- game's for its link, the page drawn again when one it has not sent arrives
local naming = {} -- itemID -> true: a version's name asked of the game
local versionNames = CreateFrame("Frame")
versionNames:RegisterEvent("GET_ITEM_INFO_RECEIVED")
versionNames:SetScript("OnEvent", function(_, _, id)
	if naming[id] then
		naming[id] = nil
		if X.tool then X.tool:Later() end
	end
end)
function X.VersionName(id, bonus)
	local name = C_Item.GetItemInfo(B.VersionLink(id, bonus))
	if not name then naming[id] = true end
	return name or WAIT
end

-- The catalogue of the house's newest read, built a slice a frame (thousands of items: one frame
-- would freeze): items { [id] = { id, up (units listed), low (cheapest each), class, sub, slot (what is
-- worn: where), name, words } }, order (their IDs as entered), shelves (the kinds the shelves are laid
-- from: [class, sub, slot] = { class, sub, slot, n items }, so a shelf counts kinds, never walks the
-- items), and the measures read with it, evidence per item (Market.Evidence: normal, perDay). An
-- item's name (and its words, AuctionBuy.Words, what Find matches) is nameOf's: most of a read's items
-- are not in the client's cache (5,388 of 7,115 on 2026-12-05), so the packed answer names them at
-- once; an item it lacks, or every item on a client in another language, is asked of the game once as
-- the catalogue is built and filled in as it arrives (ITEM_DATA_LOAD_RESULT); unnamed holds those still
-- coming, unloadable those the game said it cannot load, named every named item's ID in the order it
-- became one (it.namedAt its place there). Find never asks the game per letter: it matched only the
-- names cached at that moment, a different subset each time.
-- Built, its orders are sorted a slice a frame (B.Sorting), and again whenever names or the house's
-- answers have come since: orders.name (by name), .sold (most sold first, then by name: Find's order
-- within a match), .under (furthest under usual first, of those under it). A list is then a walk down
-- an order, never a sort of its own.
-- `cat` (X.cat) is the catalogue shown, done once it has its orders; cat.version counts the catalogues
-- shown and cat.ordered the sets of orders made, what a list's rows are kept by. A newer read of the
-- same house (or its history's view changed) is built and sorted behind it (`nxt`) and takes its
-- place whole in one frame: the lists shown stand until then (a scan kept emptied every list for a bar
-- until the new one was built, 2026-12-09). Only a house with no catalogue shown (the first, or
-- another house) waits on the bar: cat emptied, not done.
local function blank()
	return { items = {}, order = {}, shelves = {}, unnamed = {}, waiting = 0, unloadable = 0, named = {}, live = 0, under = 0 }
end
local cat = blank()
cat.version, cat.ordered, cat.done = 0, 0, false
X.cat = cat
local nxt -- the catalogue built and sorted behind the one shown
local pending -- nxt's build: { ids, i, h, blocks, block, rows }
-- the catalogue being built or sorted behind the one shown, while there is one
function X.Building() return nxt end
-- named: its words, and what is known of it with the name (the level it needs, its quality); the words
-- are the shown catalogue's for the same name (each read made a read's thousands again)
local function named(c, it, name, quality, level)
	local was = cat.items[it.id]
	local words = was and was ~= it and was.name == name and was.words or B.Words(name)
	it.name, it.words, it.level, it.quality = name, words, level, quality
	c.named[#c.named + 1] = it.id
	it.namedAt = #c.named
end
local sortOrders, enter -- below: the orders sorted again; an item entered
local sorting -- the orders being sorted: { c (the catalogue), jobs = { { key, job } }, orders }
-- the place shown drawn again when it lists the catalogue's items (a list, or the front's matches):
-- a name or a new order changes its rows, nothing else's
function X.Lists()
	local tool = X.tool
	local place = tool and tool:Top()
	if place and (place.lists or (place == X.front and X.query ~= "")) then tool:Later() end
end
if WC.StartupDeclare then WC.StartupDeclare("Auction orders published", "Auction names settled") end
local function catalogueMark()
	if WC.StartupMark and cat.at and cat.orders and cat.orders.named == #cat.named and cat.orders.live == cat.live then
		WC.StartupMark("Auction orders published", cat.at)
		if cat.waiting == 0 then WC.StartupMark("Auction names settled", cat.unloadable) end
	end
end
local names = CreateFrame("Frame")
names:RegisterEvent("ITEM_DATA_LOAD_RESULT")
names:SetScript("OnEvent", function(_, _, id, success)
	if asked[id] then
		asked[id] = nil
		if X.tool then X.tool:Later() end
	end
	local ours
	for _, c in ipairs({ cat, nxt }) do
		if c.unnamed[id] then
			ours = true
			local it = c.items[id]
			local name, quality, level = nameOf(id)
			if name then named(c, it, name, quality, level)
			elseif success then return -- loaded but not yet readable: the game says again
			else c.unloadable = c.unloadable + 1 end
			c.unnamed[id], c.waiting = nil, c.waiting - 1
		end
	end
	if not ours then return end -- another's item: nothing here changed
	catalogueMark()
	sortOrders()
	X.Lists()
end)
-- an item into catalogue c: what it is, its measures, its kind on the shelves, its name (asked of the
-- game when nameOf has none)
function enter(c, id, up, low, h, row)
	local _, _, _, slot, _, class, sub = C_Item.GetItemInfoInstant(id)
	local ev = row and row.verified and row or Mk().Evidence(h, id)
	local it = { id = id, up = up, low = low, class = class, sub = sub, slot = slot,
		normal = ev and ev.normal, perDay = ev and ev.perDay }
	c.items[id] = it
	c.order[#c.order + 1] = id
	local kind = ("%s:%s:%s"):format(tostring(class), tostring(sub), tostring(slot))
	local shelf = c.shelves[kind]
	if not shelf then
		shelf = { class = class, sub = sub, slot = slot, n = 0 }
		c.shelves[kind] = shelf
	end
	shelf.n = shelf.n + 1
	local name, quality, level = nameOf(id)
	if name then named(c, it, name, quality, level)
	else
		c.unnamed[id], c.waiting = true, c.waiting + 1
		C_Item.RequestLoadItemDataByID(id)
	end
	return it
end
-- what the house answered this visit (Trade.Browse) over catalogue c (the one shown, or one built
-- behind as its build ends): an item's units and cheapest as the house lists them now, an item the
-- read never held entered; the shown one's orders sorted again
local function joinBrowsed(c)
	c = c or cat
	if c == cat and not cat.done then return end
	local changed = false
	for id, b in pairs(T().Browsed()) do
		local it = c.items[id]
		-- an item with no buyout (bids alone) entered as one: up, its low nil
		if not it then
			it = enter(c, id, b.up, b.low, c.house or house())
			it.live, changed = b.at, true
		elseif it.live ~= b.at then
			it.up, it.low, it.live, changed = b.up, b.low, b.at, true
		end
	end
	if changed then
		c.live = c.live + 1
		c.seed = nil
		-- a sort under way read the items as they were: begun again on them as they are (its comparisons
		-- across the change would disagree, and an item's cheapest may now be none)
		if sorting and sorting.c == c then sorting = nil end
		if c == cat then
			sortOrders()
			X.Lists()
		end
	end
end
X.joinBrowsed = joinBrowsed

-- the background work here (the catalogue built, its orders sorted, a list's rows made, a search
-- matched) is Core's, in the frame's one budget for it (WC.Background); BUDGET is a page's own
-- first slice, made inside its draw
local BUDGET = 3
local build
-- catalogue c shown in place of the last, whole, in one frame
local function publish(c)
	local version, ordered = cat.version, cat.ordered
	for k in pairs(cat) do cat[k] = nil end
	for k, v in pairs(c) do cat[k] = v end
	cat.version, cat.ordered, cat.done = version + 1, ordered + 1, true
	catalogueMark()
	joinBrowsed()
	X.Lists()
end
local function startCatalogue()
	local h = house()
	local scan = h and Mk().Latest(h)
	if not scan then
		-- nothing read of this house: an empty catalogue, nothing to wait on
		nxt, pending = nil, nil
		if sorting and sorting.c ~= cat then sorting = nil end
		if cat.scan or not cat.done then
			local c = blank()
			c.orders = { named = 0, live = 0 }
			publish(c)
		end
		return
	end
	local view = Mk().CatalogueView and Mk().CatalogueView(h)
	local function of(c) return c and c.scan == scan and c.view == view and c.house == h end
	if of(cat) and cat.done then
		nxt, pending = nil, nil
		return
	end
	if of(nxt) then return end
	-- a house's first catalogue is waited on: a newer read is built once it is shown, behind it, never in
	-- its place (the bar began again from nothing, 2026-12-09)
	if not cat.done and nxt and nxt.house == h then return end
	-- another house's catalogue stands for none of this one's: emptied, the lists wait on the bar
	if cat.house ~= h and (cat.done or cat.scan) then
		local version, ordered = cat.version, cat.ordered
		for k in pairs(cat) do cat[k] = nil end
		for k, v in pairs(blank()) do cat[k] = v end
		cat.version, cat.ordered, cat.done = version + 1, ordered, false
		sorting = nil -- its sort was the other house's
	end
	if sorting and sorting.c ~= cat then sorting = nil end
	nxt = blank()
	nxt.scan, nxt.house, nxt.view, nxt.at = scan, h, view, scan.taken
	local ids = {}
	for id in pairs(scan.items) do ids[#ids + 1] = id end
	table.sort(ids)
	local seed = Mk().CatalogueSeed and Mk().CatalogueSeed(h, scan)
	nxt.seed = seed and seed.orders
	pending = { ids = ids, i = 1, h = h, blocks = seed and seed.blocks, block = 1, rows = seed and {} }
	WC.Background(build)
end
-- the orders sorted: a catalogue built behind first (it is shown once they are), else the one shown,
-- again, when names or the house's answers came since its last
function sortOrders()
	if sorting then return end
	local c = nxt and not pending and nxt or nil
	if not c then
		if not cat.done then return end
		if cat.orders and cat.orders.named == #cat.named and cat.orders.live == cat.live then return end
		c = cat
	end
	local jobs = {}
	for i, o in ipairs(B.Orders) do jobs[i] = { key = o[1], o = o } end
	sorting = { c = c, jobs = jobs, orders = { named = #c.named, live = c.live } }
	WC.Background(build)
end
-- each order's items gathered, sorted, then read off as IDs, a step at a time within stop
local function sortSome(stop)
	local s = sorting
	local c = s.c
	-- first how many are under usual, counted a slice at a time too (all at once, 7,000 items ran the
	-- slice over as each sort began)
	if not s.counted then
		local k, n = s.ci or 1, s.under or 0
		while k <= #c.order do
			if k % 256 == 0 and debugprofilestop() >= stop then s.ci, s.under = k, n; return end
			if B.Under(c.items[c.order[k]]) then n = n + 1 end
			k = k + 1
		end
		c.under, s.counted = n, true
	end
	for _, j in ipairs(s.jobs) do
		if not s.orders[j.key] then
			local cmp, keep = j.o[2], j.o[3]
			local ids = c.seed and c.seed[j.key]
			if not j.job and ids and not j.miss then
				-- A strict total order (numeric ID breaks ties), the right members and
				-- the exact cardinality prove this permutation for today's live fields.
				local needed = keep and c.under or #c.order
				if #ids == needed then
					for k = j.at or 1, #ids do
						if k % 64 == 0 and debugprofilestop() >= stop then j.at = k; return end
						local it = c.items[ids[k]]
						if not it or keep and not keep(it) or k > 1 and not cmp(c.items[ids[k-1]],it) then j.miss = true; break end
					end
					if not j.miss then s.orders[j.key] = ids
					elseif c.seed then c.seed[j.key] = nil end
				else
					j.miss = true
					if c.seed then c.seed[j.key] = nil end
				end
			end
			if not s.orders[j.key] then
				if not j.job then
					-- the order's items gathered a slice at a time too (whole, 7,000 items made a frame of
					-- 8.6 ms on the release's machine)
					local list = j.list or {}
					j.list = list
					for k = j.gathered or 1, #c.order do
						if k % 64 == 0 and debugprofilestop() >= stop then j.gathered = k; return end
						local it = c.items[c.order[k]]
						if not keep or keep(it) then list[#list + 1] = it end
					end
					j.list, j.gathered = nil, nil
					-- merged through the last order's spare: the orders make one between them
					j.job = B.Sorting(list, cmp, s.spare)
				end
				while not j.job.out do
					if debugprofilestop() >= stop then return end
					B.SortSome(j.job, 400)
				end
				-- read off as IDs in place, a slice at a time too (whole, 3.3 ms of a frame)
				local out = j.job.out
				for i = j.read or 1, #out do
					if i % 256 == 0 and debugprofilestop() >= stop then j.read = i; return end
					out[i] = out[i].id
				end
				s.orders[j.key], s.spare, j.job, j.read = out, j.job.b, nil, nil
			end
		end
	end
	sorting = nil
	if c == nxt then
		nxt, c.orders = nil, s.orders
		publish(c)
		startCatalogue() -- a newer read kept while it was built
	elseif c == cat then
		cat.orders, cat.ordered = s.orders, cat.ordered + 1
		catalogueMark()
		X.Lists()
	end
	sortOrders()
end
-- the catalogue built behind, then the orders sorted: done when neither is left
function build(stop)
	local p = pending
	if not p then
		if sorting then sortSome(stop) end
		return sorting == nil and pending == nil
	end
	local c = nxt
	while p.blocks and p.block <= #p.blocks do
		if debugprofilestop() >= stop then return false end
		local ok, rows = pcall(Mk().CatalogueBlock, p.h, p.blocks[p.block])
		if not ok then p.rows, p.blocks, c.seed = nil, nil, nil; break end
		for _, row in ipairs(rows) do p.rows[row.id] = row end
		p.block = p.block + 1
	end
	while p.i <= #p.ids and debugprofilestop() < stop do
		local id = p.ids[p.i]
		-- every unit up; the cheapest of those with a buyout (none: bid only, low nil)
		local row = p.rows and p.rows[id]
		local up, low
		if row then up, low = row.up, row.low else up, low = B.Stock(c.scan.items[id]) end
		if up > 0 then enter(c, id, up, low, p.h, row) end
		p.i = p.i + 1
	end
	-- the read's end (the house's answers joined, the orders begun) in a slice of its own when this
	-- one is spent: run on past it, it overran the slice at the end of every build
	if p.i > #p.ids and debugprofilestop() < stop then
		pending = nil
		joinBrowsed(c)
		sortOrders()
	end
	return false
end
-- built ahead, so Find and the lists are ready when opened: once the world is entered and at each
-- scan kept (a page that opens while it builds shows the bar)
local warm = CreateFrame("Frame")
warm:RegisterEvent("PLAYER_ENTERING_WORLD")
warm:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_ENTERING_WORLD")
	startCatalogue()
end)
-- How far the catalogue a page waits on is (none shown for this house yet), in its stages: done, total,
-- stage, 3 (1 the seed's blocks read, 2 the items entered, 3 the orders sorted; a stage with no work
-- is passed at once); nil while one is shown (a newer one is built behind it, never waited on)
function X.Reading()
	startCatalogue()
	if cat.done or not nxt then return nil end
	local p = pending
	if p and p.blocks and p.block <= #p.blocks then return p.block - 1, #p.blocks, 1, 3 end
	if p then return p.i - 1, #p.ids, 2, 3 end
	local share, s = 0, sorting
	if s and s.c == nxt then
		for _, j in ipairs(s.jobs) do
			share = share + (s.orders[j.key] and 1 or j.job and j.job.share or 0) / #s.jobs
		end
	end
	return share, 1, 3, 3
end

-- A sum of money to set, a row (a Sell page's price, a bid): its value on the row (opts.right, else
-- the sum), left and right its own step when it has one (opts.step, opts.stepWords); cross Sets it,
-- its three coins side by side (Style.MoneyField) and the d-pad its own until circle: left and right
-- the coin, up and down one fewer or more of it, cross types the coin's number. X.MoneyRow(tool, key,
-- name, have, set, coin, opts) -> the row; set(copper) at a change; coin a table { i } the place keeps,
-- the coin chosen
local WORTH = { 10000, 100, 1 } -- a gold, a silver, a copper
function X.MoneyRow(tool_, key, name, have, set, coin, opts)
	opts = opts or {}
	local row = { key = key, name = name, right = opts.right or money(have), inline = true }
	local function part(i) return i == 1 and math.floor(have / 10000) or math.floor(have / WORTH[i]) % 100 end
	local function setCoin(i, n)
		local to = n and have + (n - part(i)) * WORTH[i]
		if opts.validate and not opts.validate(i, n, to) then return end
		if to and to >= (opts.zero and 0 or 1) then set(to) end
	end
	local typeCoin
	-- Tab from a coin typed directly (the mouse's): the next coin, as Blizzard's money input
	local function tab(dir)
		coin[1] = (coin[1] - 1 + dir) % 3 + 1
		tool_:Draw()
		typeCoin()
	end
	typeCoin = function()
		local i = coin[1]
		WC.ToolType(tool_, key, opts.direct and tostring(part(i)) or "", function(text)
			if opts.direct then setCoin(i, text:match("^%d+$") and tonumber(text))
			else
				local n = tonumber(text)
				if n and n >= 0 and n == math.floor(n) then setCoin(i, n) end
			end
		end, function(r) return r.money and r.money.cells[i] end, opts.done and function() opts.done(i) end or nil, nil, opts.direct and tab or nil)
	end
	if opts.direct or tool_.editing == key then
		row.money = { copper = have, active = coin[1],
			onCell = function(i)
				coin[1] = i
				tool_:Draw()
				typeCoin()
			end,
			onWheel = function(i, dir)
				coin[1] = i
				local n = part(i) + dir
				if n < 0 or (i > 1 and n > 99) then return end
				local to = have + (n - part(i)) * WORTH[i]
				if to < (opts.zero and 0 or 1) or (opts.below and to >= opts.below) then return end
				setCoin(i, n)
				tool_:Draw()
			end }
		if opts.direct then return row end
		row.edit = { leftRight = "Coin", upDown = "Fewer / more", move = function(dx, dy)
			if dx ~= 0 then coin[1] = math.max(1, math.min(3, coin[1] + dx)) else setCoin(coin[1], part(coin[1]) - dy) end
		end }
		if WC.CanType() then row.press = { words = "Type", fn = typeCoin } end
	else
		row.step, row.stepWords = opts.step, opts.stepWords
		row.press = { words = "Set", fn = function()
			-- the coin the sum is counted in: its largest
			coin[1] = have >= 10000 and 1 or have >= 100 and 2 or 3
			tool_:Edit(key)
		end }
	end
	return row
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

-- every open errand that is a purchase, with what is left of it (the shopping list)
local function wanted()
	local out = {}
	local E = WC.Errands
	if not E then return out end
	for _, e in ipairs(E.List()) do
		for _, w in ipairs(E.Wanted(e)) do
			out[#out + 1] = { id = w.id, units = w.units, key = e.id, text = e.plan or e.text }
		end
	end
	return out
end

-- A list of items (Find, a shelf, under usual, most sold, all recent): its rows, each an item to buy,
-- its name the catalogue's when it has one (asked of the game only for a row made, never for a list).
-- Every list is whole (Style.List makes frames only for the rows in view).
local buyPlaces = {} -- id -> its Buy page, one a session (a list of thousands made a page a row at each draw)
local function buyPlace(id)
	local place = buyPlaces[id]
	if not place then
		place = X.BuyPlace(id)
		buyPlaces[id] = place
	end
	return place
end
-- An item's row is made as its key, the catalogue's item it shows (it: the catalogue it was made from,
-- so a row shown while a newer one takes its place still reads its own) and how it speaks (says(it) ->
-- detail, right); its words, icon and Buy page are made when first asked, which is when it is laid or
-- drawn (a list of thousands made every row's words at once: 25 ms in a frame). A name still to come is
-- asked each time.
local ASK = {
	name = function(r)
		local it = r.it
		return (it and it.name) or itemName(r.id) or WAIT
	end,
	icon = function(r) return itemIcon(r.id) end,
	tip = function(r) return "item:" .. r.id end,
	go = function(r) return buyPlace(r.id) end,
	detail = function(r) return (r.says(r.it)) end,
	right = function(r) return select(2, r.says(r.it)) end,
}
local ROW = { __index = function(r, k)
	local ask = ASK[k]
	if not ask then return nil end
	local v = ask(r)
	-- a name still to come is asked again; once come, kept
	if v ~= WAIT then rawset(r, k, v) end
	return v
end }
local function itemRow(id, says, it)
	return setmetatable({ key = "item:" .. id, id = id, it = it, says = says, thing = true }, ROW)
end
local function upSays(it)
	return ("%s up"):format(WC.Style.Count(it.up)), it.low and money(it.low) or "bid only"
end
-- one row an item says "N up" with, made once a catalogue (and again when the house's answers change
-- it) and shared by every list that shows it
-- (thousands made again at each letter typed were a collector's pause in the frame)
local upRows = {}
local function upRow(it)
	if upRows.version ~= cat.version or upRows.live ~= cat.live then upRows = { version = cat.version, live = cat.live } end
	local row = upRows[it.id]
	if not row then
		row = itemRow(it.id, upSays, it)
		upRows[it.id] = row
	end
	return row
end
-- the catalogue a page waits on, built and sorted (X.Reading's stages), as the band's bar; a list's own
-- rows made after it are a fourth stage of the same bar (listPlace)
local function progress()
	local done, total, stage, stages = X.Reading()
	if done then return done, total, nil, stage, stages end
end
-- the newest read's age, said once ("56 min ago"; "never read")
local function readAge()
	local scan = Mk().Latest(house())
	return scan and ago(scan.taken) or "never read"
end
-- A list's rows are made a slice a frame (a shelf of the whole read was 10 ms in one): its set()
-- runs as a coroutine that gives way (making's slice, asked at each item of the one walk it makes) when
-- the frame's BUDGET is spent, and goes on on the frames after; the place shows the bar meanwhile.
local making, deadline -- the rows being made: { co, rows once made, done, total }; its slice's end
local function slice(done, total)
	if deadline and debugprofilestop() > deadline then
		making.done, making.total = done, total
		coroutine.yield()
	end
end
local maker = {} -- maker.m: the rows being made on the frames after
local makeOn
-- until stop; later: on a frame after the place asked, so the place is drawn again with them
local function make(m, later, stop)
	making, deadline = m, stop or (debugprofilestop() + BUDGET)
	local ok, rows, items, counts = coroutine.resume(m.co)
	making, deadline = nil, nil
	if coroutine.status(m.co) ~= "dead" then return WC.Background(makeOn) end
	if not ok then
		m.rows = {}
		return geterrorhandler()(rows)
	end
	m.rows, m.items, m.counts, m.last = rows, items, counts, nil
	if later then X.Lists() end
end
function makeOn(stop)
	local m = maker.m
	if not m or m.rows then return true end
	make(m, true, stop)
	return m.rows ~= nil
end
-- A place listing items: set() -> its rows, made once a set of orders (cat.ordered) and kept
-- A list of items has its views (viewed: the one it opens on): set(view) -> its rows, and whether
-- they are items (a shelf above its leaves lists kinds, with no views)
-- Rows made again (names come, the house's answers joined, another view or order chosen) are made
-- behind the ones shown: the place shows its last rows, whichever view's, until the new ones are done,
-- and the bar only when it has shown none yet (each
-- remaking showed the bar: ten on one shelf as names and answers came, 2026-12-06).
-- A list with views turns round with square (Reverse): every view's order backwards, the chosen chip
-- marked (Style.Chips' sort arrow); what an order cannot place (UNKNOWN) stays last either way.
local function listPlace(id, title, set, viewed)
	local kept, view, reversed = {}, viewed, false
	local shown -- the rows last shown, whichever view: what stands while another view's are made
	local place
	local reverse = { words = "Reverse", fn = function() reversed = not reversed end }
	local function current()
		if X.Reading() then return nil end
		local slot = (view or 1) .. (reversed and ":reversed" or "")
		local m = kept[slot]
		if not m or m.version ~= cat.version or m.ordered ~= cat.ordered or m.open ~= open() then
			-- what stands meanwhile: this view's last rows, else the last shown of any (a view chosen the
			-- first time showed the bar and moved the page under it: "it needs to be very stable", the
			-- player, 2026-12-06)
			local again = m and (m.rows and m or m.last)
			local last = again or shown
			m = { version = cat.version, ordered = cat.ordered, open = open(), last = last,
				co = coroutine.create(function() return set(view, reversed) end) }
			kept[slot] = m
			maker.m = m
			-- a list first asked for (this view, this order) has its first slice in this draw, to show its
			-- rows at once; a list made again behind its own rows waits for the background's turn (its
			-- slice in the draw too stacked two budgets in one frame: 7.7 ms as an answer joined, 2026-12-06)
			if again then WC.Background(makeOn) else make(m) end
		end
		local now = m.rows and m or m.last or m
		if now.rows then shown = now end
		return now
	end
	place = { id = id, title = title, lists = true, head = function() return money(GetMoney()), readAge() end,
	views = viewed and function()
		local m = current()
		if not (m and m.rows and m.items) then return nil end
		return X.Views(view, function(key) view = key end, m.counts, reversed)
	end,
	-- one bar: the catalogue's three stages, then these rows made, the fourth
	progress = function()
		local done, total, stage = X.Reading()
		if done then return done, total, nil, stage, 4 end
		local m = current()
		if m and not m.rows then return m.done or 0, m.total or 1, nil, 4, 4 end
	end,
	items = function()
		local m = current()
		-- square turns a list of items round (a list of kinds has no order of its own to turn)
		place.square = viewed and m and m.items and reverse or nil
		return m and m.rows or {}
	end, empty = "No matches", panel = function(tool, item)
		X.Preview(tool, item and item.key and tonumber(item.key:match("^item:(%d+)$")))
	end }
	return place
end
-- what each order cannot place, last in it: an item whose level, or name, the game has not sent
local UNKNOWN = { needs = function(it) return it.level == nil end, name = function(it) return it.name == nil end,
	cheap = function(it) return it.low == nil end }
-- the items of an order (cat.orders) that keep(it) holds, as rows (row(it) makes one); reversed, the
-- placed ones from its end, what it cannot place still last (B.Backwards). keep is asked of every item
-- of the order, once: a list's other counts are kept by it in the same walk (viewRows)
local function walk(order, keep, row, reversed)
	local out = {}
	-- the catalogue as the walk began: one taking its place meanwhile is the next walk's
	local ids, items = cat.orders and cat.orders[order] or {}, cat.items
	local n = #ids
	local unknown = UNKNOWN[order]
	local at = reversed and B.Backwards(ids, unknown and function(id) return unknown(items[id]) end) or nil
	for i = 1, n do
		local it = items[ids[at and at(i) or i]]
		if not keep or keep(it) then out[#out + 1] = row(it) end
		slice(i, n)
	end
	return out
end

-- The search: the front's first row is a field, and cross makes it a box in place (WC.ToolType, Core's
-- Typing.lua). Each letter puts the read's named items it matches (exact word starts, AuctionBuy.Match)
-- in the front's rows under the field, on the same page; circle clears the words, the front's own rows
-- back. The same box types a Sell page's price and quantity.
X.query = ""
local canType = WC.CanType
-- the words let go of at the house: the house asked for what it lists by them (what was listed since
-- the read, or a house never read), its answers joining the catalogue
local asked
local function focus(tool)
	WC.ToolType(tool, "find", X.query, function(text) X.query = text end, nil, function()
		if open() and X.query ~= "" and X.query ~= asked then
			asked = X.query
			T().Browse({ words = X.query })
		end
	end)
end
-- The search's field, the front's first row: one row, its words and state set at each draw (the
-- matches under it stand as they were laid)
local field = { key = "find", field = "search" }
local SEARCH = { words = "Search", fn = function() focus(X.tool) end }
local function fieldRow()
	field.name, field.hint = X.query ~= "" and X.query or "Search", X.query == ""
	-- the names the game has still to send, what Find cannot match yet
	field.right = cat.waiting > 0 and ("%s unnamed"):format(WC.Style.Count(cat.waiting)) or nil
	field.press = canType() and SEARCH or nil
	return field
end
-- The read's named items the words match, every one, in AuctionBuy's order (B.Before: the match,
-- then most sold, then the name): a walk down the most-sold order (cat.orders.sold), each match's row
-- put under its kind of match, so no sort is ever made of them. Matched a slice a frame (a job, the
-- find below; a first letter matches most of a read: 7,000 matched in one frame were 9 to 20 ms a
-- letter), the rows of the last words shown whole until the new ones are done, the page drawn again
-- then. Its work is bounded by what changed: words that only narrow the last ones (B.Narrows: a
-- letter or a word more) are matched among the last matches and the items named since (namedAt past
-- shown.n), never the whole read again. The job makes the page's whole list, the field first, so a
-- draw shows it as made: the whole names' rows go straight into it, the other two kinds' are put
-- after them in slices too (joined whole, 7,000 rows were one frame's work).
local shown = { version = -1, ordered = -1, words = {}, query = nil, ids = nil, n = 0, rows = { field } }
local job
local function find(stop)
	local j = job
	if not j then return true end
	local list, q, only, since, rows, kinds = j.list, j.words, j.only, j.since, j.rows, j.kinds
	while j.i <= #list do
		if debugprofilestop() >= stop then return false end
		local id = list[j.i]
		j.i = j.i + 1
		local it = cat.items[id]
		local m = it and it.words and (not only or only[id] or (it.namedAt or 0) > since) and B.Match(it.words, q)
		if m then
			j.ids[id] = true
			local b = kinds[m] or rows
			b[#b + 1] = upRow(it)
		end
	end
	while j.m <= 3 do
		local b = kinds[j.m]
		for k = j.at, #b do
			if k % 256 == 0 and debugprofilestop() >= stop then j.at = k; return false end
			rows[#rows + 1] = b[k]
		end
		j.m, j.at = j.m + 1, 1
	end
	-- the first match carries the count's label (set at each draw), on a row of its own standing for it:
	-- the rows are shared with the lists
	if rows[2] then rows[2] = setmetatable({}, { __index = rows[2] }) end
	shown.version, shown.ordered, shown.words, shown.query, shown.ids, shown.n = j.version, j.ordered, q, j.query, j.ids, j.n
	shown.rows = rows
	job = nil
	if X.tool then X.tool:Later() end
	return true
end
-- the page's rows for the words typed (the field, then the matches of those shown until the new ones
-- are matched), whether the words' own are still being matched, and the words the rows answer
local function matches()
	local n = #cat.named
	if shown.query == X.query and shown.version == cat.version and shown.ordered == cat.ordered and shown.n == n then
		return shown.rows, false, shown.query
	end
	-- a job under way for these words runs to its end: names arriving meanwhile are the next one's
	if not (job and job.query == X.query and job.version == cat.version and job.ordered == cat.ordered) then
		local q = B.Words(X.query)
		local narrows = shown.ids and shown.version == cat.version and B.Narrows(shown.words, q)
		job = { query = X.query, words = q, version = cat.version, ordered = cat.ordered, n = n,
			list = cat.orders and cat.orders.sold or {}, i = 1, ids = {}, rows = { field }, kinds = { false, {}, {} }, m = 2, at = 1,
			only = narrows and shown.ids or nil, since = narrows and shown.n or 0 }
		WC.Background(find)
	end
	return shown.rows, true, shown.query
end
local function underSays(it)
	return ("usual %s"):format(money(it.normal)), money(it.low)
end
local function soldSays(it)
	return ("about %s a day"):format(WC.Style.Count(it.perDay)), it.low and money(it.low) or "bid only"
end
local function recentSays(it)
	if not it then return "none up at the read" end
	return upSays(it)
end
local underPlace = listPlace("under", "Under usual", function()
	return walk("under", nil, function(it) return itemRow(it.id, underSays, it) end)
end)
local soldPlace = listPlace("sold", "Most sold", function()
	return walk("sold", function(it) return (it.perDay or 0) > 0 end,
		function(it) return itemRow(it.id, soldSays, it) end)
end)
local recentPlace = listPlace("recent", "Recent", function()
	local out = {}
	for _, id in ipairs(recent()) do out[#out + 1] = itemRow(id, recentSays, cat.items[id]) end
	return out
end)
-- The shelves: the house's read by what an item is, a level a place (cross in, circle back; the
-- player, 2026-12-04: a set to pick one of is a level, never a row that opens). Blizzard's item
-- classes in its order, then a class's kinds (its subclasses), then, for what is worn, the slot;
-- a level with one group or none is passed over, so every place is a real choice or the items
-- themselves, by name.
local function shelfName(class) return (C_Item.GetItemClassInfo and C_Item.GetItemClassInfo(class)) or ("Class " .. class) end
local LEVELS = {
	function(it) return it.class, shelfName(it.class) end,
	function(it) return it.sub, C_Item.GetItemSubClassInfo and C_Item.GetItemSubClassInfo(it.class, it.sub) end,
	function(it)
		local slot = B.SlotKey(it.slot)
		return slot, _G[slot]
	end,
}
local shelfRows
-- A list's views (Style.Chips along its top, left and right): each a whole way of reading it.
-- Usable: what this character can use now (its class can, C_PlayerInfo.CanUseItem, and it needs no
-- more than this level; an item whose level the game has not sent is not known usable); My level:
-- usable and needing this level exactly. Both cheapest first. A view holding nothing is dim.
local VIEWS = { { key = "usable", name = "Usable" }, { key = "level", name = "My level" }, { key = "cheap", name = "Cheapest" },
	{ key = "needs", name = "Level" }, { key = "up", name = "Most up" }, { key = "sold", name = "Most sold" }, { key = "name", name = "Name" } }
local function usable(it)
	return it.level ~= nil and it.level <= UnitLevel("player") and C_PlayerInfo.CanUseItem(it.id) and true or false
end
local function atLevel(it) return it.level == UnitLevel("player") and usable(it) end
local HOLDS = { usable = usable, level = atLevel }
local ORDER_OF = { usable = "cheap", level = "cheap", cheap = "cheap", needs = "needs", up = "up", sold = "sold", name = "name" }
function X.Views(chosen, pick, counts, reversed)
	local chips = {}
	for i, v in ipairs(VIEWS) do chips[i] = { key = v.key, name = v.name, dim = counts and counts[v.key] == 0 } end
	return { chips = chips, chosen = chosen, pick = pick, reversed = reversed }
end
-- a list's rows in a view: keep's items, held by the view and in its order; and how many each view
-- that holds fewer would hold (its dim), counted in the same walk (every view's order holds every item:
-- a second walk for the counts made the bar run to its end, then start again, 2026-12-09)
local function viewRows(view, keep, reversed)
	local holds = HOLDS[view]
	local counts, mine = { usable = 0, level = 0 }, UnitLevel("player")
	local rows = walk(ORDER_OF[view] or "name", function(it)
		if not keep(it) then return false end
		if usable(it) then
			counts.usable = counts.usable + 1
			if it.level == mine then counts.level = counts.level + 1 end
		end
		return not holds or holds(it)
	end, upRow, reversed)
	return rows, true, counts
end
X.viewRows = viewRows
-- gear opens on what can be worn; everything else by name
local function shelfView(id)
	local class = tonumber(id:match("^shelves:(%d+)") or "")
	return (class == Enum.ItemClass.Weapon or class == Enum.ItemClass.Armor) and "usable" or "name"
end
-- ask: what of Blizzard's categories the place is ({ class, sub, slot }); at the house every shelf's
-- place asks the house for its items as it is entered (Trade.Browse: what was listed since the read, or a house
-- never read), and the classes and their kinds are Blizzard's whole list, whatever the read held
local function shelfPlace(id, title, within, depth, ask)
	local place = listPlace(id, title, function(view, reversed) return shelfRows(id, within, depth, view, ask, reversed) end,
		id ~= "shelves" and shelfView(id) or nil)
	-- the house asked at every level, as Blizzard's categories are: a class, a kind, a slot
	place.enter = function()
		local filters = B.Filters(ask, Enum.InventoryType)
		if open() and filters then T().Browse({ filters = filters }) end
	end
	return place
end
-- the groups a level starts with at the house: Blizzard's classes, a class's kinds
local function seeded(depth, ask)
	if not open() then return {} end
	if depth == 1 then
		local out = {}
		for _, c in ipairs(B.SHELVES) do out[#out + 1] = { key = c, name = shelfName(c) } end
		return out
	end
	if depth == 2 and ask and ask.class and C_AuctionHouse.GetAuctionItemSubClasses then
		local out = {}
		for _, sub in ipairs(C_AuctionHouse.GetAuctionItemSubClasses(ask.class) or {}) do
			out[#out + 1] = { key = sub, name = C_Item.GetItemSubClassInfo(ask.class, sub) or tostring(sub) }
		end
		return out
	end
	return {}
end
function shelfRows(id, within, depth, view, ask, reversed)
	local level = LEVELS[depth]
	if not level then return viewRows(view or "name", within, reversed) end
	local groups, order = {}, {}
	for _, g in ipairs(seeded(depth, ask)) do
		g.n = 0
		groups[g.key] = g
		order[#order + 1] = g
	end
	-- the kinds the catalogue holds (cat.shelves), each as many items as it counts: within and the
	-- levels read only an item's class, kind and slot, which a kind has (a walk of every item was a bar
	-- of its own, then the leaf's walk a second, 2026-12-09)
	for _, kind in pairs(cat.shelves) do
		if within(kind) then
			local key, name = level(kind)
			if key and key ~= "" then
				local g = groups[key]
				if not g then
					g = { key = key, name = name or tostring(key), n = 0 }
					groups[key] = g
					order[#order + 1] = g
				end
				g.n = g.n + kind.n
			end
		end
	end
	-- one group or none: no choice to make here, the next level's
	if #order < 2 then return shelfRows(id, within, depth + 1, view, ask, reversed) end
	if depth == 1 then table.sort(order, function(a, b) return B.ShelfOrder(a.key, b.key) end)
	else table.sort(order, function(a, b) return a.name < b.name end) end
	local rows = {}
	for _, g in ipairs(order) do
		local key = g.key
		local below = { class = ask and ask.class, sub = ask and ask.sub, slot = ask and ask.slot }
		if depth == 1 then below.class = key elseif depth == 2 then below.sub = key else below.slot = key end
		rows[#rows + 1] = { key = ("%s:%s"):format(id, tostring(key)), name = g.name, right = g.n > 0 and WC.Style.Count(g.n) or nil,
			go = shelfPlace(("%s:%s"):format(id, tostring(key)), g.name, function(it)
				return within(it) and (level(it)) == key
			end, depth + 1, below) }
	end
	return rows
end
local shelvesPlace = shelfPlace("shelves", "Shelves", function(it) return it.class ~= nil end, 1, {})

local function history(h, id)
	local reads = {}
	for _, r in ipairs(Mk().Series(h, id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
	return reads
end

-- An item's picture: its chart over the read's top rungs
function X.Preview(tool, id)
	if not id then return tool:Lines({}) end
	local h = house()
	local reads = history(h, id)
	tool:ShowChart(#reads > 0)
	if #reads > 0 then
		tool.chart:Plot(reads, nil, nil, 14 * 86400, time(), false)
	end
	local scan = Mk().Latest(h)
	local rungs = B.FromScan(scan and scan.items[id])
	-- the item itself is the panel's block (the row's tip), the one place it is named
	local lines = {}
	for i = 1, math.min(3, #rungs) do
		lines[#lines + 1] = { text = ("%s   x%s"):format(money(rungs[i].each), WC.Style.Count(rungs[i].units)) }
	end
	if #rungs > 3 then lines[#lines + 1] = { text = ("%d more prices"):format(#rungs - 3), kind = "dim" } end
	local bidOnly = B.BidOnly(scan and scan.items[id])
	if bidOnly > 0 then lines[#lines + 1] = { text = "Bid only", value = "x" .. WC.Style.Count(bidOnly) } end
	local e = Mk().Evidence(h, id)
	if e and e.normal then lines[#lines + 1] = { text = "Usual", value = money(e.normal) } end
	if e and e.perDay and e.perDay > 0 then lines[#lines + 1] = { text = "Leaving a day", value = WC.Style.Count(e.perDay) } end
	local have = C_Item.GetItemCount(id, true)
	if have > 0 then lines[#lines + 1] = { text = "You have", value = WC.Style.Count(have) } end
	tool:Lines(lines)
end

-- One item's Buy page ---------------------------------------------------------------------------
-- the house asked for an item's listings, once while a look of it is out
-- (every version's: Trade's LookItem, each version's key as a browse listed it)
local function ask(id)
	if not open() or T().LookingItem(id) then return end
	T().LookItem(id, function()
		if X.tool then X.tool:Later() end
	end)
end
local function live(id)
	local l = open() and T().FreshItem(id, 60)
	if l then return l end
	-- a look that read nothing is asked again only by Refresh (square), never at every draw
	if not T().FailedItem(id) then ask(id) end
end
-- a weapon or armour: sold a listing at a time, its page its listings (by its class, instant and local)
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

-- A selected listing, not the row under the pointer. Both the item market and My Bids
-- use the same quoted order; a missing auction never falls back to another of its item.
function X.ListingOrder(id, auctionID)
	local typed
	local function parts(copper)
		return {tostring(math.floor(copper / 10000)), tostring(math.floor(copper / 100) % 100), tostring(copper % 100)}
	end
	local function bidAmount(least)
		if not typed then return least end
		local sum = 0
		for i, s in ipairs(typed) do
			local n = s:match("^%d+$") and tonumber(s)
			if not n or (i > 1 and n > 99) then return end
			sum = sum + n * WORTH[i]
		end
		-- The accepted copper amount must be exactly representable by a Lua number.
		if sum <= 9007199254740991 then return sum end
	end
	local function terms()
		local l = live(id)
		if not l then return nil, not open() and "At the auction house only" or
			T().FailedItem(id) and "No answer. Refresh to try again." or "Reading listings" end
		for _, r in ipairs(l.rows or {}) do if r.auctionID == auctionID then return r, nil, r.each end end
		for _, r in ipairs(l.bids or {}) do if r.auctionID == auctionID then return r end end
		return nil, l.full and "This auction is no longer listed." or "This auction was not found in the current listings."
	end
	local function order(kind, r, buyout)
		local why
		if not r then r, why, buyout = terms() end
		if not r then return nil, why end
		local least = r.minBid or 0
		local bid = kind == "bid"
		local amount
		if bid then
			if least <= 0 then return end
			amount = bidAmount(least)
			if not amount then return nil, "Enter whole coins; silver and copper must be 0–99." end
			if amount < least then return nil, "Below the minimum bid" end
		end
		local cost = bid and amount or buyout
		local buys = not bid or buyout and amount >= buyout
		if buys then cost = buyout end
		if not cost then return end
		local p = T().Pending()
		why = r.mine and "Your listing" or (not buys and r.bidder and r.bidder == UnitGUID("player")) and "Already highest bidder"
			or (p and p.state ~= "priced") and "Purchase pending"
			or not T().Listed(auctionID) and "Refresh listings" or not T().Ready() and "Auction house busy"
			or select(2, T().CanBuy(id, 1, cost, nil, auctionID))
		local label = (buys and "Buy for " or "Bid ") .. money(cost)
		if why then return nil, why, label end
		local token = table.concat({ house(), id, auctionID, r.link or "", r.units or 1, buyout or 0, r.bid or 0,
			least, kind, cost }, "|")
		return token, nil, label, buys, cost
	end
	return function(t, status)
		local key = "auction:" .. id .. ":" .. auctionID
		local r, why, buyout = terms()
		local entries = {}
		if status then entries[1] = { text = status } end
		if not r then
			entries[#entries + 1] = { text = why }
			if open() then entries[#entries + 1] = { label = "Refresh listings", token = key .. ":" .. house(),
				disabled = T().LookingItem(id) and "Reading" or nil, run = function() ask(id) end } end
			return t:Details(entries, key)
		end
		entries[#entries + 1] = { text = r.link or itemName(id) or WAIT }
		if (r.units or 1) > 1 then entries[#entries + 1] = { text = "Quantity: " .. WC.Style.Count(r.units) } end
		local band = r.left and _G["AUCTION_TIME_LEFT" .. (r.left + 1)]
		if band then entries[#entries + 1] = { text = "Time left: " .. band } end
		if isGear(id) then
			local diffs, worn = against(r.link)
			if worn and #diffs > 0 then entries[#entries + 1] = { text = table.concat(diffs, ", ") } end
		end
		if r.owner then entries[#entries + 1] = { text = "Seller: " .. r.owner } end
		if r.bid then entries[#entries + 1] = { text = "High bid: " .. money(r.bid) } end
		if buyout then entries[#entries + 1] = { text = "Buyout: " .. money(buyout) } end
		local function action(kind, fallback)
			local token, cant, label = order(kind, r, buyout)
			entries[#entries + 1] = { label = label or fallback, disabled = cant, token = token, run = function()
				local now, _, _, buys, cost = order(kind)
				if now ~= nil and token == now then
					if buys then T().BuyListing(auctionID, cost, id) else T().Bid(auctionID, cost, id) end
				end
			end }
		end
		local least = r.minBid or 0
		if least > 0 and not r.mine then
			entries[#entries + 1] = { text = "Minimum bid: " .. money(least) }
			entries[#entries + 1] = { field = "Your bid", coins = typed or parts(least), change = function(i, s)
				typed = typed or parts(least)
				typed[i] = s
				t:Later()
			end }
			action("bid", "Bid")
		end
		-- Raising a bid to the buyout already exposes the Buy action. Never show two.
		if buyout and (r.mine or least == 0 or (bidAmount(least) or 0) < buyout) then action("buy", "Buy") end
		local refusal = T().Refusal()
		if refusal and refusal.id == id and refusal.at and time() - refusal.at < 60 then
			entries[#entries + 1] = { text = B.Refused(refusal.err, REFUSED_NAMES) }
		end
		t:Details(entries, key, function()
			local reads = history(house(), id)
			if open() and not T().LookingItem(id) and not T().FailedItem(id) then WC.ChartQuote(reads, T().FreshItem(id, 60), house(), id) end
			t:ShowChart(#reads > 0)
			if #reads > 0 then t.chart:Plot(reads, buyout or r.minBid, nil, 14 * 86400, time(), false) end
		end)
	end
end

-- A commodity order edits quantity beside the ladder; an item order chooses a listing.
-- Only the controller drills into a separate bid or gear-version page.
local function buyPlace(id)
	local n = 1
	local variant, orders, quantityText, commodityAction
	local since = time() -- the page's own purchases are those from its opening on
	local place = { id = "buy:" .. id, title = itemName(id) or WAIT, closed = function() return not open() end,
		enter = function()
			since = time()
			variant, orders, quantityText, commodityAction = nil, {}, nil, nil
			remember(id)
			ask(id)
		end,
		icon = function() return itemIcon(id) end,
		-- the page is one item's: under the panel's facts wherever the row lit has no item of its own
		-- (a commodity's Quantity and Buy)
		tip = function() return "item:" .. id end }
	local function leave()
		local p = T().Pending()
		if p and not p.by and p.id == id and p.state ~= "sent" then T().CancelPurchase("left") end
	end
	place.leave, place.hidden = leave, leave
	-- The look the page shows, and the read: the fresh look, else at the house the last one shown while
	-- the house is read again (a look aged out, or dropped by a purchase of ours: the page asks again
	-- and what it showed stands meanwhile, less what was bought, the band saying it is reading); let go
	-- of when that read gave nothing. again: the look is the one kept
	local kept
	local function state()
		local l = live(id)
		if l then kept = l elseif not open() or T().FailedItem(id) then kept = nil end
		return l or kept, Mk().Latest(house()), l == nil and kept ~= nil
	end
	place.head = function()
		local l, scan, again = state()
		local gold = money(GetMoney())
		-- the house being read over the listings shown: they stand, the band says it is reading
		if T().LookingItem(id) or again then return gold, "reading" end
		if open() and T().FailedItem(id) then return gold, "no answer" end
		if l then return gold, "live" end
		return gold, ago(scan and scan.taken)
	end
	-- what was just bought here, for a moment: the purchase's answer, on the row it was pressed on;
	-- and every auction bought since the page opened (auctionID -> true): gone from any look shown
	local function bought()
		local record = T().Record()
		local got, newest, gone = nil, true, {}
		for i = #record, 1, -1 do
			local t = record[i]
			if t.at < since then break end
			if t.ev == "bought" and t.id == id then
				if newest and time() - t.at <= 4 then got = t end
				newest = false
				if t.auction then gone[t.auction] = true end
			end
		end
		return got, gone
	end
	-- the house's last refusal of a purchase here, while it is news
	local function refused()
		local r = T().Refusal()
		if r and r.id == id and r.at and time() - r.at < 60 then return B.Refused(r.err, REFUSED_NAMES) end
	end
	-- square at the house: the house asked again now; the listings shown stay whole until the new look
	-- has ended (Trade's AH_LOOK then); no square while a look is out (it would ask nothing)
	local refresh = { words = "Refresh", fn = function() ask(id) end }
	-- with the mouse, the selected listing's order (X.ListingOrder), one kept a listing while the page is
	orders = {}
	local function orderOf(a)
		orders[a.auctionID] = orders[a.auctionID] or X.ListingOrder(id, a.auctionID)
		return orders[a.auctionID]
	end
	local function commodityOrder(l, book, got)
		local mouse = WC.Mouse()
		local units = mouse and quantityText and quantityText:match("^%d+$") and tonumber(quantityText)
			or ((not mouse or not quantityText) and n)
		if not book then l, got = live(id), bought() end
		if got then return nil, "Bought " .. WC.Style.Count(got.units or 1) .. " for " .. money(got.total) end
		if not open() then return nil, "Not here" end
		if T().FailedItem(id) then return nil, "No answer. Refresh to retry." end
		if not (l and l.commodity) then return nil, "Reading listings" end
		if not units or units < 1 then return nil, "Enter a valid quantity" end
		book = book or l.rows
		local count, total = WC.ReadModel.CommodityOrder(book, units)
		if count < units then return nil, count == 0 and "None up" or "Not enough listed" end
		local quote = T().Quote(id, units)
		local p = T().Pending()
		if p and p.state ~= "priced" then return nil, p.state == "sent" and "Buying" or "Waiting for quote" end
		total = quote or total
		local ok, why = T().CanBuy(id, units, total)
		if not ok then return nil, why end
		if mouse and not T().Ready() then return nil, "Auction house busy" end
		return table.concat({house(), id, units, total, quote and "quote" or "book"}, "|"),
			nil, units, total
	end
	-- One auction's Bid page (Blizzard's bid frame): the bid, a sum set as Sell's price is (X.MoneyRow),
	-- from the least the house takes (its minBid); then the bid itself, held as a buy is, at or over the
	-- buyout that buyout (WCAHBid), never when the high bid is already yours or the house takes none
	-- (Blizzard's own rule); beside them the high bid, the least next and the buyout. The auction as
	-- the item's look last read it, kept while the house is read again; gone only from a fresh look.
	local bidPlaces, bidAmounts, lastRead = {}, {}, {}
	local function auctionOf(auctionID)
		local l = live(id)
		if not l then
			local kept = lastRead[auctionID]
			if kept then return kept[1], kept[2] end
			return nil
		end
		local a, buyout
		for _, r in ipairs(l.rows or {}) do if r.auctionID == auctionID then a, buyout = r, r.each end end
		for _, b in ipairs(l.bids or {}) do if b.auctionID == auctionID then a = b end end
		lastRead[auctionID] = a and { a, buyout } or nil
		return a, buyout
	end
	local function bidPlace(auctionID)
		local bp = bidPlaces[auctionID]
		if bp then return bp end
		local coin = { 3 }
		local mouseOrder
		bp = { id = "bid:" .. auctionID, title = "Bid", head = place.head, leave = place.leave, hidden = place.hidden,
			icon = place.icon, empty = "Gone: sold or ended" }
		-- the auction's own item (its link, a version's), under the panel's facts
		function bp.tip()
			local a = auctionOf(auctionID)
			return a and (a.link or "item:" .. id) or nil
		end
		function bp.items(tool_)
			bp.square = open() and refresh or nil
			local a, buyout = auctionOf(auctionID)
			if not a then return {} end
			bp.title = a.link or itemName(id) or WAIT
			local least = a.minBid or 0
			local amount = math.max(least, bidAmounts[auctionID] or least)
			local rows = { X.MoneyRow(tool_, "amount", "Bid", amount, function(to) bidAmounts[auctionID] = math.max(least, to) end, coin,
				WC.Mouse() and { direct = true } or nil) }
			local pend = T().Pending()
			local sending = pend and pend.auctionID == auctionID and pend.state == "sent"
			local outright = buyout and amount >= buyout
			local press = { key = "place", name = outright and "Buy" or "Place bid", inline = true,
				right = sending and "Bidding" or money(outright and buyout or amount), wait = sending or nil }
			-- the bid, while one may be placed now: never over the player's own high bid, nor where the
			-- house takes none; else the purchase path's own question
			local highest = a.bidder ~= nil and a.bidder == UnitGUID("player")
			local cost = outright and buyout or amount
			-- held on the sum shown as the hold began (expect), let go once the house takes a message
			press.press = { words = outright and "Buy" or "Bid", secure = true, hold = WC.HOLD, expect = cost, ready = T().Ready,
				fn = function() T().Bid(auctionID, amount, id) end }
			press.cant = highest and "Yours" or least == 0 and "No bids" or select(2, T().CanBuy(id, 1, cost, nil, auctionID))
			-- the auction as this visit's search read it, or no bid: one kept from before the house was
			-- opened is read again first
			-- (a look that read nothing is asked again only by Refresh, square, never at every draw)
			if not press.cant and not T().Listed(auctionID) then
				if T().FailedItem(id) and not T().LookingItem(id) then
					press.cant = "No answer"
				else
					press.cant = "Reading"
					ask(id)
				end
			end
			rows[2] = press
			return rows
		end
		function bp.panel(t)
			if WC.Mouse() then
				mouseOrder = mouseOrder or X.ListingOrder(id, auctionID)
				return mouseOrder(t)
			end
			local a, buyout = auctionOf(auctionID)
			local lines = {}
			if a then
				if a.bid then lines[#lines + 1] = { text = "High bid", value = money(a.bid) } end
				if a.bidder and a.bidder == UnitGUID("player") then lines[#lines + 1] = { text = "Yours", kind = "good" } end
				lines[#lines + 1] = { text = "Least bid", value = money(a.minBid or 0) }
				if buyout then lines[#lines + 1] = { text = "Buyout", value = money(buyout) } end
				local band = a.left and _G["AUCTION_TIME_LEFT" .. (a.left + 1)]
				if band then lines[#lines + 1] = { text = "Left", value = band } end
			end
			local no = refused()
			if no then lines[#lines + 1] = { text = no, kind = "bad" } end
			t:Lines(lines)
		end
		bidPlaces[auctionID] = bp
		return bp
	end
	local BID = { words = "Bid", fn = function(it) X.tool:Push(bidPlace(it.listing.auctionID)) end }
	-- what a listing's row says beside its price: what differs between the rows of one item (the page
	-- names the item, and a version's level its version): how many alike, its seller when the house
	-- gives one
	local function differs(r)
		local words = {}
		if (r.units or 1) > 1 then words[1] = "x" .. WC.Style.Count(r.units) end
		if r.owner then words[#words + 1] = (r.owners or 1) > 1 and ("%s +%d"):format(r.owner, r.owners - 1) or r.owner end
		return words[1] and table.concat(words, "  ") or nil
	end
	-- An item sold a listing at a time: its listings, each its own row (version: a gear version's bonuses,
	-- its listings alone; nil every one; gone: the auctions bought since the page opened, in no row):
	-- those with a buyout, then those with bids alone; with no look, the read's prices for it
	local function listingRows(l, scan, version, mine, gone)
		local function ours(link) return version == nil or (link and Mk().Version(link) or "") == version end
		local rows, mouse = {}, WC.Mouse()
		for i, r in ipairs(l and l.rows or {}) do
			if ours(r.link) and not gone[r.auctionID] then
				local band = r.left and _G["AUCTION_TIME_LEFT" .. (r.left + 1)]
				local row = { key = "listing:" .. (r.auctionID or i), name = money(r.each), detail = differs(r), inline = true,
					tip = r.link or "item:" .. id, right = r.mine and "yours" or band, listing = r }
				if mine and mine.auctionID == r.auctionID then
					row.right = "Buying"
					row.wait = true
				elseif mouse then
					row.thing = r.auctionID and not r.mine or nil
					row.dim = r.mine or nil
				elseif r.auctionID then
					row.press = { words = "Buy", secure = true, hold = WC.HOLD, expect = r.each, ready = T().Ready,
						fn = function() T().BuyListing(r.auctionID, r.each, id) end }
					row.cant = r.mine and "Yours" or select(2, T().CanBuy(id, 1, r.each, nil, r.auctionID))
					if not row.cant and not T().Listed(r.auctionID) then
						if T().FailedItem(id) and not T().LookingItem(id) then
							row.cant = "No answer"
						else
							row.cant = "Reading"
							ask(id)
						end
					end
				end
				-- a listing that also takes bids: triangle is its Bid page
				if not mouse and (r.minBid or 0) > 0 and r.auctionID and not r.mine and open() then row.more = BID end
				rows[#rows + 1] = row
			end
		end
		-- the auctions with no buyout, each a row: the least the next bid may be, the high bid under it
		local first = true
		for i, b in ipairs(l and l.bids or {}) do
			if ours(b.link) then
				local band = b.left and _G["AUCTION_TIME_LEFT" .. (b.left + 1)]
				local canBid = b.auctionID and open() and not b.mine
				local row = { key = "bid:" .. (b.auctionID or i), name = money(b.minBid), detail = differs(b), inline = true,
					tip = b.link or "item:" .. id, right = b.mine and "yours" or band, label = first and "BID ONLY" or nil, bidding = b }
				if mouse then row.dim, row.thing = b.mine or nil, b.auctionID and not b.mine or nil
				else row.dim, row.go = not canBid or nil, canBid and bidPlace(b.auctionID) or nil end
				rows[#rows + 1] = row
				first = false
			end
		end
		if not l then
			for i, r in ipairs(B.FromScan(scan and scan.items[id], nil, version)) do
				rows[#rows + 1] = { key = "read:" .. i, name = money(r.each), right = WC.Style.Count(r.units), dim = true,
					tip = version and B.VersionLink(id, version) or "item:" .. id }
			end
			local bidOnly = B.BidOnly(scan and scan.items[id])
			if bidOnly > 0 and version == nil then
				rows[#rows + 1] = { key = "bidonly", name = "Bid only", right = WC.Style.Count(bidOnly), dim = true, tip = "item:" .. id }
			end
		end
		return rows
	end
	-- An item's versions now (gear: each its bonuses): from a live look, every listing's and bid's by its
	-- link; away, the read's. { { bonus, count, cheapest } }, cheapest first (bid only last)
	local function versionsOf(l, scan, gone)
		if not l then return B.Versions(scan and scan.items[id]) end
		local by, out = {}, {}
		local function add(link, units, each)
			local bonus = link and Mk().Version(link) or ""
			local v = by[bonus]
			if not v then
				v = { bonus = bonus, count = 0 }
				by[bonus], out[#out + 1] = v, v
			end
			v.count = v.count + (units or 1)
			if each and (not v.cheapest or each < v.cheapest) then v.cheapest = each end
		end
		for _, r in ipairs(l.rows) do if not gone[r.auctionID] then add(r.link, r.units, r.each) end end
		for _, b in ipairs(l.bids or {}) do add(b.link, b.units) end
		table.sort(out, function(a, b) return (a.cheapest or math.huge) < (b.cheapest or math.huge) end)
		return out
	end
	-- A gear item of several versions is a level: a row a version, named ("of the Monkey"), its cheapest
	-- and how many are up; cross is that version's listings (the player, 2026-12-06: price rows with no
	-- version said were "technically works but the UI is trash")
	local versionPlaces = {}
	local function versionPlace(bonus)
		local vp = versionPlaces[bonus]
		if vp then return vp end
		vp = { id = "buy:" .. id .. ":" .. bonus, title = WAIT, head = place.head, leave = place.leave, hidden = place.hidden,
			icon = place.icon,
			panel = function(tool_, item) return place.panel(tool_, item) end,
			tip = function() return B.VersionLink(id, bonus) end }
		function vp.items()
			vp.square = open() and not T().LookingItem(id) and refresh or nil
			vp.title = X.VersionName(id, bonus)
			local l, scan = state()
			local pend = T().Pending()
			local got, gone = bought()
			local rows = listingRows(l, scan, bonus, pend and pend.id == id and pend or nil, gone)
			if got then rows[#rows + 1] = { key = "bought", name = "Bought", right = money(got.total), dim = true } end
			return rows
		end
		versionPlaces[bonus] = vp
		return vp
	end
	place.items = function(tool)
		local l, scan, keptOnly = state()
		place.square = open() and not T().LookingItem(id) and refresh or nil
		place.title = itemName(id) or place.title
		local pend = T().Pending()
		local mine = pend and not pend.by and pend.id == id and pend or nil
		local got, gone = bought()
		-- What the item is never follows the look in hand: a look says it, and with none (away, its
		-- read given nothing) the game does (Trade's Commodity, the purchase path's own question).
		-- Only a known commodity has Quantity and Buy; anything else is listings, the read's prices
		-- while no look is held (a bag's page turned into a commodity's as its held buy was let go,
		-- the look dropped by the purchase and the item guessed from its class, 2026-12-06)
		local commodity
		if l then commodity = l.commodity else commodity = T().Commodity(id) end
		if not commodity then
			place.rungs = nil
			local versions = versionsOf(l, scan, gone)
			local rows
			if WC.Mouse() then
				rows = listingRows(l, scan, variant, mine, gone)
				-- Give each listing its variant without turning every suffix into a destination.
				for _, row in ipairs(rows) do
					local a = row.listing or row.bidding
					if a and a.link and #versions > 1 then
						row.detail = X.VersionName(id, Mk().Version(a.link) or "") .. (row.detail and ("   " .. row.detail) or "")
					end
				end
				-- which version the listings are of: a dropdown at the list's top
				if #versions > 1 or variant then
					local names, bonuses, chosen = { "All versions" }, { false }, 1
					for _, v in ipairs(versions) do
						names[#names + 1], bonuses[#bonuses + 1] = X.VersionName(id, v.bonus), v.bonus
						if v.bonus == variant then chosen = #names end
					end
					table.insert(rows, 1, { key = "versions", name = "Version", right = names[chosen],
						choices = { names = names, chosen = chosen, pick = function(j) variant = bonuses[j] or nil end } })
				end
			elseif #versions > 1 then
				rows = {}
				for _, v in ipairs(versions) do
					rows[#rows + 1] = { key = "version:" .. v.bonus, name = X.VersionName(id, v.bonus), detail = ("%s up"):format(WC.Style.Count(v.count)),
						inline = true, right = v.cheapest and money(v.cheapest) or "bid only", tip = B.VersionLink(id, v.bonus), go = versionPlace(v.bonus) }
				end
				local bidOnly = not l and B.BidOnly(scan and scan.items[id]) or 0
				if bidOnly > 0 then
					rows[#rows + 1] = { key = "bidonly", name = "Bid only", right = WC.Style.Count(bidOnly), dim = true, tip = "item:" .. id }
				end
			else
				rows = listingRows(l, scan, nil, mine, gone)
			end
			if got then rows[#rows + 1] = { key = "bought", name = "Bought", right = money(got.total), dim = true, landed = got.at } end
			return rows
		end
		-- a commodity: how many, and the buy
		if not WC.Mouse() then quantityText = nil end
		local rungs = l and l.rows or B.FromScan(scan and scan.items[id])
		local up, total, reach = WC.ReadModel.CommodityOrder(rungs, n)
		local current = l and not keptOnly and not T().FailedItem(id)
		local waiting = not current and (not open() and "At auction house" or T().FailedItem(id) and "Read failed" or "Checking stock")
		local available = waiting or ("%s %s"):format(WC.Style.Count(up), l.full == false and "loaded" or "available")
		local function set(to)
			if mine and mine.state ~= "sent" then T().CancelPurchase("changed") end
			n = math.max(1, current and math.min(math.max(1, up), math.floor(to)) or math.floor(to))
			quantityText = nil
		end
		local function typeIt()
			WC.ToolType(tool, "units", WC.Mouse() and (quantityText or tostring(n)) or "", function(text)
				local to = tonumber(text)
				if WC.Mouse() then
					if mine and mine.state ~= "sent" and text ~= (quantityText or tostring(n)) then T().CancelPurchase("changed") end
					quantityText = text
					if text:match("^%d+$") and to and to >= 1 and (not current or to <= up) then n = to end
				elseif to and to >= 1 then set(to) end
			end, function(row) return row.number end)
		end
		local rows = {}
		rows[1] = { key = "units", name = "Quantity", detail = available,
			number = { text = WC.Mouse() and quantityText or WC.Style.Count(n), onClick = canType() and typeIt or nil,
				onWheel = function(dir)
					set(n + dir)
					tool:Draw()
				end },
			step = function(dir) set(n + dir) end, stepWords = "Fewer / more",
			press = canType() and { words = "Type", fn = typeIt } or nil }
		local buy = { key = "buy", name = "Buy", inline = true, right = waiting or (up < n and (up == 0 and "None up" or "Not enough listed") or money(total)) }
		local quoted = mine and T().Quote(id, n)
		if got then
			buy.right = ("Bought %s   %s"):format(WC.Style.Count(got.units or 1), money(got.total))
			buy.landed = got.at
		elseif mine and mine.state == "sent" then
			buy.right = "Buying"
			buy.wait = true
		elseif quoted then
			-- the house asks more than was shown: its sum, and the seconds it is held
			buy.right = ("%d s   %s"):format(C_AuctionHouse.GetQuoteDurationRemaining(), money(quoted))
		elseif mine then
			buy.right = "Asking"
		end
		-- Kept listings can be drawn, never authorized. Both inputs recheck the same order at release.
		local token, why, units, sum = commodityOrder(not keptOnly and l or nil, rungs, got)
		local function commit()
			if token and T().Ready() and commodityOrder() == token then T().Buy(id, units, nil, nil, true, sum) end
		end
		if not got and not WC.Mouse() then
			buy.press = { words = "Buy", secure = true, hold = WC.HOLD, expect = token, ready = T().Ready, fn = commit }
			buy.cant = why
		end
		if WC.Mouse() then
			local right = got and buy.right or (mine and buy.right) or (sum and money(sum)) or why
			local detail = (quoted and ("%d s quote"):format(C_AuctionHouse.GetQuoteDurationRemaining()))
				or (units and WC.Style.Count(units) .. " units")
			rows[2] = { key = "total", name = "Order total", right = right, detail = detail, wait = buy.wait, landed = buy.landed }
			commodityAction = { label = sum and ("Buy %s for %s"):format(WC.Style.Count(units), money(sum)) or "Buy", token = token, disabled = why, run = commit }
		else rows[2] = buy end
		place.rungs, place.reach = rungs, reach
		return rows
	end
	place.panel = function(tool, item)
		local a = WC.Mouse() and item and (item.listing or item.bidding)
		if a and a.auctionID and not a.mine then return orderOf(a)(tool) end
		if WC.Mouse() and place.rungs then tool:Verbs({ commodityAction }, nil) end
		local quote = live(id)
		local lines, reads = {}, history(house(), id)
		if not T().LookingItem(id) and not T().FailedItem(id) then WC.ChartQuote(reads, quote, house(), id) end
		tool:ShowChart(#reads > 0)
		if item and item.listing then
			-- a listing: its price on the chart, and what is its own
			local r = item.listing
			if #reads > 0 then
				tool.chart:Plot(reads, r.each, nil, 14 * 86400, time(), false)
			end
			if isGear(id) then
				local diffs, worn = against(r.link)
				if worn and #diffs > 0 then lines[#lines + 1] = { text = table.concat(diffs, ", ") } end
			end
			if r.bid then lines[#lines + 1] = { text = "Bid", value = money(r.bid) } end
		else
			-- the ladder, the rungs the quantity reaches lit
			local rungs, reach = place.rungs or {}, place.reach or 0
			if #reads > 0 then
				tool.chart:Plot(reads, rungs[reach] and rungs[reach].each or nil, nil, 14 * 86400, time(), false)
			end
			-- six rungs, or as many as the quantity reaches; in a panel with fewer lines than that
			-- (two kept for the house's words under them) the far ones are one line, counted
			local most = 1
			local wanted = math.min(#rungs, math.max(6, reach))
			local shown = math.min(wanted, math.max(1, tool:LinesFit() - 2))
			if shown < wanted then shown = math.max(1, shown - 1) end
			for i = 1, shown do most = math.max(most, rungs[i].units) end
			for i = 1, shown do
				local r = rungs[i]
				lines[#lines + 1] = { text = money(r.each), count = "x" .. WC.Style.Count(r.units), bar = r.units / most,
					lit = not r.mine and i <= reach, mark = r.mine and MINE or (i <= reach and BRONZE or nil) }
			end
			if shown < wanted then lines[#lines + 1] = { text = ("%d more prices"):format(wanted - shown), kind = "dim" } end
		end
		local no = refused()
		if no then lines[#lines + 1] = { text = no, kind = "bad" } end
		-- why the house was not read (its versions not asked, no answer), as the reads say it
		local failed = open() and not T().FreshItem(id, 60) and T().FailedItem(id)
		if failed then lines[#lines + 1] = { text = failed.why, kind = "bad" } end
		tool:Lines(lines)
	end
	return place
end

function X.BuyPlace(id) return buyPlace(id) end

-- An errand as the mouse reads it, in the Counter's errands and at the mailbox (MailPlaces.lua): what it is, how far
-- along, its note, its terms and why it cannot act now; its verbs are its row's own (ToolMouse.lua)
function X.ErrandDetails(t, e, key)
	local E = WC.Errands
	local rows = { { text = e.text or "Errand" } }
	local p = E.Progress(e)
	if p then rows[#rows + 1] = { text = ("%d of %d %s"):format(p.got, p.of, p.kind) } end
	local can, why, _, terms = E.CanPress(e, true)
	if can and not terms then terms = select(2, E.PressOf(e, true)) end
	for _, v in ipairs({ e.note or "", terms or "", E.FailedWords(e) or "", not can and why or "" }) do
		if v ~= "" then rows[#rows + 1] = { text = v } end
	end
	t:Details(rows, key)
end

X.wanted = wanted -- the Counter's Buy door says it beside it
-- The Buy front ------------------------------------------------------------------------------------
X.front = { id = "buying", title = "Buy", layout = "full", empty = "never read", closed = function() return not open() end,
	head = function() return money(GetMoney()), readAge() end, progress = progress,
	clear = function(tool)
		if X.query == "" then return end
		return { words = "Clear", fn = function()
			X.query = ""
			tool:Draw()
		end }
	end,
	icon = function() return [[Interface\Icons\INV_Misc_Bag_10]] end }
-- with the mouse the search's words are cleared from the header (circle, the controller's)
function X.front.verbs(t)
	if X.query ~= "" then return { { label = "Clear search", run = function()
		X.query = ""
		focus(t)
	end } } end
end
function X.front.items(tool)
	X.tool = tool
	startCatalogue()
	local out = { fieldRow() }
	if X.query ~= "" then
		if X.Reading() then return out end
		-- the matches' list as the job made it, the same list while they stand (a draw as a letter is
		-- typed lays nothing again: Style.List keeps a list it was given before). Rows stand while new
		-- words are matched, their label naming the words they answer (the last words' count stood
		-- plainly under the new words, 2026-12-09).
		local rows, _, answers = matches()
		local first = rows[2]
		if first then
			local label = ("%s FOUND"):format(WC.Style.Count(#rows - 1))
			if answers ~= X.query then label = ('%s FOR "%s"'):format(label, (answers or ""):upper()) end
			first.label = label
		end
		return rows
	end
	for i, w in ipairs(wanted()) do
		out[#out + 1] = { key = "want:" .. w.key .. ":" .. w.id, name = itemName(w.id) or WAIT, detail = ("%d still wanted, for %s"):format(w.units, w.text),
			icon = itemIcon(w.id), tip = "item:" .. w.id, go = X.BuyPlace(w.id),
			label = i == 1 and "WANTED" or nil }
	end
	local r = recent()
	for i = 1, math.min(5, #r) do
		out[#out + 1] = { key = "recent:" .. r[i], name = itemName(r[i]) or WAIT, icon = itemIcon(r[i]),
			tip = "item:" .. r[i], go = X.BuyPlace(r[i]), label = i == 1 and "RECENT" or nil }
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
			icon = itemIcon(t.id), tip = "item:" .. t.id, go = X.BuyPlace(t.id), label = i == 1 and "BOUGHT THIS VISIT" or nil }
	end
	return out
end
-- a new read: the catalogue made again (the page in view is drawn again by the tab's own messages,
-- AuctionCounter.lua)
local M = WC.Module("AuctionBuying")
M:On("MARKET_SCAN", function() startCatalogue() end)
M:On("AH_BROWSED", joinBrowsed)
