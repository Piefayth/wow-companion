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
function M.spec(id,name,right,kinds,seen,subtext)
	return setmetatable({kind="door",spell=id,name=name,resolve=spellDetails,right=right,
		id=id,kinds=kinds,seen=seen,subtext=subtext}, FX.spellAddress)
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
		items[2] = { key = "empty", note = recent and H.size == 0 and "No spells observed this session."
			or "No matching spells. Change the filter or search." }
	end
end

-- Keep the sort across keystrokes. Publish complete arrays, one per
-- unfiltered chip and only the most recent search. Rows shared across
-- results are specs, never display slots.
local function before(a, b)
	if a.lower == b.lower then return a.id < b.id end
	return a.lower < b.lower
end
local function build(c, request)
	local pace = Store.pace
	-- The full browser directory grows in one allocation slice per frame.
	-- Live IDs and the independent search index remain available meanwhile.
	FX.collect(c,function() if Store.spent() then coroutine.yield("frame") end end)
	local text, filter = request.text, request.filter
	local needle, mask = C.Find.Lower(text), S.Kinds[filter]
	local source = request.source
	local items = { field(text) }
	local numeric = tonumber(needle)
	local order = {}
	for i=1,#c.rows+#c.extra do
		local r = c.rows[i] or c.extra[i-#c.rows]
		local live = c.live[r.id]
		local kinds = live and bit.bor(r.kinds,live.kinds) or r.kinds
		if (filter == "client" or c.verified[r.id] or live)
			and (not mask or bit.band(kinds, mask) ~= 0)
			and (not source or source == "monster" and (r.seen or live and live.seen)
				or S.Kinds[source] and bit.band(kinds, S.Kinds[source]) ~= 0) then
			r.lower = r.lower or C.Find.Lower(r.name)
			if needle=="" or r.lower:find(needle,1,true) or r.id==numeric then order[#order+1] = r end
		end
		if i % FX.SPELL_BATCH == 0 then request.at = i pace() end
	end
	local sort = WC.Sorting(order, before)
	while not WC.SortSome(sort, 400) do request.share = sort.share pace() end
	for i, r in ipairs(sort.out) do
		items[i+1] = r
		if i % 128 == 0 then pace() end
	end
	finish(items)
	C.BookList.stage(items,pace)
	-- Publish in a fresh frame so laying out the viewport has the full slice.
	coroutine.yield("frame")
	return function()
		request.items = items
		if text == "" then c.views[request.view] = items end
		Store.dirty("list")
	end
end
Store.loading.reader("spells", {
	words = "Finding spells",
	pending = function(ent)
		local q = M.request
		return ent.place.set == "spells" and q and Store.pending("spells") and q.source == ent.source and q.filter == (ent.filter or "all") and q.text == (ent.find or "")
	end,
	progress = function()
		local c = M.request.catalog
		-- Three phases: names, sort, membership.
		return #c.rows + c.total * (M.request.share or 0) + (M.request.at or 0), 3 * c.total
	end,
})

function M.list(ent)
	local filter, text = ent.filter or "all", ent.find or ""
	local view = filter .. ":" .. (ent.source or "")
	local chips = {
		{ key = "recent", name = "Recent " .. H.size, sample = "Recent " .. H.limit },
		{ key = "all", name = "Verified" }, { key = "spell", name = "Spells" }, { key = "aura", name = "Auras" },
		{ key = "client", name = "All client" },
	}
	local c = FX.spells()
	local items
	if filter == "recent" then
		M.request = nil
		items = recentRows(text)
		table.insert(items, 1, field(text))
		finish(items, true)
	else
		items = text == "" and c.views[view] or nil
		if items then M.request = nil else
			local q = M.request
			if not q or q.live ~= c.live or q.view ~= view or q.text ~= text or not q.items and not Store.pending("spells") then
				local last = q and q.view == view and q.text == text and (q.items or q.last)
				q = { catalog = c, live = c.live, view = view, source = ent.source, filter = filter, text = text, last = last }
				M.request = q
				Store.want("spells", "spells", Store.RANK.spells, function() return build(c, q) end, q, nil,
					function() return M.request == q and c == FX.spells() and q.live == c.live end)
				Store.wake()
			end
			items = q.items
		end
	end
	local held = M.request and M.request.last
	return { items = items or held or { field(text) }, waiting = not items, chips = chips, chip = filter,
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
	return observations(S.OfCreature(npc), H.RecentOfCreature(npc), H.byNpc[npc], "spell", function(id, right)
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
	section("cast-by", "Cast by", observations(block.casters, H.RecentCastersOf(id), H.evidence[id] and H.evidence[id].casters, "npc", caster))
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
	if C.Recipes[id] and FX.recipeWitness(id) then section("recipes", "Recipes", { Row.Door(Recipe.recipeRow(id)) }) end
	return out
end
