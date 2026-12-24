-- Recipe evidence, sellers, materials and teaching records.
local C = HarvestChecklist
local Src, R, Fmt, FX = C.Sources, C.Game, C.BookFormat, C.BookIndex
local Store, MK, P = C.BookStore, C.BookMarket, C.BookPlaces
local itemName, nameOf, zoneName = Fmt.itemName, Fmt.nameOf, Fmt.zoneName
local money, join, plural = Fmt.money, Fmt.join, Fmt.plural
local NO_ICON, NOTE_ICON, ATLAS, costsOf, price = Fmt.NO_ICON, Fmt.NOTE_ICON, Fmt.ATLAS, Fmt.costsOf, Fmt.price
local names = Fmt.names
local itemRow = P.itemRow
local Recipe = WC.Kept("HarvestChecklist/BookRecipeModel")
C.BookRecipeModel = Recipe

-- The catalog's facts of a recipe (tools/make_profession_spells.py; the design,
-- player/research/profession-catalog-design-2026-12-08.md): the skill it needs (its lesson's rank,
-- else its pattern's; nil when neither is recorded), and its run: Blizzard's group, { name, order,
-- season } (Season of Discovery's copies one group, ordered last), "Other" for a recipe in none
local OTHER_GROUP = { "Other", 99998 }
local function prof() return Src.Professions() end
function Recipe.recipeSkill(spell)
	local s = prof().RecipeSkill
	return s and s[spell] or nil
end
function Recipe.recipeGroupOf(spell)
	local p = prof()
	local g = p.RecipeGroup and p.RecipeGroup[spell]
	local info = g and p.RecipeGroups and p.RecipeGroups[g]
	if not info then return 0, OTHER_GROUP end
	return g, info
end
-- a recipe's picture: what it makes, else its own spell's (an enchant's)
function Recipe.recipeIcon(spell)
	local r = prof().Recipes and prof().Recipes[spell]
	local made = r and r[2][1]
	return made and Fmt.itemIcon(made) or R.SpellIcon(spell) or NO_ICON
end
-- A spell is the recipe: even an enchant without an output item has a name and a page. Its right
-- the first way to learn it, short (Recipe.learnShort: "Gorhak", "pattern, Gorhak", "teacher not known");
-- its icon what it makes, its mark that this character knows it
function Recipe.recipeRow(spell, right)
	local key = "recipe:" .. spell
	local r = prof().Recipes and prof().Recipes[spell]
	return { key = key, name = r and r[1] or ("Recipe " .. spell), right = right or Recipe.learnShort(spell), icon = Recipe.recipeIcon(spell),
		mark = FX.knownBy(spell) == "you", link = { spell = spell }, dest = WC.Row.Place(P.thing(key)) }
end
local function teachers(spell)
	local tutors = {}
	local shared, personal = FX.trainers(spell)
	for _, id in ipairs(shared or {}) do tutors[id] = true end
	for id in pairs(personal or {}) do tutors[id] = true end
	return tutors
end
function Recipe.recipeAnswer(spell)
	local p = prof()
	local notices = p.RecipeNotices
	local witness, known, made, cast = FX.recipeWitness(spell)
	return { witness=witness, known=known, made=made, cast=cast, listedBy=teachers(spell),
		patterns=p.RecipePatterns and p.RecipePatterns[spell], official=notices and notices[spell],
		noticeSource=notices and notices[spell] and p.RecipeNoticeSource }
end
-- the witnessed recipes taking item id (the pack's RecipesUsing), each with how many of it one craft
-- takes (its reagents' counts of it summed: an item used up by its use is one of them), then the
-- first way to learn it
function Recipe.usedInRows(id)
	local p, rows = prof(), {}
	for _, spell in ipairs(p.RecipesUsing and p.RecipesUsing[id] or {}) do
		if FX.witnessOf(spell) then
			local takes, n = p.Recipes[spell][3], 0
			for i = 1, #takes, 2 do
				if takes[i] == id then n = n + takes[i + 1] end
			end
			rows[#rows + 1] = Recipe.recipeRow(spell, join("   ", ("x%g"):format(n), Recipe.learnShort(spell)))
		end
	end
	return rows
end
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
-- "2026-12-04" as "4 Dec"; nil for other words
function Recipe.dayOf(s)
	local _, m, d = tostring(s or ""):match("(%d+)-(%d+)-(%d+)")
	if not m then return nil end
	return ("%d %s"):format(tonumber(d), MONTHS[tonumber(m)] or m)
end
local factsMemo = {}
-- src/availability.rs separates observations from recipe and quest definitions.
function Recipe.itemFacts(id)
	local evidence, batch, _, types = Src.ItemAvailability(id)
	local f = factsMemo[id]
	if f and f.types == types and f.batch == batch then return f end
	f = { evidence=evidence, loaded=batch ~= nil, batch=batch, types=types, lines={}, seen=false }
	for _, fact in ipairs(types or {}) do
		f.lines[#f.lines+1] = fact.text
		if fact.key:find("^observed:") then f.seen = true end
	end
	factsMemo[id] = f
	return f
end

-- the zone a thing behind a row was last seen in, for a row that names a seller ("Gorhak, Desolace"):
-- the book's entry, else other players' records of where it stood
function Recipe.srcPlace(src, row)
	local e = row and row.e or Store.entryOf(src)
	if e then
		local _, words = Fmt.lastSeen(e,Store.bestLocation(e))
		return words ~= "" and words or nil
	end
	local side, id = src:match("^(%a+):(%d+)$")
	id = tonumber(id)
	local c = side == "npc" and C.Claims.Npc(id) or side == "object" and C.Claims.Object(id) or nil
	local first
	for map in pairs(c and c.points or {}) do if not first or map < first then first = map end end
	return first and zoneName(first) or nil
end
-- an NPC's name: the book's, the game's, other players'
local function npcName(npc)
	local e = Store.entryOf("npc:" .. npc)
	local c = C.Claims.Npc(npc)
	return (e and nameOf(e)) or (C.NpcNamed(npc) and C.NpcName(npc)) or (c and c.name) or nil
end
-- the recipes that make item id, each as Get it says it: { spell, line (its profession's words; the
-- recipe's own name for one of no single profession: an item's use, the Salt Shaker's, or a recipe of
-- two lines), known ("you" / "another": a character of the player's knows it), teachers (trainers'
-- NPC IDs), pattern (an item teaching it), witness (someone was seen with it) }
local function makerWords(spell)
	local p = prof()
	local line = p.ProfessionSpells and p.ProfessionSpells[spell]
	return line and (R.SkillLineName(line) or "a profession") or p.Recipes[spell][1]
end
function Recipe.makeWays(id)
	local out, p = {}, prof()
	local making = p.RecipesMaking
	for _, spell in ipairs(making and making[id] or {}) do
		local a = Recipe.recipeAnswer(spell)
		local teachers = {}
		for npc in pairs(a.listedBy) do teachers[#teachers + 1] = npc end
		table.sort(teachers)
		local pattern
		for _, item in pairs(a.patterns or {}) do pattern = pattern or item end
		out[#out + 1] = { spell = spell, line = makerWords(spell),
			known = a.known, teachers = teachers, pattern = pattern, witness = a.witness, cast = a.cast, made = a.made }
	end
	return out
end
function Recipe.rewardQuests(id)
	local qs, personal, seen = {}, Store.observations(id).rewards or {}, {}
	for q in pairs(personal) do seen[q] = true end
	local ci = C.Claims.Item(id)
	for _, q in ipairs(ci and ci.rewards or {}) do
		local claim = FX.questSeen(q) and C.Claims.Quest(q)
		if claim and not personal[q] then
			for _, list in ipairs({ claim.items or {}, claim.choices or {} }) do
				for _, reward in ipairs(list) do
					if (type(reward) == "table" and reward.item or reward) == id then seen[q] = true break end
				end
			end
		end
	end
	for q in pairs(seen) do qs[#qs + 1] = q end
	table.sort(qs)
	return qs, personal
end

-- A short source and whether to mark it unseen. Search reads the latest price and the
-- market's item index, leaving dated history to the detail page.
function Recipe.itemWayShort(id)
	local localReady = C.Ready()
	local f = Recipe.itemFacts(id)
	local house = MK.house()
	if house then
		local now = MK.latest(house, id)
		if now.cheapest then return "Last scan " .. money(now.cheapest), false end
	end
	local ci = C.Claims.Item(id)
	local npc = ci and ci.vendors[1]
	if npc then
		local name, place = npcName(npc), Recipe.srcPlace("npc:" .. npc)
		if name then return place and ("%s, %s"):format(name, place) or name, false end
		return "sold by a vendor", false
	end
	for _, m in ipairs(Recipe.makeWays(id)) do
		if m.witness then return m.line, false end
	end
	local kinds = {}
	for _, row in ipairs(Store.personalSources(id)) do
		if row.type == "vendor" and row.offer then return "sold by a vendor", false end
		if row.type == "trainer" and row.offer then return "taught by a trainer", false end
		kinds[row.type] = true
	end
	for _, key in ipairs(ci and ci.loot or {}) do
		local l = C.Claims.Loot(key)
		if l then kinds[C.Claims.LootKind(l)] = true end
	end
	if ci and #ci.dropped > 0 then kinds.drop = true end
	if ci and #ci.skinned > 0 then kinds.skin = true end
	if #C.Claims.ItemRolls(id) > 0 then kinds.roll = true end
	for _, w in ipairs({ { "mine", "mined" }, { "herb", "gathered" }, { "skin", "skinned" }, { "fish", "fished" }, { "pick", "pickpocketed" },
		{ "drop", "drops" }, { "roll", "group-loot roll" }, { "open", "found in objects" }, { "inside", "in containers" } }) do
		if kinds[w[1]] then return w[2], false end
	end
	if #Recipe.rewardQuests(id) > 0 then return "quest reward", false end
	if kinds.vendor then return "seen at a vendor", false end
	if kinds.trainer then return "seen at a trainer", false end
	if kinds.made then return "you made it", false end
	if kinds.variant or kinds.loot then return "looted", false end
	if kinds.opened then return "you opened it", false end
	if Src.Listed(id) then return "seen at the auction house", false end
	if C.Claims.BaselineItem(id) then return C.Claims.REFERENCE, true end
	if not localReady then return "", false end
	if f.seen then return "source not known", false end
	if not f.loaded then return "", false end
	return "no known source", true
end

-- The recipe page (the design of 2026-12-08, its "Recipe pages", and the player's picks of that day):
-- Learn it first (who teaches it, by name and zone; a pattern and its sellers, by name, zone and price,
-- no dates; what Blizzard said of it, named and dated; "Who teaches it: not known." when nothing
-- answers), then Make it (each material at its cheapest known price, and their total), then Makes (the
-- item, a door). How we know is the last row, a door to the provenance (Recipe.recipeHowSections).

-- the trainers known to teach spell (the client's lists of other players' windows, the journal's),
-- one this character has met first: { { npc, met } }
function Recipe.teachersOf(spell)
	local list = {}
	for npc in pairs(teachers(spell)) do
		local e = Store.entryOf("npc:" .. npc)
		list[#list + 1] = { npc = npc, met = e ~= nil and not e.unseen }
	end
	table.sort(list, function(a, b)
		if a.met ~= b.met then return a.met end
		return a.npc < b.npc
	end)
	return list
end
-- the recipes pattern item teaches (RecipePatterns read backwards, once)
local taughtBy
function Recipe.patternRecipes(item)
	if not taughtBy then
		local patterns = prof().RecipePatterns
		if not patterns then return nil end
		taughtBy = {}
		for spell, items in pairs(patterns) do
			for _, it in ipairs(items) do
				taughtBy[it] = taughtBy[it] or {}
				table.insert(taughtBy[it], spell)
			end
		end
		for _, l in pairs(taughtBy) do table.sort(l) end
	end
	return taughtBy[item]
end
-- Only unlimited stock at a known standing supports a purchase estimate.
local function wareTerms(npc, w, mine)
	if not w then return end
	local standing = not mine and Store.standingWith(npc)
	local words = mine and price(w) or Fmt.wareCost(w, standing, true)
	local coin
	if mine then
		if w.stock == -1 and #costsOf(w.currencies) == 0 and #costsOf(w.items) == 0 then coin = w.price end
	elseif standing and not w.limited and #w.costs == 0 then coin = w.cost[standing] end
	return words ~= "" and words or nil, coin and coin > 0 and coin or nil
end
-- every seller of item id the records know, each once, the player's own reads first: { npc, src,
-- cost (its price in words), lot (copper per stack) }; named: with each its row (its page
-- when it has one), name and zone too. Cheap: the evidence pack's sightings and other players' item
-- index, never the journal's every entry (a recipe's preview asks it of each material)
function Recipe.itemSellers(id, named)
	local out, had = {}, {}
	local function add(npc, w, mine)
		if had[npc] then return end
		had[npc] = true
		local cost, lot = wareTerms(npc, w, mine)
		local s = { npc = npc, src = "npc:" .. npc, cost = cost, lot = lot, stack = w and w.stack }
		if named then
			s.row = P.claimThingRow({ npc = npc })
			s.name, s.place = s.row.name, Recipe.srcPlace(s.src, s.row)
		end
		out[#out + 1] = s
	end
	Store.vendors(id, function(npc, offer)
		if offer then add(npc, offer, true) end
	end)
	local ci = C.Claims.Item(id)
	for _, npc in ipairs(ci and ci.vendors or {}) do
		local v = C.Claims.Vendor(npc)
		add(npc, Store.wareIn(v, id), false)
	end
	return out
end
-- Prefix costs consume finite house depth once. A vendor purchase always buys a whole lot.
local function purchase(x, house)
	local n = x.need
	if n == 0 then x.cost, x.short = 0, 0 return end
	local depth = house and MK.depth(house, x.id) or { rows = {}, units = 0 }
	x.depth = depth
	local costs, seller, filled = { [0] = 0 }, {}, 0
	for _, row in ipairs(depth.rows) do
		for _ = 1, math.min(n - filled, row.units) do
			costs[filled+1], filled = costs[filled] + row.each, filled+1
		end
		if filled == n then break end
	end
	local shops = Recipe.itemSellers(x.id)
	for i = 1, n do
		for _, shop in ipairs(shops) do
			if shop.lot and shop.stack and shop.stack > 0 then
				local c = costs[math.max(0, i - shop.stack)] + shop.lot
				if not costs[i] or c < costs[i] then costs[i], seller[i] = c, shop end
			end
		end
		if not costs[i] then break end
		filled = i
	end
	x.short, x.cost = n - filled, filled > 0 and costs[filled] or nil
	x.unread = x.short > 0 and not C.Ready()
	while seller[filled] do
		local shop = seller[filled]
		x.lots = x.lots or {}
		x.lots[#x.lots+1] = shop
		filled = math.max(0, filled - shop.stack)
	end
	x.auction, x.auctionCost = filled, costs[filled]
	x.estimate = x.lots ~= nil or filled > 0 and not depth.current
end

-- a recipe's materials, each once: the units it takes (count), in the bags (owned), in the mail
-- (mailed) and still missing (need)
local function materials(spell)
	local recipes, mail = prof().Recipes, Src.Mail()
	local r, by, each = recipes and recipes[spell], {}, {}
	for i = 1, r and #r[3] or 0, 2 do
		local id = r[3][i]
		if not by[id] then
			local held = WC.LiveValue.Held(id)
			by[id] = { id = id, count = 0, owned = held and held.bags, mailed = mail and mail.Waiting(id) or 0 }
			each[#each+1] = by[id]
		end
		by[id].count = by[id].count + r[3][i+1]
	end
	for _, x in ipairs(each) do x.need = math.max(0, x.count - (x.owned or 0) - x.mailed) end
	return each
end
-- the items recipe spell still wants
function Recipe.missing(spell)
	local out = {}
	for _, x in ipairs(materials(spell)) do if x.need > 0 then out[#out+1] = x.id end end
	return out
end
local function materialsCost(spell)
	local each = materials(spell)
	local out = { missing = 0, n = #each, each = each, house = MK.chartHouse() }
	for _, x in ipairs(each) do
		purchase(x, out.house)
		if x.cost and x.need > 0 then out.total = (out.total or 0) + x.cost end
		out.missing = out.missing + x.short
		out.unread = out.unread or x.unread
		out.estimate = out.estimate or x.estimate or not x.owned
	end
	if out.missing == 0 then out.total = out.total or 0 end
	return out
end
local function materialsLine(m)
	local cost = m.total and (m.estimate and "Estimated " or "To spend ") .. money(m.total) or nil
	return join(" · ", cost, m.missing > 0 and ("%d short"):format(m.missing) or nil,
		m.unread and "Checking merchants" or nil)
end
-- sellers' prices in words, one each (""; none read): the design's line when they differ, else nil.
-- Which seller to visit turns on it, and nothing recorded says why (standing, clan, a change)
function Recipe.pricesDiffer(costs)
	local seen, n = {}, 0
	for _, c in ipairs(costs) do
		if c ~= "" and not seen[c] then seen[c], n = true, n + 1 end
	end
	if n < 2 then return nil end
	return #costs == 2 and "Why the two prices differ: not known." or "Why the prices differ: not known."
end
-- what Blizzard said of recipe spell (RecipeNotices: its hotfix notes), named and dated: "Blizzard
-- fixed learning from this pattern on 23 Nov."; nil when it said nothing
function Recipe.noticeWords(spell)
	local notices = prof().RecipeNotices
	local n = notices and notices[spell]
	if not n then return nil end
	local d = Recipe.dayOf(n[1]) or n[1]
	local text = n[2]
	if not text then return ("Blizzard's notes of %s name this recipe."):format(d) end
	local fixed = text:match("^Blizzard fixed (.-)%.?$")
	if fixed then return ("Blizzard fixed %s on %s."):format((fixed:gsub("the pattern", "this pattern")), d) end
	local says = text:match("^Blizzard says (.-)%.?$")
	if says then return ("Blizzard said on %s that %s."):format(d, says) end
	return ("%s (Blizzard, %s)"):format(text, d)
end
-- A recipe's first way to learn it, short, for a row in a list, a search or an item's Make it (the
-- design's right column): "you know this", a trainer's name, "pattern, Gorhak", "teacher not known".
-- Never the witness phrases: those are How we know's
function Recipe.learnShort(spell)
	local known = FX.knownBy(spell)
	if known == "you" then return "you know this" end
	local t = Recipe.teachersOf(spell)
	if #t > 0 then
		local name = npcName(t[1].npc)
		if not name then return plural(#t, "trainer", "trainers") end
		return #t > 1 and ("%s and %d more"):format(name, #t - 1) or name
	end
	local rp = prof().RecipePatterns
	local patterns = rp and rp[spell]
	for _, item in ipairs(patterns or {}) do
		local s = Recipe.itemSellers(item)[1]
		if s then return "pattern, " .. (npcName(s.npc) or "a vendor") end
	end
	if patterns then return "pattern, seller not known" end
	if known then return "another of yours knows this" end
	return C.Ready() and "teacher not known" or Fmt.PENDING
end
-- a trainer of spell as a Learn it row: its name and zone, the lesson's price others recorded
local function teacherRow(spell, npc)
	local base = P.claimThingRow({ npc = npc })
	local place = Recipe.srcPlace("npc:" .. npc, base)
	local lessons, cost = C.Claims.Trainer(npc), nil
	for _, w in ipairs(lessons and lessons.rows or {}) do
		if w.spell == spell then cost = Fmt.priceAt(w.cost, Store.standingWith(npc)) break end
	end
	return { key = "learn:npc:" .. npc, name = place and ("%s, %s"):format(base.name, place) or base.name, right = cost or "",
		e = base.e, map = base.map, placed = base.placed, icon = base.e and base.icon or nil, atlas = base.e and base.atlas or ATLAS.trainer,
		dest = base.dest, quiet = base.quiet, unseen = base.unseen }
end
Recipe.LEARN_NONE = "Who teaches it: not known."
function Recipe.learnItSection(spell)
	local rows = {}
	local sec = { part = "learn-it", label = "Learn it", right = "", rows = rows }
	local known = FX.knownBy(spell)
	if known == "you" then rows[#rows + 1] = { key = "learn:you", note = "You know this." }
	elseif known then rows[#rows + 1] = { key = "learn:another", note = "Another of your characters knows this." } end
	-- trainers: each by name and zone while few, else one door to them all
	local teachers = Recipe.teachersOf(spell)
	if #teachers <= 3 then
		for _, t in ipairs(teachers) do rows[#rows + 1] = teacherRow(spell, t.npc) end
	else
		local few = {}
		for i = 1, 3 do few[i] = { name = npcName(teachers[i].npc) or "a trainer" } end
		rows[#rows + 1] = { key = "learn:trainers", name = ("Taught by %d trainers"):format(#teachers), right = names(few, 2),
			atlas = ATLAS.trainer, dest = WC.Row.Place(P.thing("teachers:" .. spell)) }
	end
	-- a pattern: a door to it, then its sellers by name, zone and price (a door to them all when many)
	local rp = prof().RecipePatterns
	local patterns = rp and rp[spell]
	for _, item in ipairs(patterns or {}) do
		local sellers = Recipe.itemSellers(item, true)
		rows[#rows + 1] = itemRow(item, #sellers == 0 and "seller not known" or "", { key = "learn:pattern:" .. item })
		if #sellers <= 3 then
			local costs = {}
			for _, s in ipairs(sellers) do
				rows[#rows + 1] = { key = "learn:sell:" .. item .. ":" .. s.npc, name = s.place and ("%s, %s"):format(s.name, s.place) or s.name,
					right = s.cost or "", e = s.row.e, map = s.row.map, placed = s.row.placed, icon = s.row.e and s.row.icon or nil,
					atlas = s.row.e and s.row.atlas or ATLAS.vendor, dest = s.row.dest or WC.Row.Place(P.thing(P.GET_KEY.sell .. ":" .. item)),
					quiet = s.row.quiet, unseen = s.row.unseen }
				costs[#costs + 1] = s.cost or ""
			end
			local differ = Recipe.pricesDiffer(costs)
			if differ then rows[#rows + 1] = { key = "learn:differ:" .. item, note = differ } end
		else
			rows[#rows + 1] = { key = "learn:sellers:" .. item, name = ("Sold by %d vendors"):format(#sellers), right = names(sellers, 2),
				atlas = ATLAS.vendor, dest = WC.Row.Place(P.thing(P.GET_KEY.sell .. ":" .. item)) }
		end
	end
	if not C.Ready() then
		rows[#rows+1] = { key = "learn:checking", note = Recipe.CHECKING, pending = true }
	elseif #teachers == 0 and not patterns and not mine then
		rows[#rows + 1] = { key = "learn:none", note = Recipe.LEARN_NONE }
		rows[#rows + 1] = { key = "learn:none:why", note = "No trainer has been seen offering it, and the game lists no pattern for it." }
	end
	local said = Recipe.noticeWords(spell)
	if said then rows[#rows + 1] = { key = "learn:notice", note = said } end
	return sec
end
-- what n units cost at the house, nil when it has not so many or a vendor sells any of them for less
local function houseCost(id, n, house)
	local x = { id = id, need = n }
	purchase(x, house)
	return n > 0 and x.auction == n and x.auctionCost or nil
end
-- the longest a purchase's terms come to: a row and its button keep that room as listings arrive
Recipe.TERMS_SAMPLE = "200 for " .. money(9999999)
-- Buying a missing material (x, priced by purchase) on its row while visit has the house open: the
-- row's words, its press, and how left and right change the units.
local function buying(x, visit)
	local T, id, d = Src.Trade(), x.id, x.depth
	local function press(p)
		p.hold, p.secure = WC.HOLD, true
		return p
	end
	if T.LookingItem(id) or not C.Ready() then return "Reading listings", press { words = "Buy", cant = "Reading" } end
	if not d.current then
		return T.FailedItem(id) and "No answer" or "Not read", { words = "Check price", fn = MK.readAgain }
	end
	local shop = x.lots and "Vendor " .. money(x.cost - x.auctionCost) or nil
	if x.auction == 0 then return shop or "None listed" end
	-- a listing of an item sold one by one is bought alone, the cheapest first
	local n, cost, auction = x.auction, x.auctionCost, nil
	if not d.commodity then n, cost, auction = 1, d.rows[1].each, d.rows[1].auction
	elseif visit.amounts[id] then
		local set = houseCost(id, visit.amounts[id], visit.house)
		if set then n, cost = visit.amounts[id], set end
	end
	local total = T.Quote(id, n, MK.BUYER) or cost
	-- a purchase out: this row's keeps its terms until the answer, any other's is waited for
	local out = T.Pending()
	out = out and out.state ~= "priced" and out
	local ours = out and out.by == MK.BUYER and out.id == id
	if ours then n, total = out.n, out.total or out.expect end
	local ok, why = T.CanBuy(id, n, total, nil, auction)
	-- the house's throttle is the hold's to wait on (ready)
	local cant = out and "Busy" or auction and not T.Listed(auction) and "Not listed" or not ok and why ~= "Busy" and why or nil
	local words = ("%d for %s"):format(n, money(total))
	return join(" · ", words, shop, x.short > 0 and ("%d short"):format(x.short) or nil), press {
		words = "Buy " .. words, wait = ours or nil, cant = not ours and cant or nil, ready = T.Ready, reserve = T.Hold,
		expect = table.concat({ visit.house, id, n, total, auction or "" }, ":"),
		fn = function()
			if auction then T.BuyListing(auction, total, id, MK.BUYER)
			else T.Buy(id, n, nil, nil, true, total, MK.BUYER) end
		end,
	}, d.commodity and not out and function(dir)
		if houseCost(id, n + dir, visit.house) then MK.setAmount(id, n + dir) end
	end or nil
end
-- visit: the page's visit to the open house (MK.priceVisit), nil away from it: only there is a
-- missing material bought from its row
function Recipe.makeItSection(spell, visit)
	local m = materialsCost(spell)
	if m.n == 0 then return nil end
	local rows = {}
	for _, x in ipairs(m.each) do
		local why = {}
		local d = x.depth
		if d and d.at then
			why[#why+1] = ("%s · %s · %d units"):format(d.house, d.current and "Checked" or MK.ago(d.at), d.units)
			for _, r in ipairs(d.rows) do why[#why+1] = ("%d × %s"):format(r.units, money(r.each)) end
		end
		for _, lot in ipairs(x.lots or {}) do
			why[#why+1] = ("%s · %d for %s"):format(npcName(lot.npc), lot.stack, money(lot.lot))
		end
		local words, action, step
		if x.need == 0 then words = x.mailed == 0 and "Ready" or nil
		elseif visit then words, action, step = buying(x, visit)
		else
			words = join(" · ", x.cost and money(x.cost) or (x.unread and Fmt.PENDING or "Unpriced"),
				x.short > 0 and ("%d short"):format(x.short) or nil)
		end
		local right = ("%s/%d   %s"):format(x.owned or "?", x.count,
			join(" · ", x.mailed > 0 and ("%d in mail"):format(x.mailed) or nil, words))
		rows[#rows+1] = itemRow(x.id, right, { whyLines = why, action = action, step = step, stepWords = step and "Amount",
			rightSample = visit and x.need + x.mailed > 0 and ("%d/%d   %s"):format(x.count, x.count, Recipe.TERMS_SAMPLE) or nil })
	end
	rows[#rows+1] = { key = "make:total", note = materialsLine(m) }
	local r = prof().Recipes and prof().Recipes[spell]
	local product = r and r[2]
	local id, qty = product and product[1], product and product[2]
	if id and qty and m.house and m.total and m.missing == 0 then
		local ask = MK.latest(m.house, id).cheapest
		if ask then
			local net = WC.House.Pays(qty * ask, m.house)
			local margin = net - m.total
			rows[#rows+1] = { key = "make:margin", note = ("If %d sell at the last %s low, %s after cut · projected cash margin %s%s. Excludes lost deposits and owned materials."):format(
				qty, m.house, money(net), margin < 0 and "-" or "", money(math.abs(margin))) }
		end
	end
	return { part = "make-it", label = "Make it", right = "Bags / needed", rows = rows }
end
-- Makes: the item, a door to its page, and the first way to have one otherwise (the house's listings)
function Recipe.makesSection(spell)
	local p = prof()
	local r = p.Recipes and p.Recipes[spell]
	local id, count = r and r[2][1], r and r[2][2]
	if not id then return nil end
	local right
	local house = MK.chartHouse()
	local now = house and MK.latest(house, id)
	if now and now.cheapest then right = ("Last scan · %d from %s"):format(now.up, money(now.cheapest))
	else
		-- another way to have one; this very recipe's profession is not news on its page
		right = (Recipe.itemWayShort(id))
		if right == makerWords(spell) then right = "" end
	end
	if (count or 1) > 1 then right = join("   ", ("x%g"):format(count), right) end
	return { part = "makes", label = "Makes", right = "", rows = { itemRow(id, right) } }
end
-- the recipe's run and skill, "Armor Kits · skill 225" (the preview's and the record's head)
function Recipe.skillWords(spell)
	local n = Recipe.recipeSkill(spell)
	return n and tostring(n) or "?"
end
Recipe.NOBODY = "Nobody has been seen making or teaching it."
-- the record's head (the preview's, so the page opened from a hover looks like what was just seen):
-- its run as the label, the skill at its right, the recipe by its picture and name, and for a
-- catalog-only recipe the presence sentence
function Recipe.recipeHead(spell)
	local _, group = Recipe.recipeGroupOf(spell)
	local r = prof().Recipes and prof().Recipes[spell]
	local rows = { { key = "head:recipe", kind = "fact", name = r and r[1] or ("Recipe " .. spell), right = "", icon = Recipe.recipeIcon(spell), link = { spell = spell } } }
	if C.Ready() and not FX.witnessOf(spell) then rows[2] = { key = "head:nobody", note = Recipe.NOBODY } end
	return { label = group[1], right = "skill " .. Recipe.skillWords(spell), head = true, rows = rows }
end
function Recipe.recipeSections(spell, visit)
	local out = { Recipe.recipeHead(spell), Recipe.learnItSection(spell) }
	out[#out + 1] = Recipe.makeItSection(spell, visit)
	out[#out + 1] = Recipe.makesSection(spell)
	out[#out + 1] = { part = "how-we-know", label = "How we know", right = "", how = true, rows = { { key = "how", kind = "door", name = "Who was seen making, knowing or teaching it",
		right = "", icon = NOTE_ICON, dest = WC.Row.Place(P.thing("learnhow:" .. spell)) } } }
	return out
end
-- the trainers of spell, every one (Learn it's door when there are many)
function Recipe.teacherSections(spell)
	local rows = {}
	for _, t in ipairs(Recipe.teachersOf(spell)) do rows[#rows + 1] = teacherRow(spell, t.npc) end
	return { { part = "taught-by", label = "Taught by", right = tostring(#rows), rows = rows } }
end
-- a pattern item's page: the recipes it teaches, and what Blizzard said of learning them
function Recipe.teachesSection(id)
	local spells = Recipe.patternRecipes(id)
	if not spells then return nil end
	local rows = {}
	local p = prof()
	local recipes, profSpells = p.Recipes, p.ProfessionSpells
	for _, spell in ipairs(spells) do
		if recipes and recipes[spell] and FX.witnessOf(spell) then rows[#rows + 1] = Recipe.recipeRow(spell, profSpells and R.SkillLineName(profSpells[spell]) or "") end
	end
	for _, spell in ipairs(spells) do
		local said = Recipe.noticeWords(spell)
		if said then rows[#rows + 1] = { key = "teach:notice:" .. spell, note = said } end
	end
	if #rows == 0 then return nil end
	return { part = "teaches", label = "Teaches", right = "", rows = rows }
end
function Recipe.recipeHowSections(spell)
	local rows = {}
	local function add(words)
		rows[#rows + 1] = { key = "rhow:" .. (#rows + 1), note = words }
	end
	local p = prof()
	local t = Recipe.teachersOf(spell)
	local _, known, made, cast = FX.recipeWitness(spell)
	if #t > 0 then add("A trainer was seen offering it on your visit or in other players' records (EG Link).") end
	if made then add("One of your characters made it.") end
	if cast then add("Your combat log recorded a player casting this recipe on " .. Recipe.dayOf(cast) .. ".") end
	if known then add("One of your characters knows it.") end
	if #rows == 0 then
		rows[#rows + 1] = { key = "rhow:none", note = "Nobody has been seen making it, knowing it or offering it; only the game's own recipe data lists it." }
	end
	if #t > 0 then
		rows[#rows + 1] = { key = "rhow:trainers", note = ("%s listed as teaching it, from trainers' windows you or other players opened."):format(plural(#t, "trainer is", "trainers are")) }
	end
	local rp = p.RecipePatterns
	for _, item in ipairs(rp and rp[spell] or {}) do
		rows[#rows + 1] = { key = "rhow:pattern:" .. item, note = ("The game's own data names %s as teaching it."):format(itemName(item) or C.Claims.ItemName(item) or "a pattern the game has not sent yet") }
	end
	local said = Recipe.noticeWords(spell)
	if said then
		rows[#rows + 1] = { key = "rhow:notice", note = said }
		rows[#rows + 1] = { key = "rhow:notice:link", note = "Blizzard's notes: " .. tostring(p.RecipeNoticeSource) }
	end
	return { { part = "records", label = "Records", right = "", rows = rows },
		{ part = "credits", label = "Credits", right = "", rows = { { key = "rhow:credits", kind = "door", name = "Credits", right = "", dest = WC.Row.Place(P.thing("credits:1")), icon = NOTE_ICON } } } }
end

Recipe.CHECKING = "Checking what is known…"
Recipe.npcName, Recipe.teacherRow = npcName, teacherRow
Recipe.materialsCost = materialsCost
