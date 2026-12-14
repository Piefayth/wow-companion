-- Harvest's rules, with no game calls (property-tested: python -I tools/guard.py tools/test_harvest.py):
-- what became of each corpse, which loot windows are new, containers that pay with no
-- window, the character's state as what changed, and a record's journal line. The game files
-- read the game, hand what they read to these, and every record made here goes out through
-- `emit`.
--
-- A corpse. A kill starts a life of its GUID, numbered k (the journal's lines of one
-- corpse carry it; the GUID itself is never written). Its result is said once known:
--   lootable  the game said it holds loot for us (by read), or we opened it (by open)
--   empty     the game said it holds none, it was not another player's, and we were
--             alone at the kill and at the reading: in a group it may be someone else's
--   tagged    it holds none for us and was another player's
--   unknown   the life ended first: kept KEEP seconds (by expire)
-- A GUID names one life: a creature killed never lives again under it (plan.md m3; the four
-- "back" lines schemas 4 to 9 wrote were each in its kill's own second, UnitIsDead still
-- false as the kill arrived, so seeing one alive says nothing of its corpse).
-- The game is asked once: the first reading it answers decides (by read), and a life
-- kept through a reload is not asked again, since a corpse that has gone reads as
-- holding nothing. A corpse skinned unopened held nothing for us (by skin: it is
-- skinnable only once nothing is left on it). Opening one already called empty or
-- tagged says lootable again: the last line of a k is its result.
--
-- A loot window's source is recorded once per life and kind of window; a stack of
-- containers shares one GUID, so an opening is told by how many are left, and a gathering's
-- strikes of one node by their casts (each its own successful cast, its cast GUID: a vein gives
-- several). A window again of the same is counted, not recorded (M.Window returns how many).
--
-- A kill is ours when PARTY_KILL names the player or the pet as its killer (M.Kill). A corpse
-- whose loot window opens for us (a creature's, no cast: "kill") that no kill of ours names was
-- killed by someone else whose kill gives us its loot (a group's member, a blow not ours): it is a
-- kill too, made at the loot (late), as DropTables makes it (the Fable audit's 12), its time the
-- loot's.
local M = {}
Harvest.Model = M

-- Hash the exact wire bytes, including deferred lines. The multiply fits
-- exactly in a Lua double. Feed each closed chunk into its predecessor.
function M.Digest(text, sum, pause)
	sum = sum or 1
	local byte = string.byte
	for first = 1, #text, 4096 do
		for i = first, math.min(first + 4095, #text) do
			sum = (sum * 65599 + byte(text,i)) % 4294967291
		end
		if pause then pause(math.min(first + 4095, #text)) end
	end
	return sum
end

function M.Commit(manifest, seq, size, digest)
	local root = M.Digest(seq..":"..size..":"..digest..";",manifest.root)
	manifest.roots[seq], manifest.root, manifest.cut = root, root, seq
	manifest.bytes = manifest.bytes + size
end

M.KEEP = 1800 -- seconds a GUID is remembered

function M.new(store, emit)
	store.lives = store.lives or {}
	store.k = store.k or 0
	for _, l in pairs(store.lives) do l.asked = true end
	return { store = store, emit = emit, pend = {} }
end

local function settle(m, l, result, by)
	local was = l.result
	l.result = result
	m.emit({ kind = "corpse", k = l.k, npc = l.npc, result = result, was = was, by = by, tap = l.denied })
end

-- a life over: its corpse, never resolved, is unknown
local function over(m, guid, by)
	local l = m.store.lives[guid]
	if l.k and not l.result then settle(m, l, "unknown", by) end
	m.store.lives[guid] = nil
end

-- the life of this GUID now, nil when none or kept too long
local function life(m, guid, now)
	local l = m.store.lives[guid]
	if l and now - l.t >= M.KEEP then over(m, guid, "expire") return nil end
	return l
end

-- A kill by the player or the pet: rec holds npc, group (0 alone) and the place.
-- Returns its k, nil for a GUID already killed in this life.
function M.Kill(m, guid, now, rec)
	local l = life(m, guid, now)
	if l and l.k then return nil end
	local store = m.store
	store.k = store.k + 1
	store.lives[guid] = { t = now, k = store.k, npc = rec.npc, solo = rec.group == 0 }
	rec.kind, rec.k = "kill", store.k
	m.emit(rec)
	return rec.k
end

-- whether the corpse was another player's, when the game says
function M.Tap(m, guid, denied)
	local l = m.store.lives[guid]
	if l and l.k and denied ~= nil then l.denied = denied end
end

-- nothing on it for us: whose it was decides, and unknown stays unresolved
local function nothing(m, l, group, by)
	if l.denied then
		settle(m, l, "tagged", by)
	elseif l.denied == false and l.solo and group == 0 then
		settle(m, l, "empty", by)
	end
end

-- The game's answer to whether a kill's corpse holds loot for us (nil: no answer). A "no" for a
-- corpse asked before while an empty window waits (M.EmptyWindow) is that corpse's change.
function M.Verdict(m, guid, has, group)
	local l = m.store.lives[guid]
	if m.empty and has == false and m.empty.before[guid] then m.empty.flipped[guid] = true end
	if not l or not l.k or l.asked or has == nil then return end
	l.asked = true
	if l.result then return end
	if has then settle(m, l, "lootable", "read") else nothing(m, l, group, "read") end
end

-- the kills still to ask about: { guid, k } each
function M.Unasked(m)
	local out = {}
	for guid, l in pairs(m.store.lives) do
		if l.k and not l.asked then out[#out + 1] = { guid = guid, k = l.k } end
	end
	return out
end

function M.Expire(m, now)
	local old = {}
	for guid, l in pairs(m.store.lives) do
		if now - l.t >= M.KEEP then old[#old + 1] = guid end
	end
	for _, guid in ipairs(old) do over(m, guid, "expire") end
end

-- A loot window read: one rec per source, each with window (its kind), src ("npc",
-- "object", "item", nil when its GUID names none of them), id, what it gave, its place, and
-- three fields that stay here: guid, left (how many of a container are left) and cast (the cast
-- GUID of the gathering that opened it). Returns how many sources were windows again of the same.
function M.Window(m, now, group, recs)
	m.payee = nil -- the coin that follows is this window's
	local again = 0
	for _, rec in ipairs(recs) do
		local guid, left, cast = rec.guid, rec.left, rec.cast
		rec.guid, rec.left, rec.cast = nil, nil, nil
		rec.kind = "loot"
		if rec.window == "fish" or not rec.src then
			-- a bobber is one cast's; a source with no name cannot be told from the next
			m.emit(rec)
		else
			local l = life(m, guid, now)
			if not l then
				l = { t = now }
				m.store.lives[guid] = l
			end
			l.w = l.w or {}
			local key = rec.src == "item" and "open" .. left or rec.src == "object" and cast and rec.window .. cast or rec.window
			if l.w[key] then
				again = again + 1
			else
				l.w[key] = true
				if rec.src == "npc" and rec.window == "kill" and not l.k then
					local store = m.store
					store.k = store.k + 1
					l.k, l.npc, l.solo = store.k, rec.id, group == 0
					m.emit({ kind = "kill", k = l.k, npc = rec.id, group = group, map = rec.map, x = rec.x, y = rec.y, late = true })
				end
				if rec.src == "npc" and l.k then
					rec.k = l.k
					if rec.window == "kill" then
						if l.result ~= "lootable" then settle(m, l, "lootable", "open") end
					elseif rec.window == "skin" and not l.result then
						nothing(m, l, group, "skin")
					end
				end
				m.emit(rec)
			end
		end
	end
	return again
end

-- An empty loot window no cast opened (a corpse opened, or a chest) has no source: the game lists
-- sources by slot, and it has none. Its corpse is told by the game's own answer changing: the
-- corpses called lootable that no kill window of ours opened are asked as it opens (ask(guid):
-- CanLootUnit's hasLoot, nil for no answer), and again as it closes (M.Shut), a UNIT_LOOT "no" in
-- between counting too (M.Verdict). The one corpse that held loot for us and holds none once the
-- window shut was the window's: a kill window that gave nothing (2026-12-04 audit's 2: 11 of 28
-- skinned kills had been called lootable and never opened, their empty windows unnamed, so drop
-- rates were over the windows that gave something). rec is the window's "empty" record.
local function unopened(m)
	local out = {}
	for guid, l in pairs(m.store.lives) do
		if l.k and l.result == "lootable" and not (l.w and l.w.kill) then out[#out + 1] = guid end
	end
	return out
end

function M.EmptyWindow(m, rec, ask)
	local before = {}
	for _, guid in ipairs(unopened(m)) do before[guid] = ask(guid) end
	m.empty = { rec = rec, before = before, flipped = {} }
end

-- The empty window shut: its corpse, when exactly one changed, recorded as its kill window with
-- nothing in it (M.Window: it counts in the creature's windows); else the empty line as it was.
-- When wait is true (at LOOT_CLOSED) and no corpse has flipped yet, keep m.empty alive so a
-- UNIT_LOOT(guid, false) arriving shortly after LOOT_CLOSED (measured ~75 ms later) can still tie
-- it, and return "wait". Returns "tied", "none", "several", "wait", or nil when none waited.
function M.Shut(m, now, group, ask, wait)
	local e = m.empty
	if not e then return nil end
	local hit, n = nil, 0
	for guid, had in pairs(e.before) do
		if had and m.store.lives[guid] and (e.flipped[guid] or ask(guid) == false) then hit, n = guid, n + 1 end
	end
	if n == 0 and wait then return "wait" end
	m.empty = nil
	if n ~= 1 then
		m.emit(e.rec)
		return n == 0 and "none" or "several"
	end
	local r = e.rec
	M.Window(m, now, group, { { guid = hit, window = "kill", src = "npc", id = m.store.lives[hit].npc, group = group,
		map = r.map, x = r.x, y = r.y, copper = 0, items = {}, currencies = {} } })
	return "tied"
end

-- Containers opened with no loot window to read (2026-11-26, measured on Coin
-- Pouches: the slot locks, an unshown window closes, the coin arrives at once, the
-- pouch leaves its slot at the next bag change). The lock names the slot whichever
-- way the item was used (the bags, a bar, a macro). Several may be in flight when
-- they are opened quickly, so each is its own entry, in lock order: the coin after
-- a window closes is the one that closed it; the items that arrive go to the one
-- that left its slot at that bag change, and when several left at the same change,
-- which gave what cannot be told: their items are not recorded and each says so
-- (mixed).
-- While a window that moves money or items (a merchant, mail, trade, bank, the auction
-- house) is open, what arrives may be its: an opening pending then, or made then, records
-- neither coin nor items, and says so (busy).
-- m.pend: { id, bag, slot, stack, closed, copper, seen, busy }, in lock order
-- m.payee: the opening whose window closed last: the coin arriving is its
-- m.have: every bag item's count, from before the openings settling now
-- m.purse: the player's money as last seen

-- A slot's lock changed: info is { id, locked, loot, stack } of what it holds now
-- (nil: nothing), holding whether the cursor holds something (a pick-up locks too),
-- counts() every bag item's count.
function M.Lock(m, bag, slot, info, holding, counts)
	if info and info.locked then
		if info.loot and not holding then
			if #m.pend == 0 then m.have = counts() end
			m.pend[#m.pend + 1] = { id = info.id, bag = bag, slot = slot, stack = info.stack, copper = 0, busy = m.busy }
		end
		return
	end
	-- unlocked before its window closed: not opened (a refused use)
	for i, o in ipairs(m.pend) do
		if o.bag == bag and o.slot == slot and not o.closed then table.remove(m.pend, i) return end
	end
end

-- A loot window closed: the oldest opening still waiting for one is the window's;
-- read (a container showing its loot) it was recorded from its sources.
function M.Closed(m, read)
	for i, o in ipairs(m.pend) do
		if not o.closed then
			if read then table.remove(m.pend, i) else o.closed, m.payee = true, o end
			return
		end
	end
end

-- a window that moves money or items opened (busy) or the last one closed
function M.Busy(m, busy)
	m.busy = busy or nil
	if busy then
		for _, o in ipairs(m.pend) do o.busy = true end
	end
end

function M.Money(m, money)
	if m.payee and m.purse and money > m.purse then m.payee.copper = m.payee.copper + money - m.purse end
	m.purse = money
end

-- A bag change: the openings whose container has left its slot are settled; one
-- whose window closed and that stays through a second change was not opened.
-- slot(bag, slot) gives the id and stack there now, counts() as for Lock.
function M.Bags(m, slot, counts)
	local gone, i = {}, 1
	while m.pend[i] do
		local o = m.pend[i]
		local id, stack = slot(o.bag, o.slot)
		if o.closed and not (id == o.id and stack >= o.stack) then
			gone[#gone + 1] = table.remove(m.pend, i)
		elseif o.closed and o.seen then
			table.remove(m.pend, i)
		else
			o.seen = o.closed
			i = i + 1
		end
	end
	if #gone == 0 then return end
	local now, items, opened = counts(), {}, {}
	for _, o in ipairs(gone) do opened[o.id] = true end
	for id, n in pairs(now) do
		local got = n - (m.have[id] or 0)
		if got > 0 and not opened[id] then items[id] = got end
	end
	local mixed = #gone > 1 and next(items) ~= nil
	for _, o in ipairs(gone) do
		if o.busy then
			m.emit({ kind = "container", id = o.id, busy = true })
		else
			m.emit({ kind = "container", id = o.id, items = not mixed and items or nil, copper = o.copper, mixed = mixed })
		end
		if m.payee == o then m.payee = nil end
	end
	m.have = now
end

-- The player's height from ranges to anchors whose places are known (Height.lua): readings
-- { { x, y, ax, ay, az, d }, ... }, the player's x, y when each was read, the anchor's place and
-- the 3D distance the game gave to it. The height z making the ranges sqrt(h^2 + (z - az)^2)
-- (h the horizontal distance) fit the distances best, least squares in the distances: from
-- each of the nearest reading's two heights (az plus or minus sqrt(d^2 - h^2)), Newton's steps
-- on the sum of squared misses (Gauss-Newton: the misses' slopes are (z - az) / range); the
-- start that ends with the smaller sum wins, so two anchors at different heights tell the sign.
-- Returns z and its standard error (the misses' spread over the slopes; yards), nil when fewer
-- than two readings or no slope (every anchor level with the player: the height is not told).
function M.Height(readings)
	local n = #readings
	if n < 2 then return nil end
	local h2, near, distinct = {}, 1
	for i, r in ipairs(readings) do
		h2[i] = (r.x - r.ax) ^ 2 + (r.y - r.ay) ^ 2
		if r.d < readings[near].d then near = i end
		if r.az ~= readings[1].az then distinct = true end
	end
	-- Equal-height anchors give identical ranges at both mirrored heights.
	if not distinct then return nil end
	local function fit(z)
		local sum, slope
		for _ = 1, 30 do
			local g, s = 0, 0
			sum, slope = 0, 0
			for i, r in ipairs(readings) do
				local dz = z - r.az
				local range = math.sqrt(h2[i] + dz * dz)
				local miss, j = range - r.d, range > 0 and dz / range or 0
				sum, slope, g, s = sum + miss * miss, slope + j * j, g + j * miss, s + j * j
			end
			if s == 0 then break end
			local step = g / s
			z = z - step
			if math.abs(step) < 1e-4 then break end
		end
		return z, sum, slope
	end
	local r = readings[near]
	local up = math.sqrt(math.max(0, r.d * r.d - h2[near]))
	local z, sum, slope = fit(r.az + up)
	local z2, sum2, slope2 = fit(r.az - up)
	if sum2 < sum then z, sum, slope = z2, sum2, slope2 end
	if slope == 0 then return nil end
	return z, math.sqrt(sum / (n - 1) / slope)
end

-- A service was usable at the player's position. This says nothing about the
-- NPC's centre or a radius. Include both rounding bounds from Journal.Fixed.
function M.InteractionSurface(rec)
	if rec.kind ~= "interaction" or not (rec.src and rec.id and rec.inst and rec.north and rec.west and rec.z and rec.ze) then return end
	return { c=rec.inst, x=rec.north, y=rec.west, z=rec.z, ze=rec.ze + 0.5/10 + 0.5/100 }
end

-- The character's state as journal records: what differs from what the journal last held for
-- this character (`kept`, nil: nothing), the whole of it (`base`) when it held nothing; nil
-- when nothing differs. The caller keeps the new state only once its record joined the
-- journal, so a read after a gap in recording writes what changed in the gap.

local function joined(list)
	table.sort(list)
	return #list > 0 and table.concat(list, ",") or nil
end

-- The completed quests: now is { [quest] = true }; add and drop the quests in one and not the
-- other, as "id,id".
function M.Done(kept, now)
	local add, drop = {}, {}
	for quest in pairs(now) do
		if not (kept and kept[quest]) then add[#add + 1] = quest end
	end
	for quest in pairs(kept or {}) do
		if not now[quest] then drop[#drop + 1] = quest end
	end
	if kept and #add == 0 and #drop == 0 then return nil end
	return { kind = "done", base = not kept, add = joined(add), drop = joined(drop) }
end

-- The reputation standings: kept is { [faction] = reaction }, rows { faction, reaction,
-- standing } as read. The rows of factions new or at another reaction (its points alone
-- changing write nothing); a faction no longer read is never dropped (a collapsed header
-- hides its rows).
function M.Standings(kept, rows)
	local out = {}
	for _, row in ipairs(rows) do
		if not (kept and kept[row.faction] == row.reaction) then out[#out + 1] = row end
	end
	if kept and #out == 0 then return nil end
	table.sort(out, function(a, b) return a.faction < b.faction end)
	return { kind = "rep", base = not kept, rows = out }
end

-- A record's journal line: "<seconds since the chunk began> <kind> <fields>", the
-- fields in this order, "-" for one not known and "." for a table or a list of rows known to hold
-- nothing (before schema 12 both were "-": the Fable audit's 5; a list of IDs its writer joins as
-- text, "id,id", is "-" when it holds none). A list (`rows`) is one row after another
-- joined by ",", each its ROWS values joined by "/", a table among them as "id*n" pairs
-- joined by "+". The writer, the Compendium and the PC reader share this schema.
local journalSchema = { version = 31 }
M.Schema = journalSchema
journalSchema.FIELDS = {
	kill = { "k", "npc", "group", "map", "x", "y", "late", "ms" },
	corpse = { "k", "npc", "result", "by", "tap" },
	loot = { "window", "source", "k", "group", "map", "x", "y", "copper", "items", "rank", "hid", "facing", "odd", "currencies", "taken",
		"area", "age" },
	empty = { "window", "map", "x", "y", "rank", "source" },
	variant = { "window", "source", "item", "suffix", "bonus" },
	container = { "id", "copper", "items", "mixed", "busy" },
	at = { "map", "x", "y", "as", "z", "ze", "area", "art", "ms", "sample", "mounted", "eligible", "loading",
		"restricted", "nameplateMaxDistance", "nameplateShowAll", "nameplateShowEnemies", "nameplateShowFriendlyNpcs",
		"nameplateShowEnemyMinus", "nameplateShowOffscreen", "complete", "missing", "rows" },
	unit = { "via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "attack", "near", "tap", "them", "sex",
		"pvp", "uclass", "behind", "drunk", "ctype", "related", "quests", "combat", "target", "threat", "life" },
	dialog ={ "what", "source", "map", "x", "y", "life" },
	edge = { "edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms", "alpha", "range", "tap", "combat", "target",
		"threat", "speed", "runspeed", "mine" },
	life = { "life", "npc", "guid" },
	soft = { "soft", "source", "life", "map", "x", "y", "facing", "arc", "reach", "near", "combat", "target", "threat" },
	rungs = { "rows" },
	gossip = { "source", "rows" },
	object = { "source", "map", "x", "y" },
	log = { "rows" },
	done = { "base", "add", "drop" },
	level = { "level" },
	rep = { "base", "rows" },
	layer = { "map", "x", "y" },
	instance = { "type", "id", "difficulty" },
	group = { "size", "raid" },
	skill = { "line", "rank" },
	encounter = { "id", "difficulty", "size", "won", "creatures" },
	interaction = { "what", "source", "map", "x", "y", "art", "inst", "north", "west", "ms", "z", "ze", "repair" },
	vendor = { "npc", "map", "x", "y", "hid", "rows", "reaction", "repair" },
	trainer = { "npc", "map", "x", "y", "filtered", "hid", "rows", "reaction", "type" },
	handin = { "quest", "source", "items", "currencies", "rewards", "choices", "coin", "xp", "spells", "skill" },
	gain = { "xp", "rows", "pool", "rested" },
	drunk = { "degree" },
	turnin = { "quest", "xp", "coin" },
	progress = { "quest", "objective", "have", "need", "map", "x", "y" },
	refuse = { "quest", "error" },
	balk = { "source", "error", "messageID", "map", "x", "y" },
	questmap = { "map", "rows" },
	craft = { "spell", "color", "line", "rank", "map", "x", "y" },
	made ={ "item", "quantity" },
	offer = { "source", "window", "hid", "rows" },
	vignette = { "vignette", "source", "type", "quest", "map", "x", "y" },
	questline = { "map", "rows" },
	taxi = { "map", "rows" },
	flight = { "source", "node", "map", "x", "y", "rows" },
	flew = { "node", "seconds", "map", "x", "y" },
	jump = { "spell", "ago", "load", "from", "fx", "fy", "map", "x", "y" },
	ride = { "inst", "rows" },
	speed = { "run", "swim", "mounted", "ghost", "form" },
	bound = { "source", "map", "x", "y", "area" },
	poi = { "map", "rows" },
	graveyard = { "map", "rows" },
	events = { "events" },
	recipes = { "line", "rank", "filtered", "rows" },
}
-- An older schema's fields where they differ from FIELDS (Journal.lua says what
-- each changed): the save keeps every chunk, and a reader takes each by its header's schema
-- (none: 1). A kind added (schema 6's offer)
-- changes no older line, so it is no entry here; a kind no longer written (quest, the item
-- objectives open, until schema 7's log) is one in each schema that wrote it.
local UNIT3 = { "via", "npc", "level", "class", "reaction", "map", "x", "y" }
local VENDOR2 = { "npc", "map", "x", "y", "filtered", "hid", "rows" }
local QUEST6 = { "open" }
local AT7 = { "map", "x", "y", "as" }
local UNIT8 = { "via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "cx", "cy", "cd" }
local BACK9 = { "k", "npc" }
local UNIT10 = { "via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "cx", "cy", "cd", "attack" }
local HANDIN10 = { "quest", "source", "items", "currencies" }
local AT10 = { "map", "x", "y", "as", "z", "ze" }
local CONTAINER10 = { "id", "copper", "items", "mixed" }
local LOOT10 = { "window", "source", "k", "group", "map", "x", "y", "copper", "items", "rank", "hid", "facing" }
local LOOT9 = { "window", "source", "k", "group", "map", "x", "y", "copper", "items", "rank", "hid" }
journalSchema.BEFORE = {
	{ unit = { "via", "npc", "level", "class", "reaction", "health", "map", "x", "y" }, vendor = VENDOR2, quest = QUEST6, at = AT7, loot = LOOT9 },
	{ unit = UNIT3, vendor = VENDOR2, quest = QUEST6, at = AT7, loot = LOOT9 },
	{ unit = UNIT3, quest = QUEST6, at = AT7, loot = LOOT9 },
	{ unit = UNIT8, quest = QUEST6, at = AT7, back = BACK9, loot = LOOT9 },
	{ unit = UNIT8, quest = QUEST6, at = AT7, back = BACK9, loot = LOOT9 },
	{ unit = UNIT8, quest = QUEST6, at = AT7, back = BACK9, loot = LOOT9 },
	{ unit = UNIT8, at = AT7, back = BACK9, loot = LOOT9 },
	{ unit = UNIT8, back = BACK9, loot = LOOT9 },
	{ back = BACK9, loot = LOOT9 },
}
-- schema 11 changed these kinds: every older schema that has no entry of its own for one had
-- schema 10's
local CHANGED11 = { unit = UNIT10, loot = LOOT10, container = CONTAINER10, at = AT10, handin = HANDIN10 }
for schema = 1, 10 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	for kind, fields in pairs(CHANGED11) do journalSchema.BEFORE[schema][kind] = journalSchema.BEFORE[schema][kind] or fields end
end
-- schema 12 changed these: every older schema with no entry of its own for one had schema 11's
local CHANGED12 = {
	unit = { "via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "cx", "cy", "cd", "attack", "near", "tap", "them", "sex",
		"pvp", "uclass" },
	vendor = { "npc", "map", "x", "y", "hid", "rows" },
	trainer = { "npc", "map", "x", "y", "filtered", "hid", "rows" },
	gain = { "xp", "rows" },
	kill = { "k", "npc", "group", "map", "x", "y" },
	loot = { "window", "source", "k", "group", "map", "x", "y", "copper", "items", "rank", "hid", "facing", "odd" },
}
for schema = 1, 11 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	for kind, fields in pairs(CHANGED12) do journalSchema.BEFORE[schema][kind] = journalSchema.BEFORE[schema][kind] or fields end
end
-- schema 13 changed the dialog line: every older schema had schema 12's
for schema = 1, 12 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].dialog = journalSchema.BEFORE[schema].dialog or { "what", "source", "map", "x", "y" }
end
-- schema 14 changed the edge line (schema 13 wrote it first)
journalSchema.BEFORE[13] = journalSchema.BEFORE[13] or {}
journalSchema.BEFORE[13].edge = { "edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms" }
-- schema 16 gave the vendor line repair: every older schema with no entry of its own had schema 15's
for schema = 1, 15 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].vendor = journalSchema.BEFORE[schema].vendor or { "npc", "map", "x", "y", "hid", "rows", "reaction" }
end
-- schema 17 changed these: every older schema with no entry of its own for one had schema 16's
local CHANGED17 = {
	unit = { "via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "attack", "near", "tap", "them", "sex",
		"pvp", "uclass", "behind", "drunk" },
	trainer = { "npc", "map", "x", "y", "filtered", "hid", "rows", "reaction" },
	handin = { "quest", "source", "items", "currencies", "rewards", "choices", "coin", "xp" },
	craft = { "spell", "color", "line", "rank" },
}
for schema = 1, 16 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	for kind, fields in pairs(CHANGED17) do journalSchema.BEFORE[schema][kind] = journalSchema.BEFORE[schema][kind] or fields end
end
-- schema 19 gave unit and edge whether the creature was disturbed (combat, target, threat; edge tap):
-- every older schema with no entry of its own had schema 18's
local UNIT18 = { "via", "npc", "level", "class", "reaction", "map", "x", "y", "dead", "attack", "near", "tap", "them", "sex",
	"pvp", "uclass", "behind", "drunk", "ctype", "related", "quests" }
local EDGE18 = { "edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms", "alpha", "range" }
for schema = 1, 18 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].unit = journalSchema.BEFORE[schema].unit or UNIT18
	journalSchema.BEFORE[schema].edge = journalSchema.BEFORE[schema].edge or EDGE18
end
-- schema 20 gave unit its life (Edges.lua's number, when its plate had shown): every older schema
-- with no entry of its own had schema 19's
for schema = 1, 19 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].unit = journalSchema.BEFORE[schema].unit or { "via", "npc", "level", "class", "reaction", "map", "x", "y", "dead",
		"attack", "near", "tap", "them", "sex", "pvp", "uclass", "behind", "drunk", "ctype", "related", "quests", "combat", "target",
		"threat" }
end
-- schema 21 gave edge the creature's speed and runspeed: every older schema with no entry of its own had
-- schema 20's
for schema = 1, 20 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].edge = journalSchema.BEFORE[schema].edge or { "edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms",
		"alpha", "range", "tap", "combat", "target", "threat" }
end
-- schema 22 gave edge mine (the player's target or a soft target): every older schema with no entry of
-- its own had schema 21's
for schema = 1, 21 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].edge = journalSchema.BEFORE[schema].edge or { "edge", "npc", "life", "near", "dead", "loading", "map", "x", "y", "ms",
		"alpha", "range", "tap", "combat", "target", "threat", "speed", "runspeed" }
end
-- schema 26 gave empty its source (what the cast was aimed at, Windows.lua): every older schema with no
-- entry of its own had schema 25's
for schema = 1, 25 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].empty = journalSchema.BEFORE[schema].empty or { "window", "map", "x", "y", "rank" }
end
-- schema 27 read the variant line's suffix and bonus from the link's fields by their places: the
-- schemas before it that wrote the line (11 to 26) read them shifted (empty fields dropped), so their
-- two are other fields of the link, kept under names no reader takes as a suffix or a bonus
for schema = 11, 26 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].variant = { "window", "source", "item", "shiftedSuffix", "shiftedBonus" }
end
-- schema 25 wrote no entrance line (the dungeon entrances' reader answered nothing on Forever: Pois.lua):
-- the schemas that wrote it, 17 to 24, each keep it (its rows' values, ROWS.entrance)
for schema = 17, 24 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].entrance = { "map", "rows" }
end
-- schema 28 gave at and kill client ms timestamps (GetTime: Path.lua, Kills.lua): every older
-- schema with no entry of its own had schema 27's
local AT27 = { "map", "x", "y", "as", "z", "ze", "area", "art" }
local KILL27 = { "k", "npc", "group", "map", "x", "y", "late" }
for schema = 1, 27 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].at = journalSchema.BEFORE[schema].at or AT27
	journalSchema.BEFORE[schema].kill = journalSchema.BEFORE[schema].kill or KILL27
end
journalSchema.BEFORE[28] = { at = { "map", "x", "y", "as", "z", "ze", "area", "art", "ms" } }
-- A number extracted from an old error is never an index into the local messages.
local BALK30 = { "source", "error", "need", "map", "x", "y" }
for schema = 11, 30 do
	journalSchema.BEFORE[schema] = journalSchema.BEFORE[schema] or {}
	journalSchema.BEFORE[schema].balk = BALK30
end
-- The fields (and rows' values) that are booleans, written "1" and "0": a reader turns them back
-- into true and false by this set (Records.lua and tools/harvest.py), never by
-- the word ("0" is a true value in Lua)
journalSchema.FLAGS = {}
for _, name in ipairs({ "tap", "mixed", "filtered", "usable", "repair", "known", "dead", "base", "attack", "raid", "won", "busy",
	"pvp", "behind", "late", "loading", "purchasable", "queststart", "related", "trivial", "repeatable", "selectable", "combat",
	"target", "mine", "mounted", "ghost", "eligible", "restricted", "complete" }) do
	journalSchema.FLAGS[name] = true
end
journalSchema.ROWS = {
	at = { "life", "npc", "dead", "combat", "tap", "threat", "near", "range", "mine", "speed", "runspeed" },
	vendor = { "item", "price", "stack", "stock", "usable", "items", "currencies", "purchasable", "queststart" },
	trainer = { "spell", "cost", "level", "rank", "state", "item" },
	questline = { "quest", "line", "x", "y" },
	offer = { "quest", "state", "trivial", "frequency", "repeatable" },
	log = { "quest", "state", "objectives" },
	rep = { "faction", "reaction", "standing" },
	taxi = { "node", "x", "y", "faction", "known" },
	poi = { "poi", "x", "y", "texture", "faction", "link" },
	recipes = { "spell", "ready" },
	gossip = { "option", "icon", "override" },
	flight = { "node", "reach", "cost", "hops" },
	ride = { "t", "x", "y" },
	graveyard = { "graveyard", "poi", "x", "y", "selectable" },
	entrance = { "instance", "poi", "x", "y" }, -- schemas 17 to 24's (none written since)
	gain = { "faction", "delta" },
	questmap = { "quest", "x", "y", "type" },
	rungs = { "spell", "min", "max" },
}
journalSchema.SOURCES = { n = "npc", o = "object", i = "item" }
local sourceTag = {}
for tag, kind in pairs(journalSchema.SOURCES) do sourceTag[kind] = tag end

local function word(v)
	if v == nil then return "-" end
	if v == true then return "1" end
	if v == false then return "0" end
	if type(v) ~= "table" then return (tostring(v):gsub("%s", "_")) end
	local out = {}
	for id, n in pairs(v) do out[#out + 1] = id .. ":" .. n end
	table.sort(out)
	return #out > 0 and table.concat(out, ",") or "."
end

local function cell(v)
	if type(v) ~= "table" then return word(v) end
	local out = {}
	for id, n in pairs(v) do out[#out + 1] = id .. "*" .. n end
	table.sort(out)
	return #out > 0 and table.concat(out, "+") or "."
end

local function rows(kind, list)
	if list == nil then return "-" end
	local out = {}
	for i, row in ipairs(list) do
		local cells = {}
		for j, name in ipairs(journalSchema.ROWS[kind]) do cells[j] = cell(row[name]) end
		out[i] = table.concat(cells, "/")
	end
	return #out > 0 and table.concat(out, ",") or "."
end

function M.Line(rec, dt)
	local out = { dt, rec.kind }
	local fields = journalSchema.FIELDS[rec.kind]
	if fields then
		for _, name in ipairs(fields) do
			if name == "source" then
				out[#out + 1] = rec.src and sourceTag[rec.src] .. rec.id or "-"
			elseif name == "rows" then
				out[#out + 1] = rows(rec.kind, rec.rows)
			else
				out[#out + 1] = word(rec[name])
			end
		end
	else
		-- a session header or a chunk's counts: key=value, sorted
		local keys = {}
		for key in pairs(rec) do
			if key ~= "kind" then keys[#keys + 1] = key end
		end
		table.sort(keys)
		for _, key in ipairs(keys) do out[#out + 1] = key .. "=" .. word(rec[key]) end
	end
	return table.concat(out, " ")
end

-- The player's travel, from samples of where they are (Travel.lua, every few frames): what moved
-- them, for our own navigation's measurements (player/research/own-navigation-plan-2026-12-05.md:
-- flight times, landings, transports' phases). A sample: t (GetTime), inst (the instance's map,
-- GetInstanceInfo), wx, wy (UnitPosition's yards; nil where the game gives none), map, x, y
-- (H.Place), speed (the player's own, GetUnitSpeed's first; nil when hidden), taxi (UnitOnTaxi;
-- nil when hidden: unknown, never "landed"), node (the flight master's node of the flight map open
-- or just closed). No sample is taken into account during a loading screen: where the player is
-- then is neither before nor after.
--   flew  a taxi ride seen whole from its take-off: the node taken at, its seconds (to a sample),
--         where it landed; a ride the taxi flag was hidden in is no record
--   jump  another instance, a place left across a loading screen, or one left faster than anything
--         walks, rides or flies a taxi (JUMP yd/s: a taxi 29.96, the fastest mount 14; between two
--         samples at least 25 yd): the place before and after, the player's last spell that
--         succeeded and its seconds before, the loading screens' seconds between
--   ride  a stretch carried: moved faster than CARRIED yd/s while the player's own speed was 0, on
--         no taxi (a player standing still does not move at all); its samples one each RIDE_EVERY s
--         and its last, t seconds before the record, x and y in yards, written as it ends (a sample
--         not carried, another instance, M.TravelEnd at a loading screen or logout) or reaches
--         RIDE_MAX rows (the next begins there): a boat's or zeppelin's course and time, so its
--         phase; tools/harvest.py joins a ride's stretches across its stops
-- M.TravelSample returns carried (as above) and unexplained (moved faster than the player's own
-- speed explains, on no taxi: whether GetUnitSpeed reads 0 on a boat at all; Travel.lua counts both).
M.JUMP, M.CARRIED, M.RIDE_EVERY, M.RIDE_MAX = 100, 0.5, 1, 900

local function round(v, n) return v and math.floor(v * n + 0.5) / n end

function M.Travel(emit) return { emit = emit } end

function M.TravelSpell(s, t, spell) s.spell, s.spellAt = spell, t end

function M.TravelLoading(s, t, on)
	if on then
		s.loadAt = s.loadAt or t
	elseif s.loadAt then
		s.load, s.loadAt = (s.load or 0) + t - s.loadAt, nil
	end
end

-- the stretch carried ends at now
function M.TravelEnd(s, now)
	local r = s.ride
	if not r then return end
	s.ride = nil
	local rows = {}
	for i, row in ipairs(r.rows) do rows[i] = { t = round(now - row.t, 10), x = row.x, y = row.y } end
	local tail = r.tail
	if tail and tail.t ~= r.rows[#r.rows].t then rows[#rows + 1] = { t = round(now - tail.t, 10), x = tail.x, y = tail.y } end
	s.emit({ kind = "ride", inst = r.inst, rows = rows })
end

local function point(t, wx, wy) return { t = t, x = round(wx, 10), y = round(wy, 10) } end

function M.TravelSample(s, p)
	if s.loadAt then return false, false end
	local last = s.last
	s.last = p
	if s.ride and p.inst ~= s.ride.inst then M.TravelEnd(s, p.t) end
	if not last then return false, false end
	if p.taxi == nil or last.taxi == nil then
		s.up, s.from = nil, nil -- not seen whole
	elseif p.taxi and not last.taxi then
		s.up, s.from = p.t, last.node or p.node
	elseif last.taxi and not p.taxi then
		if s.up then
			s.emit({ kind = "flew", node = s.from, seconds = round(p.t - s.up, 10), map = p.map, x = p.x, y = p.y })
		end
		s.up, s.from = nil, nil
	end
	local dt = p.t - last.t
	local moved = p.inst == last.inst and p.wx and last.wx and math.sqrt((p.wx - last.wx) ^ 2 + (p.wy - last.wy) ^ 2) or nil
	local other = p.inst ~= nil and last.inst ~= nil and p.inst ~= last.inst
	local loaded = s.load
	s.load = nil
	local jumped = other or (moved ~= nil and moved > 0 and (loaded ~= nil or dt > 0 and moved / dt > M.JUMP))
	if jumped and not p.taxi and not last.taxi then
		s.emit({ kind = "jump", spell = s.spell, ago = s.spellAt and round(p.t - s.spellAt, 100), load = round(loaded, 100),
			from = last.map, fx = last.x, fy = last.y, map = p.map, x = p.x, y = p.y })
	end
	local fast = not jumped and p.taxi == false and moved ~= nil and dt > 0 and moved / dt > M.CARRIED
	local carried = fast and p.speed == 0
	local unexplained = fast and p.speed ~= nil and moved / dt > p.speed + M.CARRIED
	if carried then
		local r = s.ride
		if r and #r.rows >= M.RIDE_MAX then
			M.TravelEnd(s, p.t)
			r = nil
		end
		if not r then
			r = { inst = p.inst, rows = { point(last.t, last.wx, last.wy) } }
			s.ride = r
		end
		r.tail = point(p.t, p.wx, p.wy)
		if p.t - r.rows[#r.rows].t >= M.RIDE_EVERY then r.rows[#r.rows + 1] = r.tail end
	elseif s.ride then
		M.TravelEnd(s, p.t)
	end
	return carried, unexplained
end

return M
