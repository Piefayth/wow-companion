-- The Counter's catalogue and item market. Browse reads are built in bounded slices.
-- Browse, Recent and Bought this visit share a search field.
-- A held controller press or a named mouse button accepts the displayed terms through WC.Trade.
if WC.Saved then WC.Saved("WowCompanion_Counter", "WowCompanionCounterDB") end
local B = WC.AuctionBuy
local K = WC.Kept("AuctionBuying")
local X = WC.AuctionBuying or { query = "" }
WC.AuctionBuying = X
function X.Tool() return K.tool end
function X.SetTool(t) K.tool = t end

local function T() return WC.Trade end
local function Mk() return WC.Market end
local function money(c) return WC.Style.Money(c or 0) end
local function ago(t) return t and WC.Style.Ago(t) or "never read" end
X.ago = ago
local function house() return Mk().Open() or Mk().Home() end
local function open() return Mk().Open() ~= nil end
-- an item's name and what is known with it (WC.Item: the game's, else the packed one, else asked; a
-- page showing one still to come is drawn again as it arrives, ToolPage's ITEM_ARRIVED)
local item, itemName = WC.Item, WC.ItemName
local function itemIcon(id) return C_Item.GetItemIconByID(id) end
-- a gear version's name ("Spinel Ring of the Monkey"; bonus as the reads key it, "" the plain one): its
-- link's
function X.VersionName(id, bonus) return itemName(B.VersionLink(id, bonus)) end

-- The catalogue of the house's newest read, built a slice a frame (thousands of items: one frame
-- would freeze): items { [id] = { id, up (units listed), low (cheapest each), class, sub, slot (what is
-- worn: where), name, words } }, order (their IDs as entered), shelves (the kinds the shelves are laid
-- from: [class, sub, slot] = { class, sub, slot, n items }, so a shelf counts kinds, never walks the
-- items), and the measures read with it, evidence per item (Market.Evidence: normal, perDay). An
-- item's name (and its words, AuctionBuy.Words, what Find matches) is WC.Item's: most of a read's items
-- are not in the client's cache (5,388 of 7,115 on 2026-12-05), so the packed answer names them at
-- once; an item it lacks is asked of the game as the catalogue is built and filled in as it arrives
-- (ITEM_ARRIVED), and on a client in another language each packed name gives way to the game's as it
-- comes. Each name change advances named so Find can include newly named matches.
-- Built, its orders are sorted a slice a frame (WC.Sorting), and again whenever names or the house's
-- answers have come since: orders.name (by name), .sold (most sold first, then by name: Find's order
-- within a match), .under (furthest under usual first, of those under it). A list is then a walk down
-- an order, never a sort of its own.
-- `cat` (X.cat) is the catalogue shown, done once it has its orders; cat.version counts the catalogues
-- shown and cat.ordered the sets of orders made, what a list's rows are kept by. A newer read of the
-- same house (or its history's view changed) is built and sorted behind it (`K.nxt`) and takes its
-- place whole in one frame: the lists shown stand until then (a scan kept emptied every list for a bar
-- until the new one was built, 2026-12-09). Only a house with no catalogue shown (the first, or
-- another house) waits on the bar: cat emptied, not done.
local function blank()
	return { items = {}, order = {}, shelves = {}, unnamed = {}, waiting = 0, unloadable = 0, named = 0, live = 0, under = 0 }
end
if not X.cat then
	X.cat = blank()
	X.cat.version, X.cat.ordered, X.cat.done = 0, 0, false
end
local cat = X.cat
-- The background job and its pending build and sort survive a file reload together.
function X.Building() return K.nxt end
-- named: its words, and what is known of it with the name (the level it needs, its quality); the words
-- are the shown catalogue's for the same name (each read made a read's thousands again)
local function named(c, it, name, quality, level)
	if not it.name and it.unloadable then c.unloadable, it.unloadable = c.unloadable - 1, nil end
	local was = cat.items[it.id]
	local words = was and was ~= it and was.name == name and was.words or B.Words(name)
	it.name, it.words, it.level, it.quality = name, words, level, quality
	c.named = c.named + 1
	it.namedAt = c.named
end
local sortOrders, enter -- below: the orders sorted again; an item entered
-- the place shown drawn again when it lists the catalogue's items (a list, or the front's matches):
-- a name or a new order changes its rows, nothing else's
function X.Lists()
	local tool = K.tool
	local place = tool and tool:Top()
	if place and (place.lists or (place == X.front and X.query ~= "")) then tool:Later() end
end
if WC.StartupDeclare then WC.StartupDeclare("Auction orders published", "Auction names settled") end
local function catalogueMark()
	if WC.StartupMark and cat.at and cat.orders and cat.orders.named == cat.named and cat.orders.live == cat.live then
		WC.StartupMark("Auction orders published", cat.at)
		if cat.waiting == 0 then WC.StartupMark("Auction names settled", cat.unloadable) end
	end
end
-- an item of a catalogue's that arrived: named (again, in another language: the game's own in place of
-- the packed one), or counted unloadable. The arrivals are kept (K.arrived: id -> ok) and taken by the
-- catalogue's background job, never in the bus's dispatch: a batch of hundreds named at once ran
-- 0.4 ms in the item clock's OnUpdate, outside every slice (this PC's saves, 2026-12-17)
K.arrived = K.arrived or {}
local function takeArrived(stop)
	local changed, n = false, 0
	for id, ok in pairs(K.arrived) do
		n = n + 1
		if n % 64 == 0 and debugprofilestop() >= stop then break end
		K.arrived[id] = nil
		for _, c in ipairs({ cat, K.nxt }) do
			local it = c.items[id]
			local name, quality, level = item(id)
			if it and c.unnamed[id] then
				changed = true
				if name then named(c, it, name, quality, level)
				else c.unloadable, it.unloadable = c.unloadable + 1, true end
				c.unnamed[id], c.waiting = nil, c.waiting - 1
			elseif it and ok and name and name ~= it.name then
				changed = true
				named(c, it, name, quality, level)
			end
		end
	end
	if changed then -- else another's items: nothing here changed
		catalogueMark()
		sortOrders()
		X.Lists()
	end
	return next(K.arrived) == nil
end
local function arrived(ids)
	for id, ok in pairs(ids) do K.arrived[id] = K.arrived[id] or ok end
	WC.Background(K.run)
end
local function shelfKey(it)
	return ("%s:%s:%s"):format(tostring(it.class), tostring(it.sub), tostring(it.slot))
end
function enter(c, id, up, low, h, row)
	local _, _, _, slot, _, class, sub = C_Item.GetItemInfoInstant(id)
	local ev = row and row.verified and row or Mk().Evidence(h, id)
	local it = { id = id, up = up, low = low, class = class, sub = sub, slot = slot,
		normal = ev and ev.normal, perDay = ev and ev.perDay }
	c.items[id] = it
	c.order[#c.order + 1] = id
	local kind = shelfKey(it)
	local shelf = c.shelves[kind]
	if not shelf then
		shelf = { class = class, sub = sub, slot = slot, n = 0 }
		c.shelves[kind] = shelf
	end
	shelf.n = shelf.n + 1
	local name, quality, level = item(id)
	if name then named(c, it, name, quality, level)
	elseif WC.ItemAsk(id) then c.unnamed[id], c.waiting = true, c.waiting + 1
	else c.unloadable, it.unloadable = c.unloadable + 1, true end
	return it
end
-- Only the published catalogue takes visit prices. Keep the snapshot's stock and
-- sorted orders so closing can restore them without decoding the scan again.
local function joinBrowsed()
	if not cat.done then return end
	local changed
	for id, b in pairs(T().Browsed()) do
		local it = cat.items[id]
		if not it or it.up ~= b.up or it.low ~= b.low then
			cat.visit = cat.visit or { stock = {}, size = #cat.order, orders = cat.orders, under = cat.under }
			local v = cat.visit
			if not it then
				enter(cat, id, b.up, b.low, cat.house or house())
			else
				v.stock[id] = v.stock[id] or { up = it.up, low = it.low }
				it.up, it.low = b.up, b.low
			end
			changed = true
		end
	end
	if changed then
		cat.live, cat.seed = cat.live + 1, nil
		if K.sorting and K.sorting.c == cat then K.sorting = nil end
		sortOrders()
		X.Lists()
	end
end
local function clearBrowse()
	local v = cat.visit
	if not v then return end
	if K.sorting and K.sorting.c == cat then K.sorting = nil end
	for id, s in pairs(v.stock) do
		local it = cat.items[id]
		it.up, it.low = s.up, s.low
	end
	for i = #cat.order, v.size + 1, -1 do
		local id = cat.order[i]
		local it = cat.items[id]
		local key = shelfKey(it)
		local shelf = cat.shelves[key]
		shelf.n = shelf.n - 1
		if shelf.n == 0 then cat.shelves[key] = nil end
		if cat.unnamed[id] then cat.waiting = cat.waiting - 1 end
		if it.unloadable then cat.unloadable = cat.unloadable - 1 end
		cat.items[id], cat.unnamed[id], cat.order[i] = nil, nil, nil
	end
	cat.visit, cat.orders, cat.under, cat.live = nil, v.orders, v.under, v.orders.live
	cat.ordered = cat.ordered + 1
	sortOrders()
	X.Lists()
end

-- the background work here (the catalogue built, its orders sorted, a list's rows made, a search
-- matched) is Core's, in the frame's one budget for it (WC.Background); BUDGET is a page's own
-- first slice, made inside its draw
local BUDGET = 3
K.run = K.run or function(stop) return K.build(stop) end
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
		K.nxt, K.pending = nil, nil
		if K.sorting and K.sorting.c ~= cat then K.sorting = nil end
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
		K.nxt, K.pending = nil, nil
		return
	end
	if of(K.nxt) then return end
	-- a house's first catalogue is waited on: a newer read is built once it is shown, behind it, never in
	-- its place (the bar began again from nothing, 2026-12-09)
	if not cat.done and K.nxt and K.nxt.house == h then return end
	-- another house's catalogue stands for none of this one's: emptied, the lists wait on the bar
	if cat.house ~= h and (cat.done or cat.scan) then
		local version, ordered = cat.version, cat.ordered
		for k in pairs(cat) do cat[k] = nil end
		for k, v in pairs(blank()) do cat[k] = v end
		cat.version, cat.ordered, cat.done = version + 1, ordered, false
		K.sorting = nil -- its sort was the other house's
	end
	if K.sorting and K.sorting.c ~= cat then K.sorting = nil end
	K.nxt = blank()
	K.nxt.scan, K.nxt.house, K.nxt.view, K.nxt.at = scan, h, view, scan.taken
	-- Only the sliced view sorts determine display order. Don't sort the entire
	-- house by ID inside the frame that starts the refresh.
	local ids = scan.items.ids
	if not ids then
		ids = {}
		for id in pairs(scan.items) do ids[#ids + 1] = id end
	end
	local seed = Mk().CatalogueSeed and Mk().CatalogueSeed(h, scan)
	if seed then
		K.nxt.seed = {}
		for key, order in pairs(seed.orders) do K.nxt.seed[key] = order end
	end
	K.pending = { ids = ids, i = 1, h = h, blocks = seed and seed.blocks, block = 1, rows = seed and {} }
	WC.Background(K.run)
end
-- the orders sorted: a catalogue built behind first (it is shown once they are), else the one shown,
-- again, when names or the house's answers came since its last
function sortOrders()
	if K.sorting then return end
	local c = K.nxt and not K.pending and K.nxt or nil
	if not c then
		if not cat.done then return end
		if cat.orders and cat.orders.named == cat.named and cat.orders.live == cat.live then return end
		c = cat
	end
	local jobs = {}
	for i, o in ipairs(B.Orders) do jobs[i] = { key = o[1], o = o } end
	K.sorting = { c = c, jobs = jobs, orders = { named = c.named, live = c.live } }
	WC.Background(K.run)
end
-- each order's items gathered, sorted, then read off as IDs, a step at a time within stop
local function sortSome(stop)
	local s = K.sorting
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
					j.job = WC.Sorting(list, cmp, s.spare)
				end
				while not j.job.out do
					if debugprofilestop() >= stop then return end
					WC.SortSome(j.job, 400)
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
	K.sorting = nil
	if c == K.nxt then
		K.nxt, c.orders = nil, s.orders
		publish(c)
		startCatalogue() -- a newer read kept while it was built
	elseif c == cat then
		cat.orders, cat.ordered = s.orders, cat.ordered + 1
		catalogueMark()
		X.Lists()
	end
	sortOrders()
end
local function enterItems(p,c,stop)
	local function pace()
		if debugprofilestop() >= stop then stop = coroutine.yield() end
	end
	while p.i <= #p.ids do
		pace()
		local id = p.ids[p.i]
		local row = p.rows and p.rows[id]
		local up, low
		if row then up, low = row.up, row.low else up, low = B.Stock(c.scan.items[id],pace) end
		if up > 0 then enter(c, id, up, low, p.h, row) end
		p.i = p.i + 1
	end
	pace()
	return true
end
function K.build(stop)
	if next(K.arrived) and not takeArrived(stop) then return false end
	local p = K.pending
	if not p then
		if K.sorting then sortSome(stop) end
		return K.sorting == nil and K.pending == nil and next(K.arrived) == nil
	end
	local c = K.nxt
	while p.blocks and p.block <= #p.blocks do
		if debugprofilestop() >= stop then return false end
		if not p.decode then
			p.decode = coroutine.create(function(untilTime)
				return Mk().CatalogueBlock(p.h, p.blocks[p.block], untilTime)
			end)
		end
		local ok, rows = coroutine.resume(p.decode, stop)
		if ok and coroutine.status(p.decode) ~= "dead" then return false end
		p.decode = nil
		if not ok then p.rows, p.blocks, c.seed = nil, nil, nil; break end
		for _, row in ipairs(rows) do p.rows[row.id] = row end
		p.block = p.block + 1
	end
	p.enter = p.enter or coroutine.wrap(function(deadline) return enterItems(p,c,deadline) end)
	if p.enter(stop) then
		K.pending = nil
		sortOrders()
	end
	return false
end
-- Warm once at login. A house visit starts a new slice of the trade record.
if not K.events then
	K.events = CreateFrame("Frame")
	K.events:RegisterEvent("PLAYER_ENTERING_WORLD")
	K.events:RegisterEvent("AUCTION_HOUSE_SHOW")
	K.events:RegisterEvent("AUCTION_HOUSE_CLOSED")
end
K.events:SetScript("OnEvent", function(self, event)
	if event == "PLAYER_ENTERING_WORLD" then
		self:UnregisterEvent(event)
		startCatalogue()
	else
		clearBrowse()
		X.StopInspecting()
		if event == "AUCTION_HOUSE_SHOW" then K.visitStart = #T().Record() + 1 end
	end
end)
-- How far the catalogue a page waits on is (none shown for this house yet), in its stages: done, total,
-- stage, 3 (1 the seed's blocks read, 2 the items entered, 3 the orders sorted; a stage with no work
-- is passed at once); nil while one is shown (a newer one is built behind it, never waited on)
function X.Reading()
	startCatalogue()
	if cat.done or not K.nxt then return nil end
	local p = K.pending
	if p and p.blocks and p.block <= #p.blocks then return p.block - 1, #p.blocks, 1, 3 end
	if p then return p.i - 1, #p.ids, 2, 3 end
	local share, s = 0, K.sorting
	if s and s.c == K.nxt then
		for _, j in ipairs(s.jobs) do
			share = share + (s.orders[j.key] and 1 or j.job and j.job.share or 0) / #s.jobs
		end
	end
	return share, 1, 3, 3
end

-- what was bought this visit (the trade record's, since the house last opened), newest first
function X.boughtThisVisit()
	local visitStart = K.visitStart
	local out = {}
	if not visitStart then return out end
	local list = T().Record()
	for i = #list, visitStart, -1 do
		local t = list[i]
		if t.ev == "bought" then out[#out + 1] = t end
	end
	return out
end

-- the items whose Buy page was last opened, newest first (derived from what the player did; never
-- added to by hand: no favourites)
local function recent()
	if not WowCompanionCounterDB then return {} end
	WowCompanionCounterDB.recent = WowCompanionCounterDB.recent or {}
	return WowCompanionCounterDB.recent
end
local function remember(id)
	local r = recent()
	for i = #r, 1, -1 do if r[i] == id then table.remove(r, i) end end
	table.insert(r, 1, id)
	for i = #r, 15, -1 do r[i] = nil end
end

-- A list of items (Find, a shelf, under usual, most sold, all recent): its rows, each an item to buy,
-- its name the catalogue's when it has one (asked of the game only for a row made, never for a list).
-- Every list is whole (Style.List makes frames only for the rows in view).
local buyPlaces = {} -- id -> its Buy page, one a session (a list of thousands made a page a row at each draw)
local function destination(id)
	local place = buyPlaces[id]
	if not place then
		place = { place = X.BuyPlace(id) }
		buyPlaces[id] = place
	end
	return place
end
-- An item's row is made as its key, the catalogue's item it shows (it: the catalogue it was made from,
-- so a row shown while a newer one takes its place still reads its own) and how it speaks (says(it) ->
-- detail, right); its words, icon and Buy page are made when first asked, which is when it is laid or
-- drawn (a list of thousands made every row's words at once: 25 ms in a frame). Its name is read at
-- each ask, never kept: one still to come, or a packed one the game's own replaces (another language),
-- is the newest the catalogue or WC.Item has.
local ASK = {
	name = function(r)
		local it = r.it
		return (it and it.name) or itemName(r.id)
	end,
	icon = function(r) return { file = itemIcon(r.id) } end,
	tip = function(r) return "item:" .. r.id end,
	dest = function(r) return destination(r.id) end,
	detail = function(r) return (r.says(r.it)) end,
	right = function(r) return select(2, r.says(r.it)) end,
}
local ROW = { __index = function(r, k)
	local ask = ASK[k]
	if not ask then return nil end
	return ask(r)
end }
local resolvePrice
local function itemRow(id, says, it, kind)
	local make = kind == "door" and WC.Row.Door or WC.Row.Thing
	return setmetatable(make { key = "item:" .. id, id = id, it = it, says = says, resolve = resolvePrice }, ROW)
end
local function upSays(it)
	return ("%s up"):format(WC.Style.Count(it.up)), it.low and money(it.low) or "bid only"
end
-- The row reads its item's measures on demand. A new price for one item
-- doesn't invalidate every row on the shelf.
local function upRow(it)
	if not it.row then it.row = itemRow(it.id, upSays, it) end
	return it.row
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
-- Only the selection still visible on the next frame asks for a new book.
-- AH_LOOK redraws the page when another request finishes.
local inspected, expires
local agentCode = WC.AgentCode
function X.StopInspecting() inspected = nil end
-- the selection still wants its own read: background reads wait for it
function X.Selecting() return inspected ~= nil and inspected.state ~= "asked" end
function X.Inspecting(row, as)
	return T().Looking(as) or inspected and inspected.row == row and inspected.as == as and inspected.state == "queued"
end
function X.Expires(l)
	if l.at then expires = math.min(expires or math.huge, l.at + WC.ReadModel.FRESH) end
end
function X.Expired(now)
	if expires and now > expires then expires = nil return true end
	return false
end
local function redraw()
	if K.tool then K.tool:Later() end
end
-- One background job for every selection: a later selection replaces what it sends.
local function sendInspected()
	local s, t = inspected, T()
	if not (s and s.state == "queued") then return true end
	s.state = nil
	if s.house ~= Mk().Open() or t.Looking() then return true end
	s.state = "asked"
	if s.as then t.Look(s.id, s.done, s.key) else t.LookItem(s.id, s.done) end
	return true
end
-- done: called with the answer (default: the page drawn again)
function X.Inspect(row, id, key, as, force, done)
	if not id or not open() then return X.StopInspecting() end
	local t = T()
	if not inspected or inspected.row ~= row or inspected.as ~= as or inspected.house ~= house() then
		inspected = { row = row, as = as, house = house() }
	end
	if as and t.Looking(as) or not as and t.LookingItem(id) then
		inspected.state = "asked"
		return nil, "reading"
	end
	if inspected.state == "queued" then return nil, "reading" end
	if not force and inspected.state == "asked" then
		if as and t.LookFailed(as) or not as and t.FailedItem(id) then return nil, "no answer" end
		local l
		if as then l = t.Fresh(as) else l = t.FreshItem(id, WC.ReadModel.FRESH) end
		if l then X.Expires(l); return l, l.full and "live" or "incomplete" end
	end
	inspected.state = nil
	if not t.Looking() and not agentCode() then
		inspected.state, inspected.id, inspected.key, inspected.done = "queued", id, key, done or redraw
		WC.Background(sendInspected)
	end
	return nil, "reading"
end

-- The selected catalogue row and its preview quote the same search. Source rows
-- are reused across draws; release overrides when the cursor moves on.
function resolvePrice(row, chosen)
	row.right, row.detail = nil, nil
	if not chosen and not (WC.Mouse() and K.tool:Pointed() == row.ident) then return end
	local l, status = X.Inspect(row.id, row.id)
	if not status then return end
	if not l then
		-- Keep the detail line in the measured row while its count is unavailable.
		row.right, row.detail = status, "Listings"
		return
	end
	local low = l.rows[1]
	row.right = low and money(low.each) or not l.full and "Incomplete" or (l.total or 0) > 0 and "bid only" or "None up"
	row.detail = l.full and ("%s up"):format(WC.Style.Count(l.total)) or "Incomplete"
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
		return geterrorhandler()(WC.Stacked(m.co, rows))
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
-- Reverse order turns the view backwards. The chosen chip is
-- marked (Style.Chips' sort arrow); what an order cannot place (UNKNOWN) stays last either way.
local function listPlace(id, title, set, viewed)
	local kept, view, reversed = {}, viewed, false
	local shown -- the rows last shown, whichever view: what stands while another view's are made
	local place
	local reverse = { label = "Reverse order", run = function() reversed = not reversed end }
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
				co = coroutine.create(function()
					local rows, items, counts = set(view, reversed)
					while not WC.Row.Prepare(rows, deadline) do coroutine.yield() end
					return rows, items, counts
				end) }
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
	verbs = function()
		local m = current()
		return viewed and m and m.items and { reverse } or {}
	end,
	items = function()
		local m = current()
		return m and m.rows or {}
	end, empty = "No matches", hidden = X.StopInspecting, leave = X.StopInspecting, panel = function(tool, item)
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
local canType = WC.CanType
-- Each submitted search can find new listings, even for the same words.
local function focus(tool)
	WC.ToolType(tool, "find", X.query, function(text) X.query = text end, nil, function()
		if open() and X.query ~= "" then T().Browse({ words = X.query }) end
	end)
end
-- The search's field, the front's first row: one row, its words and state set at each draw (the
-- matches under it stand as they were laid)
local field = WC.Row.Field { key = "find", widget = { type = "search" } }
local SEARCH = { words = "Search", fn = function() focus(K.tool) end }
local function fieldRow()
	field.name, field.tone = X.query ~= "" and X.query or "Search", X.query == "" and "hint" or nil
	-- the names the game has still to send, what Find cannot match yet
	field.right = cat.waiting > 0 and ("%s unnamed"):format(WC.Style.Count(cat.waiting)) or nil
	field.action = canType() and SEARCH or nil
	return field
end
-- The read's named items the words match, every one, ordered by match,
-- then estimated departures and name: a walk down the most-sold order (cat.orders.sold), each match's row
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
			it.door = it.door or itemRow(id, upSays, it, "door")
			b[#b + 1] = it.door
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
	-- Only the first row owns a query-specific count. The rest can be
	-- shared across successive searches without leaking an old label.
	if rows[2] and not j.first then
		j.first = itemRow(rows[2].id, upSays, rows[2].it, "door")
		rows[2] = j.first
	end
	if not WC.Row.Prepare(rows, stop) then return false end
	shown.version, shown.ordered, shown.words, shown.query, shown.ids, shown.n = j.version, j.ordered, q, j.query, j.ids, j.n
	shown.rows = rows
	job = nil
	if K.tool then K.tool:Later() end
	return true
end
-- the page's rows for the words typed (the field, then the matches of those shown until the new ones
-- are matched), whether the words' own are still being matched, and the words the rows answer
local function matches()
	local n = cat.named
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
local underPlace = listPlace("under", "Under usual", function()
	return walk("under", nil, function(it) return itemRow(it.id, underSays, it) end)
end)
local soldPlace = listPlace("sold", "Most sold", function()
	return walk("sold", function(it) return (it.perDay or 0) > 0 end,
		function(it) return itemRow(it.id, soldSays, it) end)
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
		rows[#rows + 1] = WC.Row.Door { key = ("%s:%s"):format(id, tostring(key)), name = g.name, right = g.n > 0 and WC.Style.Count(g.n) or nil,
			dest = { place = shelfPlace(("%s:%s"):format(id, tostring(key)), g.name, function(it)
				return within(it) and (level(it)) == key
			end, depth + 1, below) } }
	end
	return rows
end
local shelvesPlace = shelfPlace("shelves", "Shelves", function(it) return it.class ~= nil end, 1, {})

local function history(h, id)
	local reads = {}
	for _, r in ipairs(Mk().Series(h, id)) do reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
	return reads
end

-- At the house the preview's prices come only from the highlighted item's search.
function X.Preview(tool, id, lines)
	lines = lines or {}
	if not id then X.StopInspecting(); return tool:Lines(lines) end
	local h = house()
	local reads = history(h, id)
	local l, status = X.Inspect(id, id)
	local rungs, bidOnly = {}, 0
	if status then
		lines[#lines + 1] = { kind = "head", text = "ON THE HOUSE", value = status }
		if l then
			rungs = B.FromLook(l.rows)
			for _, b in ipairs(l.bids or {}) do bidOnly = bidOnly + b.units end
			if l.full and #rungs == 0 and bidOnly == 0 then lines[#lines + 1] = { text = "None up" } end
			WC.ChartQuote(reads, l, h, id)
		end
	else
		local scan = Mk().Latest(h)
		if scan then
			lines[#lines + 1] = { kind = "head", text = "LAST SCAN", value = ago(scan.taken) }
			rungs, bidOnly = B.FromScan(scan.items[id])
		end
	end
	tool:ShowChart(#reads > 0)
	if #reads > 0 then
		tool.chart:Plot(reads, nil, nil, 14 * 86400, time(), false)
	end
	for i = 1, math.min(3, #rungs) do
		lines[#lines + 1] = { text = ("%s   x%s"):format(money(rungs[i].each), WC.Style.Count(rungs[i].units)) }
	end
	if #rungs > 3 then lines[#lines + 1] = { text = ("%d more prices"):format(#rungs - 3), kind = "dim" } end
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
	T().LookItem(id, redraw)
end
local function live(id)
	if not open() or T().LookingItem(id) or T().FailedItem(id) then return end
	local l = T().FreshItem(id, WC.ReadModel.FRESH)
	if l then X.Expires(l); return l end
	ask(id)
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
-- An auction is identified by its house, item and auction ID. Buy and Bid use the same
-- live listing and the same terms check. The selected auction owns its typed bid.
function X.ListingOrder(id, auctionID)
	local owner, coin, amount, errors = house(), { 3 }, nil, {}
	local function listing()
		if house() ~= owner or not open() then return end
		local l = live(id)
		for _, r in ipairs(l and l.rows or {}) do if r.auctionID == auctionID then return r, r.each end end
		for _, r in ipairs(l and l.bids or {}) do if r.auctionID == auctionID then return r end end
	end
	local function quote(bid, r, buyout)
		if not open() or owner ~= house() then return nil, "Away" end
		if T().LookingItem(id) then return nil, "Reading" end
		if not r then
			local book = T().FreshItem(id, WC.ReadModel.FRESH)
			return nil, T().FailedItem(id) and "No answer" or book and (book.full and "Gone" or "Not listed") or "Reading"
		end
		local book = T().FreshItem(id, WC.ReadModel.FRESH)
		if not book or not book.full or book.partial then return nil, "Incomplete" end
		if r.units ~= 1 then return nil, "Check quantity" end
		local least = r.minBid or 0
		local cost, buys, why
		if not T().Listed(auctionID) then return nil, T().FailedItem(id) and "No answer" or "Reading" end
		if bid then
			if next(errors) then return nil, "Check amount" end
			cost, buys, why = T().BidQuote(auctionID, amount or least, id)
		else
			cost, buys = buyout, true
			why = r.mine and "Yours" or not cost and "No buyout" or select(2, T().CanBuy(id, 1, cost, nil, auctionID))
		end
		local words = cost and ((buys and "Buy for " or "Bid ") .. money(cost)) or nil
		if why then return nil, why, words end
		return table.concat({ house(), id, auctionID, r.link or "", r.units or 1, buyout or 0, r.bid or 0,
			least, buys and "buy" or "bid", cost }, "|"), nil, words, cost, buys
	end
	local function action(bid, r, buyout)
		local token, why, words = quote(bid, r, buyout)
		if token and (T().FailedItem(id) or not T().FreshItem(id, WC.ReadModel.FRESH)) then token, why = nil, "Reading" end
		return { cant = why, words = words or (bid and "Bid" or "Buy"), secure = true, hold = WC.HOLD, expect = token, ready = T().Ready, reserve = T().Hold,
			fn = function()
				if T().FailedItem(id) then return end
				local now, _, _, cost, buys = quote(bid, listing())
				if not token or token ~= now or not T().Ready() then return end
				if buys then T().BuyListing(auctionID, cost, id) else T().Bid(auctionID, cost, id) end
			end }
	end
	return {
		buy = function(r) return action(false, r, r.each) end,
		form = function(t, subject, r)
			local current, each = listing()
			local least = (current or r).minBid or 0
			local have = amount or least
			local field = WC.MoneyRow(t, "amount", "Bid", have, function(n) amount = n end, coin, {
				validate = function(i, n, total)
					local ok = n and n >= 0 and (i == 1 or n < 100) and total <= 9007199254740991
					errors[i] = not ok or nil
					return ok
				end })
			local press = action(true, current, each)
			if press.cant == "Reading" and not T().FailedItem(id) then ask(id) end
			t:Form(subject.ident, "Bid", { field, WC.Row.Command { key = "place", name = press.words,
				right = press.cant, action = press, inline = true } })
		end,
	}
end

-- A commodity has Quantity and one Buy command. Gear has listings and a bid form beside them.
local function buyPlace(id)
	local n = 1
	local variant, orders, quantityText, reversed, reopen
	local since = time() -- the page's own purchases are those from its opening on
	local place = { id = "buy:" .. id, title = itemName(id), closed = function() return not open() end,
		enter = function()
			since = time()
			variant, orders, quantityText, reversed = nil, {}, nil, false
			X.StopInspecting()
			reopen = nil
			remember(id)
			ask(id)
		end,
		icon = function() return itemIcon(id) end,
		-- the page is one item's: under the panel's facts wherever the row lit has no item of its own
		-- (a commodity's Quantity and Buy)
		tip = function() return "item:" .. id end }
	local function leave()
		reopen = true
		local p = T().Pending()
		if p and not p.by and p.id == id and p.state ~= "sent" then T().CancelPurchase("left") end
	end
	place.leave, place.hidden = leave, leave
	-- Only the current search supplies listings. Empty and failed are different outcomes.
	local function state()
		if reopen and open() then reopen = nil; ask(id) end
		return live(id)
	end
	place.head = function()
		local l = state()
		local gold = money(GetMoney())
		if T().LookingItem(id) then return gold, "reading" end
		if not l then return gold, "no answer" end
		return gold, l.full == false and "incomplete" or "live"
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
	-- Refresh goes through the same search as entry.
	function place.verbs()
		local verbs = { { label = "Refresh", disabled = not open() and "Away" or T().LookingItem(id) and "Reading" or nil,
			run = function() ask(id) end } }
		local l = state()
		if (l and not l.commodity) or (not l and T().Commodity(id) == false) then
			verbs[#verbs + 1] = { label = "Reverse order", run = function() reversed = not reversed end }
		end
		return verbs
	end
	orders = {}
	local function orderOf(a)
		orders[a.auctionID] = orders[a.auctionID] or X.ListingOrder(id, a.auctionID)
		return orders[a.auctionID]
	end
	local function commodityOrder(l, book, got)
		local units = quantityText and quantityText:match("^%d+$") and tonumber(quantityText) or (not quantityText and n)
		if not book then l, got = live(id), bought() end
		if got then return nil, "Bought " .. WC.Style.Count(got.units or 1) .. " for " .. money(got.total) end
		if not open() then return nil, "Not here" end
		if T().FailedItem(id) then return nil, "No answer. Refresh to retry." end
		if T().LookingItem(id) then return nil, "Reading listings" end
		if not (l and l.commodity) then return nil, "Reading listings" end
		if not l.full or l.partial then return nil, "Incomplete" end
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
		return table.concat({house(), id, units, total, quote and "quote" or "book"}, "|"),
			nil, units, total
	end
	local function bid() K.tool:EnterForm() end
	local BID = { { "Bid", bid } }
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
	-- those with a buyout, then those with bids alone.
	local function listingRows(l, version, mine, gone)
		local function ours(link) return version == nil or (link and Mk().Version(link) or "") == version end
		local function ordered(rows)
			local i, step = reversed and #rows + 1 or 0, reversed and -1 or 1
			return function()
				i = i + step
				if rows[i] then return i, rows[i] end
			end
		end
		local rows = {}
		for i, r in ordered(l and l.rows or {}) do
			if ours(r.link) and not gone[r.auctionID] then
				local band = r.left and _G["AUCTION_TIME_LEFT" .. (r.left + 1)]
				local row = WC.Row.Thing { key = "listing:" .. (r.auctionID or i), name = money(r.each), detail = differs(r), inline = true,
					tip = r.link or "item:" .. id, right = r.mine and "yours" or band, listing = r }
				if mine and mine.auctionID == r.auctionID then
					row.right = "Buying"
					row.action = { wait = true }
				elseif r.auctionID then
					row.action = orderOf(r).buy(r)
					if row.action.cant == "Reading" and not T().LookingItem(id) and not T().FailedItem(id) then ask(id) end
				end
				if (r.minBid or 0) > 0 and r.auctionID and not r.mine and open() then row.menu = BID end
				rows[#rows + 1] = row
			end
		end
		-- the auctions with no buyout, each a row: the least the next bid may be, the high bid under it
		local first = true
		for i, b in ordered(l and l.bids or {}) do
			if ours(b.link) then
				local band = b.left and _G["AUCTION_TIME_LEFT" .. (b.left + 1)]
				local canBid = b.auctionID and open() and not b.mine
				local row = WC.Row.Thing { key = "bid:" .. (b.auctionID or i), name = money(b.minBid), detail = differs(b), inline = true,
					tip = b.link or "item:" .. id, right = b.mine and "yours" or band, label = first and "BID ONLY" or nil, bidding = b }
				if b.mine then row.action = { cant = "Yours" } end
				if canBid then row.action = { words = "Bid", fn = bid } end
				rows[#rows + 1] = row
				first = false
			end
		end
		return rows
	end
	-- An item's versions now (gear: each its bonuses): from a live look, every listing's and bid's by its
	-- link. { { bonus, count, cheapest } }, cheapest first (bid only last)
	local function versionsOf(l, gone)
		if not l then return {} end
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
	place.items = function(tool)
		local l = state()
		place.title = itemName(id)
		local pend = T().Pending()
		local mine = pend and not pend.by and pend.id == id and pend or nil
		local got, gone = bought()
		-- Without an answer, only a known commodity shows a quantity field.
		local commodity
		if l then commodity = l.commodity else commodity = T().Commodity(id) end
		if not commodity then
			place.rungs = nil
			place.empty = T().LookingItem(id) and "Reading listings" or not l and "No answer" or l.full == false and "Incomplete" or "None up"
			local versions = versionsOf(l, gone)
			local rows = listingRows(l, variant, mine, gone)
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
				table.insert(rows, 1, WC.Row.Field { key = "versions", name = "Version", right = names[chosen],
					stepWords = "Version", step = function(dir) variant = bonuses[(chosen - 1 + dir) % #names + 1] or nil end,
					widget = { type = "choices", names = names, chosen = chosen, pick = function(j) variant = bonuses[j] or nil end } })
			end
			if got then rows[#rows + 1] = WC.Row.Fact { key = "bought", name = "Bought", right = money(got.total), disabled = true, landed = got.at } end
			return rows
		end
		-- a commodity: how many, and the buy
		local rungs = l and l.rows or {}
		local up, total, reach = WC.ReadModel.CommodityOrder(rungs, n)
		local current = l ~= nil
		local waiting = not current and (not open() and "At auction house" or T().FailedItem(id) and "Read failed" or "Checking stock")
		local available = waiting or ("%s %s"):format(WC.Style.Count(up), l.full == false and "loaded" or "available")
		local function set(to)
			if mine and mine.state ~= "sent" then T().CancelPurchase("changed") end
			n = math.max(1, current and math.min(math.max(1, up), math.floor(to)) or math.floor(to))
			quantityText = nil
		end
		local function typeIt()
			WC.ToolType(tool, "units", quantityText or tostring(n), function(text)
				if mine and mine.state ~= "sent" and text ~= (quantityText or tostring(n)) then T().CancelPurchase("changed") end
				quantityText = text
				local to = text:match("^%d+$") and tonumber(text)
				if to and to >= 1 and (not current or to <= up) then n = to end
			end, function(row) return row.number end)
		end
		local rows = {}
		rows[1] = WC.Row.Field { key = "units", name = "Quantity", detail = available,
			widget = { type = "number", text = quantityText or WC.Style.Count(n), onClick = canType() and typeIt or nil,
				onWheel = function(dir)
					set(n + dir)
					tool:Draw()
				end },
			step = function(dir) set(n + dir) end, stepWords = "Fewer / more",
			action = canType() and { words = "Type", fn = typeIt } or nil }
		local buy = WC.Row.Command { key = "buy", name = "Buy", inline = true, right = waiting or (up < n and (up == 0 and "None up" or "Not enough listed") or money(total)) }
		local quoted = mine and T().Quote(id, n)
		if got then
			buy.right = ("Bought %s   %s"):format(WC.Style.Count(got.units or 1), money(got.total))
			buy.action = { landed = got.at, wait = true }
		elseif mine and mine.state == "sent" then
			buy.right = "Buying"
		elseif quoted then
			-- Reserve both seconds digits while the house holds this sum.
			local suffix = " s   " .. money(quoted)
			buy.right = ("%d"):format(C_AuctionHouse.GetQuoteDurationRemaining()) .. suffix
			buy.rightSample = "99" .. suffix
		elseif mine then
			buy.right = "Asking"
		end
		-- Both inputs recheck the same order at release.
		local token, why, units, sum = commodityOrder(l, rungs, got)
		local function commit()
			if token and T().Ready() and commodityOrder() == token then T().Buy(id, units, nil, nil, true, sum) end
		end
		buy.name = sum and ("Buy %s for %s"):format(WC.Style.Count(units), money(sum)) or "Buy"
		if not got then
			buy.action = { cant = why, wait = mine and mine.state == "sent", words = buy.name, secure = true, hold = WC.HOLD, expect = token, ready = T().Ready, reserve = T().Hold, fn = commit }
		end
		rows[2] = buy
		place.rungs, place.reach = rungs, reach
		return rows
	end
	place.panel = function(tool, item)
		local a = item and (item.listing or item.bidding)
		if a and not a.mine and a.auctionID and ((a.minBid or 0) > 0 or tool.formFocus) then
			orderOf(a).form(tool, item, a)
		end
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
		-- why the house was not read (its versions not asked, no answer), as the reads say it
		local failed = open() and not T().LookingItem(id) and T().FailedItem(id)
		if failed then lines[#lines + 1] = { text = failed.why, kind = "bad" } end
		tool:Lines(lines)
	end
	return place
end

function X.BuyPlace(id) return buyPlace(id) end
-- The Buy front ------------------------------------------------------------------------------------
K.frontView = K.frontView or "browse"
local frontViews = { { key = "browse", name = "Browse" }, { key = "recent", name = "Recent" }, { key = "bought", name = "Bought this visit" } }
X.front = X.front or { id = "buying", title = "Buy", layout = "full", empty = "never read" }
X.front.progress = progress
X.front.hidden, X.front.leave = X.StopInspecting, X.StopInspecting
function X.front.panel(tool, item)
	if not (item and item.it) then X.StopInspecting() end
	tool:Lines({})
end
function X.front.closed() return not open() end
function X.front.enter() K.frontView = "browse" end
function X.front.views()
	if X.query == "" then return { chips = frontViews, chosen = K.frontView, pick = function(key) K.frontView = key end } end
end
function X.front.head() return money(GetMoney()), readAge() end
function X.front.clear(tool)
	if X.query == "" then return end
	return { words = "Clear", fn = function()
		X.query = ""
		tool:Draw()
	end }
end
function X.front.icon() return [[Interface\Icons\INV_Misc_Bag_10]] end
-- The header and More can clear the search. Circle clears it before leaving Buy.
function X.front.verbs(t)
	if X.query ~= "" then return { { label = "Clear search", run = function()
		X.query = ""
		focus(t)
	end } } end
end
function X.front.items(tool)
	K.tool = tool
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
	if K.frontView == "recent" then
		for _, id in ipairs(recent()) do
			out[#out + 1] = WC.Row.Door { key = "recent:" .. id, name = itemName(id), icon = { file = itemIcon(id) },
				tip = "item:" .. id, dest = { place = X.BuyPlace(id) } }
		end
		return out
	end
	if K.frontView == "bought" then
		for i, t in ipairs(X.boughtThisVisit()) do
			out[#out + 1] = WC.Row.Door { key = "bought:" .. i, name = ("%s x%d"):format(itemName(t.id), t.units or 1),
				right = money(t.total), icon = { file = itemIcon(t.id) }, tip = "item:" .. t.id, dest = { place = X.BuyPlace(t.id) } }
		end
		return out
	end
	-- the house's doors, each with an icon so every name starts on one edge
	out[#out + 1] = WC.Row.Door { key = "shelves", name = "Shelves", dest = { place = shelvesPlace }, label = "THE HOUSE",
		icon = { file = [[Interface\Icons\INV_Misc_Bag_10]] } }
	out[#out + 1] = WC.Row.Door { key = "under", name = "Under usual", dest = { place = underPlace },
		icon = { file = [[Interface\Icons\INV_Misc_Coin_02]] } }
	out[#out + 1] = WC.Row.Door { key = "sold", name = "Most sold", dest = { place = soldPlace },
		icon = { file = [[Interface\Icons\INV_Scroll_03]] } }
	return out
end
-- a new read: the catalogue made again (the page in view is drawn again by the tab's own messages,
-- AuctionCounter.lua)
local M = WC.Module("AuctionBuying")
M:On("MARKET_SCAN", function() startCatalogue() end)
M:On("AH_BROWSED", joinBrowsed)
M:On("ITEM_ARRIVED", arrived)
