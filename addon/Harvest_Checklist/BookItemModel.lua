-- Item pages, sources and the profession catalogue.
local C = HarvestChecklist
local Src, R, Fmt = C.Sources, C.Game, C.BookFormat
local FX, Store, MK, P = C.BookIndex, C.BookStore, C.BookMarket, C.BookPlaces
local Loot, Recipe = C.BookLootModel, C.BookRecipeModel
local keyOf, itemName, me, zoneName, player = Fmt.keyOf, Fmt.itemName, Fmt.me, Fmt.zoneName, Fmt.player
local money, join, plural = Fmt.money, Fmt.join, Fmt.plural
local ART, NOTE_ICON, ATLAS, price, questName = Fmt.ART, Fmt.NOTE_ICON, Fmt.ATLAS, Fmt.price, Fmt.questName
local names = Fmt.names
local itemRow, byDistance = P.itemRow, P.byDistance
local npcName, teacherRow, knownBy, materialsCost = Recipe.npcName, Recipe.teacherRow, Recipe.knownBy, Recipe.materialsCost
local DT, verb = Loot.DT, Loot.verb
local Item = WC.Kept("HarvestChecklist/BookItemModel")
C.BookItemModel = Item

-- Retain only observed columns from the detailed loot table.
function Item.observations(section)
	for i, title in ipairs(section.cols or {}) do
		if title == Loot.LOOT_COLS[2] then
			table.remove(section.cols, i)
			for _, row in ipairs(section.rows) do if row.cols then table.remove(row.cols, i) end end
			break
		end
	end
	return section
end
function Item.tryOn(place)
	local id = place.kind == "thing" and tonumber(place.key:match("^item:(%d+)$"))
	if id and R.Dressable(id) then
		return { label = "Try on", token = place.key, noCombat = true, run = function() R.TryOn(id) end }
	end
end

function Item.tip(id, link)
	local lines = R.ItemTip(id, link)
	if #lines == 0 then
		Fmt.want("items", id)
		R.LoadItem(id)
	end
	return lines
end
-- Schema-reserved item card shown while the game's tooltip has not arrived yet.
function Item.pendingTip(id)
	local S = WC.Style
	local title = itemName(id) or C.Claims.ItemName(id) or Fmt.PENDING
	return {
		item = id,
		icon = Fmt.itemIcon(id) or Fmt.NO_ICON,
		pending = true,
		{ left = title, colour = S.PARCHMENT },
		{ left = Fmt.PENDING, colour = S.CAPTION },
	}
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
	if made then out[#out + 1] = { part = "made", label = "Made", right = "", kind = "facts", rows = madeRows(made, "made:") } end
	if madeTheirs then out[#out + 1] = { part = "made", label = "Made" .. Fmt.ANOTHER, right = "", kind = "facts", rows = madeRows(madeTheirs, "made:o:") } end
	-- each recipe whose schematic makes it: profession, times, the ranks crafted at; this character's
	-- colour of it the last time it crafted it (another's never: a colour is its crafter's then)
	local mine, theirs, places = {}, {}, {}
	for spell, per in C.Checkpoint.Each(Store.book.crafts or {}) do
		C.Checkpoint.Pace()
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
	if #mine > 0 then out[#out + 1] = { part = "crafted", label = "Crafted", right = "", rows = mine, cols = P.columns({ "Profession", "Times", "Ranks", "Colour last" }, mine) } end
	if #theirs > 0 then out[#out + 1] = { part = "crafted", label = "Crafted" .. Fmt.ANOTHER, right = "", rows = theirs, cols = P.columns({ "Profession", "Times", "Ranks" }, theirs) } end
	local where = {}
	for _, pr in pairs(places) do where[#where + 1] = pr end
	table.sort(where, byName)
	if #where > 0 then out[#out + 1] = { part = "where-crafted", label = "Where crafted", right = tostring(#where), rows = where } end
	local rows = {}
	for k, v in pairs(Store.book.variants and Store.book.variants[id] or {}) do
		-- the link's bonus IDs: their count, then each
		local bonus = {}
		for b in tostring(v.bonus or ""):gmatch("%d+") do bonus[#bonus + 1] = b end
		local link = ("item:%d::::::%s::::::%s"):format(id, v.suffix or "", #bonus > 0 and (#bonus .. ":" .. table.concat(bonus, ":")) or "")
		local vname = R.ItemLinkName(link)
		if not vname then Fmt.want("items", id); R.LoadItem(id) end
		rows[#rows + 1] = { key = "variant:" .. k, name = vname or Fmt.PENDING, right = "",
			cols = { tostring(v.n) }, link = { item = id } }
	end
	table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	if #rows > 0 then out[#out + 1] = { part = "variants-seen", label = "Variants seen", right = "", rows = rows, cols = { "Seen" } } end
	return out
end
-- an item's page (the design of 2026-12-08, player/research/presence-user-first-2026-12-08.md): what
-- it is (the game's tooltip), then Get it (what the player can do to have one, most direct way first;
-- "not known" said once, on the part no record answers), then what is theirs of it, its price, the
-- recipes it goes into, their crafting of it; How we know last, a door to where each fact came from.
-- The lists behind a way (every creature that dropped it, every seller) are a level down: a way's row
-- is a door to the one thing that does it, or to the list of them (Item.waySections, by its way)
function Item.itemSections(id, links, variant, block)
	local q = links and links.quote
	local out, gaps = {}, {}
	local tip = Item.tip(id, variant)
	out[1] = { part = "item", label = "Item", right = "", rows = { { note = "", tip = #tip > 0 and tip or Item.pendingTip(id), key = "it:tip" } } }
	-- (the ways as last made; none before the first: Get it says it is checking)
	local waySections = Item.itemWays(id)
	local held = WC.LiveValue.Holdings(id)
	out[#out + 1] = Item.getItSection(id, waySections, held)
	-- yours, each place apart: in the bags (a door to Sell when openable, else a fact), equipped,
	-- in the bank (its age said while it is shut, MK.bankState), and active auctions up.
	-- Actionable Sell door stands first, passive holdings below, so doors and facts never interleave.
	local yoursRows = {}
	local bags, worn, bank = held.bags.count or 0, held.equipped.count or 0, held.bank.count or 0
	local sellLink = links and links.sell and { kind = "link", open = "selling", arg = id, name = "Sell" } or nil
	if bags > 0 and sellLink then
		yoursRows[#yoursRows + 1] = { key = "yours:bags", kind = "door", name = ("%d in bags"):format(bags), right = "", atlas = "bags-icon", dest = WC.Row.Place(sellLink) }
	end
	if worn > 0 then yoursRows[#yoursRows + 1] = { key = "yours:worn", kind = "fact", name = ("%d equipped"):format(worn), right = "", atlas = "bags-icon" } end
	if bags > 0 and not sellLink then
		yoursRows[#yoursRows + 1] = { key = "yours:bags", kind = "fact", name = ("%d in bags"):format(bags), right = "", atlas = "bags-icon" }
	end
	if bank > 0 then yoursRows[#yoursRows + 1] = { key = "yours:bank", kind = "fact", name = ("%d in bank"):format(bank), right = (MK.bankState() or {}).age or "", atlas = "bags-icon" } end
	local T = Src.Trade()
	local up = 0
	for _, a in pairs(T and T.Listings and T.Listings() or {}) do
		if type(a) == "table" and a.status == "active" and a.id == id then up = up + (a.units or 1) end
	end
	if up > 0 then yoursRows[#yoursRows + 1] = { key = "yours:up", kind = "fact", name = ("%d up at the house"):format(up), right = "", atlas = "Auctioneer" } end
	if #yoursRows > 0 then out[#out + 1] = { part = "yours", label = "Yours", right = "", rows = yoursRows } end
	-- its price at each house read: the reads as a chart, the facts as rows; a house never read a gap
	local Mk = Src.Market()
	if Mk then
		local house = q and q.house or MK.chartHouse()
		local f = MK.facts(house, id, true)
		local rows = {}
		if q then
			rows[1] = { key = "price:quote", note = MK.quoteWords(q) }
			rows[2] = { key = "price:refresh", kind = "command", name = "Refresh price",
				action = { words = "Refresh price", command = "refresh", wait = q.wait }, quote = q }
		end
		-- History and the shop are destinations, independent of a pending or empty listing check.
		if q or f.count > 0 or links and links.buy then
			rows[#rows + 1] = { key = "price:history", name = "History", right = plural(f.count, "scan", "scans"), dest = WC.Row.Place(P.chart(id, house)) }
			if links and links.buy then
				rows[#rows + 1] = { key = "price:now", name = "View listings", right = not q and f.cheapest and ("Last scan · %s, %d up"):format(money(f.cheapest), f.up) or "",
					dest = WC.Row.Place({ kind = "link", open = "buy", arg = id, name = "Buy" }) }
			end
			table.insert(out, 2, { part = "price", label = "Price", right = q and MK.quoteLabel(q) or f.read and MK.ago(f.read) or "", rows = rows })
		end
		-- Each disappearance belongs to the scan that observed it.
		local parts, gone = { 0, 0, 0, 0 }, 0
		for _, r in ipairs(Mk.Series(house, id)) do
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
			out[#out + 1] = { part = "units-seen-gone", label = "Units seen gone", right = "By time of scan",
				rows = { { note = "", bars = parts, key = "sells:bars" } } }
		end
		for _, h in ipairs(MK.houses()) do
			if #Mk.Series(h, id) == 0 then gaps[#gaps + 1] = { key = "gap:house:" .. h, kind = "fact", name = ("%s house"):format(h), right = "never read" } end
		end
	end
	-- a pattern's recipes: what reading it teaches, and what Blizzard said of learning from it
	local teaches = Recipe.teachesSection(id)
	if teaches then out[#out + 1] = teaches end
	local effects, taught, recipes = {}, {}, Src.Professions().Recipes
	for _, spell in ipairs(Recipe.patternRecipes(id) or {}) do taught[spell] = recipes and recipes[spell] end
	for _, spell in ipairs(C.Spells.OfItem(id)) do
		if not taught[spell] and FX.spellSeen(spell) then effects[#effects + 1] = C.BookSpellModel.row(spell) end
	end
	if #effects > 0 then out[#out + 1] = { part = "spells", label = "Spells", rows = effects } end
	-- the trainers whose lists hold it (no way to get it: a way to learn it)
	for _, s2 in ipairs(waySections or {}) do if s2.part == "teachers" then out[#out + 1] = s2 end end
	-- the recipes that take it (the client's), then those the player's characters know (the game's own
	-- schematic of each); what makes it is Get it's
	local ru = Src.Professions().RecipesUsing
	local using = Recipe.recipeRows(ru and ru[id])
	if #using > 0 then out[#out + 1] = { part = "used-in", label = "Used in", right = tostring(#using), rows = using } end
	local used, seenRecipe = {}, {}
	for _, known in C.Checkpoint.Each(Store.book.recipes or {}) do
		C.Checkpoint.Pace()
		for spell in pairs(known) do
			if not seenRecipe[spell] then
				seenRecipe[spell] = true
				local r = Recipe.recipe(spell)
				if r and r.takes[id] then
					used[#used + 1] = { key = "usedin:" .. spell, name = r.name or ("Recipe " .. spell), right = ("%d each"):format(r.takes[id]),
						link = r.makes and { item = r.makes } or nil, dest = WC.Row.Place(r.makes and P.thing("item:" .. r.makes) or nil) }
				end
			end
		end
	end
	table.sort(used, function(x, y) return x.name < y.name end)
	if #used > 0 then out[#out + 1] = { part = "used-in", label = "Used in", right = tostring(#used), rows = used } end
	-- the quests that ask for it (other players' records of the quest cache: an objective, never a reward)
	local asking = {}
	for _, a in ipairs(block and block.asks or C.Claims.QuestsAsking(id)) do
		if FX.questSeen(a.quest) then
			asking[#asking + 1] = { key = "askedby:" .. a.quest, name = questName(a.quest), right = ("%d needed"):format(a.amount),
				atlas = ART.quest, link = { quest = a.quest }, dest = WC.Row.Place(P.thing("quest:" .. a.quest)) }
		end
	end
	if #asking > 0 then out[#out + 1] = { part = "quests-that-ask-for-it", label = "Quests that ask for it", right = tostring(#asking), rows = asking } end
	for _, s2 in ipairs(Item.craftSections(id)) do out[#out + 1] = s2 end
	-- what it holds itself (other players' opening of it): no way to get it, so on the page
	for _, s2 in ipairs(waySections or {}) do if not s2.way and s2.label ~= "Taught by" then out[#out + 1] = s2 end end
	if #gaps > 0 then out[#out + 1] = { part = "to-fill-in", label = "To fill in", right = "", kind = "facts", rows = gaps } end
	out[#out + 1] = Item.howDoorSection(id, waySections and waySections.reference)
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
local ways = Item.ways
-- the item a page is of (its page, a way's level or its list, How we know), nil for another page
local function itemOf(place)
	local side, id = tostring(place.key or place.arg or ""):match("^(%a+):(%d+)")
	if side == "item" or side == "known" or P.GET_SIDE[side] then return tonumber(id) end
end
local function inputs(id)
	local ready, rev, root = C.Ready(), FX.itemRev(id), FX.root()
	local loot = Src.Loot()
	local lootRev, generation = loot and loot.revision, C.Claims.Generation()
	local evidence = Recipe.itemFacts(id).evidence
	local map = player()
	local solves, itemNames, questNames = Store.revisions()
	local names = C.NpcRevision()
	return function(result)
		local curSolves, curItems, curQuests = Store.revisions()
		if root ~= FX.root() or ready ~= C.Ready() or rev ~= FX.itemRev(id) or loot ~= Src.Loot()
			or lootRev ~= (loot and loot.revision) or generation ~= C.Claims.Generation()
			or evidence ~= Recipe.itemFacts(id).evidence
			or itemNames ~= curItems or questNames ~= curQuests then return false end
		if result then
			if result.pendingPlace and solves ~= curSolves or result.hasNpc and names ~= C.NpcRevision() then return false end
			if result.hasThing then
				local m = player()
				return map == m
			end
		end
		return true
	end
end
function Item.itemWays(id)
	local w = ways[id] or {}
	ways[id] = w
	local reader = Store.reader()
	if reader then reader.ways = w end
	local slot = "ways:" .. id
	if w.valid and w.valid(w.sections) then return w.sections end
	if w.failed and w.valid and w.valid(nil) then return {} end
	do
		local valid, made = inputs(id)
		local job = Store.want(reader or "item", slot, Store.RANK.item, function()
			made = Item.itemWaySections(id, Store.pace)
			made.by = Item.waySources(made)
			return function()
				w.sections, w.valid, w.failed = made, valid, nil
				Store.dirty("list")
			end
		end, w, nil, function() return valid(made) end)
		job.label = slot
		job.onError = function(err)
			w.failed, w.valid = tostring(err), valid
			Store.dirty("list")
		end
		Store.wake()
	end
end
Store.registerLoader("ways", { words = "Finding where it comes from",
	forPlace = function(ent) return itemOf(ent.place) ~= nil end,
	pending = function(ent)
		local id = itemOf(ent.place)
		return id and Store.pending("ways:" .. id)
	end,
	progress = function() return 0, 0 end, itemOf = itemOf }, 2)
function Item.reference(id, ways)
	local b = C.Claims.BaselineItem(id)
	if not b then return end
	local ref, ci = {}, C.Claims.Item(id) or {}
	if not ways.drop and not next(ci.dropped or {}) and #b.npcDrops > 0 then ref.npcDrops = b.npcDrops end
	if not (ways.open or ways.mine or ways.herb or ways.fish) and #b.objectDrops > 0 then ref.objectDrops = b.objectDrops end
	if not ways.sell and #b.vendors > 0 then ref.vendors = b.vendors end
	if not Store.hasReward(id) and not next(ci.rewards or {}) and #b.questRewards > 0 then ref.questRewards = b.questRewards end
	if b.startQuest then
		local q, obj = C.Claims.Quest(b.startQuest), C.Claims.QuestObjectives(b.startQuest)
		if not (obj and obj.startItem or q and next(q.givers)) then ref.startQuest = b.startQuest end
	end
	if next(ref) then ref.source = C.Claims.BaselineSource(); return ref end
end
function Item.itemWaySections(id, pace)
	local localPending = not C.Ready()
	local out = { localPending = localPending }
	local function section(label, rows, way)
		if #rows == 0 then return end
		table.sort(rows, byDistance)
		out[#out + 1] = { part = way or "teachers", label = label, right = tostring(#rows), rows = rows, way = way }
	end
	local sells, drops, teaches, ways = {}, {}, {}, {}
	local gave = { mine = {}, herb = {}, fish = {}, open = {}, drop = {} }
	local D = Src.Loot()
	local thingRow = P.thingRows(pace)
	-- the local entries that ever named it (FX.forItem) and the creatures whose loot holds it (Loot's givers)
	for _, e in ipairs(Store.itemSources(id)) do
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
		for _, sample in ipairs(D.LootSamples(id, npc)) do
			if not sample.map and sample.of and sample.of > 0 and sample.drops > 0 then
				local kind = sample.type
				local way = kind == "drop" and drops or ways[kind] or {}
				if kind ~= "drop" then ways[kind] = way end
				local right = join(" ", sample.group and "Group", ("%d of %d %s"):format(sample.drops, sample.of, sample.denominator))
				local it = thingRow({ npc = npc }, right)
				it.src, it.n, it.cost = "npc:" .. npc, sample.drops, right
				way[#way + 1] = it
			end
		end
	end
	section("Sold by", sells, "sell")
	section("Dropped by", drops, "drop")
	for _, g in ipairs(P.GET) do if ways[g.way] then section(g.list, ways[g.way], g.way) end end
	section("Mined from", gave.mine, "mine")
	section("Herbs gathered from", gave.herb, "herb")
	section("Fished from", gave.fish, "fish")
	section("Comes from", gave.open, "open")
	section("Gave", gave.drop, "drop")
	section("Taught by", teaches, nil)
	for _, s2 in ipairs(Item.claimItemSections(id, thingRow, pace)) do out[#out + 1] = s2 end
	local present = {}
	for _, sec in ipairs(out) do if sec.way then present[sec.way] = true end end
	local ref = Item.reference(id, present)
	out.reference = ref
	if ref then
		for _, group in ipairs({ {"drop","npc",ref.npcDrops}, {"open","object",ref.objectDrops}, {"sell","npc",ref.vendors} }) do
			local list = {}
			for _, source in ipairs(group[3] or {}) do
				if pace then pace() end
				local row = P.referenceRow(group[2], source, "")
				row.src, row.reference = group[2] .. ":" .. source, true
				list[#list+1] = row
			end
			section(P.GET_LIST[group[1]] .. " — " .. C.Claims.REFERENCE, list, group[1])
		end
	end
	for _, sec in ipairs(out) do
		for _, r in ipairs(sec.rows) do
			if r.pending then out.pendingPlace = true end
			if r.e then
				out.hasThing = true
				if r.e.npc then out.hasNpc = true end
			elseif r.src and (r.src:find("^npc:") or r.src:find("^object:")) then
				out.hasThing = true
				if r.src:find("^npc:") then out.hasNpc = true end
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
				elseif (r.dest and not t.row.dest) or (r.cost and not t.row.cost) then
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
function Item.getItSection(id, waySections, held)
	local rows, notes = {}, {}
	local sec = { part = "get-it", label = "Get it", right = "", rows = rows }
	if not waySections then
		rows[1] = { key = "get:checking", note = Recipe.CHECKING, pending = true }
		return sec
	end
	local localPending = waySections.localPending == true
	local f = Recipe.itemFacts(id)
	local by = waySections.by or Item.waySources(waySections)
	-- sellers: each by name and zone while few, else one door to them all
	local sellers = by.sell or {}
	local ref = waySections.reference
	local vendorTag = sellers[1] and sellers[1].row.reference and C.Claims.REFERENCE
	if #sellers > 0 and #sellers <= 3 then
		for _, t in ipairs(sellers) do
			local place = Recipe.srcPlace(t.src, t.row)
			rows[#rows + 1] = { key = "get:sell:" .. t.src, name = vendorTag and "Sold by " .. t.name or place and ("%s, %s"):format(t.name, place) or t.name,
				unseen = t.row.unseen, right = vendorTag or t.row.cost or "", e = t.row.e, map = t.row.map, placed = t.row.placed, icon = t.row.icon, atlas = t.row.atlas,
				dest = t.row.dest or WC.Row.Place(P.thing(P.GET_KEY.sell .. ":" .. id)) }
		end
		-- two sellers asking different prices (Pattern: Centaur Hoofwarmers, 60 against 15 totems):
		-- which to visit turns on it, and nothing recorded says why
		local costs = {}
		for _, t in ipairs(sellers) do costs[#costs + 1] = t.row.cost or "" end
		local differ = Recipe.pricesDiffer(costs)
		if differ then rows[#rows + 1] = { key = "get:sell:differ", note = differ } end
	elseif #sellers > 3 then
		rows[#rows + 1] = { key = "get:sell", name = ("Sold by %d vendors"):format(#sellers), right = vendorTag or names(sellers, 2), unseen = sellers[1].row.unseen,
			atlas = ATLAS.vendor, dest = WC.Row.Place(P.thing(P.GET_KEY.sell .. ":" .. id)) }
	end
	local listedOnly
	for _, m in ipairs(Recipe.makeWays(id)) do
		if m.witness then
			rows[#rows + 1] = { key = "get:make:" .. m.spell, name = "Make it: " .. m.line, right = Recipe.learnShort(m.spell),
				link = { spell = m.spell }, dest = WC.Row.Place(P.thing("recipe:" .. m.spell)) }
		else
			listedOnly = listedOnly or m.line
		end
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
			rows[#rows + 1] = { key = "get:" .. g.way, name = name, right = list[1].row.reference and C.Claims.REFERENCE or right,
				unseen = list[1].row.reference,
				dest = one and one.row.dest or WC.Row.Place(P.thing(P.GET_KEY[g.way] .. ":" .. id)),
				icon = one and one.row.icon or nil, atlas = one and one.row.atlas or nil, e = one and one.row.e or nil,
				map = one and one.row.map or nil, placed = one and one.row.placed or nil, zone = one and one.row.zone or nil }
		end
	end
	local qs, personal = Recipe.rewardQuests(id)
	for _, q in ipairs(qs) do
		rows[#rows+1] = { key = "get:quest:" .. q, unseen = not personal[q], name = "Reward from " .. questName(q),
			right = choiceWords(q, id), atlas = ART.quest, dest = WC.Row.Place(P.thing("quest:" .. q)) }
	end
	if ref then
		for _, q in ipairs(ref.questRewards or {}) do rows[#rows+1] = P.referenceRow("quest", q, "Quest reward from") end
		if ref.startQuest then rows[#rows+1] = P.referenceRow("quest", ref.startQuest, "Starts") end
	end
	local sources = 0
	for _, r in ipairs(rows) do if not r.note then sources = sources + 1 end end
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
		if f.seen or Store.itemSeen(id, held) then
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
	if localPending then rows[#rows + 1] = { key = "get:local", note = Item.CHECKING_LOCAL, pending = "journal" } end
	return sec
end
-- what an item is, short: "Leather hands · level 47 · binds when equipped"; nil while the game has
-- not said (and the words when it has no such item)
local BINDS = { "binds when picked up", "binds when equipped", "binds when used" }
local function itemEssentials(id)
	local b = R.ItemBasics(id)
	if not b.known then return "an item this game's data does not name" end
	if not b.level then Fmt.want("items", id); R.LoadItem(id) end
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
	local p = Src.Professions()
	local r = p.Recipes and p.Recipes[spell]
	if not r then return nil end
	local _, group = Recipe.recipeGroupOf(spell)
	local out = { icon = Recipe.recipeIcon(spell), name = r[1], sub = ("%s · skill %s"):format(group[1], Recipe.skillWords(spell)),
		facts = {}, materials = {} }
	if C.Ready() and not FX.recipeWitness(spell) then out.presence = Recipe.NOBODY end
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
		if (count or 1) > 1 then what = join(" · ", ("x%g"):format(count), what) end
		if name and name ~= r[1] then
			fact("Makes", name)
			if what ~= "" then fact("Makes", what, nil, true) end
		elseif what ~= "" then
			fact("Makes", what)
		end
	else
		local desc = R.SpellDescription(spell)
		if not desc then Fmt.want("spells", spell); R.LoadSpell(spell) end
		fact("Makes", desc or Fmt.PENDING)
	end
	-- Learn: "You know this" first (an alt may still want the source), then the first way, its place,
	-- its cost at the right
	do
		local mine, other = knownBy(spell)
		if mine then fact("Learn", "You know this") end
		local teachers = Recipe.teachersOf(spell)
		local patterns = p.RecipePatterns and p.RecipePatterns[spell]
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
			fact("Learn", other and "Another of your characters knows this" or (C.Ready() and Recipe.LEARN_NONE or Fmt.PENDING))
		end
	end
	-- the materials, count as Blizzard's reagent slots give it, and what all of each costs now
	local m = materialsCost(spell)
	for _, x in ipairs(m.each) do
		local row = itemRow(x.id)
		local unseen = not x.cost and not x.unread and select(2, Recipe.itemWayShort(x.id)) or nil
		out.materials[#out.materials + 1] = { icon = row.icon, name = row.name, count = x.need,
			cost = x.cost, checking = x.unread, unseen = unseen and true or nil }
	end
	if m.n > 0 then
		out.total = { copper = m.total, missing = m.missing, estimate = m.estimate, checking = m.unread }
	end
	return out
end
-- How we know: the item page's last section, a door to its facts' sources (the level Item.howSections)
function Item.howDoorSection(id, ref)
	local f = Recipe.itemFacts(id)
	local from, have = {}, {}
	local function add(words) if not have[words] then have[words], from[#from + 1] = true, words end end
	for _, fact in ipairs(f.types or {}) do
		if fact.key:match("^observed:eglink%-") then add("other players' records")
		elseif fact.key == "observed:ah" then add("the auction house")
		elseif fact.key == "defined:eglink-quest" then add("EG Link quest data")
		elseif fact.key:match("^defined:") then add("the game's own data")
		else add("your play") end
	end
	local ci = C.Claims.Item(id)
	if ci and (#ci.dropped > 0 or #ci.skinned > 0) then add("Drop Tables' counts") end
	if ref then add(C.Claims.REFERENCE) end
	local words = "Where these facts come from"
	if #from == 1 then words = "From " .. from[1]
	elseif #from > 1 then words = ("From %s and %s"):format(table.concat(from, ", ", 1, #from - 1), from[#from]) end
	return { part = "how-we-know", label = "How we know", right = "", rows = { { key = "how", kind = "door", name = words, right = "", icon = NOTE_ICON, dest = WC.Row.Place(P.thing("known:" .. id)) } } }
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
		local named, recipes = {}, Src.Professions().Recipes
		for s in spells:gmatch("%d+") do
			local r = recipes and recipes[tonumber(s)]
			named[#named + 1] = r and r[1] or ("recipe " .. s)
		end
		return ("The game lists a recipe that makes it: %s."):format(table.concat(named, ", "))
	end
	return line
end
-- the How we know level of item id: each fact a plain sentence, when the facts were gathered, then
-- other players' sources (named plainly: who and how many players) and the credits
function Item.howSections(id)
	local made = Item.itemWays(id)
	local localPending = not made or made.localPending == true
	local out = {}
	local f = Recipe.itemFacts(id)
	local rows = {}
	P.referenceSource(rows, made and made.reference)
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
		rows[#rows + 1] = { key = "how:local", note = Item.CHECKING_LOCAL, pending = "journal" }
	end
	out[1] = { part = "records", label = "Records", right = "", rows = rows }
	if not made then return out end
	local credits = false
	for _, s in ipairs(made) do
		if s.way == "how" then
			out[#out + 1] = s
			credits = true
		end
	end
	if not credits then
		out[#out + 1] = { part = "credits", label = "Credits", right = "", rows = { { key = "how:credits", kind = "door", name = "Credits", right = "", dest = WC.Row.Place(P.thing("credits:1")), icon = NOTE_ICON } } }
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
		out[#out + 1] = { part = "your-journal", label = "Your journal", right = "", rows = { { key = "way:local", note = Item.CHECKING_LOCAL, pending = "journal" } } }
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
				quiet = true, unseen = row.unseen, icon = row.icon, atlas = row.atlas }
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
				local counts = Loot.itemWindowCounts(key, l, got, Loot.questItems(key, l))
				for _, k in ipairs(counts) do
					local label = k.quest and ("%s, for %s"):format(label, Loot.questLabel(k.quest)) or label
					if not ways[label] then ways[label], order[#order + 1], wayOf[label] = {}, label, C.Claims.LootKind(l) end
					local values = { Loot.sampleWords(k.got.drops, k.windows),
						Loot.each(k.got.drops - k.got.shared, k.got.quantity) }
					local row
					if l.side == "item" then
						row = itemRow(l.id, "", { quiet = true })
					elseif l.side == "fishing" then
						row = { name = zoneName(l.id), right = "", dest = WC.Row.Place(P.list("zone", l.id, zoneName(l.id))), atlas = "poi-town", map = l.id, quiet = true }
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
	for _, label in ipairs(order) do section(label, ways[label], { "Looted", "Each", "Where" }, wayOf[label]) end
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
						dest = WC.Row.Place(P.thing("encounter:" .. rl.encounter)), src = "encounter:" .. rl.encounter, n = it.drops, quiet = true }
					rollRows[#rollRows + 1] = P.valuesRow(row, { ("%d of %d"):format(it.drops, total), th,
						Loot.each(it.drops, it.quantity), inst and inst.name or "" })
				end
			end
		end
	end
	section("Rolled in (group loot)", rollRows, { "Rolled", "Threshold", "Each", "Instance" }, "roll")
	-- a container's: what its windows held
	for _, s2 in ipairs(Loot.claimLootSections("item", id, "Contains")) do out[#out + 1] = Item.observations(s2) end
	-- the Source: whose, each seller's read (how many players), the credits; no builds (the player,
	-- 2026-12-11: no build or file talk on a page)
	local src = #out > 0 and C.Claims.Source(nil, "loot")
	if src then
		local rows = { { key = "ci:src", kind = "fact", name = src.name, right = "", quiet = true } }
		for _, r in ipairs(reads) do rows[#rows + 1] = r end
		rows[#rows + 1] = { key = "ci:credits", kind = "door", name = "Credits", right = "", dest = WC.Row.Place(P.thing("credits:1")), icon = NOTE_ICON }
		out[#out + 1] = { part = "source", label = "Source", right = "", rows = rows, way = "how" }
	end
	-- Drop Tables' corpses that held it, under its own name: each creature's corpses with it of those
	-- opened (skinned)
	local beta, corpses, counted = 0, 0, {}
	-- each way: its list of creatures, and of each its counts (solo, in groups, skinning)
	for _, way in ipairs({
		{ list = ci.dropped, label = "Dropped by", of = "opened", counts = function(dt) return dt.solo end, way = "drop" },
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
						Loot.each(it.drops, it.qty) })
					row.key = "cdt:" .. way.of .. ":" .. npc
					row.src, row.n = "npc:" .. npc, it.drops
					rows[#rows + 1] = row
					if not counted[npc] then beta, corpses, counted[npc] = beta + dt.beta, corpses + dt.corpses, true end
				end
			end
		end
		if #rows > 0 then
			table.sort(rows, byDistance)
			out[#out + 1] = { label = way.label .. DT, right = tostring(#rows), rows = rows, way = way.way,
				cols = P.columns({ way.title or "Opened", "Each", "Where" }, rows) }
		end
	end
	if next(counted) then out[#out + 1] = { part = "source", label = "Source" .. DT, right = "", rows = Loot.dropSourceRows({ beta = beta, corpses = corpses }, "cidt"), way = "how" } end
	return out
end
-- Search shows the acquisition method when known. Attribution lives on the item page.
function Item.itemHit(it)
	local full = itemRow(it.item, "")
	it.icon = full.icon
	if full.name ~= "An item the game has not sent yet" then it.name = full.name end
	local way, unseen = Recipe.itemWayShort(it.item)
	it.right, it.unseen = way == C.Claims.REFERENCE and "Item" or way, unseen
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
	local recipes = Src.Professions().Recipes
	local r = recipes and recipes[spell]
	if not r then return nil end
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
	local lineRecipes = Src.Professions().LineRecipes
	for _, spell in ipairs(lineRecipes and lineRecipes[line] or {}) do
		local witnessed = FX.recipeWitness(spell) ~= nil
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
		out[#out + 1] = C.Ready()
			and { key = "recipes:none", note = "Nobody has been seen making or teaching any of these yet: All recipes lists them." }
			or { key = "recipes:none", note = Fmt.PENDING, pending = "journal" }
	end
	return out, n, typed ~= ""
end
