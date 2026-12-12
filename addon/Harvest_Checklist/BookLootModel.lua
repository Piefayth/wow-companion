-- Loot windows and rates, with each source's sample kept separate.
local C = HarvestChecklist
local Src, R, Fmt, P = C.Sources, C.Game, C.BookFormat, C.BookPlaces
local questTitle, money, pct, quests, COIN_ICON = Fmt.questTitle, Fmt.money, Fmt.pct, Fmt.quests, Fmt.COIN_ICON
local NOTE_ICON = Fmt.NOTE_ICON
local itemRow = P.itemRow
local Loot = WC.Kept("HarvestChecklist/BookLootModel")
C.BookLootModel = Loot

-- Each population keeps its own denominator and a Wilson interval for its observed rate.
local VERB = { { "^Corpses", "Drops" }, { "^Skinning", "Skinned" }, { "^Herbalism", "Herbs gathered" }, { "^Mining", "Mined" },
	{ "^Pickpocket", "Pickpocketed" }, { "^Herb Gathering", "Herbs gathered" }, { "^Opening", "Opened" } }
local function verb(label)
	for _, v in ipairs(VERB) do
		local out, n = label:gsub(v[1], v[2])
		if n > 0 then return out end
	end
	return label
end
local function interval(n, of)
	if of <= 0 then return 0, 1 end
	local z, p = 1.96, n / of
	local d = 1 + z * z / of
	local mid = (p + z * z / (2 * of)) / d
	local half = z * math.sqrt(p * (1 - p) / of + z * z / (4 * of * of)) / d
	return math.max(0, mid - half), math.min(1, mid + half)
end
Loot.interval = interval
local NODE_VERB = { herb = "Herbs gathered", mine = "Mined", chest = "Opened", object = "Opened" }
local function mobRows(s)
	local rows = {}
	if s.coin and s.coin > 0 then rows[1] = { key = "coin", name = "Mean coin", icon = COIN_ICON, right = money(s.coin) } end
	for _, d in ipairs(s.drops) do
		local n, over = d.n, d.of or s.times
		local rate = over and over >= n and over > 0 and pct(n / over)
		local why = {}
		if rate then
			local lo, hi = interval(n, over)
			why[1] = ("%d of %d · between %s and %s"):format(n, over, pct(lo), pct(hi))
		end
		why[#why+1] = d.needed and "Quest item" or d.each and ("Mean drop ~%s (%s)"):format(money(d.each), d.basis) or "Unpriced"
		rows[#rows+1] = itemRow(d.id, rate or tostring(n), { n = n, whyLines = why })
	end
	return rows
end
function Loot.mobSections(npc)
	local out, D = {}, Src.Loot()
	local function add(mob, prefix, suffix)
		for _, ms in ipairs(mob and mob.sections or {}) do
			local rows = mobRows(ms)
			if #rows > 0 then
				out[#out+1] = { part = prefix .. ms.kind, label = ms.label .. suffix,
					right = ms.times and ("of %d"):format(ms.times) or "", rows = rows }
			end
		end
	end
	add(D and D.Mob and D.Mob(npc), "solo:", "")
	add(D and D.GroupMob and D.GroupMob(npc), "group:", ", in groups")
	return out
end
function Loot.killWorth(npc)
	local D = Src.Loot()
	local mob = D and D.Mob and D.Mob(npc)
	if not mob then return end
	local skin
	for _, ms in ipairs(mob.sections) do if ms.kind == "skin" then skin = ms end end
	return mob.worth, skin, mob.sections[1].coin, mob.sections[1].times, mob.missing
end
-- with n corpses looted, the rate under which a drop has a 1 in 20 chance of never having shown
local function unseenUnder(n) return 1 - 0.05 ^ (1 / n) end
Loot.unseenUnder = unseenUnder
local DT = " (Drop Tables)"
-- Keep positionless beta reports in source details, not in the book's live zone list.
function Loot.dropSourceRows(dt, prefix)
	local src = C.Claims.DropSource()
	if not src then return {} end
	local out = { { key = prefix .. ":src", kind = "fact", name = src.name, right = ("%d corpses"):format(dt.corpses), quiet = true } }
	if dt.beta > 0 then
		out[#out + 1] = { key = prefix .. ":beta", kind = "fact", name = "Counted on the beta", right = ("%d of %d corpses"):format(dt.beta, dt.corpses), quiet = true }
	end
	if dt.betaReports then
		for _, r in ipairs(dt.betaReports) do
			out[#out + 1] = { key = prefix .. ":betamap" .. r.map, kind = "fact", name = "Beta map " .. r.map .. " (no position)", right = ("%d killed"):format(r.kills), quiet = true }
		end
	end
	out[#out + 1] = { key = prefix .. ":credits", kind = "door", name = "Credits", right = "", dest = WC.Row.Place(P.thing("credits:1")), icon = NOTE_ICON }
	return out
end
-- how many of an item a drop held: its units over the drops whose units were counted ("3", "2.5");
-- "" for one each or none counted
function Loot.each(drops, quantity)
	if not (quantity and drops and drops > 0 and quantity > drops) then return "" end
	local n = quantity / drops
	return (n == math.floor(n) and "%d" or "%.1f"):format(n)
end
-- a corpse key's corpses as rows of values over its drops: with loot of those looked at, and those the
-- game said nothing of; a group's only its corpses (its empty overcounts)
function Loot.corpseRows(key, l)
	if l.deaths <= 0 then return {} end
	if l.group then return { { key = "ckills:" .. key, kind = "fact", name = "Corpses", right = tostring(l.deaths), quiet = true } } end
	local rows, looked = {}, l.deaths - l.unknown
	if looked > 0 then rows[1] = { key = "ckills:" .. key, kind = "fact", name = "With loot", right = ("%d of %d"):format(looked - l.empty, looked), quiet = true } end
	if l.unknown > 0 then rows[#rows + 1] = { key = "cunknown:" .. key, kind = "fact", name = "Unknown", right = tostring(l.unknown), quiet = true } end
	return rows
end
-- Drop Tables' corpses of a creature, its solo kills apart from its groups' (a group's corpse meant for
-- another member is not lootable to the one counting): dt.solo, and the groups' as the whole less it
function Loot.dropGroups(dt)
	local s, held = dt.solo, {}
	for _, it in ipairs(s.items) do held[it.item] = it end
	local items = {}
	for _, it in ipairs(dt.items) do
		local mine = held[it.item]
		local d, q = it.drops - (mine and mine.drops or 0), it.qty - (mine and mine.qty or 0)
		if d > 0 then items[#items + 1] = { item = it.item, drops = d, qty = q } end
	end
	return { kills = dt.kills - s.kills, lootable = dt.lootable - s.lootable, opened = dt.opened - s.opened, items = items }
end
function Loot.dropCorpseRows(dt)
	local s, rows = dt.solo, {}
	if s.kills > 0 then rows[1] = { key = "cdt:kills", kind = "fact", name = "With loot", right = ("%d of %d"):format(s.lootable, s.kills), quiet = true } end
	if s.opened > 0 and s.copper > 0 then
		rows[#rows + 1] = { key = "cdt:coin", kind = "fact", name = "Coin per opening", icon = COIN_ICON, quiet = true, right = money(s.copper / s.opened) }
		rows[#rows + 1] = { key = "cdt:withcoin", kind = "fact", name = "With coin", quiet = true, right = ("%d of %d"):format(s.coin, s.opened) }
	end
	return rows
end
-- a loot claim's way past what it is ("Dropped by", "Drops"): its quest's drops, a group's corpses
-- and a talent's rank (Bountiful Harvest, Luremaster) apart (each key of Claims.lua's a way of its own)
function Loot.lootWay(l)
	return (l.quest and ", on its quest" or "") .. (l.group and ", in groups" or "")
		.. (l.harvest and (", Bountiful Harvest %d"):format(l.harvest) or "")
		.. (l.luremaster and (", Luremaster %d"):format(l.luremaster) or "")
end
-- the quest items of a |quest key: { [item] = { quest... } }, each item a quest the creature was tied to
-- asks for (its objectives, others' records) and whose own counts hold it; {} for any other key
function Loot.questItems(key, l)
	local out = {}
	local qs = l.quest and C.Claims.LootQuests(key)
	for q, lq in pairs(qs or {}) do
		local c = C.Claims.Quest(q)
		for _, o in ipairs(c and c.objectives or {}) do
			if o.kind == "item" and o.id then
				for _, it in ipairs(lq.items) do
					if it.item == o.id then
						out[o.id] = out[o.id] or {}
						table.insert(out[o.id], q)
					end
				end
			end
		end
	end
	for _, list in pairs(out) do table.sort(list) end
	return out
end
-- The same eligible windows feed the page and the agent's item lookup.
function Loot.itemWindowCounts(key, l, got, eligible)
	local counts = {}
	local asked = eligible[got.item]
	if not asked then
		return { { got = got, windows = not got.quest and l.windows or nil } }
	end
	local qs = C.Claims.LootQuests(key)
	for _, q in ipairs(asked) do
		for _, it in ipairs(qs[q].items) do
			if it.item == got.item then
				counts[#counts + 1] = { quest = q, got = it, windows = qs[q].windows }
			end
		end
	end
	return counts
end
-- a quest's name for a label: the game's, else others' records', else "a quest"
function Loot.questLabel(q)
	local c = C.Claims.Quest(q)
	return questTitle(q) or (c and c.title) or "a quest"
end
Loot.LOOT_COLS = { "Looted", "Rate", "Each" }
-- A flagged item without an identified quest has a count, but no eligible denominator.
function Loot.sampleWords(n, windows)
	return windows and ("%d of %d"):format(n, windows) or ("%d quest drops"):format(n)
end

function Loot.claimLootSections(side, id, base, suffix)
	local out = {}
	for _, key in ipairs(C.Claims.LootOf(side, id)) do
		local l = C.Claims.Loot(key)
		if l and l.windows > 0 then
			local label = (l.spell and verb(R.SpellName(l.spell) or "Gathered") or base) .. Loot.lootWay(l)
			local eligible = Loot.questItems(key, l)
			local samples = { [0] = {} }
			for _, it in ipairs(l.items) do
				for _, sample in ipairs(Loot.itemWindowCounts(key, l, it, eligible)) do
					local q = sample.quest or 0
					samples[q] = samples[q] or {}
					table.insert(samples[q], sample)
				end
			end
			for q, list in pairs(samples) do
				table.sort(list, function(a,b)
					if a.got.drops ~= b.got.drops then return a.got.drops > b.got.drops end
					return a.got.item < b.got.item
				end)
				local rows = q == 0 and Loot.corpseRows(key, l) or {}
				for _, sample in ipairs(list) do
					local it, n = sample.got, sample.windows
					rows[#rows+1] = itemRow(it.item, "", { quiet = true, n = it.drops, cols = {
						Loot.sampleWords(it.drops, n), n and n >= it.drops and n > 0 and pct(it.drops / n) or "",
						Loot.each(it.drops - it.shared, it.quantity) } })
				end
				if #rows > 0 then
					local name = q == 0 and label or ("%s, for %s"):format(label, Loot.questLabel(q))
					out[#out+1] = { part = "loot:" .. key .. (q == 0 and "" or ":" .. q), label = name .. (suffix or ""),
						right = "", cols = P.columns(Loot.LOOT_COLS, rows), rows = rows }
				end
			end
		end
	end
	table.sort(out, function(a,b) return a.part < b.part end)
	return out
end

-- The Credits page: every source the Compendium reads besides Harvest, its licence, the line it asks
-- to be credited with, and its link
function Loot.creditSections()
	local out = {}
	for i, cr in ipairs(C.Claims.CREDITS()) do
		out[#out + 1] = { label = cr.name, right = cr.licence, kind = "facts", rows = {
			{ key = "credit:" .. i .. ":line", kind = "fact", name = cr.line, right = "" },
			{ key = "credit:" .. i .. ":link", kind = "fact", name = cr.link, right = "", quiet = true } } }
	end
	out[#out + 1] = { part = "harvest", label = "Harvest", right = "yours", kind = "facts", rows = {
		{ key = "credit:harvest", kind = "fact", name = "What your own play recorded (Harvest's journal): CC BY-SA 4.0 as this companion publishes it", right = "" } } }
	return out
end

-- Evidence sections include the player's own loot (Loot's tallies, a node's, an object's windows), other players' (EG
-- Link's, Loot.claimLootSections), Forever Drop Tables' corpses. Each item row carries n, how many times
-- it came. Labels name whose: " (your loot)", " (EG Link)", " (Drop Tables)"
Loot.OURS, Loot.EG = " (your loot)", " (EG Link)"
function Loot.lootCountSections(e)
	local out = {}
	if e.npc then
		for _, ms in ipairs(Loot.mobSections(e.npc)) do out[#out + 1] = { part = ms.part, label = ms.label .. Loot.OURS, right = ms.right, rows = ms.rows } end
	elseif e.object and Src.Loot() and Src.Loot().Node and Src.Loot().Node(e.object) then
		local D = Src.Loot()
		local o = D.Node(e.object)
		out[#out + 1] = { label = (NODE_VERB[o.kind] or "Gave") .. Loot.OURS, right = ("of %d"):format(o.n),
			rows = mobRows({ times = o.n, coin = o.n > 0 and (o.c or 0) / o.n, drops = D.Drops(o.i, o.n) }) }
	elseif next(e.gave or {}) then
		local rows, gave = {}, {}
		for id in pairs(e.gave) do gave[#gave + 1] = id end
		table.sort(gave, function(a, b) return e.gave[a] > e.gave[b] or (e.gave[a] == e.gave[b] and a < b) end)
		for _, id in ipairs(gave) do rows[#rows + 1] = itemRow(id, ("%d in all"):format(e.gave[id]), { n = e.gave[id] }) end
		out[#out + 1] = { part = "gave", label = "Gave" .. Loot.OURS, right = e.opened == 1 and "opened once" or ("opened %d times"):format(e.opened), rows = rows }
	end
	if e.claims then
		for _, s in ipairs(Loot.claimLootSections(e.npc and "npc" or "object", e.npc or e.object, e.npc and "Drops" or "Gave", Loot.EG)) do out[#out + 1] = s end
		-- Drop Tables' counts of its corpses: each item's corpses of those opened, skinning's of those
		-- skinned; solo and in groups apart, a group's no share a kill (its corpses' share unknown)
		local dt = e.claims.drops
		if dt and (dt.opened > 0 or (dt.skinned or 0) > 0) then
			local function counts(label, items, of, title, top)
				local rows, list = top or {}, {}
				for i, item in ipairs(items) do list[i] = item end
				table.sort(list, function(a, b) return a.drops > b.drops or (a.drops == b.drops and a.item < b.item) end)
				for _, it in ipairs(list) do
					rows[#rows + 1] = itemRow(it.item, "", { quiet = true, n = it.drops,
						cols = { ("%d of %d"):format(it.drops, of), pct(it.drops / of), Loot.each(it.drops, it.qty) } })
				end
				if #rows > 0 then out[#out + 1] = { label = label .. DT, right = "", cols = P.columns({ title, "Rate", "Each" }, rows), rows = rows } end
			end
			if dt.solo.opened > 0 then counts("Drops", dt.solo.items, dt.solo.opened, "Opened", Loot.dropCorpseRows(dt)) end
			local g = Loot.dropGroups(dt)
			if g.opened > 0 then
				counts("Drops, in groups", g.items, g.opened, "Opened", { { key = "cdt:groups", name = "Corpses", right = tostring(g.kills), quiet = true } })
			end
			if (dt.skinned or 0) > 0 then counts("Skinned", dt.skins, dt.skinned, "Skinned") end
		end
	end
	return out
end

-- a loot key's side (Claims.Loot's) as the way an item came from it
Loot.LOOT_FROM = { npc = "Dropped by", object = "Comes from", item = "Contained in", fishing = "Fished in" }
local THRESHOLD_FALLBACK = { [0] = "Poor+", [1] = "Common+", [2] = "Uncommon+", [3] = "Rare+", [4] = "Epic+", [5] = "Legendary+" }
function Loot.thresholdName(q)
	if not q then return "Group loot" end
	local name = R.GameText("ITEM_QUALITY" .. q .. "_DESC")
	return name and (name .. "+") or THRESHOLD_FALLBACK[q] or ("Quality %d+"):format(q)
end

Loot.verb, Loot.DT = verb, DT
