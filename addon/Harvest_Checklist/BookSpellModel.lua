-- The catalogue and recent observations share destinations. Only a visible
-- spell needs its client data. History never changes the packed counts.
local C, Row = HarvestChecklist, WC.Row
local R, S, H, Fmt = C.Game, C.Spells, C.SpellRecent, C.BookFormat
local FX, Store, P, Recipe = C.BookIndex, C.BookStore, C.BookPlaces, C.BookRecipeModel
local M = WC.Kept("HarvestChecklist/BookSpellModel")
C.BookSpellModel = M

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
	r.go, r.link, r.right = P.spell(r.spell), { spell = r.spell }, r.right or "#" .. r.spell
	r.key = r.go.key
	r.icon = R.SpellIcon(r.spell) or Fmt.NO_ICON
end
function M.spec(id, name, right)
	return setmetatable(Row.Door{ spell = id, name = name, resolve = spellDetails, right = right }, FX.spellAddress)
end
function M.row(id, name, right, source)
	local r = { spell = id, name = name or P.spellName(id), right = right }
	spellDetails(r)
	if source then r.key = r.key .. "/" .. source end
	return Row.Door(r)
end

local function recentRows(text, filter)
	local needle = C.Find.Lower(text)
	local rows, used = {}, {}
	for _, v in ipairs(H.Recent()) do
		local id = v.spell
		local matches = filter == "all" or filter == "monster" and v.npc
			or filter == "spell" and v.kind == "cast" or filter == "aura" and v.kind ~= "cast"
		if filter == "recent" or matches and not used[id] then
			local name = P.spellName(id)
			local who = v.name or v.npc and C.NpcName(v.npc)
			if needle == "" or C.Find.Lower(name):find(needle, 1, true) or tostring(id) == needle
				or who and C.Find.Lower(who):find(needle, 1, true) then
				used[id] = true
				rows[#rows + 1] = M.row(id, name, Fmt.join({ v.kind, who }), filter == "recent" and v.sourceKey)
			end
		end
	end
	return rows, used
end

local function field(text)
	return Row.Field{ key = "spells:find", name = text ~= "" and text or "Search spells", placeholder = text == "",
		asked = text ~= "", widget = { type = "search" } }
end

-- Keep the sort across keystrokes. Publish complete arrays, one per
-- unfiltered chip and only the most recent search. Rows shared across
-- results are specs, never display slots.
local function build(c, request)
	local function pace()
		if debugprofilestop() >= M.stop then coroutine.yield() end
	end
	FX.collect(c, pace)
	if not c.sorted then
		if not c.sort then
			-- Home can read the index during any merge pass.
			local order = {}
			for i, r in ipairs(c.rows) do
				order[i] = r
				if i % FX.SPELL_BATCH == 0 then pace() end
			end
			local function before(a, b)
				if a.lower == b.lower then return a.id < b.id end
				return a.lower < b.lower
			end
			c.sort = WC.Sorting(order, before)
		end
		-- Same merge quantum as BookMarket.
		while not WC.SortSome(c.sort, 400) do pace() end
		c.sorted, c.sort = c.sort.out, nil
	end
	local text, filter = request.text, request.filter
	local needle, mask = C.Find.Lower(text), S.Kinds[filter]
	local items = { field(text) }
	local numeric = tonumber(needle)
	-- The same combinations of kind bits recur throughout the catalogue.
	local matches = {}
	for i, r in ipairs(c.sorted) do
		if mask and matches[r.kinds] == nil then matches[r.kinds] = bit.band(r.kinds, mask) ~= 0 end
		if (filter == "all" or filter == "monster" and r.seen or matches[r.kinds])
			and (needle == "" or r.lower:find(needle, 1, true) or r.id == numeric) then
			r.spec = r.spec or M.spec(r.id, r.name)
			items[#items + 1] = r.spec
		end
		if i % FX.SPELL_BATCH == 0 then request.at = i pace() end
	end
	Row.Slots(items, pace)
	-- The viewport gets the next frame to itself.
	coroutine.yield()
	request.items = items
	if text == "" then c.views[filter] = items end
	return true
end
function M.work(stop)
	-- The catalogue, journal work and the visible page share this frame.
	M.stop = math.min(stop, WC.Slice() + WC.SLICE / 3)
	if debugprofilestop() >= M.stop then return false end
	return M.request.run()
end
M.run = M.run or function(stop) return M.work(stop) end
Store.loading.reader("spells", {
	words = "Finding spells",
	pending = function(ent)
		local q = M.request
		return ent.place.set == "spells" and q and not q.items and q.filter == (ent.filter or "all") and q.text == (ent.find or "")
	end,
	progress = function()
		local c = M.request.catalog
		-- Three phases: names, sort, membership.
		return #c.rows + c.total * (c.sorted and 1 or c.sort and c.sort.share or 0) + (M.request.at or 0), 3 * c.total
	end,
})

function M.list(ent)
	local filter, text = ent.filter or "all", ent.find or ""
	local chips = {
		{ key = "recent", name = "Recent " .. H.size, sample = "Recent " .. H.limit },
		{ key = "all", name = "All" }, { key = "spell", name = "Spells" }, { key = "aura", name = "Auras" },
		{ key = "talent", name = "Talents" }, { key = "monster", name = "Monster" },
		{ key = "class", name = "Class" }, { key = "profession", name = "Profession" }, { key = "item", name = "Item" },
	}
	local c = FX.spells()
	local items
	if filter == "recent" or c.total == 0 then
		items = recentRows(text, filter)
		table.insert(items, 1, field(text))
	else
		items = text == "" and c.views[filter] or nil
		if not items then
			local q = M.request
			if not q or q.catalog ~= c or q.filter ~= filter or q.text ~= text then
				q = { catalog = c, filter = filter, text = text }
				q.run = coroutine.wrap(function() return build(c, q) end)
				M.request = q
				WC.Background(M.run, nil, true, true)
			end
			items = q.items
		end
		if items and filter == "monster" then
			local live, used = recentRows(text, filter)
			table.insert(live, 1, items[1])
			for i = 2, #items do
				if not used[items[i].spell] then live[#live + 1] = items[i] end
			end
			items = live
		end
	end
	return { items = items or { field(text) }, waiting = not items, chips = chips, chip = filter,
		clear = text ~= "", count = items and #items - 1 }
end

-- Counts are combat-log events. A start need not succeed and a live
-- observation may be the very same cast, so neither inflates cast counts.
local function observations(packed, live, key, row)
	local out, seen = {}, {}
	local function add(id, p, v)
		local words = {}
		if p then
			if p.start > 0 then words[#words + 1] = Fmt.plural(p.start, "start", "starts") end
			if p.cast > 0 then words[#words + 1] = Fmt.plural(p.cast, "cast", "casts") end
			if p.aura > 0 then words[#words + 1] = Fmt.plural(p.aura, "aura", "auras") end
		end
		if v then words[#words + 1] = "Recent " .. v.kind end
		out[#out + 1] = row(id, table.concat(words, " · "), v)
	end
	for _, p in ipairs(packed) do seen[p[key]] = p end
	for _, v in ipairs(live) do
		local id = v[key]
		if id then add(id, seen[id], v) seen[id] = nil end
	end
	for _, p in ipairs(packed) do if seen[p[key]] then add(p[key], p) end end
	return out
end
function M.ofCreature(npc)
	return observations(S.OfCreature(npc), H.RecentOfCreature(npc), "spell", function(id, right)
		return M.row(id, nil, right)
	end)
end
local function caster(id, right, v)
	local key = "npc:" .. id
	return Row.Door{ key = key, name = v and v.name or P.thingName(key), right = right, go = P.thing(key) }
end

function M.tip(id)
	local packed, info = S.Get(id) or {}, R.SpellInfo(id) or {}
	local name = P.spellName(id, info, packed)
	local lines = { { left = name }, icon = info.iconID or R.SpellIcon(id) or Fmt.NO_ICON,
		kind = Fmt.join({ "#" .. id, packed.subtext, badges(packed.kinds) }) }
	local function fact(label, value)
		if value and value ~= "" then lines[#lines + 1] = { left = label, right = value } end
	end
	if packed.school then fact("School", R.SpellSchool(packed.school) or tostring(packed.school)) end
	local cast = info.castTime
	fact("Cast", packed.passive and "Passive" or cast == 0 and "Instant" or cast and (cast / 1000 .. " s"))
	if info.maxRange and info.maxRange > 0 then
		local min = info.minRange
		fact("Range", (min and min > 0 and (min .. "–") or "") .. info.maxRange .. " yd")
	end
	if packed.cdMs then fact("Cooldown", packed.cdMs / 1000 .. " s") end
	fact("Cost", table.concat(R.SpellCosts(id), ", "))
	local description = R.SpellDescription(id)
	local tip = R.SpellTip(id)
	local said = false
	for _, line in ipairs(tip) do
		if line.left ~= name then lines[#lines + 1] = line end
		if line.left == description then said = true end
	end
	if description and not said then lines[#lines + 1] = { left = description } end
	return lines
end

function M.sections(id)
	local out = { { label = "Summary", rows = { Row.Block{ key = "spell:tip", note = "", tip = M.tip(id) } } } }
	local function section(label, rows)
		if #rows > 0 then out[#out + 1] = { label = label, right = tostring(#rows), rows = rows } end
	end
	section("Cast by", observations(S.CastersOf(id), H.RecentCastersOf(id), "npc", caster))
	local items, talents = {}, {}
	for _, item in ipairs(S.ItemsOf(id)) do items[#items + 1] = Row.Door(P.itemRow(item)) end
	section("Items", items)
	for _, t in ipairs(S.TalentsOf(id)) do
		local classes = {}
		local mask, class = t.classMask or (t.classId and 2 ^ (t.classId - 1)) or 0, 1
		while mask > 0 do
			if mask % 2 == 1 then classes[#classes + 1] = R.ClassName(class) or "Class " .. class end
			mask, class = math.floor(mask / 2), class + 1
		end
		talents[#talents + 1] = Row.Fact{ key = t.talent, name = #classes > 0 and table.concat(classes, ", ") or t.talent,
			right = Fmt.join({ t.tree and "Tree " .. t.tree, t.rank and "Rank " .. t.rank }) }
	end
	section("Talents", talents)
	section("Taught by", Recipe.teacherSections(id)[1].rows)
	if C.Recipes[id] then section("Recipes", { Row.Door(Recipe.recipeRow(id)) }) end
	return out
end
