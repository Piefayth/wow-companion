-- Item pages, sources and the profession catalogue.
local C = HarvestChecklist
local Src, T, R, Fmt = C.Sources, C.Places, C.Game, C.BookFormat
local FX, Store, MK, P = C.BookIndex, C.BookStore, C.BookMarket, C.BookPlaces
local Loot, Recipe = C.BookLootModel, C.BookRecipeModel
local L = Store.loading
local keyOf, itemName, me, zoneName, player = Fmt.keyOf, Fmt.itemName, Fmt.me, Fmt.zoneName, Fmt.player
local day, money, pct, join, plural = Fmt.day, Fmt.money, Fmt.pct, Fmt.join, Fmt.plural
local ART, NOTE_ICON, ATLAS, price, questName = Fmt.ART, Fmt.NOTE_ICON, Fmt.ATLAS, Fmt.price, Fmt.questName
local names = Fmt.names
local spent, pace = Store.spent, Store.pace
local itemRow, byDistance = P.itemRow, P.byDistance
local npcName, teacherRow, knownBy, questFinished, materialsCost = Recipe.npcName, Recipe.teacherRow, Recipe.knownBy, Recipe.questFinished, Recipe.materialsCost
local DT, verb = Loot.DT, Loot.verb
local Item = WC.Kept("HarvestChecklist/BookItemModel")
C.BookItemModel = Item

function Item.tryOn(place)
	local id = place.kind == "thing" and tonumber(place.key:match("^item:(%d+)$"))
	if id and R.Dressable(id) then
		return { label = "Try on", token = place.key, noCombat = true, run = function() R.TryOn(id) end }
	end
end

-- what an item is, as the game says it (the design: what it is first, as a creature's or a quest's):
-- its tooltip, Core's block (Style.ItemTip, the one read of the item: it asks the game for one it
-- has not sent); {} while the game has not answered (its arrival draws the page again)
function Item.itemRows(id)
	local rows = {}
	local lines = R.ItemTip(id)
	if #lines == 0 then
		Fmt.askedItems[id] = Fmt.askedItems[id] or true
		return rows
	end
	rows[1] = { note = "", tip = lines, key = "it:tip" }
	return rows
end
-- What the characters' crafting made of item id (Book's b.made, b.crafts): how many times it was made
-- and how many in all; each recipe crafted whose schematic makes it (the game's), its profession, how
-- many times, the ranks it was crafted at and its colour the last time (the game's name), and where it
-- was crafted; the variants of it looted (Book's b.variants: each by the game's name of its link, how
-- many seen)
function Item.craftSections(id)
	local out = {}
	-- this character's own, then the other characters' together, labelled
	local function split(per, add)
		local mine, theirs = per and per[me()], nil
		for who, x in pairs(per or {}) do
			if who ~= me() then theirs = theirs or {} add(theirs, x) end
		end
		return mine, theirs
	end
	local function madeRows(m, prefix)
		return { { key = prefix .. "n", kind = "fact", name = "Made", right = tostring(m.n) }, { key = prefix .. "units", kind = "fact", name = "Units", right = tostring(m.units) } }
	end
	local made, madeTheirs = split(Store.book.made and Store.book.made[id], function(to, x) to.n, to.units = (to.n or 0) + x.n, (to.units or 0) + x.units end)
	if made then out[#out + 1] = { label = "Made", right = "", kind = "facts", rows = madeRows(made, "made:") } end
	if madeTheirs then out[#out + 1] = { label = "Made" .. Fmt.ANOTHER, right = "", kind = "facts", rows = madeRows(madeTheirs, "made:o:") } end
	-- each recipe whose schematic makes it: profession, times, the ranks crafted at; this character's
	-- colour of it the last time it crafted it (another's never: a colour is its crafter's then)
	local mine, theirs, places = {}, {}, {}
	for spell, per in pairs(Store.book.crafts or {}) do
		local r = Recipe.recipe(spell)
		if r and r.makes == id then
			local name = R.SpellName(spell) or r.name or "A recipe the game has not named"
			local function ranks(c) return c.lo and (c.lo == c.hi and tostring(c.lo) or ("%d-%d"):format(c.lo, c.hi)) or "" end
			local c, o = split(per, function(to, x)
				to.n, to.line = (to.n or 0) + x.n, to.line or x.line
				if x.lo then to.lo, to.hi = math.min(to.lo or x.lo, x.lo), math.max(to.hi or x.hi, x.hi) end
			end)
			if c then
				mine[#mine + 1] = { key = "craft:" .. spell, name = name, right = "", link = { spell = spell },
					cols = { c.line and R.SkillLineName(c.line) or "", tostring(c.n), ranks(c), c.color and R.CraftColorName(c.color) or "" } }
			end
			if o then
				theirs[#theirs + 1] = { key = "craft:o:" .. spell, name = name, right = "", link = { spell = spell },
					cols = { o.line and R.SkillLineName(o.line) or "", tostring(o.n), ranks(o) } }
			end
			for _, x in pairs(per) do
				for _, pr in ipairs(P.placeRows("craft:" .. spell .. ":", x.places, name, nil)) do places[pr.key] = pr end
			end
		end
	end
	local byName = function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end
	table.sort(mine, byName)
	table.sort(theirs, byName)
	if #mine > 0 then out[#out + 1] = { label = "Crafted", right = "", rows = mine, cols = P.columns({ "Profession", "Times", "Ranks", "Colour last" }, mine) } end
	if #theirs > 0 then out[#out + 1] = { label = "Crafted" .. Fmt.ANOTHER, right = "", rows = theirs, cols = P.columns({ "Profession", "Times", "Ranks" }, theirs) } end
	local where = {}
	for _, pr in pairs(places) do where[#where + 1] = pr end
	table.sort(where, byName)
	if #where > 0 then out[#out + 1] = { label = "Where crafted", right = tostring(#where), rows = where } end
	local rows = {}
	for k, v in pairs(Store.book.variants and Store.book.variants[id] or {}) do
		-- the link's bonus IDs: their count, then each
		local bonus = {}
		for b in tostring(v.bonus or ""):gmatch("%d+") do bonus[#bonus + 1] = b end
		local link = ("item:%d::::::%s::::::%s"):format(id, v.suffix or "", #bonus > 0 and (#bonus .. ":" .. table.concat(bonus, ":")) or "")
		rows[#rows + 1] = { key = "variant:" .. k, name = R.ItemLinkName(link) or "A variant the game has not named", right = "",
			cols = { tostring(v.n) }, link = { item = id } }
	end
	table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	if #rows > 0 then out[#out + 1] = { label = "Variants seen", right = "", rows = rows, cols = { "Seen" } } end
	return out
end
-- an item's page (the design of 2026-12-08, player/research/presence-user-first-2026-12-08.md): what
-- it is (the game's tooltip), then Get it (what the player can do to have one, most direct way first;
-- "not known" said once, on the part no record answers), then what is theirs of it, its price, the
-- recipes it goes into, their crafting of it; How we know last, a door to where each fact came from.
-- The lists behind a way (every creature that dropped it, every seller) are a level down: a way's row
-- is a door to the one thing that does it, or to the list of them (Item.waySections, by its way)
function Item.itemSections(id, links)
	local q = links and links.quote
	local out, gaps = {}, {}
	local own = Item.itemRows(id)
	if #own > 0 then out[1] = { label = "Item", right = "", rows = own } end
	-- (the ways as last made; none before the first: Get it says it is checking)
	local waySections = Item.itemWays(id)
	out[#out + 1] = Item.getItSection(id, waySections, links and links.buy)
	-- yours, each place apart: in the bags (a door to Sell when openable, else a fact), equipped,
	-- in the bank (its age said while it is shut, MK.bankAge), and active auctions up.
	-- Actionable Sell door stands first, passive holdings below, so doors and facts never interleave.
	local yoursRows = {}
	local held = WC.LiveValue.Held(id)
	local sellLink = links and links.sell and { kind = "link", open = "selling", arg = id, name = "Sell" } or nil
	if held and held.bags > 0 and sellLink then
		yoursRows[#yoursRows + 1] = { key = "yours:bags", kind = "door", name = ("%d in bags"):format(held.bags), right = "", atlas = "bags-icon", go = sellLink }
	end
	if held and held.worn > 0 then yoursRows[#yoursRows + 1] = { key = "yours:worn", kind = "fact", name = ("%d equipped"):format(held.worn), right = "", atlas = "bags-icon" } end
	if held and held.bags > 0 and not sellLink then
		yoursRows[#yoursRows + 1] = { key = "yours:bags", kind = "fact", name = ("%d in bags"):format(held.bags), right = "", atlas = "bags-icon" }
	end
	if held and (held.bank or 0) > 0 then yoursRows[#yoursRows + 1] = { key = "yours:bank", kind = "fact", name = ("%d in bank"):format(held.bank), right = MK.bankAge() or "", atlas = "bags-icon" } end
	local T = Src.Trade()
	local up = 0
	for _, a in pairs(T and T.Listings and T.Listings() or {}) do
		if type(a) == "table" and a.status == "active" and a.id == id then up = up + (a.units or 1) end
	end
	if up > 0 then yoursRows[#yoursRows + 1] = { key = "yours:up", kind = "fact", name = ("%d up at the house"):format(up), right = "", atlas = "Auctioneer" } end
	if #yoursRows > 0 then out[#out + 1] = { label = "Yours", right = "", rows = yoursRows } end
	-- its price at each house read: the reads as a chart, the facts as rows; a house never read a gap
	local Mk = Src.Market()
	if Mk then
		local f = MK.facts(q and q.house or MK.house(), id, true)
		local rows = {}
		if q then
			rows[1] = { key = "price:quote", note = MK.quoteWords(q) }
			rows[2] = { key = "price:refresh", kind = "command", name = "Refresh price",
				action = { words = "Refresh price", command = "refresh", wait = q.wait }, quote = q }
		end
		-- History and the shop are destinations, independent of a pending or empty listing check.
		if q or f.count > 0 then
			rows[#rows + 1] = { key = "price:history", name = "History", right = plural(f.count, "scan", "scans"), go = P.chart(id, q and q.house) }
			if (q or f.cheapest) and links and links.buy then
				rows[#rows + 1] = { key = "price:now", name = "View listings", right = q and "" or ("Last scan: %s, %d up"):format(money(f.cheapest), f.up),
					go = { kind = "link", open = "buy", arg = id, name = "Buy" } }
			end
			out[#out + 1] = { label = "Price", right = q and MK.quoteLabel(q) or f.read and MK.ago(f.read) or "", rows = rows }
		end
		-- when it sells: the units seen leaving the house, by the part of the day of the read that saw
		-- them gone (a read sees what left since the one before, so a part of the day is when it was seen)
		local parts, gone = { 0, 0, 0, 0 }, 0
		for _, r in ipairs(Mk.Series(MK.house(), id)) do
			if (r.gone or 0) > 0 then
				local hour = tonumber(date("%H", r.taken)) or 0
				local k = math.floor(hour / 6) + 1
				parts[k], gone = parts[k] + r.gone, gone + r.gone
			end
		end
		-- drawn as the day itself: four bars on a 0 to 24 axis, each with its count of units (four
		-- rows of "Night, 0 to 6 ... 26%" were "hard to parse"; a share of a few units claims more than
		-- the sample holds, so the counts)
		if gone > 0 then
			out[#out + 1] = { label = "When it sells", right = plural(gone, "unit seen gone", "units seen gone"),
				rows = { { note = "", bars = parts, key = "sells:bars" } } }
		end
		for _, h in ipairs(MK.houses()) do
			if #Mk.Series(h, id) == 0 then gaps[#gaps + 1] = { key = "gap:house:" .. h, kind = "fact", name = ("%s house"):format(h), right = "never read" } end
		end
	end
	-- a pattern's recipes: what reading it teaches, and what Blizzard said of learning from it
	local teaches = Recipe.teachesSection(id)
	if teaches then out[#out + 1] = teaches end
	local effects, taught = {}, {}
	for _, spell in ipairs(Recipe.patternRecipes(id) or {}) do taught[spell] = C.Recipes[spell] end
	for _, spell in ipairs(C.Spells.OfItem(id)) do
		if not taught[spell] then effects[#effects + 1] = C.BookSpellModel.row(spell) end
	end
	if #effects > 0 then out[#out + 1] = { label = "Spells", rows = effects } end
	-- the trainers whose lists hold it (no way to get it: a way to learn it)
	for _, s2 in ipairs(waySections or {}) do if not s2.way and s2.label == "Taught by" then out[#out + 1] = s2 end end
	-- the recipes that take it (the client's), then those the player's characters know (the game's own
	-- schematic of each); what makes it is Get it's
	if C.RecipesUsing[id] then out[#out + 1] = { label = "Used in", right = tostring(#C.RecipesUsing[id]), rows = Recipe.recipeRows(C.RecipesUsing[id]) } end
	local used, seenRecipe = {}, {}
	for _, known in pairs(Store.book.recipes or {}) do
		for spell in pairs(known) do
			if not seenRecipe[spell] then
				seenRecipe[spell] = true
				local r = Recipe.recipe(spell)
				if r and r.takes[id] then
					used[#used + 1] = { key = "usedin:" .. spell, name = r.name or ("Recipe " .. spell), right = ("%d each"):format(r.takes[id]),
						link = r.makes and { item = r.makes } or nil, go = r.makes and P.thing("item:" .. r.makes) or nil }
				end
			end
		end
	end
	table.sort(used, function(x, y) return x.name < y.name end)
	if #used > 0 then out[#out + 1] = { label = "Used in", right = tostring(#used), rows = used } end
	-- the quests that ask for it (other players' records of the quest cache: an objective, never a reward)
	local asking = {}
	for _, a in ipairs(C.Claims.QuestsAsking(id)) do
		asking[#asking + 1] = { key = "askedby:" .. a.quest, name = questName(a.quest), right = ("%d needed"):format(a.amount),
			atlas = ART.quest, link = { quest = a.quest }, go = P.thing("quest:" .. a.quest) }
	end
	if #asking > 0 then out[#out + 1] = { label = "Quests that ask for it", right = tostring(#asking), rows = asking } end
	for _, s2 in ipairs(Item.craftSections(id)) do out[#out + 1] = s2 end
	-- what it holds itself (other players' opening of it): no way to get it, so on the page
	for _, s2 in ipairs(waySections or {}) do if not s2.way and s2.label ~= "Taught by" then out[#out + 1] = s2 end end
	if #gaps > 0 then out[#out + 1] = { label = "To fill in", right = "", kind = "facts", rows = gaps } end
	out[#out + 1] = Item.howDoorSection(id)
	return out, gaps
end

-- Every source of item id, as sections of rows, each section's way its kind (P.GET_KEY's keys; nil:
-- not a way to get it, kept on the item's page; "how": where the facts came from, How we know's):
-- Harvest's own records (the book's vendors, corpses, what objects gave), then other players'
-- (claimItemSections). A row's src names the thing behind it ("npc:12", "object:3", "item:5",
-- "zone:1443"), n how many it gave there and cost its price, so Get it counts each thing once
-- whatever lists name it.
local GATHER_WAY = { [182] = "herb", [186] = "mine" }
-- An item's sources can be a thousand rows. One sliced job serves every reader.
-- Open navigation entries retain results. Jobs retain their inputs until completion.
Item.ways = Item.ways or setmetatable({}, { __mode = "v" })
Item.wayReaders = Item.wayReaders or setmetatable({}, { __mode = "k" })
Item.pendingWays = Item.pendingWays or {}
local ways, readers, pendingWays = Item.ways, Item.wayReaders, Item.pendingWays
-- Compare source rows before presentation. The list owns its copies.
local function same(a, b)
	if a == b then return true end
	if type(a) ~= "table" or type(b) ~= "table" then return false end
	for k, v in pairs(a) do if not same(v, b[k]) then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end
-- the item a page is of (its page, a way's level or its list, How we know), nil for another page
local function itemOf(place)
	local side, id = tostring(place.key or place.arg or ""):match("^(%a+):(%d+)")
	if side == "item" or side == "known" or P.GET_SIDE[side] then return tonumber(id) end
end
Item.itemOf = itemOf
function Item.retainWays(owner, place)
	local id = itemOf(place)
	if not (owner and id) then return end
	local w = ways[id] or {}
	ways[id] = w
	local held = readers[owner] or {}
	readers[owner], held[id] = held, w
end
function Item.waysPending()
	if next(pendingWays) ~= nil then return true end
	if C.Ready() and not FX.localItemsReady() then
		for _, w in pairs(ways) do
			if w.sections and w.sections.localPending then return true end
		end
	end
	return false
end
function Item.itemWays(id)
	local w = ways[id] or {}
	ways[id] = w
	local localReady = FX.localItemsReady()
	local itemRev = FX.itemRevision[id] or 0
	local loot = Src.Loot()
	local lootRevision = loot and loot.revision
	local holdingBook = C.Holding("book")
	local evidence = Recipe.itemFacts(id).evidence or ""
	local map, x, y = player()
	local names = C.NpcRevision()
	local cur = w.sections
	local need = not cur
		or w.localReady ~= localReady
		or w.itemRev ~= itemRev or w.lootRevision ~= lootRevision
		or w.evidence ~= evidence
		or (cur.deferredClaim and C.Ready() and not holdingBook)
		or (cur.pendingPlace and w.solves ~= Store.solves)
		or (cur.hasNpc and w.names ~= names)
		or (cur.hasThing and (w.map ~= map or w.x ~= x or w.y ~= y))
	if not w.job and need then
		w.localReady, w.itemRev, w.lootRevision, w.evidence = localReady, itemRev, lootRevision, evidence
		w.solves, w.names, w.map, w.x, w.y = Store.solves, names, map, x, y
		pendingWays[id] = w
		w.job = coroutine.create(function()
			local pace = Store.pace
			local made = Item.itemWaySections(id, pace)
			-- each way's things for Get it, made with them (Item.waySources: a thousand rows gathered and
			-- sorted, most of a frame when the page was drawn with them)
			made.by = Item.waySources(made)
			-- (said again as it was: nothing to draw)
			local was = w.sections
			if was and was.localPending == made.localPending and was.deferredClaim == made.deferredClaim and #was == #made then
				for i, sec in ipairs(made) do
					pace()
					if not same(sec, was[i]) then return made end
				end
				return was
			end
			return made
		end)
		Store.wake()
	end
	return w.sections
end
-- the jobs' slice: true once ways the page shows were made saying something else (drawn again)
function Item.waysWork(ent)
	local drawn, shown = false, ent and itemOf(ent.place)
	for id, w in pairs(pendingWays) do
		local job = w.job
		if job and not spent() then
			local ok, made = coroutine.resume(job)
			if not ok then
				w.job, pendingWays[id] = nil, nil
				error(made, 0)
			end
			if coroutine.status(job) == "dead" then
				w.job, pendingWays[id] = nil, nil
				if made ~= w.sections then
					w.sections = made
					drawn = drawn or id == shown
				end
			end
		end
	end
	return drawn, next(pendingWays) ~= nil
end
-- the page's one status while a page waits on an item's ways (L, the readers): before the journal's
-- reader so packed per-item facts finish immediately without waiting on unrelated global work
L.reader("ways", { words = "Finding where it comes from",
	pending = function(ent)
		local w = ways[itemOf(ent.place) or false]
		return w ~= nil and w.job ~= nil and (w.sections == nil or w.sections.localPending)
	end,
	progress = function() return 0, 1 end,
	itemOf = itemOf, work = Item.waysWork, urgent = Item.waysPending }, 2)
function Item.itemWaySections(id, pace)
	local localPending = not FX.localItemsReady()
	local deferred = not C.Ready() or C.Holding("book")
	local out = { localPending = localPending }
	local function section(label, rows, way)
		if #rows == 0 then return end
		table.sort(rows, byDistance)
		out[#out + 1] = { label = label, right = tostring(#rows), rows = rows, way = way }
	end
	local sells, drops, teaches, ways = {}, {}, {}, {}
	local gave = { mine = {}, herb = {}, fish = {}, open = {}, drop = {} }
	local D = Src.Loot()
	local thingRow = P.thingRows(pace)
	-- the local entries that ever named it (FX.byItem) and the creatures whose loot holds it (Loot's givers)
	for _, e in ipairs(FX.byItem[id] or {}) do
		local function row(right, n)
			local it = thingRow(e.npc and { npc = e.npc } or { object = e.object }, right)
			it.src, it.n, it.cost = keyOf(e), n, right
			return it
		end
		for _, w in ipairs(e.vendor and e.vendor.rows or {}) do
			if w.item == id then sells[#sells + 1] = row(price(w)) break end
		end
		for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
			if w.item == id then teaches[#teaches + 1] = row(nil) break end
		end
		if e.gave and e.gave[id] then
			local list = gave[e.npc and "drop" or e.fish and "fish" or GATHER_WAY[e.gather or 0] or "open"]
			list[#list + 1] = row(("%d in all"):format(e.gave[id]), e.gave[id])
		end
	end
	for _, npc in ipairs(D and D.Givers and D.Givers(id) or {}) do
		local mob = D.Mob(npc)
		for i, ms in ipairs(mob and mob.sections or {}) do
			for _, d in ipairs(ms.drops or {}) do
				local over = d.of or ms.times
				if d.id == id then
					local label = verb(ms.label)
					local way = i == 1 and drops or (ways[label] or {})
					ways[label] = i > 1 and way or ways[label]
					local right = ("%s of %d"):format(pct(d.n / math.max(1, over)), over)
					local it = thingRow({ npc = npc }, right)
					it.src, it.n, it.cost = "npc:" .. npc, d.n, right
					way[#way + 1] = it
					break
				end
			end
		end
	end
	-- a vendor the evidence pack says the player saw selling it, whose record this journal lacks
	local had = {}
	for _, r in ipairs(sells) do had[r.src] = true end
	for _, npc in ipairs(Recipe.itemFacts(id).vendors) do
		if not had["npc:" .. npc] then
			had["npc:" .. npc] = true
			local r = thingRow({ npc = npc })
			r.src = "npc:" .. npc
			sells[#sells + 1] = r
		end
	end
	section("Sold by", sells, "sell")
	section("Dropped by", drops, "drop")
	local wayNames = {}
	for label in pairs(ways) do wayNames[#wayNames + 1] = label end
	table.sort(wayNames)
	for _, label in ipairs(wayNames) do section(label .. " from", ways[label], Loot.wayOfVerb(label, "drop")) end
	section("Mined from", gave.mine, "mine")
	section("Herbs gathered from", gave.herb, "herb")
	section("Fished from", gave.fish, "fish")
	section("Comes from", gave.open, "open")
	section("Gave", gave.drop, "drop")
	section("Taught by", teaches, nil)
	for _, s2 in ipairs(Item.claimItemSections(id, thingRow, pace)) do out[#out + 1] = s2 end
	for _, sec in ipairs(out) do
		for _, r in ipairs(sec.rows) do
			if r.pending then out.pendingPlace = true end
			if r.e then
				out.hasThing = true
				if r.e.npc then out.hasNpc = true end
			elseif r.src and (r.src:find("^npc:") or r.src:find("^object:")) then
				out.hasThing = true
				if r.src:find("^npc:") then out.hasNpc = true end
				if deferred then out.deferredClaim = true end
			end
		end
	end
	return out
end

-- each way's things (its rows' src, once each, most given first): { [way] = { { src, name, row, n } } }
function Item.waySources(waySections)
	local by, at = {}, {}
	for _, s in ipairs(waySections) do
		if s.way and s.way ~= "how" then
			by[s.way], at[s.way] = by[s.way] or {}, at[s.way] or {}
			for _, r in ipairs(s.rows) do
				local src = r.src or r.key
				local t = at[s.way][src]
				if not t then
					t = { src = src, name = r.name, row = r, n = 0, order = #by[s.way] }
					at[s.way][src], by[s.way][#by[s.way] + 1] = t, t
				elseif (r.go and not t.row.go) or (r.cost and not t.row.cost) then
					t.row, t.name = r, r.name
				end
				t.n = math.max(t.n, r.n or 0)
			end
		end
	end
	for _, list in pairs(by) do
		table.sort(list, function(a, b) return a.n > b.n or (a.n == b.n and a.order < b.order) end)
	end
	return by
end
-- what choosing it means, from the quest's reward choices: "your choice of this or Dry Moss Tunic"
local function choiceWords(q, id)
	local c = C.Claims.Quest(q)
	local others, mine = {}, false
	for _, it in ipairs(c and c.choices or {}) do
		local item = type(it) == "table" and it.item or it
		if item == id then mine = true else others[#others + 1] = item end
	end
	if not mine or #others == 0 then return "" end
	if #others == 1 then return ("your choice of this or %s"):format(itemName(others[1]) or C.Claims.ItemName(others[1]) or "another item") end
	return ("one of %d choices"):format(#others + 1)
end

-- Get it: one row per way, most direct first, each a door to what does it (the shop, the seller's
-- page, the recipe, the quest, the list of creatures); read-only lines at its foot say what is not
-- known, once. The source job and an unavailable evidence pack have distinct states.
Item.CHECKING_LOCAL = "Reading your journal"
Item.NO_WAY = "No known way to get one."
function Item.getItSection(id, waySections, buy)
	local rows, notes = {}, {}
	local sec = { label = "Get it", right = "", rows = rows }
	if not waySections then
		rows[1] = { key = "get:checking", note = Recipe.CHECKING, pending = true }
		return sec
	end
	local localPending = waySections.localPending == true
	local f = Recipe.itemFacts(id)
	-- the auction house: the newest scan's listings, else the last read that held one
	local Mk = Src.Market()
	local house = Mk and MK.house()
	local older
	if house then
		local now = MK.latest(house, id)
		if now.cheapest then
			rows[#rows + 1] = { key = "get:ah", name = "Buy at the auction house", right = ("from %s · %d up"):format(money(now.cheapest), now.up),
				atlas = "Auctioneer",
				go = buy and { kind = "link", open = "buy", arg = id, name = "Buy" } or P.chart(id) }
		else
			local last
			for _, r in ipairs(Mk.Series(house, id)) do if (r.low or 0) > 0 and (not last or r.taken > last.taken) then last = r end end
			if last then
				older = { key = "get:ah", name = "Seen at the auction house", right = ("last %s, %s"):format(day(last.taken), money(last.low)),
					atlas = "Auctioneer", go = P.chart(id) }
			end
		end
	end
	if not older and #rows == 0 and f.ah then
		older = { key = "get:ah", name = "Seen at the auction house", right = Recipe.dayOf(f.ah) and ("last " .. Recipe.dayOf(f.ah)) or "",
			atlas = "Auctioneer", go = Mk and P.chart(id) or nil }
	end
	local by = waySections.by or Item.waySources(waySections)
	-- sellers: each by name and zone while few, else one door to them all
	local sellers = by.sell or {}
	if #sellers > 0 and #sellers <= 3 then
		for _, t in ipairs(sellers) do
			local place = Recipe.srcPlace(t.src, t.row)
			rows[#rows + 1] = { key = "get:sell:" .. t.src, name = place and ("%s, %s"):format(t.name, place) or t.name,
				right = t.row.cost or "", e = t.row.e, map = t.row.map, placed = t.row.placed, icon = t.row.icon, atlas = t.row.atlas,
				go = t.row.go or P.thing(P.GET_KEY.sell .. ":" .. id) }
		end
		-- two sellers asking different prices (Pattern: Centaur Hoofwarmers, 60 against 15 totems):
		-- which to visit turns on it, and nothing recorded says why
		local costs = {}
		for _, t in ipairs(sellers) do costs[#costs + 1] = t.row.cost or "" end
		local differ = Recipe.pricesDiffer(costs)
		if differ then rows[#rows + 1] = { key = "get:sell:differ", note = differ } end
	elseif #sellers > 3 then
		rows[#rows + 1] = { key = "get:sell", name = ("Sold by %d vendors"):format(#sellers), right = names(sellers, 2),
			atlas = ATLAS.vendor, go = P.thing(P.GET_KEY.sell .. ":" .. id) }
	end
	-- making it: a recipe someone was seen with (cast, known, a trainer's), or one only listed for an
	-- item a copy of was seen; one only listed for an item never seen is said at the foot
	local listedOnly
	local seen = f.seen or #rows > 0 or older ~= nil or next(by) ~= nil
	for _, m in ipairs(Recipe.makeWays(id)) do
		if m.witness or #m.teachers > 0 or m.known or seen then
			rows[#rows + 1] = { key = "get:make:" .. m.spell, name = "Make it: " .. m.line, right = Recipe.learnShort(m.spell),
				link = { spell = m.spell }, go = P.thing("recipe:" .. m.spell) }
		else
			listedOnly = listedOnly or m.line
		end
	end
	if not listedOnly and #f.recipes > 0 and not C.RecipesMaking[id] then
		listedOnly = R.SkillLineName(C.ProfessionSpells[f.recipes[1]]) or "profession"
	end
	-- gathering, drops, containers: one thing by name, many a door to their list
	for _, g in ipairs(P.GET) do
		local list = by[g.way]
		if list and #list > 0 then
			local one = #list == 1 and list[1] or nil
			local name, right
			if g.one then
				name, right = g.one, names(list, 2)
			elseif one then
				name, right = g.single:format(one.name), Recipe.srcPlace(one.src, one.row) or ""
			else
				name, right = g.many:format(#list), names(list, 2)
			end
			rows[#rows + 1] = { key = "get:" .. g.way, name = name, right = right,
				go = one and one.row.go or P.thing(P.GET_KEY[g.way] .. ":" .. id),
				icon = one and one.row.icon or nil, atlas = one and one.row.atlas or nil, e = one and one.row.e or nil,
				map = one and one.row.map or nil, placed = one and one.row.placed or nil, zone = one and one.row.zone or nil }
		end
	end
	-- quests: a reward seen given first, then one only listed (its doubt said at the foot)
	local qs = {}
	for q in pairs(f.quests) do qs[#qs + 1] = q end
	table.sort(qs, function(a, b)
		local ga, gb = f.quests[a] ~= true, f.quests[b] ~= true
		if ga ~= gb then return ga end
		return a < b
	end)
	for _, q in ipairs(qs) do
		local title = questName(q)
		local row = { key = "get:quest:" .. q, name = "Reward from " .. title, right = choiceWords(q, id), atlas = ART.quest,
			go = P.thing("quest:" .. q) }
		rows[#rows + 1] = row
		if f.quests[q] == true then
			local of = #qs > 1 and title or "the quest"
			if questFinished(q) then
				notes[#notes + 1] = ("Listed by %s. Players have finished it; this reward has not been seen given."):format(of)
			else
				row.unseen = true
				notes[#notes + 1] = ("Listed by %s. Nobody has been seen finishing it."):format(of)
			end
		end
	end
	local sources = 0
	for _, r in ipairs(rows) do if r.key ~= "get:ah" and not r.note then sources = sources + 1 end end
	if older then rows[#rows + 1] = older end
	-- the foot: what no record answers, once (never claim a definitive negative while local records are pending)
	if #rows == 0 then
		if localPending then
			rows[1] = { key = "get:checking", note = Recipe.CHECKING, pending = true }
			return sec
		end
		if not f.loaded then
			rows[1] = { key = "get:evidence", note = "No source recorded. The item evidence pack is unavailable." }
			return sec
		end
		if f.seen then
			notes[#notes + 1] = "Where it comes from: not known."
		else
			notes[#notes + 1] = Item.NO_WAY
			notes[#notes + 1] = listedOnly and ("The game lists a %s recipe; nobody has been seen making it."):format(listedOnly)
				or "The game describes this item, but nobody has been seen with one, and nothing known drops, sells, rewards or makes it."
		end
	elseif sources == 0 and not localPending then
		notes[#notes + 1] = "Where it comes from: not known."
	end
	-- the player's own loot: history, not directions, so a line of its own
	if f.looted and f.looted ~= true then notes[#notes + 1] = ("You looted one on %s."):format(Recipe.dayOf(f.looted)) end
	for i, words in ipairs(notes) do rows[#rows + 1] = { key = "get:note:" .. i, note = words } end
	if localPending then rows[#rows + 1] = { key = "get:local", note = Item.CHECKING_LOCAL, pending = true } end
	return sec
end
-- what an item is, short: "Leather hands · level 47 · binds when equipped"; nil while the game has
-- not said (and the words when it has no such item)
local BINDS = { "binds when picked up", "binds when equipped", "binds when used" }
local function itemEssentials(id)
	local b = R.ItemBasics(id)
	if not b.known then return "an item this game's data does not name" end
	local what = b.sub or b.type
	if what and b.slot then what = ("%s %s"):format(what, b.slot:lower()) end
	local out = {}
	if what then out[1] = what:sub(1, 1):upper() .. what:sub(2) end
	if b.level and b.level > 1 then out[#out + 1] = ("level %d"):format(b.level) end
	if BINDS[b.bind or 0] then out[#out + 1] = BINDS[b.bind] end
	return table.concat(out, " · ")
end
-- The preview of recipe spell (the design's 2, "Preview"), as a table to lay in columns: its head
-- (picture, name, "<run> · skill N"), the presence sentence for a catalog-only recipe, its facts in
-- order of importance (each { label (the first of its kind only), text, cost (words, at the right),
-- quiet (a second line's caption) }: Makes, then Learn), then its materials, each { icon, name,
-- count, cost (copper for all of them: nil while not known), checking (a price still arriving),
-- unseen (no known way to get it) }, and their total { copper, least (a price missing), checking }
-- (nil when no price is known). { icon, name, sub, presence, facts, materials, total }
function Item.recipePeek(spell)
	local r = C.Recipes[spell]
	local _, group = Recipe.recipeGroupOf(spell)
	local out = { icon = Recipe.recipeIcon(spell), name = r[1], sub = ("%s · skill %s"):format(group[1], Recipe.skillWords(spell)),
		facts = {}, materials = {} }
	if not Recipe.recipeWitness(spell) then out.presence = Recipe.NOBODY end
	local facts, label = out.facts, nil
	local function fact(kind, text, cost, quiet)
		facts[#facts + 1] = { label = kind ~= label and kind or nil, text = text, cost = cost, quiet = quiet }
		label = kind
	end
	-- Makes: the item if its name is not the recipe's, its essentials and how many under it; an
	-- enchant's effect
	local made, count = r[2][1], r[2][2]
	if made then
		local name = R.ItemName(made) or C.Claims.ItemName(made)
		local what = itemEssentials(made)
		if (count or 1) > 1 then what = join({ ("x%g"):format(count), what }, " · ") end
		if name and name ~= r[1] then
			fact("Makes", name)
			if what ~= "" then fact("Makes", what, nil, true) end
		elseif what ~= "" then
			fact("Makes", what)
		end
	else
		fact("Makes", R.SpellDescription(spell))
	end
	-- Learn: "You know this" first (an alt may still want the source), then the first way, its place,
	-- its cost at the right
	if not Store.known() then fact("Learn", Recipe.CHECKING)
	else
		local mine, other = knownBy(spell)
		if mine then fact("Learn", "You know this") end
		local teachers = Recipe.teachersOf(spell)
		local patterns = C.RecipePatterns[spell]
		if #teachers > 0 then
			local t = teacherRow(spell, teachers[1].npc)
			fact("Learn", t.name, t.right ~= "" and t.right or nil)
			if #teachers > 1 then fact("Learn", ("and %s"):format(plural(#teachers - 1, "more trainer", "more trainers")), nil, true) end
		elseif patterns then
			local item = patterns[1]
			fact("Learn", itemName(item) or C.Claims.ItemName(item) or "A pattern")
			local s = Recipe.itemSellers(item, true)[1]
			if s then fact("Learn", s.place and ("%s, %s"):format(s.name, s.place) or s.name, s.cost, true)
			else fact("Learn", "seller not known", nil, true) end
		elseif not mine then
			fact("Learn", other and "Another of your characters knows this" or Recipe.LEARN_NONE)
		end
	end
	-- the materials, count as Blizzard's reagent slots give it, and what all of each costs now
	local m = materialsCost(spell)
	for _, x in ipairs(m.each) do
		local row = itemRow(x.id)
		local unseen = not x.each and not x.unread and select(2, Recipe.itemWayShort(x.id)) or nil
		out.materials[#out.materials + 1] = { icon = row.icon, name = row.name, count = x.count,
			cost = x.each and x.each * x.count or nil, checking = x.unread, unseen = unseen and true or nil }
	end
	if m.n > 0 and (m.unread or m.missing < m.n) then
		out.total = { copper = m.total, least = m.missing > 0, checking = m.unread }
	end
	return out
end
-- How we know: the item page's last section, a door to its facts' sources (the level Item.howSections)
function Item.howDoorSection(id)
	local f = Recipe.itemFacts(id)
	local from, have = {}, {}
	local function add(words) if not have[words] then have[words], from[#from + 1] = true, words end end
	for _, line in ipairs(f.lines) do
		if line:find("EG Link") then add("other players' records")
		elseif line:find("^Auction listing") then add("the auction house")
		elseif line:find("^Listed in quest") or line:find("^Recipe in client data") then add("the game's own data")
		else add("your play") end
	end
	local ci = C.Claims.Item(id)
	if ci and (#ci.dropped > 0 or #ci.skinned > 0) then add("Drop Tables' counts") end
	local words = "Where these facts come from"
	if #from == 1 then words = "From " .. from[1]
	elseif #from > 1 then words = ("From %s and %s"):format(table.concat(from, ", ", 1, #from - 1), from[#from]) end
	return { label = "How we know", right = "", rows = { { key = "how", kind = "door", name = words, right = "", icon = NOTE_ICON, go = P.thing("known:" .. id) } } }
end
-- one evidence fact as a plain sentence: names for IDs, a day for a date, the source in brackets,
-- plainly (no build or file talk on a page: the player, 2026-12-11)
local function factSentence(line, id)
	local d = Recipe.dayOf(line:match("(%d+%-%d+%-%d+)$")) or "date not known"
	local function eg(words) return ("%s (EG Link)."):format(words) end
	if line:find("^Auction listing") then return ("Listed at the auction house, %s."):format(d) end
	if line:find("^Recorded in loot %(EG Link") then return eg("Other players looted it") end
	if line:find("^Listed by a vendor %(EG Link") then
		local ci, who = C.Claims.Item(id), {}
		for i, npc in ipairs(ci and ci.vendors or {}) do
			if i > 3 then who[#who + 1] = "others" break end
			who[#who + 1] = npcName(npc) or "a vendor"
		end
		return eg(("Other players saw %s selling it"):format(#who > 0 and table.concat(who, ", ") or "a vendor"))
	end
	if line:find("^Used by a player") then return eg("Other players used one") end
	local npc = line:match("^Listed by vendor (%d+)")
	if npc then return ("You saw %s selling it, %s."):format(npcName(tonumber(npc)) or "a vendor", d) end
	if line:find("^Recorded in loot %d") then return ("You looted one, %s."):format(d) end
	if line:find("^Loot variant seen") then return ("You looted a variant of it, %s."):format(d) end
	if line:find("^Crafted") then return ("You made one, %s."):format(d) end
	local q = line:match("^Reward offered by quest (%d+)")
	if q then return ("You were offered it as the reward of %s, %s."):format(questName(tonumber(q)), d) end
	q = line:match("^Listed in quest (%d+) reward data")
	if q then return ("The game lists it as a reward of %s; nobody has been seen given it."):format(questName(tonumber(q))) end
	local spells = line:match("^Recipe in client data: ([%d, ]+)")
	if spells then
		local named = {}
		for s in spells:gmatch("%d+") do
			local r = C.Recipes[tonumber(s)]
			named[#named + 1] = r and r[1] or ("recipe " .. s)
		end
		return ("The game lists a recipe that makes it: %s."):format(table.concat(named, ", "))
	end
	return line
end
Item.factSentence = factSentence
-- the How we know level of item id: each fact a plain sentence, when the facts were gathered, then
-- other players' sources (named plainly: who and how many players) and the credits
function Item.howSections(id)
	local made = Item.itemWays(id)
	local localPending = not made or made.localPending == true
	local out = {}
	local f = Recipe.itemFacts(id)
	local rows = {}
	for i, line in ipairs(f.lines) do rows[#rows + 1] = { key = "how:" .. i, note = factSentence(line, id) } end
	if not f.loaded then
		rows[#rows + 1] = { key = "how:none", note = "The evidence pack is not loaded." }
	elseif #f.lines == 0 and not localPending then
		rows[#rows + 1] = { key = "how:none", note = "No record of this item: no sighting, no listing, no loot." }
	end
	local when = tostring(f.batch or ""):match("^%S+ / (%d+%-%d+%-%d+)")
	if when then
		local at = tostring(f.batch):match("(%d+:%d+)$")
		rows[#rows + 1] = { key = "how:batch", note = ("These facts were gathered on %s%s."):format(Recipe.dayOf(when), at and (" at " .. at) or "") }
	end
	if not made then
		rows[#rows + 1] = { key = "how:checking", note = Recipe.CHECKING, pending = true }
	elseif made.localPending then
		rows[#rows + 1] = { key = "how:local", note = Item.CHECKING_LOCAL, pending = true }
	end
	out[1] = { label = "Records", right = "", rows = rows }
	if not made then return out end
	local credits = false
	for _, s in ipairs(made) do
		if s.way == "how" then
			out[#out + 1] = s
			credits = true
		end
	end
	if not credits then
		out[#out + 1] = { label = "Credits", right = "", rows = { { key = "how:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON } } }
	end
	return out
end
-- a level of one way of item id (P.GET_KEY's): every section of that way; nil while its ways are made
function Item.waySections(id, way)
	local made = Item.itemWays(id)
	if not made then return nil end
	local out = {}
	for _, s in ipairs(made) do
		if s.way == way then out[#out + 1] = s end
	end
	if made.localPending then
		if #out == 0 then return nil end
		out[#out + 1] = { label = "Your journal", right = "", rows = { { key = "way:local", note = Item.CHECKING_LOCAL, pending = true } } }
	end
	return out
end

-- What other players recorded of item id (Claims.lua's item index): who sells it (the price at the
-- player's standing, Fmt.priceAt; every standing's on the seller's page), and each way it came (a corpse, skinning or
-- gathering, an object, a container, a zone's fishing), each with its sample beside it (how many of how many, never
-- a rate made of it alone), and a container's own windows (what it holds); under labels saying
-- whose, the source last
function Item.claimItemSections(id, thingRow, pace)
	local out = {}
	thingRow = thingRow or P.thingRows(pace)
	local ci = C.Claims.Item(id) or { vendors = {}, loot = {}, dropped = {}, skinned = {} }
	local function section(label, rows, titles, way)
		if #rows == 0 then return end
		table.sort(rows, byDistance)
		out[#out + 1] = { label = label .. Loot.EG, right = tostring(#rows), rows = rows, cols = titles and P.columns(titles, rows), way = way }
	end
	-- each seller's read its own Source row: the seller, how many players' files, its build
	local sells, reads = {}, {}
	for _, npc in ipairs(ci.vendors) do
		local v = C.Claims.Vendor(npc)
		local prices
		for _, w in ipairs(v and v.rows or {}) do
			if w.item == id then prices = Fmt.wareCost(w, Store.standingWith(npc), true) end
		end
		local row = thingRow({ npc = npc }, prices)
		row.src, row.cost = "npc:" .. npc, prices
		sells[#sells + 1] = row
		if v and C.Claims.Source(v.build, "vendors") then
			reads[#reads + 1] = { key = "ci:read:" .. npc, name = row.name, right = v.sources and ("%d+ players"):format(v.sources) or "",
				dim = true, unseen = row.unseen, icon = row.icon, atlas = row.atlas }
		end
	end
	section("Sold by", sells, nil, "sell")
	table.sort(reads, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	local ways, order, wayOf = {}, {}, {}
	for _, key in ipairs(ci.loot) do
		if pace then pace() end
		local l = C.Claims.Loot(key)
		if l and l.id and l.windows > 0 then
			local got
			for _, it in ipairs(l.items) do if it.item == id then got = it end end
			if got and Loot.LOOT_FROM[l.side] then
				-- the way: a corpse, an object, a container, a zone's fishing (its ID a map's); a
				-- spell's (skinning, gathering, opening) by the game's own name of the spell; a quest's
				-- drops and a group's corpses apart
				local label = (l.spell and (verb(R.SpellName(l.spell) or "Gathered") .. " from") or Loot.LOOT_FROM[l.side]) .. Loot.lootWay(l)
				-- a quest item of a |quest key by each quest's own counts, never the key's
				local counts = Loot.itemWindowCounts(id, key, l, got)
				for _, k in ipairs(counts) do
					local label = k.quest and ("%s, for %s"):format(label, Loot.questLabel(k.quest)) or label
					if not ways[label] then ways[label], order[#order + 1], wayOf[label] = {}, label, Loot.lootKind(l) end
					local values = { ("%d of %d"):format(k.got.drops, k.windows), Loot.perKill(k.share, k.got.drops, k.windows),
						Loot.each(k.got.drops - k.got.shared, k.got.quantity) }
					local row
					if l.side == "item" then
						row = itemRow(l.id, "", { dim = true })
					elseif l.side == "fishing" then
						row = { name = zoneName(l.id), right = "", go = P.list("zone", l.id, zoneName(l.id)), atlas = "poi-town", map = l.id, dim = true }
					else
						row = thingRow(l.side == "npc" and { npc = l.id } or { object = l.id })
					end
					row.key = "ci:" .. key .. (k.quest and ("|q" .. k.quest) or "")
					row.src, row.n = l.side == "fishing" and ("zone:" .. l.id) or (l.side .. ":" .. l.id), k.got.drops
					local w = ways[label]
					w[#w + 1] = P.valuesRow(row, values)
				end
			end
		end
	end
	table.sort(order)
	for _, label in ipairs(order) do section(label, ways[label], { "Looted", "A kill", "Each", "Where" }, wayOf[label]) end
	-- group-loot rolls for boss encounters (EG Link's loot.rolls by quality threshold: group-loot
	-- observations, distinct from individual corpse windows)
	local rollRows = {}
	for _, rkey in ipairs(C.Claims.ItemRolls(id)) do
		local rl = C.Claims.Roll(rkey)
		if rl and rl.encounter then
			local total = rl.kills + rl.unconfirmed
			for _, it in ipairs(rl.items) do
				if it.item == id and total > 0 then
					local enc = C.Claims.Encounter(rl.encounter)
					local ename = Fmt.encounterName(rl.encounter)
					local inst = enc and enc.map and C.Claims.Instance(enc.map)
					local th = Loot.thresholdName(rl.threshold)
					local row = { key = "croll:" .. rkey, name = ename, right = "", atlas = ATLAS.creature,
						go = P.thing("encounter:" .. rl.encounter), src = "encounter:" .. rl.encounter, n = it.drops, dim = true }
					rollRows[#rollRows + 1] = P.valuesRow(row, { ("%d of %d"):format(it.drops, total), th,
						Loot.each(it.drops, it.quantity), inst and inst.name or "" })
				end
			end
		end
	end
	section("Rolled in (group loot)", rollRows, { "Rolled", "Threshold", "Each", "Instance" }, "roll")
	-- a container's: what its windows held
	for _, s2 in ipairs(Loot.claimLootSections("item", id, "Contains")) do out[#out + 1] = s2 end
	-- the Source: whose, each seller's read (how many players), the credits; no builds (the player,
	-- 2026-12-11: no build or file talk on a page)
	local src = #out > 0 and C.Claims.Source(nil, "loot")
	if src then
		local rows = { { key = "ci:src", kind = "fact", name = src.name, right = "", dim = true } }
		for _, r in ipairs(reads) do rows[#rows + 1] = r end
		rows[#rows + 1] = { key = "ci:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON }
		out[#out + 1] = { label = "Source", right = "", rows = rows, way = "how" }
	end
	-- Drop Tables' corpses that held it, under its own name: each creature's corpses with it of those
	-- opened (skinned)
	local beta, corpses, dts = 0, 0, 0
	-- each way: its list of creatures, and of each its counts (solo, in groups, skinning)
	for _, way in ipairs({
		{ list = ci.dropped, label = "Dropped by", of = "opened", counts = function(dt) return dt.solo end, share = Loot.dropShare, way = "drop" },
		{ list = ci.dropped, label = "Dropped by, in groups", of = "groups", counts = Loot.dropGroups, way = "drop" },
		{ list = ci.skinned, label = "Skinned from", of = "skinned", title = "Skinned", way = "skin",
			counts = function(dt) return { opened = dt.skinned or 0, items = dt.skins } end } }) do
		local rows = {}
		for _, npc in ipairs(way.list) do
			if pace then pace() end
			local dt = C.Claims.Drops(npc)
			local c = dt and way.counts(dt)
			local of = c and c.opened or 0
			for _, it in ipairs(c and c.items or {}) do
				if it.item == id and of > 0 then
					local row = P.valuesRow(thingRow({ npc = npc }), { ("%d of %d"):format(it.drops, of),
						way.share and Loot.perKill(way.share(dt), it.drops, of) or "", Loot.each(it.drops, it.qty) })
					row.key = "cdt:" .. way.of .. ":" .. npc
					row.src, row.n = "npc:" .. npc, it.drops
					rows[#rows + 1] = row
					beta, corpses, dts = beta + dt.beta, corpses + dt.corpses, dts + 1
				end
			end
		end
		if #rows > 0 then
			table.sort(rows, byDistance)
			out[#out + 1] = { label = way.label .. DT, right = tostring(#rows), rows = rows, way = way.way,
				cols = P.columns({ way.title or "Opened", "A kill", "Each", "Where" }, rows) }
		end
	end
	if dts > 0 then out[#out + 1] = { label = "Source" .. DT, right = "", rows = Loot.dropSourceRows({ beta = beta, corpses = corpses }, "cidt"), way = "how" } end
	return out
end
-- a search hit's item row painted: its icon and the game's name (coloured by quality) once sent
function Item.itemHit(it)
	local full = itemRow(it.item, "")
	it.icon = full.icon
	if full.name ~= "An item the game has not sent yet" then it.name = full.name end
	-- its first way to get it, short; only an item no record answers in the unseen slate
	it.right, it.unseen = Recipe.itemWayShort(it.item)
end
-- A profession's page, a catalog for looking things up (player/research/profession-catalog-design-
-- 2026-12-08.md): never leveling runs or earnings. The chips the player's of 2026-12-08: what was
-- made or taught in play by default, every recipe the game lists on request
Item.RECIPE_CHIPS = { { key = "all", name = "Made or taught" }, { key = "catalog", name = "All recipes" } }
local function hasWords(name, q) return name ~= nil and name:lower():find(q, 1, true) ~= nil end
-- whether recipe spell answers the words q (lower case): true by its name or what it makes, else the
-- name of the material that matched (its row then says "uses X"); nil when none does. Names the game
-- or other players' records already hold, none asked for
function Item.recipeMatch(spell, q)
	local r = C.Recipes[spell]
	if hasWords(r[1], q) then return true end
	local made = r[2][1]
	if made and hasWords(C.Claims.ItemName(made) or R.ItemName(made), q) then return true end
	for i = 1, #r[3], 2 do
		local name = C.Claims.ItemName(r[3][i]) or R.ItemName(r[3][i])
		if hasWords(name, q) then return name end
	end
end
-- the catalog of profession line (name its name): the search box first ("Search Leatherworking";
-- its words ent.find), then each of Blizzard's groups as a labelled run in Blizzard's order (plain
-- headings, never opened or closed; Season of Discovery's copies the last, under All recipes alone),
-- rows by the skill they need, then name. Each row its product's picture, its name, the skill at its
-- right ("?" where nothing records it), the mark where this character knows it; a row found by a
-- material says so under its name ("uses Black Dye": row.under, never a column, so every row of every
-- run lays out alike whatever its words' length). Words this chip has no match for but All recipes has:
-- one row that switches the chip. Returns the rows, how many recipes, and what circle does while
-- words are asked (clears them)
function Item.professionCatalog(ent, line, name)
	local all = ent.filter == "catalog"
	local typed = ent.find or ""
	local q = typed:lower():match("^%s*(.-)%s*$")
	local out = { { key = "recipes:find", name = typed ~= "" and typed or ("Search " .. name), kind = "field", widget = { type = "search" }, placeholder = typed == "",
		asked = typed ~= "" } }
	local runs, order, n, more = {}, {}, 0, 0
	for _, spell in ipairs(C.LineRecipes[line] or {}) do
		local witnessed = Recipe.recipeWitness(spell) ~= nil
		local hit = q == "" or Item.recipeMatch(spell, q)
		local gid, group = Recipe.recipeGroupOf(spell)
		-- Season of Discovery's copies under All recipes alone, unless one was seen made or taught
		if hit and not all and not witnessed then more = more + 1
		elseif hit then
			local run = runs[gid]
			if not run then
				run = { group = group, gid = gid, rows = {} }
				runs[gid] = run
				order[#order + 1] = run
			end
			local row = Recipe.recipeRow(spell, "")
			row.skill = Recipe.recipeSkill(spell)
			row.cols = { Recipe.skillWords(spell) }
			if type(hit) == "string" then row.under = "uses " .. hit end
			row.spell = spell
			if not witnessed then row.unseen = true end
			run.rows[#run.rows + 1] = row
			n = n + 1
		end
	end
	table.sort(order, function(a, b)
		local sa, sb = a.group[3] and 1 or 0, b.group[3] and 1 or 0
		if sa ~= sb then return sa < sb end
		if a.group[2] ~= b.group[2] then return a.group[2] < b.group[2] end
		if a.group[1] ~= b.group[1] then return a.group[1] < b.group[1] end
		return a.gid < b.gid
	end)
	for i, run in ipairs(order) do
		table.sort(run.rows, function(a, b)
			if a.skill ~= b.skill then
				if not a.skill or not b.skill then return b.skill == nil end
				return a.skill < b.skill
			end
			if a.name ~= b.name then return a.name < b.name end
			return a.spell < b.spell
		end)
		-- two rows of one name in a run: each says its skill after it
		local names = {}
		for _, r in ipairs(run.rows) do names[r.name] = (names[r.name] or 0) + 1 end
		out[#out + 1] = { heading = run.group[1], right = "", key = "head:run:" .. run.gid, cols = i == 1 and { "Skill" } or nil }
		for _, r in ipairs(run.rows) do
			if names[r.name] > 1 then r.name = ("%s (%s)"):format(r.name, Recipe.skillWords(r.spell)) end
			out[#out + 1] = r
		end
	end
	if n == 0 and q ~= "" then
		if more > 0 then
			out[#out + 1] = { key = "recipes:more", name = ("%d more in All recipes"):format(more), right = "",
				kind = "command", action = { command = "filter", words = "All recipes" }, setFilter = "catalog" }
		else
			out[#out + 1] = { key = "recipes:none", note = ("No %s recipe matches \"%s\"."):format(name, typed) }
		end
	elseif n == 0 then
		out[#out + 1] = { key = "recipes:none", note = "Nobody has been seen making or teaching any of these yet: All recipes lists them." }
	end
	return out, n, typed ~= ""
end
