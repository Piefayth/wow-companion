-- Recipe evidence, sellers, materials and teaching records.
local C = HarvestChecklist
local Src, R, Fmt, FX = C.Sources, C.Game, C.BookFormat, C.BookIndex
local Store, MK, P, Loot = C.BookStore, C.BookMarket, C.BookPlaces, C.BookLootModel
local itemName, me, best, nameOf, zoneName = Fmt.itemName, Fmt.me, Fmt.best, Fmt.nameOf, Fmt.zoneName
local money, join, plural, quests, says = Fmt.money, Fmt.join, Fmt.plural, Fmt.quests, Fmt.says
local NO_ICON, NOTE_ICON, ATLAS, costsOf, price = Fmt.NO_ICON, Fmt.NOTE_ICON, Fmt.ATLAS, Fmt.costsOf, Fmt.price
local names = Fmt.names
local itemRow = P.itemRow
local Recipe = WC.Kept("HarvestChecklist/BookRecipeModel")
C.BookRecipeModel = Recipe

-- whether this character, and another of the player's, knows recipe spell (below)
local knownBy
-- The catalog's facts of a recipe (tools/make_profession_spells.py; the design,
-- player/research/profession-catalog-design-2026-12-08.md): the skill it needs (its lesson's rank,
-- else its pattern's; nil when neither is recorded), and its run: Blizzard's group, { name, order,
-- season } (Season of Discovery's copies one group, ordered last), "Other" for a recipe in none
local OTHER_GROUP = { "Other", 99998 }
function Recipe.recipeSkill(spell) return C.RecipeSkill and C.RecipeSkill[spell] or nil end
function Recipe.recipeGroupOf(spell)
	local g = C.RecipeGroup and C.RecipeGroup[spell]
	local info = g and C.RecipeGroups and C.RecipeGroups[g]
	if not info then return 0, OTHER_GROUP end
	return g, info
end
-- a recipe's picture: what it makes, else its own spell's (an enchant's)
function Recipe.recipeIcon(spell)
	local made = C.Recipes[spell][2][1]
	return made and R.ItemIcon(made) or R.SpellIcon(spell) or NO_ICON
end
-- A spell is the recipe: even an enchant without an output item has a name and a page. Its right
-- the first way to learn it, short (Recipe.learnShort: "Gorhak", "pattern, Gorhak", "teacher not known");
-- its icon what it makes, its mark that this character knows it
function Recipe.recipeRow(spell, right)
	local key = "recipe:" .. spell
	return { key = key, name = C.Recipes[spell][1], right = right or Recipe.learnShort(spell), icon = Recipe.recipeIcon(spell),
		mark = (knownBy(spell)), link = { spell = spell }, go = P.thing(key) }
end
-- All entry points use the same distinction: a cast can prove the recipe but
-- cannot identify a teacher; a pattern in the client does not prove a lesson.
function Recipe.recipeWitness(spell)
	local baked = C.Recipes[spell][4]
	if baked then return baked end
	if Store.book.crafts and Store.book.crafts[spell] then return "Cast by a player" end
	for _, known in pairs(Store.book.recipes or {}) do
		if known[spell] then return "Known by a player" end
	end
	if Store.book.trainerSpells and Store.book.trainerSpells[spell] then return "Trainer offered" end
end
local function teachers(spell)
	local tutors = {}
	for _, id in ipairs(C.RecipeTrainers[spell] or {}) do tutors[id] = true end
	for id in pairs(Store.book.trainerSpells and Store.book.trainerSpells[spell] or {}) do tutors[id] = true end
	return tutors
end
function Recipe.recipeAnswer(spell)
	return { witness=Recipe.recipeWitness(spell), listedBy=teachers(spell),
		patterns=C.RecipePatterns[spell], official=C.RecipeNotices[spell],
		noticeSource=C.RecipeNotices[spell] and C.RecipeNoticeSource }
end
function Recipe.recipeRows(ids, right)
	local rows = {}
	for _, spell in ipairs(ids or {}) do rows[#rows + 1] = Recipe.recipeRow(spell, right) end
	return rows
end
-- The game can answer a schematic after its profession data finishes loading.
Recipe.recipes = {}
function Recipe.recipe(spell)
	if not Recipe.recipes[spell] then Recipe.recipes[spell] = R.Recipe(spell) end
	return Recipe.recipes[spell]
end
-- The evidence pack's facts of item id (WowCompanion_Items' Availability; its reader drops each
-- fact's typed key, so a fact's kind is told here by its words, tools/item_availability.py's):
-- { loaded (the pack is), batch (its stamp), lines (each fact's words), seen (a copy was: any
-- observed fact), ah (the newest day a listing was read), vendors (NPC IDs the player saw selling
-- it), quests ({ [quest] = the day it was offered | true: only listed }), recipes (spells the client
-- lists), looted, made (the newest day of each), used }
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
-- "2026-12-04" as "4 Dec"; nil for other words
function Recipe.dayOf(s)
	local _, m, d = tostring(s or ""):match("(%d+)-(%d+)-(%d+)")
	if not m then return nil end
	return ("%d %s"):format(tonumber(d), MONTHS[tonumber(m)] or m)
end
local function newer(a, b)
	if b and (not a or a == true or b > a) then return b end
	return a or true
end
local factsMemo = {}
function Recipe.itemFacts(id)
	local evidence, batch = Src.ItemAvailability(id)
	local f = factsMemo[id]
	if f and f.evidence == evidence and f.batch == batch then return f end
	f = { evidence = evidence, loaded = batch ~= nil, batch = batch, lines = {}, seen = false, vendors = {}, quests = {}, recipes = {} }
	for line in (evidence or ""):gmatch("[^\t]+") do
		f.lines[#f.lines + 1] = line
		local d = line:match("(%d+%-%d+%-%d+)$")
		local listed = line:match("^Listed in quest (%d+) reward data")
		local given, gd = line:match("^Reward offered by quest (%d+) (%S+)")
		local npc = line:match("^Listed by vendor (%d+)")
		local spells = line:match("^Recipe in client data: ([%d, ]+)")
		if listed then
			listed = tonumber(listed)
			if f.quests[listed] == nil then f.quests[listed] = true end
		elseif given then
			f.seen, f.quests[tonumber(given)] = true, gd
		elseif spells then
			for s in spells:gmatch("%d+") do f.recipes[#f.recipes + 1] = tonumber(s) end
		else
			f.seen = true
			if line:find("^Auction listing") then f.ah = newer(f.ah, d)
			elseif npc then f.vendors[#f.vendors + 1] = tonumber(npc)
			elseif line:find("^Recorded in loot %d") then f.looted = newer(f.looted, d)
			elseif line:find("^Crafted") then f.made = newer(f.made, d)
			elseif line:find("^Used by a player") then f.used = true end
		end
	end
	factsMemo[id] = f
	return f
end

-- the zone a thing behind a row was last seen in, for a row that names a seller ("Gorhak, Desolace"):
-- the book's entry, else other players' records of where it stood
function Recipe.srcPlace(src, row)
	local e = row and row.e or Store.entryOf(src)
	if e then
		local at, words = Fmt.lastSeen(e)
		return at and words or nil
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
-- the recipes that make item id, each as Get it says it: { spell, line (its profession's words),
-- known ("you" / "another": a character of the player's knows it), teachers (trainers' NPC IDs),
-- pattern (an item teaching it), witness (someone was seen with it) }
function Recipe.makeWays(id)
	local out = {}
	for _, spell in ipairs(C.RecipesMaking[id] or {}) do
		local a = Recipe.recipeAnswer(spell)
		local mine, other = knownBy(spell)
		local teachers = {}
		for npc in pairs(a.listedBy) do teachers[#teachers + 1] = npc end
		table.sort(teachers)
		local pattern
		for _, item in pairs(a.patterns or {}) do pattern = pattern or item end
		out[#out + 1] = { spell = spell, line = R.SkillLineName(C.ProfessionSpells[spell]) or "a profession",
			known = mine and "you" or other and "another" or nil, teachers = teachers, pattern = pattern, witness = a.witness }
	end
	return out
end
-- whether anyone was seen finishing quest q: this character, or other players' records of where it is
-- handed in (EG Link's enders, recorded from hand-ins)
local function questFinished(q)
	if R.QuestDone(q) then return true end
	local c = C.Claims.Quest(q)
	return c ~= nil and #(c.enders or {}) > 0
end

-- An item's first way to get it, short, for a row in a list or a search (the design's right column:
-- "AH 1g 88s", "Gorhak, Desolace", "drops", "quest reward", "no known source"): its words and
-- whether no source is known (the row then in the unseen slate). Cheap: the newest scan, the
-- evidence pack's facts and other players' item index only, never the journal's every entry.
function Recipe.itemWayShort(id)
	local localReady = FX.localItemsReady()
	local f = Recipe.itemFacts(id)
	local Mk = Src.Market()
	local house = Mk and MK.house()
	if house then
		local now = MK.latest(house, id)
		if now.cheapest then return "AH " .. money(now.cheapest), false end
	end
	local ci = C.Claims.Item(id)
	local npc = (ci and ci.vendors[1]) or f.vendors[1]
	if npc then
		local name, place = npcName(npc), Recipe.srcPlace("npc:" .. npc)
		if name then return place and ("%s, %s"):format(name, place) or name, false end
		return "sold by a vendor", false
	end
	for _, m in ipairs(Recipe.makeWays(id)) do
		if m.witness or #m.teachers > 0 or m.known or f.seen then return m.line, false end
	end
	local kinds = {}
	for _, key in ipairs(ci and ci.loot or {}) do
		local l = C.Claims.Loot(key)
		if l then kinds[Loot.lootKind(l)] = true end
	end
	if ci and #ci.dropped > 0 then kinds.drop = true end
	if ci and #ci.skinned > 0 then kinds.skin = true end
	if #C.Claims.ItemRolls(id) > 0 then kinds.roll = true end
	for _, w in ipairs({ { "mine", "mined" }, { "herb", "gathered" }, { "skin", "skinned" }, { "fish", "fished" }, { "pick", "pickpocketed" },
		{ "drop", "drops" }, { "roll", "group-loot roll" }, { "open", "found in objects" }, { "inside", "in containers" } }) do
		if kinds[w[1]] then return w[2], false end
	end
	if f.looted then return "drops", false end
	local listed, given = false, false
	for q, v in pairs(f.quests) do
		if v ~= true or questFinished(q) then given = true else listed = true end
	end
	if given then return "quest reward", false end
	if not localReady then return "", false end
	if listed then return "quest reward, quest not seen done", true end
	if f.ah then return "seen at the auction house", false end
	if f.seen then return "source not known", false end
	if not f.loaded then return "", false end
	return "no known source", true
end

-- The recipe page (the design of 2026-12-08, its "Recipe pages", and the player's picks of that day):
-- Learn it first (who teaches it, by name and zone; a pattern and its sellers, by name, zone and price,
-- no dates; what Blizzard said of it, named and dated; "Who teaches it: not known." when nothing
-- answers), then Make it (each material at its cheapest known price, and their total), then Makes (the
-- item, a door). How we know is the last row, a door to the provenance (Recipe.recipeHowSections).

-- whether this character, and another of the player's, knows recipe spell
function knownBy(spell)
	local mine, other = false, false
	for who, known in pairs(Store.book.recipes or {}) do
		if known[spell] then if who == me() then mine = true else other = true end end
	end
	return mine, other
end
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
-- the recipes pattern item teaches (C.RecipePatterns read backwards, once)
local taughtBy
function Recipe.patternRecipes(item)
	if not taughtBy then
		taughtBy = {}
		for spell, items in pairs(C.RecipePatterns or {}) do
			for _, it in ipairs(items) do
				taughtBy[it] = taughtBy[it] or {}
				table.insert(taughtBy[it], spell)
			end
		end
		for _, l in pairs(taughtBy) do table.sort(l) end
	end
	return taughtBy[item]
end
-- the ware of item id in a shop's rows
local function wareIn(rows, id)
	for _, w in ipairs(rows or {}) do if w.item == id then return w end end
end
-- what ware w costs at seller npc: its words (coin and what it costs besides; nil when none was read)
-- and its copper a unit when coin alone buys it. mine: the journal's read of the shop (Book's rows),
-- else other players' (Claims.Vendor's), at this character's standing (unknown: the lowest)
local function wareTerms(npc, w, mine)
	if not w then return nil, nil end
	if mine then
		local words = price(w)
		local coin = #costsOf(w.currencies) == 0 and #costsOf(w.items) == 0 and (w.price or 0) > 0
		return words ~= "" and words or nil, coin and w.price / (w.stack or 1) or nil
	end
	local own = Store.standingWith(npc)
	local words = Fmt.wareCost(w, own, true)
	local c = own and (w.cost[own] or 0) > 0 and w.cost[own] or nil
	if not c then
		for st = 4, 8 do
			local x = w.cost[st] or 0
			if x > 0 and (not c or x < c) then c = x end
		end
	end
	return words ~= "" and words or nil, #w.costs == 0 and c and c / (w.stack or 1) or nil
end
-- every seller of item id the records know, each once, the player's own reads first: { npc, src,
-- cost (its price in words), each (copper a unit, coin alone) }; named: with each its row (its page
-- when it has one), name and zone too. Cheap: the evidence pack's sightings and other players' item
-- index, never the journal's every entry (a recipe's preview asks it of each material)
function Recipe.itemSellers(id, named)
	local out, had = {}, {}
	local function add(npc, w, mine)
		if had[npc] then return end
		had[npc] = true
		local cost, each = wareTerms(npc, w, mine)
		local s = { npc = npc, src = "npc:" .. npc, cost = cost, each = each }
		if named then
			s.row = P.claimThingRow({ npc = npc })
			s.name, s.place = s.row.name, Recipe.srcPlace(s.src, s.row)
		end
		out[#out + 1] = s
	end
	for _, e in ipairs(FX.byItem[id] or {}) do
		local w = e.npc and e.vendor and wareIn(e.vendor.rows, id)
		if w then add(e.npc, w, true) end
	end
	local f = Recipe.itemFacts(id)
	for _, npc in ipairs(f.vendors) do
		local e = Store.entryOf("npc:" .. npc)
		local w = e and e.vendor and wareIn(e.vendor.rows, id)
		if w then add(npc, w, true) end
	end
	local ci = C.Claims.Item(id)
	for _, npc in ipairs(ci and ci.vendors or {}) do
		local v = C.Claims.Vendor(npc)
		add(npc, v and wareIn(v.rows, id), false)
	end
	for _, npc in ipairs(f.vendors) do add(npc, nil, false) end
	return out
end
-- the cheapest known price of one of item id: the house's newest scan, or a seller's coin price; and
-- whether the records that would say it (the journal's shops) are still to be read: a price still
-- arriving, never "not known" (the 12-07 loading rule)
function Recipe.cheapestEach(id)
	local best
	local house = Src.Market() and MK.house()
	if house then best = MK.latest(house, id).cheapest end
	for _, s in ipairs(Recipe.itemSellers(id)) do
		if s.each and (not best or s.each < best) then best = s.each end
	end
	return best, not best and not FX.localItemsReady()
end
-- recipe spell's materials' cost: { total (copper of those priced), missing, n, unread (a price
-- still arriving), each ({ [i] = { id, count, each, unread } }) }
local function materialsCost(spell)
	local r = C.Recipes[spell]
	local out = { total = 0, missing = 0, n = 0, unread = false, each = {} }
	for i = 1, #r[3], 2 do
		local id, count = r[3][i], r[3][i + 1]
		local each, unread = Recipe.cheapestEach(id)
		out.n = out.n + 1
		out.each[#out.each + 1] = { id = id, count = count, each = each, unread = unread }
		if each then out.total = out.total + each * count
		else
			out.missing = out.missing + 1
			out.unread = out.unread or unread
		end
	end
	return out
end
-- the materials' total in words: "Materials about 2g 62s", "at least" while a price is missing;
-- checking (its words) while one is still arriving
local function materialsLine(m, checking)
	if m.unread then return checking end
	if m.missing == m.n then return "Materials: prices not known" end
	if m.missing > 0 then
		return "Materials at least " .. money(m.total >= 10000 and math.floor(m.total / 100) * 100 or math.floor(m.total))
	end
	return "Materials about " .. money(m.total >= 10000 and math.floor(m.total / 100 + 0.5) * 100 or m.total)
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
-- what Blizzard said of recipe spell (C.RecipeNotices: its hotfix notes), named and dated: "Blizzard
-- fixed learning from this pattern on 23 Nov."; nil when it said nothing
function Recipe.noticeWords(spell)
	local n = C.RecipeNotices[spell]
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
	local mine, other = knownBy(spell)
	if mine then return "you know this" end
	local t = Recipe.teachersOf(spell)
	if #t > 0 then
		local name = npcName(t[1].npc)
		if not name then return plural(#t, "trainer", "trainers") end
		return #t > 1 and ("%s and %d more"):format(name, #t - 1) or name
	end
	local patterns = C.RecipePatterns[spell]
	for _, item in ipairs(patterns or {}) do
		local s = Recipe.itemSellers(item)[1]
		if s then return "pattern, " .. (npcName(s.npc) or "a vendor") end
	end
	if patterns then return "pattern, seller not known" end
	if other then return "another of yours knows this" end
	return "teacher not known"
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
		go = base.go, dim = base.dim, unseen = base.unseen }
end
Recipe.LEARN_NONE = "Who teaches it: not known."
function Recipe.learnItSection(spell)
	local rows = {}
	local sec = { label = "Learn it", right = "", rows = rows }
	-- the journal read and its own vendors indexed: the trainers and sellers others recorded are read
	-- from their packs directly, never waiting on every claim being filed (26 s, round 21)
	if not (C.Ready() and FX.localItemsReady()) then
		rows[1] = { key = "learn:checking", note = Recipe.CHECKING, pending = true }
		return sec
	end
	local mine, other = knownBy(spell)
	if mine then rows[#rows + 1] = { key = "learn:you", note = "You know this." }
	elseif other then rows[#rows + 1] = { key = "learn:another", note = "Another of your characters knows this." } end
	-- trainers: each by name and zone while few, else one door to them all
	local teachers = Recipe.teachersOf(spell)
	if #teachers <= 3 then
		for _, t in ipairs(teachers) do rows[#rows + 1] = teacherRow(spell, t.npc) end
	else
		local few = {}
		for i = 1, 3 do few[i] = { name = npcName(teachers[i].npc) or "a trainer" } end
		rows[#rows + 1] = { key = "learn:trainers", name = ("Taught by %d trainers"):format(#teachers), right = names(few, 2),
			atlas = ATLAS.trainer, go = P.thing("teachers:" .. spell) }
	end
	-- a pattern: a door to it, then its sellers by name, zone and price (a door to them all when many)
	local patterns = C.RecipePatterns[spell]
	for _, item in ipairs(patterns or {}) do
		local sellers = Recipe.itemSellers(item, true)
		rows[#rows + 1] = itemRow(item, #sellers == 0 and "seller not known" or "", { key = "learn:pattern:" .. item })
		if #sellers <= 3 then
			local costs = {}
			for _, s in ipairs(sellers) do
				rows[#rows + 1] = { key = "learn:sell:" .. item .. ":" .. s.npc, name = s.place and ("%s, %s"):format(s.name, s.place) or s.name,
					right = s.cost or "", e = s.row.e, map = s.row.map, placed = s.row.placed, icon = s.row.e and s.row.icon or nil,
					atlas = s.row.e and s.row.atlas or ATLAS.vendor, go = s.row.go or P.thing(P.GET_KEY.sell .. ":" .. item),
					dim = s.row.dim, unseen = s.row.unseen }
				costs[#costs + 1] = s.cost or ""
			end
			local differ = Recipe.pricesDiffer(costs)
			if differ then rows[#rows + 1] = { key = "learn:differ:" .. item, note = differ } end
		else
			rows[#rows + 1] = { key = "learn:sellers:" .. item, name = ("Sold by %d vendors"):format(#sellers), right = names(sellers, 2),
				atlas = ATLAS.vendor, go = P.thing(P.GET_KEY.sell .. ":" .. item) }
		end
	end
	if #teachers == 0 and not patterns and not mine then
		rows[#rows + 1] = { key = "learn:none", note = Recipe.LEARN_NONE }
		rows[#rows + 1] = { key = "learn:none:why", note = "No trainer has been seen offering it, and the game lists no pattern for it." }
	end
	local said = Recipe.noticeWords(spell)
	if said then rows[#rows + 1] = { key = "learn:notice", note = said } end
	return sec
end
-- Make it: each material, its count and its cheapest known price ("price not known" where none is;
-- "no known way to get it" where nothing answers how), and the total ("about", or "at least" while a
-- price is missing). nil for a recipe that takes nothing
function Recipe.makeItSection(spell)
	local m = materialsCost(spell)
	if m.n == 0 then return nil end
	local rows = {}
	for _, x in ipairs(m.each) do
		local right, none
		if x.each then
			right = ("x%g   %s each"):format(x.count, money(x.each))
		elseif x.unread then
			right = ("x%g   checking prices…"):format(x.count)
		else
			local _, slate = Recipe.itemWayShort(x.id)
			none = slate
			right = ("x%g   %s"):format(x.count, none and "no known way to get it" or "price not known")
		end
		rows[#rows + 1] = itemRow(x.id, right, none and { unseen = true } or nil)
	end
	rows[#rows + 1] = { key = "make:total", note = materialsLine(m, "Materials: checking prices…") }
	return { label = "Make it", right = "", rows = rows }
end
-- Makes: the item, a door to its page, and the first way to have one otherwise (the house's listings)
function Recipe.makesSection(spell)
	local id, count = C.Recipes[spell][2][1], C.Recipes[spell][2][2]
	if not id then return nil end
	local right
	local house = Src.Market() and MK.house()
	local now = house and MK.latest(house, id)
	if now and now.cheapest then right = ("%d at the house from %s"):format(now.up, money(now.cheapest))
	else
		-- another way to have one; this very recipe's profession is not news on its page
		right = (Recipe.itemWayShort(id))
		if right == R.SkillLineName(C.ProfessionSpells[spell]) then right = "" end
	end
	if (count or 1) > 1 then right = join({ ("x%g"):format(count), right }, "   ") end
	return { label = "Makes", right = "", rows = { itemRow(id, right) } }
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
	local rows = { { key = "head:recipe", kind = "fact", name = C.Recipes[spell][1], right = "", icon = Recipe.recipeIcon(spell), link = { spell = spell } } }
	if not Recipe.recipeWitness(spell) then rows[2] = { key = "head:nobody", note = Recipe.NOBODY } end
	return { label = group[1], right = "skill " .. Recipe.skillWords(spell), head = true, rows = rows }
end
function Recipe.recipeSections(spell)
	local out = { Recipe.recipeHead(spell), Recipe.learnItSection(spell) }
	out[#out + 1] = Recipe.makeItSection(spell)
	out[#out + 1] = Recipe.makesSection(spell)
	out[#out + 1] = { label = "How we know", right = "", how = true, rows = { { key = "how", kind = "door", name = "Who was seen making, knowing or teaching it",
		right = "", icon = NOTE_ICON, go = P.thing("learnhow:" .. spell) } } }
	return out
end
-- the trainers of spell, every one (Learn it's door when there are many)
function Recipe.teacherSections(spell)
	local rows = {}
	for _, t in ipairs(Recipe.teachersOf(spell)) do rows[#rows + 1] = teacherRow(spell, t.npc) end
	return { { label = "Taught by", right = tostring(#rows), rows = rows } }
end
-- a pattern item's page: the recipes it teaches, and what Blizzard said of learning them
function Recipe.teachesSection(id)
	local spells = Recipe.patternRecipes(id)
	if not spells then return nil end
	local rows = {}
	for _, spell in ipairs(spells) do
		if C.Recipes[spell] then rows[#rows + 1] = Recipe.recipeRow(spell, R.SkillLineName(C.ProfessionSpells[spell]) or "") end
	end
	for _, spell in ipairs(spells) do
		local said = Recipe.noticeWords(spell)
		if said then rows[#rows + 1] = { key = "teach:notice:" .. spell, note = said } end
	end
	if #rows == 0 then return nil end
	return { label = "Teaches", right = "", rows = rows }
end
-- the witness phrases (tools/make_profession_spells.py's) as plain sentences, and where each came from
local WITNESS = {
	["Cast by a player"] = "Someone was seen making it: a cast in your combat log, or your own crafting.",
	["Known by a player"] = "One of your characters knows it.",
	["Trainer offered"] = "A trainer was seen offering it: on your visit, or in other players' records (EG Link).",
}
-- How we know a recipe: who was seen making, knowing or teaching it, what the game's own data says
-- (its trainers, its pattern), what Blizzard said and where; the credits last
function Recipe.recipeHowSections(spell)
	local rows, phrases, have = {}, {}, {}
	local function add(p)
		if p ~= "" and not have[p] then have[p], phrases[#phrases + 1] = true, p end
	end
	for p in (C.Recipes[spell][4] or ""):gmatch("[^;]+") do add((p:gsub("^%s+", ""):gsub("%s+$", ""))) end
	if Store.book.crafts and Store.book.crafts[spell] then add("Cast by a player") end
	local mine, other = knownBy(spell)
	if mine or other then add("Known by a player") end
	if Store.book.trainerSpells and Store.book.trainerSpells[spell] then add("Trainer offered") end
	for i, p in ipairs(phrases) do rows[#rows + 1] = { key = "rhow:" .. i, note = WITNESS[p] or (p .. ".") } end
	if #phrases == 0 then
		rows[#rows + 1] = { key = "rhow:none", note = "Nobody has been seen making it, knowing it or offering it; only the game's own recipe data lists it." }
	end
	local t = Recipe.teachersOf(spell)
	if #t > 0 then
		rows[#rows + 1] = { key = "rhow:trainers", note = ("%s listed as teaching it, from trainers' windows you or other players opened."):format(plural(#t, "trainer is", "trainers are")) }
	end
	for _, item in ipairs(C.RecipePatterns[spell] or {}) do
		rows[#rows + 1] = { key = "rhow:pattern:" .. item, note = ("The game's own data names %s as teaching it."):format(itemName(item) or C.Claims.ItemName(item) or "a pattern the game has not sent yet") }
	end
	local said = Recipe.noticeWords(spell)
	if said then
		rows[#rows + 1] = { key = "rhow:notice", note = said }
		rows[#rows + 1] = { key = "rhow:notice:link", note = "Blizzard's notes: " .. tostring(C.RecipeNoticeSource) }
	end
	return { { label = "Records", right = "", rows = rows },
		{ label = "Credits", right = "", rows = { { key = "rhow:credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON } } } }
end

Recipe.CHECKING = "Checking what is known…"
Recipe.npcName, Recipe.teacherRow, Recipe.knownBy = npcName, teacherRow, knownBy
Recipe.questFinished, Recipe.materialsCost = questFinished, materialsCost
