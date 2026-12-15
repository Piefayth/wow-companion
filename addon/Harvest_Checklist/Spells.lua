-- Read-only queries over the optional catalog and combat-log indexes from Sources.
-- Each call takes the current packs, so addon loads and replacements are visible immediately.
local C = HarvestChecklist or {}
HarvestChecklist = C
local S = C.Spells or {}
C.Spells = S

local kinds = { spell = 1, aura = 2, talent = 4, profession = 8, item = 16, class = 32 }
S.Kinds = kinds
local empty = {}
local recent = S._recent or empty
function S.SetRecent(ev)
	recent = ev or empty
	S._recent = recent
end

local function packs()
	local source = C.Sources and C.Sources.Spells and C.Sources.Spells() or empty
	local db, mine = source.shipped, source.mine
	if type(db) ~= "table" or db.schema ~= 1 or type(db.spells) ~= "table" then db = nil end
	if type(mine) ~= "table" or mine.schema ~= 1 or type(mine.byNpc) ~= "table" or type(mine.bySpell) ~= "table" then mine = nil end
	return db, mine
end

function S.HasAny()
	local db, mine = packs()
	return db ~= nil or mine ~= nil or next(recent) ~= nil
end

local function copy(values)
	local result = {}
	for i, v in ipairs(values or empty) do result[i] = v end
	return result
end

local function casters(mine, id)
	local out = {}
	for i, r in ipairs(mine and mine.bySpell[id] or empty) do
		local n = mine.byNpc[r[1]][id]
		out[i] = { npc = r[1], total = r[2], start = n[1], cast = n[2], aura = n[3] }
	end
	return out
end

-- A local-only ID has exactly the kinds its recorded events establish.
local function observedKinds(mine, id, rows)
	local cast, aura = false, false
	for _, r in ipairs(rows) do
		local n = mine.byNpc[r[1]][id]
		cast = cast or n[1] + n[2] > 0
		aura = aura or n[3] > 0
		if cast and aura then break end
	end
	return (cast and kinds.spell or 0) + (aura and kinds.aura or 0)
end

local function nameOf(id, raw)
	return raw and raw[1] or ("Spell #" .. id)
end

function S.Has(id)
	local db, mine = packs()
	return (db and db.spells[id] or mine and mine.bySpell[id]) ~= nil
end

-- Client names, effect flags and talent membership alone do not establish use.
function S.Observed(id)
	local _, mine = packs()
	return recent[id] ~= nil
		or mine and mine.bySpell[id] and observedKinds(mine, id, mine.bySpell[id]) > 0
end

function S.Name(id)
	local db = packs()
	local raw = db and db.spells[id]
	return raw and raw[1]
end

function S.Get(id)
	local db, mine = packs()
	local raw = db and db.spells[id]
	local rows = mine and mine.bySpell[id]
	if not raw and not rows then return nil end
	local record = { id = id, name = nameOf(id, raw), seen = rows ~= nil, casters = casters(mine, id),
		items = copy(db and db.itemsOf[id]) }
	if raw then
		if raw[2].school ~= nil then record.passive = false end
		for key, value in pairs(raw[2]) do
			record[key] = type(value) == "table" and copy(value) or value
		end
	else
		record.kinds = observedKinds(mine, id, rows)
	end
	return record
end

function S.CastersOf(id)
	local _, mine = packs()
	return casters(mine, id)
end

function S.ItemsOf(id)
	local db = packs()
	return copy(db and db.itemsOf[id])
end

function S.OfItem(id)
	local db = packs()
	return copy(db and db.items[id])
end

-- One link per talent/entry granting this spell. The ID prefix identifies the tree's table.
function S.TalentsOf(id)
	local db = packs()
	local out = {}
	for _, key in ipairs(db and db.talentsOf[id] or empty) do
		for _, link in ipairs(db.talents[key]) do
			if link.spell == id then
				out[#out + 1] = { talent = key, tree = link.tree, rank = link.rank,
					classId = link.classId, classMask = link.classMask, spell = id }
			end
		end
	end
	return out
end

function S.OfCreature(npc)
	local db, mine = packs()
	local out = {}
	for id, n in pairs(mine and mine.byNpc[npc] or empty) do
		local raw = db and db.spells[id]
		out[#out + 1] = { spell = id, name = nameOf(id, raw), start = n[1], cast = n[2], aura = n[3],
			total = n[1] + n[2] + n[3], isAura = n[3] > 0 or (raw ~= nil and bit.band(raw[2].kinds, kinds.aura) ~= 0) }
	end
	table.sort(out, function(a, b)
		if a.total == b.total then return a.spell < b.spell end
		return a.total > b.total
	end)
	return out
end

-- Visit the union once, with no client calls or allocation of detail records.
-- A browser can yield between visits and order the result under its own deadline.
function S.Each(visit)
	local db, mine = packs()
	local catalog = db and db.spells or empty
	local observed = mine and mine.bySpell or empty
	for id, raw in pairs(catalog) do
		local flags = observed[id] and observedKinds(mine, id, observed[id]) or 0
		visit(id, raw[1], flags==0 and raw[2].kinds or bit.bor(raw[2].kinds,flags), flags>0, raw[2].subtext)
	end
	for id, rows in pairs(observed) do
		if not catalog[id] and observedKinds(mine, id, rows) > 0 then visit(id, nameOf(id), observedKinds(mine, id, rows), true) end
	end
end

function S.ObservedNames(visit)
	local _,mine = packs()
	for id in pairs(mine and mine.bySpell or empty) do visit(id,S.Name(id) or C.Game.SpellName(id) or ("Spell #" .. id)) end
	for id in pairs(recent) do visit(id,S.Name(id) or C.Game.SpellName(id) or ("Spell #" .. id)) end
end

function S.Counts()
	local db, mine = packs()
	local base = db and db.counts or empty
	local n = { total = base.total or 0, spells = base.spells or 0, auras = base.auras or 0,
		talents = base.talents or 0, seen = 0 }
	for id, rows in pairs(mine and mine.bySpell or empty) do
		n.seen = n.seen + 1
		if not db or not db.spells[id] then
			local flags = observedKinds(mine, id, rows)
			n.total = n.total + 1
			if bit.band(flags, kinds.spell) ~= 0 then n.spells = n.spells + 1 end
			if bit.band(flags, kinds.aura) ~= 0 then n.auras = n.auras + 1 end
		end
	end
	n.monster = n.seen
	return n
end

return S
