-- Incremental search index, quick picks and counts by zone.
local C = HarvestChecklist
local Src, B, R, Fmt = C.Sources, C.Book, C.Game, C.BookFormat
local keyOf, questsOf, nameOf, zoneName, isWide = Fmt.keyOf, Fmt.questsOf, Fmt.nameOf, Fmt.zoneName, Fmt.isWide
local gapsOf, says, serviceName, TRAINER = Fmt.gapsOf, Fmt.says, Fmt.serviceName, Fmt.TRAINER
local FX = C.BookIndex or { zonesCaught = false, ix = C.Find.New(), dirty = {}, q = {}, qh = 1, qt = 0, built = false, waitItem = {}, waitQuest = {},
	query = "", hits = {}, n = 0, want = "", top = {} }
C.BookIndex = FX

FX.SHOWN = 100 -- a search's rows made, in its order (findRows)

local function newPersonal() return {byMap={},byQuest={},services={},search={}} end
FX.personal = FX.personal or newPersonal()
if C.Kept then C.Kept("index", FX, "personal", newPersonal) end
function FX.root() return FX.personal end
function FX.hasPersonalItem(id) return C.Checkpoint.Has(C.Journal("book").items, id) end
function FX.pinItem(id, delta) C.Checkpoint.Pin(C.Journal("book").items, id, delta) end
function FX.personalQuests() return FX.personal.byQuest end
-- Which of the player's characters know a recipe ("you", "another", nil): their records alone (a
-- profession window's list, a recipe learned), the same records that witness it (FX.witnessOf)
function FX.knownBy(spell)
	local other
	local recipes = C.Journal("book").recipes or {}
	for who in C.Checkpoint.Keys(recipes) do
		C.Checkpoint.Pace()
		local known = C.Checkpoint.Fetch(recipes, who)
		if known and known[spell] then
			if who == Fmt.me() then return "you" end
			other = "another"
		end
	end
	return other
end
function FX.trainers(spell)
	local shared = Src.Professions().RecipeTrainers
	local personal = C.Journal("book").trainerSpells
	return shared and shared[spell], personal and C.Checkpoint.Fetch(personal, spell)
end
-- A spell's witness words, nil when no record witnesses it: a character's recipe list ("Known by a
-- player"), a craft or a player's cast ("Cast by a player"), a trainer's list, ours or other players'
-- ("Trainer offered"), the strongest.
function FX.witnessOf(spell)
	local book = C.Journal("book")
	local recipes = book.recipes or {}
	for who in C.Checkpoint.Keys(recipes) do
		C.Checkpoint.Pace()
		local known = C.Checkpoint.Fetch(recipes, who)
		if known and known[spell] then return "Known by a player" end
	end
	if C.Spells.PlayerCast(spell) or book.crafts ~= nil and C.Checkpoint.Has(book.crafts, spell) then return "Cast by a player" end
	local shared, personal = FX.trainers(spell)
	if shared or personal then return "Trainer offered" end
end
-- Every witnessed spell, { [spell] = FX.witnessOf's words }: the records' spells, each judged by
-- FX.witnessOf; kept against the records' version (the book, its recipe revision, the packs)
function FX.witnessed()
	local book, p, casts, rev = C.Journal("book"), Src.Professions(), C.Spells.PlayerCasts(), B.RecipeRev()
	local w = FX.witnessCache
	if w and w.book == book and w.pack == p and w.casts == casts and w.rev == rev then return w.set end
	local set, K = {}, C.Checkpoint
	local function judge(spell)
		if set[spell] == nil then set[spell] = FX.witnessOf(spell) end
	end
	for spell in pairs(p.RecipeTrainers or {}) do judge(spell) end
	if book.trainerSpells then
		for spell in K.Keys(book.trainerSpells) do judge(spell) end
	end
	if book.crafts then
		for spell in K.Keys(book.crafts) do judge(spell) end
	end
	for spell in pairs(casts) do judge(spell) end
	for _, known in K.Each(book.recipes or {}) do
		for spell in pairs(known) do judge(spell) end
	end
	FX.witnessCache = { book = book, pack = p, casts = casts, rev = rev, set = set }
	return set
end
function FX.recipeWitness(spell)
	local book = C.Journal("book")
	local made = book.crafts ~= nil and C.Checkpoint.Has(book.crafts, spell)
	return FX.witnessOf(spell), FX.knownBy(spell), made, C.Spells.PlayerCast(spell)
end
function FX.spellSeen(id)
	return C.Spells.Observed(id) or FX.witnessOf(id) ~= nil
end
function FX.questSeen(id)
	return C.Checkpoint.Has(C.Journal("book").quests, id) or C.Claims.QuestSeen(id)
end

function FX.indexSpell(id)
	local key = "spell:" .. id
	if C.Spells.Observed(id) or C.Spells.Has(id) and FX.witnessOf(id) then
		C.Find.Set(FX.ix,key,{name={C.Spells.Name(id) or R.SpellName(id) or ("Spell #" .. id)}})
	else
		C.Find.Remove(FX.ix,key)
	end
end
-- Resolve only the requested posting. Personal pages retain observation
-- order. Wide-map projections and live edits join the same address set.
-- A map's or quest's list holds that page's entries and goes with them when no page holds it (the
-- tiered loading's release). A service's list is asked from anywhere (nearest, errands, the picks), one
-- per service, and is never dropped by the collector, so what a nearest costs never turns on when the
-- collector last ran: a revision drops one (a projection's invalidate), FX.resetPostings all, and so do
-- the claims' generation and the journal becoming read (projections before then move no revision).
local POSTINGS = 64
local relations = {"byMap","byQuest","services"}
local postings = {
	byMap = setmetatable({},{__mode="v"}),
	byQuest = setmetatable({},{__mode="v"}),
	services = {},
}
local servicesAt = {}
function FX.forMap(id) return postings.byMap[id] or FX.posting("byMap",id,C.Checkpoint.Pace) end
function FX.forQuest(id) return postings.byQuest[id] or FX.posting("byQuest",id,C.Checkpoint.Pace) end
function FX.forService(kind)
	local pack, ready = C.Claims.Generation(), C.Ready()
	if pack ~= servicesAt.pack or ready ~= servicesAt.ready then
		wipe(postings.services)
		servicesAt.pack, servicesAt.ready = pack, ready
	end
	return postings.services[kind] or FX.posting("services",kind,C.Checkpoint.Pace)
end
function FX.cachedPosting(name,id)
	local t = postings[name]
	if not t then return nil end
	if id ~= nil then return t[id] end
	return next(t) ~= nil
end
FX.extra = FX.extra or {}
function FX.resetPostings()
	FX.revisions = {}
	for _,name in ipairs(relations) do
		FX.revisions[name] = {}
		wipe(postings[name])
	end
end
function FX.spellRev() return FX.spellRevision end
function FX.mapRevision(id) return FX.revisions.byMap[id] or FX.revisions.byMap end
local function invalidate(name,id)
	FX.revisions[name][id] = {}
	postings[name][id] = nil
end
local lookup
FX.packedMaps = FX.packedMaps or {}
function FX.setPackedMaps(packed) FX.packedMaps = packed or {} end
function FX.packedMap(npc) return FX.packedMaps[npc] end
local function readPosting(name,id,pause)
	local pages = FX.personal[name]
	local tail = C.Checkpoint.Fetch(pages, id, pause)
	local start,limit = tail and tail.start,tail and #tail
	local list,seen = {},{}
	local function take(kind,n)
		local key = kind..":"..n
		if seen[key] then return end
		seen[key] = true
		local e = lookup(kind,n)
		if e and not e.referenceOnly and (name~="byMap" or e.maps[id]) then
			list[#list+1],list[e] = e,true
		end
		if pause then pause() end
	end
	local function address(key)
		local kind,n = key:match("^(%a+):(%d+)$")
		take(kind,tonumber(n))
	end
	if tail then
		for offset=0,start,POSTINGS do
			local page = offset==start and tail or C.Checkpoint.Fetch(pages, id..":"..offset, pause)
			for i=1,offset==start and limit or POSTINGS do address(page[i]) end
		end
	end
	if name=="byMap" then
		for key in pairs(FX.extra[id] or {}) do address(key) end
	end
	for _,pack in ipairs(C.Claims.Indexes()) do
		if pack[name] then C.Claims.Postings(pack[name][id],take) end
	end
	return list
end
function FX.each(visit,pace)
	local seen = {}
	local function take(kind,id)
		local key = kind..":"..id
		if seen[key] then return end
		seen[key]=true
		local e = lookup(kind,id)
		if e then visit(e) end
	end
	for _,kind in ipairs({"npc","object"}) do
		for id in C.Checkpoint.Keys(C.Journal("book")[kind.."s"]) do take(kind,id); pace() end
		for _,pack in ipairs(C.Claims.Indexes()) do C.Claims.Postings(pack.members[kind],take,pace) end
	end
	for id in pairs(FX.packedMaps) do take("npc",id); pace() end
end
function FX.posting(name,id,pause)
	if not id then return end
	while true do
		local index = postings[name]
		local cached = index[id]
		if cached then return cached end
		local root,rev,pack = FX.personal,FX.revisions[name],C.Claims.Generation()
		local before = rev[id]
		local list = readPosting(name,id,pause)
		if root==FX.personal and rev==FX.revisions[name] and before==rev[id] and pack==C.Claims.Generation() then
			if #list>0 then index[id]=list return list end
			return
		end
	end
end
-- BookStore's entry reader; the postings read through the last one stay (a second run of BookStore,
-- dev-load's, reads the same kept store)
function FX.install(entry)
	lookup = entry
	if not FX.revisions then FX.resetPostings() end
end
function FX.projectMaps(e)
	for map in pairs(e.maps) do
		local extra = FX.extra[map] or {}
		local key = keyOf(e)
		if not extra[key] then
			FX.extra[map],extra[key] = extra,true
			invalidate("byMap",map)
		end
	end
end
-- Full counts are only requested by the zone browser.
FX.counts = FX.counts or { n = {}, marks = {}, none = 0, of = {}, due = {}, di = 0, unsure = {} }
local zc = FX.counts
function FX.resetCounts()
	zc = {n={},marks={},none=0,of={},due={},di=0,unsure={}}
	FX.counts,FX.zonesCaught = zc,false
end
function FX.recount(e)
	if zc.started and e and not zc.due[e] then zc.due[#zc.due+1],zc.due[e]=e,true end
end
local function uncount(key, c)
	for _, m in ipairs(c.maps) do
		zc.n[m] = zc.n[m] - 1
		if c.mark then zc.marks[m] = zc.marks[m] - 1 end
		if zc.n[m] == 0 then zc.n[m], zc.marks[m] = nil, nil end
	end
	if c.none then zc.none = zc.none - 1 end
	zc.of[key], zc.unsure[key] = nil, nil
end
-- e counted as it stands; whether any count changed
local function count(e)
	local key = keyOf(e)
	local was = zc.of[key]
	if was then uncount(key, was) end
	local kind = B.KindOf(e)
	if not kind or e.unseen and not e.claims and not next(e.maps) then return was ~= nil end
	local narrow, any, unsure = false, false, false
	for map in pairs(e.maps) do
		any = true
		local w = Fmt.wide(map)
		if w == nil then unsure = true end
		if not w then narrow = true end
	end
	local mark, rev
	if e.unseen then
		mark = B.NeedsVisit(kind)
	else
		-- Request a title only when it can change the mark.
		mark = #B.Gaps(e, nil) > 0
		if not mark and #B.Gaps(e, true) > 0 then
			mark, rev = #gapsOf(e) > 0, C.NpcRevision()
		end
	end
	local c = { maps = {}, mark = mark, none = not any and not Fmt.context(e), wide = unsure, rev = rev }
	for map in pairs(e.maps) do
		if not narrow or not isWide(map) then
			c.maps[#c.maps + 1] = map
			zc.n[map] = (zc.n[map] or 0) + 1
			zc.marks[map] = (zc.marks[map] or 0) + (mark and 1 or 0)
		end
	end
	if c.none then zc.none = zc.none + 1 end
	zc.of[key] = c
	if unsure or rev then zc.unsure[key] = true end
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
function FX.countWork(spent, pace, claimsDone)
	if zc.failed then return false end
	if not zc.started then
		zc.started=true
		zc.scan=coroutine.create(function()
			FX.each(count,pace)
			return true
		end)
	end
	if zc.scan then
		local ok, done = coroutine.resume(zc.scan)
		if not ok then
			C.Failed("zones", zc.scan, done)
			zc.scan, zc.failed, FX.zonesCaught = nil, true, true
			return true
		end
		if not done then return false end
		zc.scan=nil
	end
	local changed = countDue(spent)
	if not FX.zonesCaught and C.Ready() and claimsDone and zc.di >= #zc.due then
		FX.zonesCaught = true
		return true
	end
	return changed
end
function FX.counted() return zc.failed == true or (zc.started and not zc.scan and zc.di >= #zc.due) end
function FX.isZonesCaught() return FX.zonesCaught == true end
function FX.countProgress()
	if zc.scan then return 0, 0 end
	return zc.di, #zc.due
end
function FX.eachUnmapped(fn)
	for key, c in pairs(zc.of) do
		C.Checkpoint.Pace()
		if c.none then fn(key) end
	end
end
-- the counts as they stand: { n = { [map] = things }, marks = { [map] = things marked }, none = things
-- with no map on record }
function FX.zoneCounts(entryOf)
	local rev = C.NpcRevision()
	for key in pairs(zc.unsure) do
		local c = zc.of[key]
		if c.wide or c.rev ~= rev then FX.recount(entryOf(key)) end
	end
	countDue()
	return zc
end
-- entry e to be indexed again, in the background (and its answers to the needs asked again)
function FX.mark(e)
	FX.recount(e)
	FX.ans[e] = nil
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
function FX.itemArrived(id)
	local a = FX.arrived(FX.waitItem, id)
	local b = FX.indexItemArrived(id)
	return a or b
end
function FX.questArrived(id)
	return FX.arrived(FX.waitQuest, id)
end

-- what a thing is, in words a player searches by (the service field's besides its services)
FX.KIND_WORDS = { vendor = "Vendor", trainer = "Trainer", giver = "Quest giver" }
-- Only personal service text is stable. All tooltip, item, quest and
-- reference labels are resolved against the current client and packs.
function FX.serviceWords(e)
	local words = {}
	for _,what in ipairs(B.Services(e)) do words[#words+1]=serviceName(what) end
	for _,kind in ipairs({"vendor","trainer","giver"}) do
		if B.Holds(e,kind) then words[#words+1]=FX.KIND_WORDS[kind] end
	end
	if B.Fact(e,"repair") then words[#words+1]="Repairs" end
	return words
end

-- One forward record per address deduplicates all its inverse postings.
-- Readers recheck the current observation before displaying a historical hit.
function FX.project(e)
	local index = FX.personal
	local key = keyOf(e)
	local record = index.search[key] or {}
	local function post(name,id)
		local ids = record[name] or {}
		if ids[id] then return end
		ids[id],record[name] = true,ids
		local pages = index[name]
		local tail = pages[id] or {start=0}
		if #tail==POSTINGS then
			pages[id..":"..tail.start] = tail
			tail = {start=tail.start+POSTINGS}
		end
		tail[#tail+1] = key
		pages[id] = tail
		if C.Ready() then invalidate(name,id) end
	end
	for m in pairs(e.maps) do post("byMap",m) end
	if B.Holds(e,"trainer") then post("services","trainer") end
	for _,t in ipairs({e.offers,e.handins}) do
		for id in pairs(t) do post("byQuest",id) end
	end
	for _,p in ipairs(FX.PICKS) do
		if not p.sells and FX.answers(e,p)~="no" then post("services",p.key) end
	end
	local words = {}
	for _,text in ipairs(FX.serviceWords(e)) do words[text]=C.Find.Words(text) end
	record.words = words
	index.search[key] = record
end
-- entry e's fields as the game names them now; a name it has not sent is asked for, and the entry
-- waits for it (FX.waitItem, FX.waitQuest); Creatures publishes NPC changes by ID.
function FX.fields(e)
	local key = keyOf(e)
	local f = { name = {}, title = {}, service = FX.serviceWords(e), ware = {}, lesson = {}, drop = {}, gave = {}, quest = {}, zone = {} }
	local function item(id, into)
		local name = R.ItemName(id)
		if name then into[#into + 1] = name return end
		FX.waitItem[id] = FX.waitItem[id] or {}
		FX.waitItem[id][key] = e
		R.LoadItem(id)
	end
	if e.npc then
		f.name[1], f.title[1] = C.NpcFields(e.npc,e.claims)
		local b = C.Claims.BaselineNpc(e.npc)
		if b then
			f.name[1], f.title[1] = f.name[1] or b.name, f.title[1] or b.title
			for _,label in pairs(FX.serviceHints(e,b)) do f.service[#f.service+1] = label end
		end
	else
		f.name[1] = C.Claims.PackedName("object",e.object) or C.Claims.BaselineName("object",e.object) or nameOf(e)
	end
	local record = e.personal and FX.personal.search[key]
	f.postings = record and record.words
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

-- Only live changes and personal records need a mutable search entry.
function FX.searchable(e) return B.KindOf(e) ~= nil end
function FX.markNpcChanged(e)
	FX.recount(e)
	if FX.searchable(e) or FX.ans[e] ~= nil then
		FX.mark(e)
		FX.built = false
		return true
	end
end
FX.waitIndexItems = FX.waitIndexItems or {}
FX.marketOnly = FX.marketOnly or {}
local function liveName(id)
	local name = R.ItemName(id)
	FX.waitIndexItems[id] = not name or nil
	if not name then R.LoadItem(id) end
	return name
end
local function indexItemInto(ix, id)
	if type(id) ~= "number" or id <= 0 then return false end
	local key = "item:" .. id
	if ix.entries[key] and not FX.waitIndexItems[id] then return false end
	local name = Src.ItemName(id) or liveName(id)
	C.Find.Set(ix, key, { name = { name or "Item " .. id } })
	return name ~= nil
end
function FX.indexItems(items)
	for id in pairs(items) do
		FX.marketOnly[id] = nil
		if FX.namesDone then
			indexItemInto(FX.ix, id)
		elseif FX.namesJob then
			FX.pendingItems = FX.pendingItems or {}
			FX.pendingItems[id] = true
			FX.syncPending = true
		end
	end
end
function FX.indexItemArrived(id)
	if not FX.waitIndexItems[id] then return false end
	if FX.namesDone and FX.ix then
		return indexItemInto(FX.ix, id)
	else
		FX.pendingItems = FX.pendingItems or {}
		FX.pendingItems[id] = true
		FX.syncPending = true
	end
	return false
end
function FX.syncSpells()
	FX.spellRevision = (FX.spellRevision or 0)+1
	if FX.namesJob or FX.namesDone then
		FX.pendingSpells = true
		FX.syncPending = true
	end
end
function FX.syncMarket()
	if FX.namesJob or FX.namesDone then
		FX.pendingMarket = true
		if FX.namesDone then FX.syncPending = true end
	end
end
-- A scan may retire a listing. Only remove names supplied exclusively by the market.
local function marketItems(ix, pace, ids)
	local listed = Src.ListedItems(pace)
	for id in pairs(FX.marketOnly) do
		if not listed[id] then
			FX.marketOnly[id], FX.waitIndexItems[id] = nil, nil
			C.Find.Remove(ix, "item:" .. id)
		end
		pace()
	end
	for id in pairs(listed) do
		if not (ids and ids[id] or ix.entries["item:" .. id] or FX.pendingItems and FX.pendingItems[id]) then
			FX.marketOnly[id] = true
		end
		if ids then
			ids[id] = "witnessed"
		else
			indexItemInto(ix, id)
		end
		pace()
	end
end
local function hasPendingSync()
	return FX.pendingItems or FX.pendingSpells or FX.namesDone and FX.pendingMarket
end
local function runPendingSync(pace)
	local ix = FX.ix
	if not ix then return true end
	if FX.namesDone and FX.pendingMarket then
		FX.pendingMarket = nil
		marketItems(ix, pace)
	end
	if FX.pendingItems then
		local items = FX.pendingItems
		FX.pendingItems = nil
		for id in pairs(items) do
			indexItemInto(ix, id)
			pace()
		end
	end
	if FX.pendingSpells then
		-- only the spells whose witness changed since the index was built: those it held, those it holds now
		FX.pendingSpells = nil
		local recipes, was, now = C.Sources.Professions().Recipes or {}, FX.indexedWitnesses or {}, FX.witnessed()
		FX.indexedWitnesses = now
		for _, from in ipairs({ was, now }) do
			for spell in pairs(from) do
				if (was[spell] == nil) ~= (now[spell] == nil) then
					FX.indexSpell(spell)
					local r = recipes[spell]
					if now[spell] and r and r[1] then
						C.Find.Set(ix, "recipe:" .. spell, { name = { r[1] } })
					elseif not now[spell] then
						C.Find.Remove(ix, "recipe:" .. spell)
					end
				end
				pace()
			end
		end
	end
	return true
end
local function referenceName(kind, id)
	local name = C.Claims.BaselineName(kind, id)
	if name then return C.Claims.PackedName(kind, id) or name end
end
function FX.work(spent, pace, claimsDone)
	if spent() then return end
	if FX.searching() and not FX.namesDone and C.Ready() then
		if not FX.namesJob then
			FX.namesAt, FX.namesTotal = 0, 0
			FX.namesJob = coroutine.create(function()
				local ix = FX.ix
				local ids = C.Claims.ItemIds(pace)
				local loot = Src.Loot()
				if loot and loot.EachItem then
					loot.EachItem(function(id) ids[id] = "witnessed" end, pace)
				end
				for id in C.Checkpoint.Keys(C.Journal("book").items) do
					if type(id)=="number" then ids[id] = "witnessed" end
					pace()
				end
				marketItems(ix, pace, ids)
				local total = 0
				local witnessed = FX.witnessed()
				FX.indexedWitnesses = witnessed
				for _ in pairs(ids) do total = total + 1 end
				for _ in pairs(witnessed) do total = total + 1 end
				for _,kind in ipairs({"npc","object"}) do
					for _ in C.Checkpoint.Keys(C.Journal("book")[kind.."s"]) do total = total + 1 end
				end
				FX.namesTotal = total
				local function step() FX.namesAt = (FX.namesAt or 0) + 1 end
				C.Find.Catalogue(ids, C.Sources.Professions().Recipes or {}, Src.ItemNames(), pace, witnessed, ix, step, liveName)
				for _,kind in ipairs({"npc","object"}) do
					for id in C.Checkpoint.Keys(C.Journal("book")[kind.."s"]) do
						local e = lookup(kind,id)
						if e and FX.searchable(e) then C.Find.Set(ix,keyOf(e),FX.fields(e)) end
						step()
						pace()
					end
				end
				return ix
			end)
		end
		local start = debugprofilestop()
		local ok, ix = coroutine.resume(FX.namesJob)
		C.LoadLog.namesMS = (C.LoadLog.namesMS or 0) + debugprofilestop() - start
		if not ok then
			C.Failed("names", FX.namesJob, ix)
			FX.namesDone, FX.namesJob = true, nil
			return "frame"
		end
		if not ix then return end
		FX.namesDone, FX.namesJob = true, nil
		if FX.pendingMarket then FX.syncPending = true end
		if WC.StartupMark then WC.StartupMark("Item and recipe index ready") end
		-- Publish the complete index and repaint in a fresh frame.
		return "frame"
	end
	if not spent() and (FX.syncJob or FX.syncPending) then
		FX.syncJob = FX.syncJob or coroutine.create(function() return runPendingSync(pace) end)
		local ok, done = coroutine.resume(FX.syncJob)
		if not ok then
			C.Failed("sync", FX.syncJob, done)
			FX.syncJob = nil
			FX.syncPending = hasPendingSync() and true or nil
		elseif done then
			FX.syncJob = nil
			FX.syncPending = hasPendingSync() and true or nil
		end
	end
	local start = not FX.built and debugprofilestop()
	while FX.qh <= FX.qt and not spent() do
		local key = FX.q[FX.qh]
		FX.q[FX.qh] = nil
		FX.qh = FX.qh + 1
		local e = FX.dirty[key]
		FX.dirty[key] = nil
		-- Keep name-only reference hits when a journal entry leaves the local lists.
		if e and FX.searchable(e) then C.Find.Set(FX.ix, key, FX.fields(e))
		elseif e then
			local name = referenceName(e.npc and "npc" or "object", e.npc or e.object)
			if name then C.Find.Set(FX.ix, key, {name={name}}) else C.Find.Remove(FX.ix, key) end
		end
		if e then FX.answersOf(e) end

	end
	if start then C.LoadLog.entriesMS = (C.LoadLog.entriesMS or 0) + debugprofilestop() - start end
	local built = false
	if FX.qh > FX.qt and claimsDone and C.Ready() and (not FX.searching() or FX.namesDone) then
		FX.q, FX.qh, FX.qt = {}, 1, 0
		built = not FX.built
		FX.built = true
		if built then
			if WC.StartupMark then WC.StartupMark("Search index built") end
			return FX.searching()
		end
	end
end
function FX.isBuilt() return FX.built == true end
function FX.isNamesDone() return FX.namesDone == true end
function FX.indexProgress()
	if not FX.namesDone then return FX.namesAt or 0, FX.namesTotal or 0 end
	return FX.qh - 1, FX.qt
end
function FX.indexIdle()
	return (not FX.searching() or FX.namesDone) and FX.qh > FX.qt
		and not (FX.syncJob or hasPendingSync())
end
function FX.needsWork()
	return not FX.built or FX.qh <= FX.qt or FX.syncPending
end
function FX.resetForClaims(rebuild, schedule)
	if rebuild then
		FX.ix = C.Find.New()
		FX.waitIndexItems, FX.marketOnly, FX.pendingMarket, FX.syncJob, FX.syncPending = {}, {}, nil, nil, nil
		FX.subscribe(schedule)
		for s in pairs(FX.searches) do
			local text = s.want
			s.want = nil
			FX.search(text, s)
		end
		FX.namesDone, FX.namesJob, FX.built, FX.zonesCaught = nil, nil, false, false
		FX.packedMaps = {}
		FX.resetCounts()
	end
	FX.resetPostings()
	FX.extra = {}
end
function FX.unregisterSearch(s) if s then FX.searches[s] = nil end end
function FX.eachSearch(fn)
	for s in pairs(FX.searches) do if fn(s) then return true end end
end
function FX.entry(key) return FX.ix.entries[key] end
function FX.score(m, key, entry) return C.Find.Score(FX.ix, m, key, entry) end
function FX.match(text, pace, indexes, localized) return C.Find.Match(FX.ix, text, pace, indexes, localized) end

-- A live query subscribes to its catalogue. A changed posting can add, replace
-- or remove exactly one hit. A new query owns a separate result set.
FX.searches = setmetatable({},{__mode="k"})
function FX.subscribe(schedule)
	C.Find.Subscribe(FX.ix,function(key,e)
		for s in pairs(FX.searches) do
			local j = s.subscription
			if not j.pending[key] and (j.hits[key] or e and C.Find.Matches(e,j.qs)) then
				j.pending[key] = true
				if j.m then table.insert(j.m.keys,key) end
				s.job = j
				schedule()
			end
		end
	end)
end
function FX.search(text,s)
	s = s or FX
	text = (text or ""):match("^%s*(.-)%s*$")
	if text == s.want then return end
	s.pages = {}
	s.want = text
	local words = C.Find.Words(text)
	if #words == 0 then
		s.job,s.subscription,FX.searches[s] = nil,nil,nil
		s.hits,s.n,s.top,s.query = {},0,{},""
	else
		-- what the words match is asked in the job's first slice, never in the keypress
		if not FX.namesDone then FX.built=false end
		s.job = { text=text, qs=words, i=1, hits={}, rows={}, pending={}, n=0, heap={} }
		s.subscription,FX.searches[s] = s.job,true
	end
	return true
end
function FX.page(step,s)
	if s.job then return end
	if step > 0 then table.insert(s.pages, s.top[#s.top])
	else table.remove(s.pages) end
	FX.rerank(s)
end
function FX.rerank(s)
	s = s or FX
	if s.query == "" or s.job then return end
	local j = s.subscription
	if not j then return end
	j.rerank, j.rebuild, s.job = true, true, j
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
function FX.searching() return next(FX.searches)~=nil end
function FX.asked(s) return FX.searches[s or FX]~=nil end

local HONOR_CURRENCY = Constants.CurrencyConsts.HONOR_CURRENCY_ID

-- The browsable services: each a service, a vendor ware class or currency cost, or a fact of a
-- kind of thing (Book's B.FACTS: a vendor that repairs; a trainer of a kind the game gave,
-- C_Trainer.GetTrainerType, 0 general (class trainers, weapon masters), 2 a profession's, 3 a pet
-- trainer's; riding unmeasured). A need on a fact older records lack is never a dead end: a thing
-- of that kind whose fact is not known is "unchecked", listed under its own heading with what
-- would check it. Entries marked browseOnly stay in Browse -> Services and out of Home's
-- configurable Nearest grid (FX.HOME_PICKS).
FX.PICKS = {
	{ key = "vendor", icon = [[Interface\Icons\INV_Misc_Coin_01]], name = "Vendor", atlas = "crosshair_buy_32", of = "vendor" },
	{ key = "repair", icon = [[Interface\Icons\Trade_BlackSmithing]], name = "Repair", atlas = "crosshair_repairnpc_32", of = "vendor", fact = "repair", want = true, surface = "repair" },
	{ key = "mailbox", icon = [[Interface\Icons\INV_Letter_15]], name = "Mailbox", atlas = "Mailbox", services = { mailInfo = true } },
	{ key = "bank", icon = [[Interface\Icons\INV_Misc_Bag_10]], name = "Bank", atlas = "Banker", services = { banker = true, characterBanker = true, accountBanker = true } },
	{ key = "flight", icon = [[Interface\Icons\Ability_Mount_Wyvern_01]], name = "Flight master", atlas = "FlightMaster", services = { taxiNode = true } },
	{ key = "inn", icon = [[Interface\Icons\INV_Misc_Rune_01]], name = "Innkeeper", atlas = "Innkeeper", services = { binder = true } },
	{ key = "auction", icon = [[Interface\Icons\INV_Misc_Coin_02]], name = "Auctioneer", short = "Auction", atlas = "Auctioneer", services = { auctioneer = true } },
	{ key = "stable", icon = [[Interface\Icons\Ability_Hunter_BeastCall]], name = "Stable master", atlas = "StableMaster", services = { stableMaster = true } },
	{ key = "class", icon = [[Interface\Icons\INV_Misc_Book_09]], name = "Class and weapon trainers", short = "Class trainers", atlas = "crosshair_trainer_32", of = "trainer", fact = "trainerType", want = TRAINER.general },
	{ key = "profession", icon = [[Interface\Icons\Trade_Engineering]], name = "Profession trainers", atlas = "Profession", of = "trainer", fact = "trainerType", want = TRAINER.profession },
	{ key = "pet", icon = [[Interface\Icons\Ability_Hunter_BeastTaming]], name = "Pet trainers", atlas = "crosshair_trainer_32", of = "trainer", fact = "trainerType", want = TRAINER.pet },
	{ key = "riding", icon = [[Interface\Icons\Ability_Mount_RidingHorse]], name = "Riding trainers", short = "Riding", atlas = "crosshair_trainer_32", riding = true, surface = "trainer" },
	{ key = "reagent", icon = [[Interface\Icons\INV_Misc_Dust_02]], name = "Reagent vendor", short = "Reagents", atlas = "crosshair_buy_32", of = "vendor", sells = "reagent" },
	{ key = "general", icon = [[Interface\Icons\INV_Misc_Bag_07]], name = "General goods", short = "General goods", atlas = "crosshair_buy_32", of = "vendor", sells = "general" },
	{ key = "food", icon = [[Interface\Icons\INV_Drink_07]], name = "Food and drink", short = "Food & Drink", atlas = "crosshair_buy_32", of = "vendor", sells = "food" },
	{ key = "honor", currency = HONOR_CURRENCY, name = "Honor vendors", short = "Honor", atlas = "crosshair_buy_32", of = "vendor", sells = "honor" },
	{ key = "battlemaster", icon = [[Interface\Icons\Ability_DualWield]], name = "Battlemaster", atlas = "Battlemaster", services = { battleMaster = true }, browseOnly = true },
}
FX.DEFAULT_PICKS = { "vendor", "repair", "mailbox", "bank", "flight", "inn", "auction", "class", "profession", "stable" }
FX.HOME_PICKS = {}
local SURFACE_OF = { vendor = "merchant", trainer = "trainer" }
local picks, homePicks = {}, {}
for _, p in ipairs(FX.PICKS) do
	if not p.surface and p.of then p.surface = SURFACE_OF[p.of] end
	picks[p.key] = p
	if not p.browseOnly then
		FX.HOME_PICKS[#FX.HOME_PICKS + 1] = p
		homePicks[p.key] = p
	end
end
function FX.pick(k) return picks[k] end
function FX.pickIcon(p)
	return p.icon or (p.currency and R.CurrencyIcon(p.currency)) or Fmt.NO_ICON
end
function FX.HomePicks()
	local saved = HarvestChecklistDB and HarvestChecklistDB.homePicks
	local keys = (type(saved) == "table" and #saved == #FX.DEFAULT_PICKS) and saved or FX.DEFAULT_PICKS
	local out = {}
	for i, k in ipairs(keys) do
		out[i] = homePicks[k] or homePicks[FX.DEFAULT_PICKS[i]]
	end
	return out
end
function FX.SetHomePick(slot, key)
	if not homePicks[key] or slot < 1 or slot > #FX.DEFAULT_PICKS then return end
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
local function rowCostsCurrency(r, currencyID)
	if type(r) ~= "table" then return false end
	if r.currencies then
		for _, c in ipairs(Fmt.costsOf(r.currencies)) do
			if c[1] == currencyID and c[2] > 0 then return true end
		end
	end
	if r.costs then
		for _, c in ipairs(r.costs) do
			if c.currency == currencyID and (c.n or 0) > 0 then return true end
		end
	end
	return false
end
local function rowMatchesSells(r, kind)
	if kind == "honor" then return rowCostsCurrency(r, HONOR_CURRENCY) end
	local id = type(r) == "table" and (r.id or r.item) or r
	return itemMatchesSells(id, kind)
end
local function vendorSells(e, kind)
	local seen = false
	if e.vendor and e.vendor.rows then
		seen = true
		for _, r in ipairs(e.vendor.rows) do
			if rowMatchesSells(r, kind) then return "yes" end
		end
	end
	local cl = e.npc and C.Claims and C.Claims.Vendor and C.Claims.Vendor(e.npc)
	if cl and cl.rows then
		seen = true
		for _, r in ipairs(cl.rows) do
			if rowMatchesSells(r, kind) then return "yes" end
		end
	end
	return seen and "no" or "unchecked"
end
local function ridingTitle(title)
	return title and (title:match("Riding Instructor$") or title:match("Riding Trainer$") or title=="Mechanostrider Pilot")
end
-- whether e answers need p: "yes", "no", or "unchecked" (a thing of the need's kind whose fact no
-- record has said)
function FX.answers(e, p)
	if p.riding then return ridingTitle(Fmt.titleOf(e)) and "yes" or "no" end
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
	if v == nil then v = B.Claimed(e, p.fact) end
	if v == nil then return "unchecked" end
	return v == p.want and "yes" or "no"
end
-- QuestieDB Forever npcFlags. Missing bits give no evidence against a service.
local FLAGS = {vendor=4, flight=8, trainer=16, inn=128, bank=256, battlemaster=2048, auction=4096, stable=8192, repair=16384}
function FX.serviceMask(wanted)
	local mask = 0
	for _, p in ipairs(wanted) do
		mask = bit.bor(mask, p.riding and FLAGS.trainer or FLAGS[p.key] or 0)
	end
	return mask
end
function FX.serviceHints(e,b)
	local out = {}
	if not (b and b.npcFlags) then return out end
	for key, bit in pairs(FLAGS) do
		if math.floor(b.npcFlags / bit) % 2 == 1 then
			if key=="trainer" then
				if not B.Holds(e,key) then out.trainer = "Trainer" end
				if ridingTitle(b.title) and not Fmt.titleOf(e) then out.riding = "Riding trainer" end
			else
				local p = FX.pick(key)
				local known = p.fact and (B.Fact(e,p.fact)~=nil or B.Claimed(e,p.fact)~=nil)
				if not known and FX.answers(e,p)~="yes" then out[key] = p.name end
			end
		end
	end
	return out
end
-- Only riding can be identified from a title alone. All other answers
-- require a vendor, a trainer, or evidence of an offered window.
FX.ans = FX.ans or setmetatable({},{__mode="k"})
function FX.clearAnswers() wipe(FX.ans) end
function FX.answersOf(e, wanted)
	local a = FX.ans[e]
	if a then return a end
	a = {}
	local evidence = e.vendor or e.trainer ~= nil or next(e.windows) or e.gossip and next(e.gossip)
		or e.claims and next(e.claims.windows)
	for _,p in ipairs(wanted or FX.PICKS) do
		if evidence or p.riding then
			local answer = FX.answers(e,p)
			if answer~="no" then a[p.key]=answer end
		end
	end
	if not wanted or wanted == FX.PICKS then FX.ans[e] = a end
	return a
end
-- What verifies need p on an unverified NPC ("Open its shop", "Talk to it").
function FX.check(p)
	local f = p and p.fact and B.FACTS[p.fact]
	return p and (p.sells and "Open its shop" or f and f.check) or "Talk to it"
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

-- A trainer's kind (C_Trainer.GetTrainerType: 2 a profession trainer's): ours as a record said it,
-- else others'; nil when neither says
function FX.trainerKind(e)
	local k = B.Fact(e, "trainerType")
	if k == nil then k = B.Claimed(e, "trainerType") end
	return k
end
-- The professions a profession trainer teaches, by skill line: { [line] = "ours" | "theirs" }, ours
-- the lines of its lessons' spells (Compendium_Professions/Data.lua: each profession spell's line, from the
-- client's SkillLineAbility; an ID, never a name, so every trainer ever read says it), theirs the skill
-- line other players' lessons of it need (Claims' Trainer, the pack's lines). Only a trainer whose kind
-- is a profession trainer's teaches professions: a class trainer's Poisons or Cooking lessons are none
-- the profession lines a trainer's lessons (ours) are spells of, whatever its kind
function FX.lessonLines(e)
	local out, spells = {}, C.Sources.Professions().ProfessionSpells or {}
	for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
		local line = w.spell and spells[w.spell]
		if line then out[line] = "ours" end
	end
	return out
end
local EMPTY_PROF = {}
local profCache, profGen
function FX.professionsOf(e, gen)
	if FX.trainerKind(e) ~= TRAINER.profession then return EMPTY_PROF end
	gen = gen or C.Claims.Generation()
	if profGen ~= gen then profGen, profCache = gen, {} end
	local theirs
	if e.npc then
		theirs = profCache[e.npc]
		if theirs == nil then
			local t = C.Claims.Trainer(e.npc)
			if t and t.rows and t.rows[1] then
				theirs = {}
				for _, w in ipairs(t.rows) do
					if w.skill and not theirs[w.skill] then theirs[w.skill] = "theirs" end
				end
				if not next(theirs) then theirs = EMPTY_PROF end
			else
				theirs = EMPTY_PROF
			end
			profCache[e.npc] = theirs
		end
	else
		theirs = EMPTY_PROF
	end
	if not e.trainer then return theirs end
	local out = FX.lessonLines(e)
	for skill in pairs(theirs) do
		if not out[skill] then out[skill] = "theirs" end
	end
	return out
end
do
	local W = WC.Perf.Wrap
	FX.work, FX.search = W("Compendium find index", FX.work), W("Compendium find", FX.search)
end
