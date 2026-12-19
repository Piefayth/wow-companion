-- The catalogue and recent observations share destinations. Only a visible
-- spell needs its client data. History never changes the packed counts.
local C, Row = HarvestChecklist, WC.Row
local R, S, H, Fmt = C.Game, C.Spells, C.SpellRecent, C.BookFormat
local FX, Store, P, Recipe = C.BookIndex, C.BookStore, C.BookPlaces, C.BookRecipeModel
local M = WC.Kept("HarvestChecklist/BookSpellModel")
C.BookSpellModel = M

M.sources = { "Any", "Monster", "Class", "Talent", "Profession", "Item" }
local kinds = { "spell", "aura", "talent", "class", "profession", "item" }
local labels = { spell = "Spell", aura = "Aura", talent = "Talent", class = "Class", profession = "Profession", item = "Item" }
local function badges(flags)
	local words = {}
	for _, kind in ipairs(kinds) do
		if flags and bit.band(flags, S.Kinds[kind]) ~= 0 then words[#words + 1] = labels[kind] end
	end
	return table.concat(words, " · ")
end

local function spellDetails(r)
	r.dest, r.link, r.right = WC.Row.Place(P.spell(r.spell)), { spell = r.spell }, r.right or Fmt.join(nil, r.subtext, "#" .. r.spell)
	r.key = r.dest.place.key
	r.icon = R.SpellIcon(r.spell) or Fmt.NO_ICON
end
-- A catalogue row and a search match both need an address only when
-- shown or breaking a tie. Interning every address resizes Lua's string
-- table in one unsliceable step.
local spellAddress = { __index = function(r, k) if k == "key" then return "spell:" .. r.spell end end }

function M.spec(id,name,right,kinds,seen,subtext)
	return setmetatable({kind="door",spell=id,name=name,resolve=spellDetails,right=right,
		id=id,kinds=kinds,seen=seen,subtext=subtext}, spellAddress)
end
local function before(a, b)
	if a.lower == b.lower then return a.id < b.id end
	return a.lower < b.lower
end
local catalog
-- Spell packs can be replaced independently of the journal. The name pass
-- is shared by Home and the browser, started only on demand. Keep a dense
-- vector sorted once in before order, avoiding per-view sorts and client calls.
function M.catalogue()
	local src = C.Sources.Spells() or {}
	local c = catalog
	local rev = FX.spellRev()
	if not c or c.db ~= src.shipped or c.mine ~= src.mine or c.spellRevision ~= rev or c.book ~= C.Journal("book") then
		c = { spellRevision = rev, db = src.shipped, mine = src.mine, book = C.Journal("book"), total = src.shipped and src.shipped.counts and src.shipped.counts.total or 0, rows = {} }
		catalog = c
	end
	local rev = H.Revision()
	if not c.live or c.revision ~= rev then
		c.live, c.extra, c.views, c.revision = {}, {}, {}, rev
		c.liveAdded = nil
		c.searches = setmetatable({},{__mode="v"})
		c.count = c.base
		for id, v in pairs(H.Evidence()) do
			c.live[id] = {kinds=v.kinds, seen=v.seen}
			if not S.Has(id) then
				local name = R.SpellName(id) or ("Spell #" .. id)
				local r = M.spec(id,name,nil,v.kinds)
				r.lower = C.Find.Lower(name)
				c.extra[#c.extra+1] = r
			end
			if c.count and not c.verified[id] then c.count = c.count + 1 end
		end
		if #c.extra > 1 then table.sort(c.extra, before) end
	end
	return c
end
-- Check the clock between batches of cheap name comparisons.
local SPELL_BATCH = 64
local function collect(c, pace)
	if c.ready then return end
	if not c.read then
		c.read = coroutine.create(function()
			local verified, n = {}, 0
			C.Spells.Each(function(id, name, kinds, seen, subtext)
				if seen or FX.witnessOf(id) then
					if seen then FX.indexSpell(id) end
					verified[id], n = true, n + 1
				end
				local rows = c.rows
				local r = M.spec(id,name,nil,kinds,seen,subtext)
				r.lower = C.Find.Lower(name)
				rows[#rows + 1] = r
				if #rows % SPELL_BATCH == 0 then coroutine.yield() end
			end)
			local sort = WC.Sorting(c.rows, before)
			while not WC.SortSome(sort, 400) do
				c.sortShare = sort.share
				coroutine.yield()
			end
			c.rows = sort.out
			local vrows = {}
			for i = 1, #c.rows do
				local r = c.rows[i]
				if verified[r.id] then vrows[#vrows + 1] = r end
				if i % 512 == 0 then coroutine.yield() end
			end
			c.verifiedRows = vrows
			c.verified, c.base, c.count, c.total, c.sortShare = verified, n, n, #c.rows, 1
			for id in pairs(c.live) do if not verified[id] then c.count = c.count + 1 end end
			return true
		end)
	end
	while not c.ready do
		local ok, done = coroutine.resume(c.read)
		if not ok then local co = c.read; c.read = nil; error(WC.Stacked(co, done), 0) end
		c.ready = done
		if c.ready then c.read = nil else pace() end
	end
end
local function liveAdded(c)
	if c.liveAdded then return c.liveAdded end
	local added = {}
	for i = 1, #c.extra do added[i] = c.extra[i] end
	local need
	for id in pairs(c.live) do
		if not c.verified[id] and S.Has(id) then
			need = need or {}
			need[id] = true
		end
	end
	if need then
		for i = 1, #c.rows do
			local r = c.rows[i]
			if need[r.id] then added[#added + 1] = r end
		end
	end
	if #added > 1 then table.sort(added, before) end
	c.liveAdded = added
	return added
end

function M.row(id, name, right, source)
	local r = { spell = id, name = name or P.spellName(id), right = right }
	spellDetails(r)
	if source then r.key = r.key .. "/" .. source end
	return Row.Door(r)
end

local function recentRows(text)
	local needle = C.Find.Lower(text)
	local rows = {}
	for _, v in ipairs(H.Recent()) do
		local name = P.spellName(v.spell)
		local who = v.name or v.npc and C.NpcName(v.npc)
		if needle == "" or C.Find.Lower(name):find(needle, 1, true) or tostring(v.spell) == needle
			or who and C.Find.Lower(who):find(needle, 1, true) then
			rows[#rows + 1] = M.row(v.spell, name, Fmt.join(nil, v.kind, who), v.sourceKey)
		end
	end
	return rows
end

local function field(text)
	return Row.Field{ key = "spells:find", name = text ~= "" and text or "Search spells", placeholder = text == "",
		asked = text ~= "", widget = { type = "search" } }
end

local function finish(items, recent)
	items.count = #items - 1
	if items.count == 0 then
		items[2] = { key = "empty", note = recent and H.Count() == 0 and "No spells observed this session."
			or "No matching spells. Change the filter or search." }
	end
end

-- Share pre-sorted spell rows across views. Each query filters in order without re-sorting.
local function build(c, request, job)
	local pace = Store.pace
	collect(c, pace)
	local text, filter = request.text, request.filter
	local needle, mask = C.Find.Lower(text), S.Kinds[filter]
	local source = request.source
	local sourceMask = source and source ~= "monster" and S.Kinds[source] or nil
	local monsterOnly = source == "monster"
	local items = { field(text) }
	local numeric = tonumber(needle)
	local primary = filter == "client" and c.rows or c.verifiedRows
	local extra = filter == "client" and c.extra or liveAdded(c)
	local liveMap = c.live
	local out = 1
	local fastAll = needle == "" and not mask and not source
	local ni, nj = #primary, #extra
	if fastAll then
		local i = 1
		for j = 1, nj do
			local ex = extra[j]
			local lo, hi = i, ni + 1
			while lo < hi do
				local mid = math.floor((lo + hi) * 0.5)
				if before(primary[mid], ex) then lo = mid + 1 else hi = mid end
			end
			for k = i, lo - 1 do
				out = out + 1
				items[out] = primary[k]
				if k % 4096 == 0 then request.at = out; pace() end
			end
			out = out + 1
			items[out] = ex
			i = lo
		end
		for k = i, ni do
			out = out + 1
			items[out] = primary[k]
			if k % 4096 == 0 then request.at = out; pace() end
		end
	else
		local i, j, step = 1, 1, 0
		while i <= ni or j <= nj do
			local r
			if j > nj or (i <= ni and before(primary[i], extra[j])) then
				r = primary[i]; i = i + 1
			else
				r = extra[j]; j = j + 1
			end
			local live = liveMap[r.id]
			local kinds = live and bit.bor(r.kinds, live.kinds) or r.kinds
			if (not mask or bit.band(kinds, mask) ~= 0)
				and (not source or (monsterOnly and (r.seen or live and live.seen))
					or (sourceMask and bit.band(kinds, sourceMask) ~= 0))
				and (needle == "" or r.lower:find(needle, 1, true) or r.id == numeric) then
				out = out + 1
				items[out] = r
			end
			step = step + 1
			if step % 256 == 0 then request.at = step; pace() end
		end
	end
	finish(items)
	if not (job and job.inline) then
		Store.eachAsker(request.slot, function(who)
			if type(who)=="table" and who.stage then who.stage(items,pace,who) end
		end)
	end
	return function(askers)
		request.items = items
		if not (job and job.inline) then
			for who in pairs(askers) do
				if type(who)=="table" and who.spell==request and who.notify then who.notify("list") end
			end
		end
	end
end
Store.registerLoader("spells", {
	words = "Finding spells",
	forPlace = function(ent) return ent.place.set == "spells" end,
	pending = function(ent,reader)
		local q = reader.spell
		return ent.place.set=="spells" and q and Store.pending(q.slot)
	end,
	progress = function(_,_,reader)
		local q = reader.spell
		local c = q.catalog
		-- Three phases: names, catalog sort, view filter.
		return #c.rows + c.total * (c.sortShare or 0) + (q.at or 0), 3 * c.total
	end,
})

function M.list(ent)
	local filter, text = ent.filter or "all", ent.find or ""
	local view = filter .. ":" .. (ent.source or "")
	local chips = {
		{ key = "recent", name = "Recent " .. H.Count(), sample = "Recent " .. H.limit },
		{ key = "all", name = "Verified" }, { key = "spell", name = "Spells" }, { key = "aura", name = "Auras" },
		{ key = "client", name = "All client" },
	}
	local reader = Store.reader()
	local c = M.catalogue()
	local items,held
	if filter == "recent" then
		items = recentRows(text)
		table.insert(items, 1, field(text))
		finish(items, true)
	else
		local views = text=="" and c.views or c.searches
		local key = view..":"..text
		local q = views[key]
		if not q then
			q = {catalog=c,live=c.live,source=ent.source,filter=filter,text=text,slot="spells:"..key}
			views[key] = q
		end
		if reader then
			local last = reader.spell
			if last and last.items then reader.lastSpells = last.items end
			reader.spell, held = q, reader.lastSpells
		end
		items = not q.failed and q.items or nil
		if not q.failed and not items then
			local job = Store.reuse(reader, q.slot, Store.RANK.spells, q)
			if not job then
				job = Store.want(reader,q.slot,Store.RANK.spells,function() return build(c,q,job) end,q,nil,
					function() return c==M.catalogue() and q.live==c.live end)
				job.label = q.slot
				job.onError = function(err)
					q.failed = tostring(err)
					if not job.inline then
						for who in pairs(job.askers) do
							if type(who)=="table" and who.spell==q and who.notify then who.notify("list") end
						end
					end
				end
			end
			if c.ready and Store.sliceLeft() then
				Store.step(q.slot)
				items = q.items
			end
			if not items and not q.failed then Store.wake() end
		end
		if q.failed then
			return { items = { field(text), { key = "error", note = "This page could not be calculated." } },
				chips = chips, chip = filter, clear = text ~= "", failed = true }
		end
	end
	local shown = items
	if not shown then
		if held and #held > 0 then
			if held[1] and held[1].kind == "field" then
				held[1].name = text ~= "" and text or "Search spells"
				held[1].placeholder, held[1].asked = text == "", text ~= ""
			end
			shown = held
		else
			shown = { field(text), { key = "pending", kind = "fact", name = Fmt.PENDING or "…", quiet = true } }
		end
	end
	return { items = shown, waiting = not items, chips = chips, chip = filter,
		clear = text ~= "", count = items and items.count }
end

-- Counts are combat-log events. A start need not succeed and a live
-- observation may be the very same cast, so neither inflates cast counts.
local function observations(packed, live, session, key, row)
	local out, seen = {}, {}
	local function add(id, p, v)
		local words = {}
		if p then
			if p.start > 0 then words[#words + 1] = Fmt.plural(p.start, "start", "starts") end
			if p.cast > 0 then words[#words + 1] = Fmt.plural(p.cast, "cast", "casts") end
			if p.aura > 0 then words[#words + 1] = Fmt.plural(p.aura, "aura", "auras") end
		end
		if v then words[#words + 1] = "Recent " .. v.kind
		elseif session and session[id] then words[#words + 1] = "This session" end
		out[#out + 1] = row(id, table.concat(words, " · "), v)
	end
	for _, p in ipairs(packed) do seen[p[key]] = p end
	for _, v in ipairs(live) do
		local id = v[key]
		if id then add(id, seen[id], v) seen[id] = false end
	end
	for _, p in ipairs(packed) do if seen[p[key]] then add(p[key], p) end end
	for id in pairs(session or {}) do if seen[id] == nil then add(id) end end
	return out
end
function M.ofCreature(npc)
	return observations(S.OfCreature(npc), H.RecentOfCreature(npc), H.OfNpc(npc), "spell", function(id, right)
		return M.row(id, nil, right)
	end)
end
local function caster(id, right, v)
	local key = "npc:" .. id
	local row = P.claimThingRow({ npc = id }, right)
	row.key, row.dest = key, WC.Row.Place(P.thing(key))
	row.name = v and v.name or P.thingName(key)
	return Row.Door(row)
end

function M.tip(id)
	local packed, info = S.Get(id) or {}, R.SpellInfo(id) or {}
	local name = P.spellName(id, info, packed)
	local lines = { { left = name }, icon = info.iconID or R.SpellIcon(id) or Fmt.NO_ICON,
		kind = Fmt.join(nil, "#" .. id, packed.subtext, badges(packed.kinds)) }
	if not FX.spellSeen(id) then lines[#lines+1] = {left="Game data only"} end
	R.LoadSpell(id)
	local tip = R.SpellTip(id)
	if #tip > 1 then
		for i = 2, #tip do lines[#lines + 1] = tip[i] end
		return lines
	end
	local function fact(label, value)
		if value and value ~= "" then lines[#lines + 1] = { left = label, right = value } end
	end
	if packed.school then fact("School", R.SpellSchool(packed.school) or tostring(packed.school)) end
	local cast = info.castTime
	fact("Cast", packed.passive and "Passive" or cast and cast > 0 and (cast / 1000 .. " s"))
	if info.maxRange and info.maxRange > 0 then
		local min = info.minRange
		fact("Range", (min and min > 0 and (min .. "–") or "") .. info.maxRange .. " yd")
	end
	if packed.cdMs then fact("Cooldown", packed.cdMs / 1000 .. " s") end
	fact("Cost", table.concat(R.SpellCosts(id), ", "))
	local description = R.SpellDescription(id)
	if description then lines[#lines + 1] = { left = description } end
	return lines
end

function M.sections(id,block)
	block = block or Store.block(P.spell(id))
	local out = { { part = "summary", label = "Summary", rows = { Row.Block{ key = "spell:tip", note = "", tip = M.tip(id) } } } }
	local function section(part, label, rows)
		if #rows > 0 then out[#out + 1] = { part = part, label = label, right = tostring(#rows), rows = rows } end
	end
	local ev = H.EvidenceOf(id)
	section("cast-by", "Cast by", observations(block.casters, H.RecentCastersOf(id), ev and ev.casters, "npc", caster))
	local items, talents = {}, {}
	for _, item in ipairs(block.items) do
		if Store.itemSeen(item) then items[#items + 1] = Row.Door(P.itemRow(item)) end
	end
	section("items", "Items", items)
	for _, t in ipairs(block.talents) do
		local classes = {}
		local mask, class = t.classMask or (t.classId and 2 ^ (t.classId - 1)) or 0, 1
		while mask > 0 do
			if mask % 2 == 1 then classes[#classes + 1] = R.ClassName(class) or "Class " .. class end
			mask, class = math.floor(mask / 2), class + 1
		end
		talents[#talents + 1] = Row.Fact{ key = t.talent, name = #classes > 0 and table.concat(classes, ", ") or "Talent",
			right = t.rank and "Rank " .. t.rank or "" }
	end
	section("talents", "Talents", talents)
	section("taught-by", "Taught by", Recipe.teacherSections(id)[1].rows)
	local recipes = C.Sources.Professions().Recipes
	if recipes and recipes[id] and FX.witnessOf(id) then section("recipes", "Recipes", { Row.Door(Recipe.recipeRow(id)) }) end
	return out
end
