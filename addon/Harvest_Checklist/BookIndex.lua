-- Incremental search index, quick picks and counts by zone.
local C = HarvestChecklist
local Src, B, R, Fmt = C.Sources, C.Book, C.Game, C.BookFormat
local keyOf, questsOf, nameOf, zoneName, isWide = Fmt.keyOf, Fmt.questsOf, Fmt.nameOf, Fmt.zoneName, Fmt.isWide
local gapsOf, says, SERVICE, TRAINER = Fmt.gapsOf, Fmt.says, Fmt.SERVICE, Fmt.TRAINER
local FX = C.BookIndex or { zonesCaught = false, ix = C.Find.New(), dirty = {}, q = {}, qh = 1, qt = 0, built = false, waitItem = {}, waitQuest = {},
	query = "", hits = {}, n = 0, want = "", top = {} }
C.BookIndex = FX

FX.SHOWN = 100 -- a search's rows made, in its order (findRows)

function FX.recipeWitness(spell)
	local book = C.Journal("book")
	local baked = C.Recipes[spell] and C.Recipes[spell][4]
	if baked then return baked end
	if R.SpellKnown(spell) then return "Known by a player" end
	if book.crafts and book.crafts[spell] then return "Cast by a player" end
	for _, known in pairs(book.recipes or {}) do
		if known[spell] then return "Known by a player" end
	end
	if book.trainerSpells and book.trainerSpells[spell] then return "Trainer offered" end
end
function FX.spellSeen(id)
	return C.Spells.Observed(id) or FX.recipeWitness(id) ~= nil
end
function FX.questSeen(id)
	return C.Journal("book").quests[id] or C.Claims.QuestSeen(id)
end

-- Spell packs can be replaced independently of the journal. The name pass
-- is shared by Home and the browser, started only on demand. Keep a dense
-- vector, avoiding a large hash resize and client calls for packed names.
function FX.spells()
	local src = Src.Spells() or {}
	local c = FX.catalog
	if not c or c.db ~= src.shipped or c.mine ~= src.mine or c.book ~= C.Journal("book") then
		c = { db = src.shipped, mine = src.mine, book = C.Journal("book"), total = C.Spells.Counts().total, rows = {} }
		FX.catalog = c
	end
	local H, S = C.SpellRecent, C.Spells
	if not c.live or c.revision ~= H.revision then
		c.live, c.extra, c.views, c.revision = {}, {}, {}, H.revision
		c.count = c.base
		for id, v in pairs(H.evidence) do
			c.live[id] = {kinds=v.kinds, seen=v.seen}
			if not S.Has(id) then
				local name = R.SpellName(id) or ("Spell #" .. id)
				c.extra[#c.extra+1] = { id=id, name=name, lower=C.Find.Lower(name), kinds=v.kinds }
			end
			if c.count and not c.verified[id] then c.count = c.count + 1 end
		end
	end
	return c
end
-- Check the clock between batches of cheap name comparisons.
FX.SPELL_BATCH = 100
function FX.collect(c, pace)
	if c.ready then return end
	if not c.read then
		c.read = coroutine.wrap(function()
			local verified, n = {}, 0
			C.Spells.Each(function(id, name, kinds, seen, subtext)
				if seen or FX.recipeWitness(id) then
					verified[id], n = #c.rows + 1, n + 1
				end
				local rows = c.rows
				rows[#rows + 1] = { id = id, name = name, lower = C.Find.Lower(name), subtext = subtext, kinds = kinds, seen = seen }
				if #rows % FX.SPELL_BATCH == 0 then coroutine.yield() end
			end)
			c.verified, c.base, c.count = verified, n, n
			for id in pairs(c.live) do if not verified[id] then c.count = c.count + 1 end end
			return true
		end)
	end
	while not c.ready do
		c.ready = c.read()
		if c.ready then c.read = nil else pace() end
	end
end

-- A catalogue row and a search match both need an address only when
-- shown or breaking a tie. Interning every address resizes Lua's string
-- table in one unsliceable step.
FX.spellAddress = { __index = function(r, k) if k == "key" then return "spell:" .. r.spell end end }

-- Stream name matches into Home's bounded heap. A short prefix can
-- match thousands of spells. Never materialize their union in F.Match.
function FX.spellSearch(job, pace)
	local c, match = FX.spells(), job.m
	FX.collect(c, pace)
	job.catalog, job.live = c, c.live
	local function consider(id, name, lower)
		job.spellAt = (job.spellAt or 0) + 1
		if job.spellAt % FX.SPELL_BATCH == 0 then pace() end
		if not lower:find(match.qs[1], 1, true) then return end
		local hit = C.Find.NameHit(match, lower)
		if hit then
			job.n = job.n + 1
			hit.name, hit.spell = name, id
			FX.keep(job.heap, setmetatable(hit, FX.spellAddress))
			pace()
		end
	end
	for id, index in pairs(c.verified) do
		local r = c.rows[index]
		consider(id, r.name, r.lower)
	end
	for id in pairs(job.live) do
		if not c.verified[id] then
			local name = C.Spells.Name(id) or R.SpellName(id) or ("Spell #" .. id)
			consider(id, name, C.Find.Lower(name))
		end
	end
	return true
end

-- The book's entries by the maps they hold (Home's counts and a map's list walk a map's things, never the
-- whole book: Home's draw walked every entry, 10 ms, tools/load_all.py, 2026-12-09), and how many entries
-- there are. Filed as they are marked (every record's entry, every entry of a restored book: the claims'
-- reader) and as a claim is applied; a map an entry left stays filed (its readers ask e.maps). Each is a
-- list in the order filed (walked with ipairs) and a set of the same entries (on[e]): a set keyed by
-- entries alone walks in their addresses' order, another each session, and the places its walkers ask
-- for are solved in the order asked (the window test showed a different wait from run to run)
-- The same entries by the items they sell, teach or gave (an item's page's ways to get it walked every
-- vendor's and trainer's rows of the book, 15 ms of each push into an item's page, 2026-12-09): an
-- item's list holds every entry that ever named it, its readers ask the entry's own rows.
FX.byMap, FX.byItem = FX.byMap or {}, FX.byItem or {}
FX.byQuest, FX.filed = FX.byQuest or {}, FX.filed or {}
FX.itemRevision = FX.itemRevision or {}
FX.localItems = FX.localItems or { done = false }
local function add(list, e)
	if list[e] then return end
	list[#list + 1], list[e] = e, true
end
local function fileUnder(index, id, e)
	local of = index[id]
	if not of then of = {} index[id] = of end
	add(of, e)
end
local function fileItem(id, e, forceRev)
	local of = FX.byItem[id]
	if not of then of = {} FX.byItem[id] = of end
	local added = not of[e]
	if added then of[#of + 1], of[e] = e, true end
	if added or forceRev then FX.itemRevision[id] = (FX.itemRevision[id] or 0) + 1 end
end
function FX.fileItems(e, forceRev)
	for _, w in ipairs(e.vendor and e.vendor.rows or {}) do if w.item then fileItem(w.item, e, forceRev) end end
	for _, w in ipairs(e.trainer and e.trainer.rows or {}) do if w.item then fileItem(w.item, e, forceRev) end end
	for id in pairs(e.gave or {}) do fileItem(id, e, forceRev) end
end
function FX.localItemsReady()
	return C.Ready() == true and FX.localItems.done == true
end
function FX.file(e, fromRecord)
	add(FX.filed, e)
	for m in pairs(e.maps) do fileUnder(FX.byMap, m, e) end
	FX.fileItems(e, fromRecord)
	for _, quests in pairs({ e.offers, e.handins, e.claims and e.claims.offers, e.claims and e.claims.takes }) do
		for id in pairs(quests) do fileUnder(FX.byQuest, id, e) end
	end
	FX.recount(e)
end

-- The Zones list's counts: each map's things (a thing in every zone it was seen in, a continent only
-- for a thing seen on nothing narrower) and how many of them have something still to learn (B.Gaps),
-- and the things with no map on record, kept as entries are filed (every record's, every claim's) and
-- as a creature's title comes, never walked whole at a press (Zones walked every entry and asked each
-- its gaps, 80 ms a press, tools/book_replay.py, 2026-12-09). An entry filed is counted again in the
-- background (FX.countWork) or by the next count asked (FX.zoneCounts), whichever comes first; one whose
-- count hinged on what the game had not said when it was counted is counted again at every ask until
-- it does: a map whose kind the game had not sent (Fmt.wide nil), a creature whose mark turns on its
-- title once the game has since said every tooltip may have changed (C.NpcRevision).
FX.counts = FX.counts or { n = {}, marks = {}, none = 0, of = {}, due = {}, di = 0, unsure = {} }
local zc = FX.counts
function FX.recount(e)
	add(zc.due, e)
end
-- e's count taken out
local function uncount(e)
	local c = zc.of[e]
	if not c then return end
	for _, m in ipairs(c.maps) do
		zc.n[m] = zc.n[m] - 1
		if c.mark then zc.marks[m] = zc.marks[m] - 1 end
		if zc.n[m] == 0 then zc.n[m], zc.marks[m] = nil, nil end
	end
	if c.none then zc.none = zc.none - 1 end
	zc.of[e], zc.unsure[e] = nil, nil
end
-- e counted as it stands; whether any count changed
local function count(e)
	local was = zc.of[e]
	uncount(e)
	if e.unseen and not e.claims or not B.Holds(e, "all") then return was ~= nil end
	local narrow, any, unsure = false, false, false
	for map in pairs(e.maps) do
		any = true
		local w = Fmt.wide(map)
		if w == nil then unsure = true end
		if not w then narrow = true end
	end
	-- its mark: B.Gaps reads the title only as whether there is one, so the title is asked only when
	-- the answer turns on it
	local mark, rev = #B.Gaps(e, true) > 0, nil
	if mark ~= (#B.Gaps(e, nil) > 0) then
		mark, rev = #gapsOf(e) > 0, C.NpcRevision()
	end
	local c = { maps = {}, mark = mark, none = not any, wide = unsure, rev = rev }
	for map in pairs(e.maps) do
		if not narrow or not isWide(map) then
			c.maps[#c.maps + 1] = map
			zc.n[map] = (zc.n[map] or 0) + 1
			zc.marks[map] = (zc.marks[map] or 0) + (mark and 1 or 0)
		end
	end
	if c.none then zc.none = zc.none + 1 end
	zc.of[e] = c
	if unsure or rev then zc.unsure[e] = true end
	if not was or was.mark ~= mark or was.none ~= c.none or #was.maps ~= #c.maps then return true end
	for i, m in ipairs(c.maps) do if was.maps[i] ~= m then return true end end
	return false
end
-- the entries filed since counted, counted (while stop() says go on); whether any count changed
local function countDue(stop)
	local changed = false
	while zc.di < #zc.due do
		if stop and stop() then return changed end
		zc.di = zc.di + 1
		local e = zc.due[zc.di]
		zc.due[e] = nil
		changed = count(e) or changed
	end
	zc.due, zc.di = {}, 0
	return changed
end
-- the background's share (a slice of the frame's): whether a count changed, or the counts first
-- caught up after a reload (FX.zonesCaught, below)
function FX.countWork(spent)
	local changed = countDue(spent)
	if not FX.zonesCaught and FX.localItemsReady() and FX.claimsDone and zc.di >= #zc.due then
		FX.zonesCaught = true
		return true
	end
	return changed
end
function FX.counted() return zc.di >= #zc.due end
-- the counts as they stand: { n = { [map] = things }, marks = { [map] = things marked }, none = things
-- with no map on record }
function FX.zoneCounts()
	local rev = C.NpcRevision()
	for e in pairs(zc.unsure) do
		local c = zc.of[e]
		if c.wide or c.rev ~= rev then FX.recount(e) end
	end
	countDue()
	return zc
end
-- entry e to be indexed again, in the background (and its answers to the needs asked again)
function FX.mark(e, fromRecord)
	FX.file(e, fromRecord)
	FX.ans[e] = nil
	FX.answersOf(e)
	local key = keyOf(e)
	if FX.dirty[key] then return end
	FX.dirty[key] = e
	FX.qt = FX.qt + 1
	FX.q[FX.qt] = key
end
-- a name arrived (an item's or a quest's: t is FX.waitItem or FX.waitQuest): its holders again
function FX.arrived(t, id)
	local holders = t[id]
	if not holders then return end
	t[id] = nil
	for _, e in pairs(holders) do FX.mark(e) end
	return true
end

-- what a thing is, in words a player searches by (the service field's besides its services)
FX.KIND_WORDS = { vendor = "Vendor", trainer = "Trainer", giver = "Quest giver" }
-- entry e's fields as the game names them now; a name it has not sent is asked for, and the entry
-- waits for it (FX.waitItem, FX.waitQuest); Creatures publishes NPC changes by ID.
function FX.fields(e)
	local key = keyOf(e)
	local f = { name = {}, title = {}, service = {}, ware = {}, lesson = {}, drop = {}, gave = {}, quest = {}, zone = {} }
	local function item(id, into)
		local name = R.ItemName(id)
		if name then into[#into + 1] = name return end
		FX.waitItem[id] = FX.waitItem[id] or {}
		FX.waitItem[id][key] = e
		R.LoadItem(id)
	end
	if e.npc then
		f.name[1], f.title[1] = C.NpcFields(e.npc,e.claims)
		f.name[1] = f.name[1] or C.Claims.BaselineName("npc", e.npc)
	else
		f.name[1] = nameOf(e)
	end
	for _, what in ipairs(B.Services(e)) do f.service[#f.service + 1] = SERVICE[what] end
	for kind, word in pairs(FX.KIND_WORDS) do
		if B.Holds(e, kind) then f.service[#f.service + 1] = word end
	end
	if B.Fact(e, "repair") then f.service[#f.service + 1] = "Repairs" end
	for line in pairs(FX.professionsOf(e)) do
		local name = R.SkillLineName(line)
		if name then f.service[#f.service + 1] = name .. " trainer" end
	end
	for _, w in ipairs(e.vendor and e.vendor.rows or {}) do item(w.item, f.ware) end
	for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
		if w.item then item(w.item, f.lesson)
		elseif w.spell then
			local name = R.SpellName(w.spell)
			if name then f.lesson[#f.lesson + 1] = name end
		end
	end
	local D = e.npc and Src.Loot()
	local corpses = D and D.Corpses and D.Corpses(e.npc)
	for id in pairs(corpses and corpses.items or {}) do item(id, f.drop) end
	for id in pairs(e.gave or {}) do item(id, f.gave) end
	for _, q in ipairs(questsOf(e)) do
		local title = R.QuestTitle(q)
		if title then f.quest[#f.quest + 1] = title
		else
			FX.waitQuest[q] = FX.waitQuest[q] or {}
			FX.waitQuest[q][key] = e
			R.LoadQuest(q)
		end
	end
	for m in pairs(e.maps) do
		if Fmt.wide(m) == false then f.zone[#f.zone + 1] = zoneName(m) end
	end
	return f
end

-- The index's share of the frame's slice (after the places'): the entries marked, one at a time,
-- until the slice is spent. Built once every entry was indexed after the journal was read.
function FX.searchable(e) return B.KindOf(e) ~= nil end
-- whether every claim is applied and on its zone (none waiting on the game's maps, the zone retry queue)
function FX.claimsPlaced()
	if not FX.claimsMarked and FX.claimsDone and C.LoadLog.pendingClaimZones == 0 then
		FX.claimsMarked = true
		if WC.StartupMark then WC.StartupMark("Pack claims ready") end
	end
	return FX.claimsMarked == true
end
-- The index's share of the frame's slice: the item and recipe names' catalogue, then the entries
-- marked, one at a time, until the slice is spent; built once every entry was indexed after the
-- claims were applied. Words asked meanwhile are answered from what is indexed so far (the player,
-- 2026-12-09: "search never partially works"), and asked again whenever the index grew and the last
-- answer is done (FX.regrow); the first answer of the whole index takes its order anew (settleOrder).
-- Incremental O(1) index updates for live records, spell changes, and restored local items.
-- Once the initial catalogue build starts, nothing except a Claims DB generation swap ever
-- discards FX.namesJob or FX.ix; deltas arriving mid-build or requiring scans are queued
-- and processed in sliced FX.work() steps.
local function isPlaceholderItem(ent, id)
	if not ent or not ent.texts or #ent.texts ~= 1 then return false end
	return ent.texts[1].text == ("Item " .. id)
end
local function indexItemInto(ix, id)
	if type(id) ~= "number" or id <= 0 then return false end
	local key = "item:" .. id
	local existing = ix.entries[key]
	if existing and not isPlaceholderItem(existing, id) then return false end
	local name = R.ItemName(id)
	if not name then
		FX.waitIndexItems = FX.waitIndexItems or {}
		FX.waitIndexItems[id] = true
		return false
	end
	if FX.waitIndexItems then FX.waitIndexItems[id] = nil end
	C.Find.Set(ix, key, { name = { name } })
	return true
end
local function indexRecipeInto(ix, spell)
	if type(spell) ~= "number" or spell <= 0 then return false end
	local key = "recipe:" .. spell
	if ix.entries[key] then return false end
	local r = C.Recipes and C.Recipes[spell]
	if not (r and r[1]) then return false end
	C.Find.Set(ix, key, { name = { r[1] } })
	return true
end
function FX.indexRecord(rec)
	local ready = FX.namesDone and FX.ix
	local ix, added = ready and FX.ix or nil, false
	local function addItem(id)
		if type(id) ~= "number" or id <= 0 then return end
		if ix then
			if indexItemInto(ix, id) then added = true end
		else
			FX.pendingItems = FX.pendingItems or {}
			FX.pendingItems[id] = true
		end
	end
	local function addRecipe(spell)
		if type(spell) ~= "number" or spell <= 0 then return end
		if ix then
			if indexRecipeInto(ix, spell) then added = true end
		else
			FX.pendingRecipes = FX.pendingRecipes or {}
			FX.pendingRecipes[spell] = true
		end
	end
	local function addItemList(list)
		if type(list) == "table" then
			if #list > 0 then
				for _, it in ipairs(list) do addItem(type(it) == "table" and (it.id or it.item) or it) end
			else
				for k, v in pairs(list) do
					if type(k) == "number" then addItem(k)
					elseif type(v) == "table" then addItem(v.id or v.item)
					elseif type(v) == "number" then addItem(v) end
				end
			end
		elseif type(list) == "string" then
			for part in list:gmatch("[^,]+") do
				addItem(tonumber(part:match("^(%d+)")))
			end
		end
	end
	addItemList(rec.items)
	addItemList(rec.rewards)
	addItemList(rec.choices)
	if type(rec.rows) == "table" then
		for _, r in ipairs(rec.rows) do
			if type(r) == "table" then
				addItem(r.id or r.item)
				addRecipe(r.spell)
			end
		end
	end
	if rec.spell then addRecipe(rec.spell) end
	if rec.item then addItem(rec.item) end
	if type(rec.list) == "table" then
		for _, spell in ipairs(rec.list) do addRecipe(spell) end
	end
	if added then FX.regrow = true end
end
function FX.indexItemArrived(id)
	if not (FX.waitIndexItems and FX.waitIndexItems[id]) then return false end
	FX.waitIndexItems[id] = nil
	if FX.namesDone and FX.ix then
		if indexItemInto(FX.ix, id) then
			FX.regrow = true
			return true
		end
	else
		FX.pendingItems = FX.pendingItems or {}
		FX.pendingItems[id] = true
	end
	return false
end
function FX.syncSpells()
	FX.pendingSpells = true
end
function FX.syncLocalItems()
	FX.pendingLocalItems = true
end
local function hasPendingSync()
	return FX.pendingItems or FX.pendingRecipes or FX.pendingLocalItems or FX.pendingSpells
end
local function runPendingSync(pace)
	local ix = FX.ix
	if not ix then return true end
	local changed = false
	if FX.pendingItems then
		local items = FX.pendingItems
		FX.pendingItems = nil
		for id in pairs(items) do
			if indexItemInto(ix, id) then changed = true end
			pace()
		end
	end
	if FX.pendingRecipes then
		local recipes = FX.pendingRecipes
		FX.pendingRecipes = nil
		for spell in pairs(recipes) do
			if indexRecipeInto(ix, spell) then changed = true end
			pace()
		end
	end
	if FX.pendingLocalItems then
		FX.pendingLocalItems = nil
		for id in pairs(FX.byItem or {}) do
			if indexItemInto(ix, id) then changed = true end
			pace()
		end
	end
	if FX.pendingSpells then
		FX.pendingSpells = nil
		for spell, r in pairs(C.Recipes or {}) do
			local key = "recipe:" .. spell
			local have = ix.entries[key] ~= nil
			local witnessed = FX.recipeWitness(spell) ~= nil
			if witnessed and not have and r[1] then
				C.Find.Set(ix, key, { name = { r[1] } })
				changed = true
			elseif not witnessed and have then
				C.Find.Remove(ix, key)
				changed = true
			end
			pace()
		end
	end
	if changed then FX.regrow = true end
	return true
end
local function referenceName(kind, id)
	local name = C.Claims.BaselineName(kind, id)
	if name then return C.Claims.PackedName(kind, id) or name end
end
function FX.work(spent, pace)
	if spent() then return end
	FX.claimsPlaced()
	if not FX.namesDone then
		if not FX.namesJob then
			C.LoadLog.namesBuilds = (C.LoadLog.namesBuilds or 0) + 1
			FX.namesJob = coroutine.wrap(function()
				local ids = C.Claims.ItemIds(pace)
				for id in C.Claims.BaselineIds("item") do ids[id] = ids[id] or "reference"; pace() end
				for id in pairs(FX.byItem) do ids[id] = true; pace() end
				local ix = C.Find.Catalogue(ids, C.Recipes, C.Sources.ItemNames(), pace, FX.recipeWitness)
				for _, kind in ipairs({"quest", "npc", "object"}) do
					for id in C.Claims.BaselineIds(kind) do
						local name = referenceName(kind, id)
						if name then C.Find.Set(ix, kind .. ":" .. id, { name={name} }) end
						pace()
					end
				end
				for _, e in ipairs(FX.filed) do
					local key = keyOf(e)
					if not FX.dirty[key] and FX.searchable(e) then FX.indexSet(ix, key, FX.fields(e)) end
					pace()
				end
				return ix
			end)
		end
		local start = debugprofilestop()
		local ix = FX.namesJob()
		C.LoadLog.namesMS = (C.LoadLog.namesMS or 0) + debugprofilestop() - start
		if not ix then return end
		FX.ix, FX.namesDone, FX.namesJob, FX.regrow = ix, true, nil, true
		if WC.StartupMark then WC.StartupMark("Item and recipe index ready") end
	end
	if not spent() and (FX.syncJob or hasPendingSync()) then
		FX.syncJob = FX.syncJob or coroutine.wrap(function() return runPendingSync(pace) end)
		if FX.syncJob() then FX.syncJob = nil end
	end
	local start = not FX.built and debugprofilestop()
	while FX.qh <= FX.qt and not spent() do
		local key = FX.q[FX.qh]
		FX.q[FX.qh] = nil
		FX.qh = FX.qh + 1
		local e = FX.dirty[key]
		FX.dirty[key] = nil
		-- Keep name-only reference hits when a journal entry leaves the local lists.
		if e and FX.searchable(e) then FX.indexSet(FX.ix, key, FX.fields(e))
		elseif e then
			local name = referenceName(e.npc and "npc" or "object", e.npc or e.object)
			if name then C.Find.Set(FX.ix, key, {name={name}}) else C.Find.Remove(FX.ix, key) end
		end
		if e then FX.answersOf(e) end
		-- (a built index kept as records come asks nothing again: their rows are patched in place)
		if start then FX.regrow = true end
	end
	if start then C.LoadLog.entriesMS = (C.LoadLog.entriesMS or 0) + debugprofilestop() - start end
	local built = false
	if FX.qh > FX.qt and FX.claimsDone and FX.localItemsReady() then
		FX.q, FX.qh, FX.qt = {}, 1, 0
		built = not FX.built
		FX.built = true
		if built then
			FX.settleOrder = FX.asked() or nil
			if WC.StartupMark then WC.StartupMark("Search index built") end
		end
	end
	if FX.regrow and not FX.job then
		FX.regrow = nil
		local text = FX.want or FX.query
		if text and text ~= "" then
			FX.want = nil
			FX.search(text)
			if FX.job and FX.settleOrder then FX.job.rerank, FX.settleOrder = true, nil end
		end
	end
end

-- The words typed: what matches them scored a slice a frame (FX.job; the reader "Finding matches"
-- names it), the words and rows shown until then the last ones whole (a list never empties or
-- reshuffles while it is scored: a first letter matched 1,232 things on the real journal, 41 ms in
-- one frame); then the hits, their count, and the first FX.SHOWN in the search's order (F.Before),
-- kept in a bounded heap as they are scored so no sort of them all is ever made. Asked again only
-- when the words change, or the order is taken anew (FX.rerank: the player moved, the page shown).
function FX.search(text)
	text = (text or ""):match("^%s*(.-)%s*$")
	if text == FX.want then return end
	if text ~= FX.query then FX.pages = {} end
	FX.want = text
	if #C.Find.Words(text) == 0 then
		FX.job, FX.query, FX.hits, FX.n, FX.top = nil, text, {}, 0, {}
	else
		-- what the words match is asked in the job's first slice, never in the keypress
		FX.job = { text = text, i = 1, hits = {}, n = 0, heap = { after = FX.pages and FX.pages[#FX.pages] } }
	end
	return true
end
function FX.page(step)
	if FX.job then return end
	if step > 0 then table.insert(FX.pages, FX.top[#FX.top])
	else table.remove(FX.pages) end
	FX.rerank()
end
function FX.rerank()
	if FX.query == "" or FX.job then return end
	FX.want = nil
	FX.search(FX.query)
	FX.job.rerank = true
end
-- the bounded heap: its root the worst kept (F.Before's last), at most FX.SHOWN
function FX.heapUp(h, i)
	local before = C.Find.Before
	while i > 1 do
		local p = math.floor(i / 2)
		if not before(h[p], h[i]) then break end
		h[p], h[i] = h[i], h[p]
		i = p
	end
end
function FX.heapDown(h, i)
	local before, n = C.Find.Before, #h
	while true do
		local l, r, w = 2 * i, 2 * i + 1, i
		if l <= n and before(h[w], h[l]) then w = l end
		if r <= n and before(h[w], h[r]) then w = r end
		if w == i then return end
		h[w], h[i] = h[i], h[w]
		i = w
	end
end
function FX.keep(h, it)
	if h.after and not C.Find.Before(h.after, it) then return end
	h.count = (h.count or 0) + 1
	if #h < FX.SHOWN then
		h[#h + 1] = it
		FX.heapUp(h, #h)
	elseif C.Find.Before(it, h[1]) then
		h[1] = it
		FX.heapDown(h, 1)
	end
end
-- whether words are asked: Home then shows what they match under its search row, in its own place
function FX.asked() return (FX.want or FX.query or "") ~= "" or FX.job ~= nil end

-- The quick picks: a need, and what answers it: a service, or a fact of a kind of thing (Book's
-- B.FACTS: a vendor that repairs; a trainer of a kind the game gave, C_Trainer.GetTrainerType, 0
-- general (class trainers, weapon masters), 2 a profession's, 3 a pet trainer's; riding
-- unmeasured). A need on a fact older records lack is never a dead end: a thing of that kind whose
-- fact is not known is "unchecked", listed under its own heading with what would check it.
FX.PICKS = {
	{ key = "vendor", icon = [[Interface\Icons\INV_Misc_Coin_01]], name = "Vendor", atlas = "crosshair_buy_32", of = "vendor", surface = "merchant" },
	{ key = "repair", icon = [[Interface\Icons\Trade_BlackSmithing]], name = "Repair", atlas = "crosshair_repairnpc_32", of = "vendor", fact = "repair", want = true },
	{ key = "mailbox", icon = [[Interface\Icons\INV_Letter_15]], name = "Mailbox", atlas = "Mailbox", services = { mailInfo = true } },
	{ key = "bank", icon = [[Interface\Icons\INV_Misc_Bag_10]], name = "Bank", atlas = "Banker", services = { banker = true, characterBanker = true, accountBanker = true } },
	{ key = "flight", icon = [[Interface\Icons\Ability_Mount_Wyvern_01]], name = "Flight master", atlas = "FlightMaster", services = { taxiNode = true } },
	{ key = "inn", icon = [[Interface\Icons\INV_Misc_Rune_01]], name = "Innkeeper", atlas = "Innkeeper", services = { binder = true } },
	{ key = "auction", icon = [[Interface\Icons\INV_Misc_Coin_02]], name = "Auctioneer", short = "Auction", atlas = "Auctioneer", services = { auctioneer = true } },
	{ key = "stable", icon = [[Interface\Icons\Ability_Hunter_BeastCall]], name = "Stable master", atlas = "StableMaster", services = { stableMaster = true } },
	{ key = "class", icon = [[Interface\Icons\INV_Misc_Book_09]], name = "Class and weapon trainers", short = "Class trainers", atlas = "crosshair_trainer_32", of = "trainer", fact = "trainerType", want = TRAINER.general },
	{ key = "profession", icon = [[Interface\Icons\Trade_Engineering]], name = "Profession trainers", atlas = "Profession", of = "trainer", fact = "trainerType", want = TRAINER.profession },
	{ key = "pet", icon = [[Interface\Icons\Ability_Hunter_BeastTaming]], name = "Pet trainers", atlas = "crosshair_trainer_32", of = "trainer", fact = "trainerType", want = TRAINER.pet },
	{ key = "riding", icon = [[Interface\Icons\Ability_Mount_RidingHorse]], name = "Riding trainers", short = "Riding", atlas = "crosshair_trainer_32", riding = true },
	{ key = "reagent", icon = [[Interface\Icons\INV_Misc_Dust_02]], name = "Reagent vendor", short = "Reagents", atlas = "crosshair_buy_32", of = "vendor", sells = "reagent" },
	{ key = "general", icon = [[Interface\Icons\INV_Misc_Bag_07]], name = "General goods", short = "General goods", atlas = "crosshair_buy_32", of = "vendor", sells = "general" },
	{ key = "food", icon = [[Interface\Icons\INV_Drink_07]], name = "Food and drink", short = "Food & Drink", atlas = "crosshair_buy_32", of = "vendor", sells = "food" },
}
FX.DEFAULT_PICKS = { "vendor", "repair", "mailbox", "bank", "flight", "inn", "auction", "class", "profession", "stable" }
local function pickByKey(key)
	for _, p in ipairs(FX.PICKS) do if p.key == key then return p end end
end
function FX.HomePicks()
	local saved = HarvestChecklistDB and HarvestChecklistDB.homePicks
	local keys = (type(saved) == "table" and #saved == #FX.DEFAULT_PICKS) and saved or FX.DEFAULT_PICKS
	local out = {}
	for i, k in ipairs(keys) do
		out[i] = pickByKey(k) or pickByKey(FX.DEFAULT_PICKS[i])
	end
	return out
end
function FX.SetHomePick(slot, key)
	if not pickByKey(key) or slot < 1 or slot > #FX.DEFAULT_PICKS then return end
	HarvestChecklistDB = HarvestChecklistDB or {}
	local cur = HarvestChecklistDB.homePicks
	if type(cur) ~= "table" or #cur ~= #FX.DEFAULT_PICKS then
		cur = {}
		for i, k in ipairs(FX.DEFAULT_PICKS) do cur[i] = k end
		HarvestChecklistDB.homePicks = cur
	end
	for i, k in ipairs(cur) do
		if k == key then cur[i] = cur[slot]; break end
	end
	cur[slot] = key
end
local function itemMatchesSells(id, kind)
	if type(id) ~= "number" or id <= 0 then return false end
	local classID, subClassID = R.ItemClass(id)
	if not classID then return false end
	if kind == "reagent" then return classID == 5 end
	if kind == "general" then return classID == 7 or classID == 1 end
	if kind == "food" then return classID == 0 and subClassID == 5 end
	return false
end
local function vendorSells(e, kind)
	local seen = false
	if e.vendor and e.vendor.rows then
		seen = true
		for _, r in ipairs(e.vendor.rows) do
			local id = type(r) == "table" and (r.id or r.item) or r
			if itemMatchesSells(id, kind) then return "yes" end
		end
	end
	local cl = e.npc and C.Claims and C.Claims.Vendor and C.Claims.Vendor(e.npc)
	if cl and cl.rows then
		seen = true
		for _, r in ipairs(cl.rows) do
			local id = type(r) == "table" and (r.id or r.item) or r
			if itemMatchesSells(id, kind) then return "yes" end
		end
	end
	return seen and "no" or "unchecked"
end
local function isRidingTrainer(e)
	local title = B.Title and B.Title(e) or e.title
	if type(title) == "string" and (title:find("Riding Trainer", 1, true) or title:find("Riding Instructor", 1, true)) then
		return "yes"
	end
	local lessons = e.trainer and e.trainer.rows
	if lessons then
		for _, w in ipairs(lessons) do
			local n = type(w) == "table" and w.name
			if type(n) == "string" and (n:find("Riding", 1, true) or n:find("Horsemanship", 1, true) or n:find("Mechanostrider Piloting", 1, true)) then
				return "yes"
			end
		end
	end
	local cl = e.npc and C.Claims and C.Claims.Trainer and C.Claims.Trainer(e.npc)
	if cl then
		for _, w in ipairs(cl) do
			local n = type(w) == "table" and (w.name or (w.spell and R.SpellName and R.SpellName(w.spell)))
			if type(n) == "string" and (n:find("Riding", 1, true) or n:find("Horsemanship", 1, true) or n:find("Mechanostrider Piloting", 1, true)) then
				return "yes"
			end
		end
	end
	return "no"
end
-- whether e answers need p: "yes", "no", or "unchecked" (a thing of the need's kind whose fact no
-- record has said)
function FX.answers(e, p)
	if p.riding then return isRidingTrainer(e) end
	if p.services then
		for w in pairs(p.services) do
			if B.Offers(e, w) then return "yes" end
		end
		return "no"
	end
	if not B.Holds(e, p.of) then return "no" end
	if p.sells then return vendorSells(e, p.sells) end
	if not p.fact then return "yes" end
	local v = B.Fact(e, p.fact)
	if v == nil then v = B.Claimed(e, p.fact) end -- other players' word, its row said as theirs
	if v == nil then return "unchecked" end
	return v == p.want and "yes" or "no"
end
-- Keep an inverted index for nearest-service lookups. Recheck candidates on read.
FX.ans = FX.ans or {}
FX.services = FX.services or {}
function FX.answersOf(e)
	local a = FX.ans[e]
	if a then return a end
	a = {}
	for _, p in ipairs(FX.PICKS) do
		local r = FX.answers(e, p)
		if r ~= "no" then a[p.key] = r end
		if r == "yes" then fileUnder(FX.services, p.key, e) end
	end
	FX.ans[e] = next(a) and a or nil
	return a
end
-- what would check need p's fact on a thing ("Open its shop"); nil for a need on services
function FX.check(p)
	local f = p.fact and B.FACTS[p.fact]
	return f and f.check
end

-- why a match matched, in a row's words: what it is for its name; its title or service as the
-- game names it; else the field's verb and the text ("sells Linen Cloth"), a drop with its tally
FX.WHY = { ware = "sells", lesson = "teaches", drop = "drops", gave = "gave", quest = "quest", zone = "seen in" }
function FX.why(e, hit)
	if hit.field == "name" then return says(e, B.Word(e)) end
	if hit.field == "title" or hit.field == "service" then return hit.why end
	local words = ("%s %s"):format(FX.WHY[hit.field], hit.why)
	if hit.field == "drop" then
		local D = Src.Loot()
		local corpses = D and D.Corpses and D.Corpses(e.npc)
		for id, d in pairs(corpses and corpses.items or {}) do
			if R.ItemName(id) == hit.why then return ("%s, %d of %d kills"):format(words, d.n, corpses.times) end
		end
	end
	return words
end

-- the quick pick of key k (FX.PICKS')
function FX.pick(k)
	for _, p in ipairs(FX.PICKS) do
		if p.key == k then return p end
	end
end
-- A trainer's kind (C_Trainer.GetTrainerType: 2 a profession trainer's): ours as a record said it,
-- else others'; nil when neither says
function FX.trainerKind(e)
	local k = B.Fact(e, "trainerType")
	if k == nil then k = B.Claimed(e, "trainerType") end
	return k
end
-- The professions a profession trainer teaches, by skill line: { [line] = "ours" | "theirs" }, ours
-- the lines of its lessons' spells (ProfessionSpells.lua: each profession spell's line, from the
-- client's SkillLineAbility; an ID, never a name, so every trainer ever read says it), theirs the skill
-- line other players' lessons of it need (Claims' Trainer, the pack's lines). Only a trainer whose kind
-- is a profession trainer's teaches professions: a class trainer's Poisons or Cooking lessons are none
-- the profession lines a trainer's lessons (ours) are spells of, whatever its kind
function FX.lessonLines(e)
	local out, spells = {}, C.ProfessionSpells or {}
	for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
		local line = w.spell and spells[w.spell]
		if line then out[line] = "ours" end
	end
	return out
end
function FX.professionsOf(e)
	if FX.trainerKind(e) ~= TRAINER.profession then return {} end
	local out = FX.lessonLines(e)
	local t = e.npc and C.Claims.Trainer(e.npc)
	for _, w in ipairs(t and t.rows or {}) do
		if w.skill and not out[w.skill] then out[w.skill] = "theirs" end
	end
	return out
end
do
	local W = WC.Perf.Wrap
	FX.indexSet = W("Compendium find set", function(...) return C.Find.Set(...) end)
	FX.work, FX.search = W("Compendium find index", FX.work), W("Compendium find", FX.search)
	FX.fields = W("Compendium find fields", FX.fields)
end
