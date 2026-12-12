-- Loot windows and rates, with each source's sample kept separate.
local C = HarvestChecklist
local Src, R, Fmt, P = C.Sources, C.Game, C.BookFormat, C.BookPlaces
local questTitle, money, pct, quests, COIN_ICON = Fmt.questTitle, Fmt.money, Fmt.pct, Fmt.quests, Fmt.COIN_ICON
local NOTE_ICON = Fmt.NOTE_ICON
local itemRow = P.itemRow
local Loot = WC.Kept("HarvestChecklist/BookLootModel")
C.BookLootModel = Loot

-- A creature's loot (Loot's tallies, when loaded; the window design 2.4): each way it gives, a
-- section whose heading carries the count its rates are over (a rate without its count misleads at
-- small counts), a row an item and its rate; the preview's facts for a row the rate's 95% interval
-- (Wilson's), how many of how many, and what one is worth now. A group's kills apart (what a
-- group's corpse holds for us is not what a lone kill's holds), never mixed in.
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
	local of = s.times or 0
	if s.coin and s.coin > 0 then rows[1] = { key = "coin", name = "Coin a kill", icon = COIN_ICON, right = money(s.coin) } end
	for _, d in ipairs(s.drops or {}) do
		local n, over = d.n, d.of or of
		local lo, hi = interval(n, over)
		rows[#rows + 1] = itemRow(d.id, pct(n / math.max(1, over)), { n = n, whyLines = {
			("%s, between %s and %s"):format(pct(n / math.max(1, over)), pct(lo), pct(hi)),
			("%d of %d"):format(n, over),
			(d.each or 0) > 0 and ("Each %s now"):format(money(d.each)) or nil } })
	end
	return rows
end
function Loot.mobSections(npc)
	local out = {}
	local D = Src.Loot()
	local mob = D and D.Mob and D.Mob(npc)
	for i, ms in ipairs(mob and mob.sections or {}) do
		local of = ms.times or 0
		local rows = mobRows(ms)
		if #rows > 0 then
			out[#out + 1] = { label = verb(ms.label),
				right = of > 0 and (i == 1 and ("of %d looted"):format(of) or ("of %d"):format(of)) or "", rows = rows }
		end
	end
	local group = D and D.GroupMob and D.GroupMob(npc)
	local first = group and group.sections and group.sections[1]
	if first then
		local rows = mobRows(first)
		if #rows > 0 then out[#out + 1] = { label = "In a group", right = ("of %d looted"):format(first.times or 0), rows = rows } end
	end
	return out
end
-- what a kill of npc is worth (its lone kills' tallies at today's prices): the sum, the skinning's
-- share of it, the coin, the corpses it rests on; nil with no corpse on record
function Loot.killWorth(npc)
	local D = Src.Loot()
	local mob = D and D.Mob and D.Mob(npc)
	local first = mob and mob.sections and mob.sections[1]
	if not first then return nil end
	local skin = 0
	for _, ms in ipairs(mob.sections) do if ms.label == "Skinning" then skin = ms.worth or 0 end end
	return mob.worth or 0, skin, first.coin or 0, first.times or 0
end
-- with n corpses looted, the rate under which a drop has a 1 in 20 chance of never having shown
local function unseenUnder(n) return 1 - 0.05 ^ (1 / n) end
Loot.unseenUnder = unseenUnder
local DT = " (Drop Tables)"
-- Keep positionless beta reports in source details, not in the book's live zone list.
function Loot.dropSourceRows(dt, prefix)
	local src = C.Claims.DropSource()
	if not src then return {} end
	local out = { { key = prefix .. ":src", kind = "fact", name = src.name, right = ("%d corpses"):format(dt.corpses), dim = true } }
	if dt.beta > 0 then
		out[#out + 1] = { key = prefix .. ":beta", kind = "fact", name = "Counted on the beta", right = ("%d of %d corpses"):format(dt.beta, dt.corpses), dim = true }
	end
	if dt.betaReports then
		for _, r in ipairs(dt.betaReports) do
			out[#out + 1] = { key = prefix .. ":betamap" .. r.map, kind = "fact", name = "Beta map " .. r.map .. " (no position)", right = ("%d killed"):format(r.kills), dim = true }
		end
	end
	out[#out + 1] = { key = prefix .. ":credits", kind = "door", name = "Credits", right = "", go = P.thing("credits:1"), icon = NOTE_ICON }
	return out
end
-- the share of a count of corpses that had loot on them, by EG Link's own rule (DATASETS.md):
-- (deaths - empty - unknown) / (deaths - unknown), and how many were looked at; nil with none
function Loot.shareOf(c)
	local looked = c and c.deaths - c.unknown or 0
	if looked <= 0 then return nil, 0 end
	return (looked - c.empty) / looked, looked
end
-- a corpse key's share, by EG Link's rule: its own; a |group key's (a group's empty counts corpses meant
-- for another member) from the same key without it, only with 10 corpses looked at. With quest q, the
-- counts for that quest (a quest item's chance is its quest's own): the key's for q; a |group key's from
-- the lone key's for q, else its whole count, each only with 10 looked at. nil where there is none to
-- say (a key with no kills: a node, skinning, a container)
function Loot.lootShare(key, l, q)
	if not l.group then
		if not q then return (Loot.shareOf(l)) end
		local qs = C.Claims.LootQuests(key)
		return (Loot.shareOf(qs and qs[q]))
	end
	local lone = key:gsub("|group", "")
	if q then
		local qs = C.Claims.LootQuests(lone)
		local share, looked = Loot.shareOf(qs and qs[q])
		if looked >= 10 then return share end
	end
	local share, looked = Loot.shareOf(C.Claims.Loot(lone))
	return looked >= 10 and share or nil
end
-- an item's expected drops a kill (the share of corpses with loot times its drops of the windows
-- opened), "31%"; "" with no share
function Loot.perKill(share, drops, windows)
	return share and windows > 0 and pct(share * drops / windows) or ""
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
	if l.group then return { { key = "ckills:" .. key, kind = "fact", name = "Corpses", right = tostring(l.deaths), dim = true } } end
	local rows, looked = {}, l.deaths - l.unknown
	if looked > 0 then rows[1] = { key = "ckills:" .. key, kind = "fact", name = "With loot", right = ("%d of %d"):format(looked - l.empty, looked), dim = true } end
	if l.unknown > 0 then rows[#rows + 1] = { key = "cunknown:" .. key, kind = "fact", name = "Unknown", right = tostring(l.unknown), dim = true } end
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
-- the solo kills' share with loot, nil with none
function Loot.dropShare(dt) return dt.solo.kills > 0 and dt.solo.lootable / dt.solo.kills or nil end
-- the solo corpses as rows of values: with loot, and its coin a kill (its copper over its corpses opened,
-- times the share) and its corpses opened with coin
function Loot.dropCorpseRows(dt)
	local s, rows, share = dt.solo, {}, Loot.dropShare(dt)
	if s.kills > 0 then rows[1] = { key = "cdt:kills", kind = "fact", name = "With loot", right = ("%d of %d"):format(s.lootable, s.kills), dim = true } end
	if share and s.opened > 0 and s.copper > 0 then
		rows[#rows + 1] = { key = "cdt:coin", kind = "fact", name = "Coin a kill", icon = COIN_ICON, dim = true, right = money(s.copper / s.opened * share) }
		rows[#rows + 1] = { key = "cdt:withcoin", kind = "fact", name = "With coin", dim = true, right = ("%d of %d"):format(s.coin, s.opened) }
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
function Loot.itemWindowCounts(id, key, l, got)
	local counts = {}
	local asked = Loot.questItems(key, l)[id]
	if not asked then
		return { { got = got, windows = l.windows, share = not got.quest and Loot.lootShare(key, l) or nil } }
	end
	local qs = C.Claims.LootQuests(key)
	for _, q in ipairs(asked) do
		for _, it in ipairs(qs[q].items) do
			if it.item == id then
				counts[#counts + 1] = { quest = q, got = it, windows = qs[q].windows, share = Loot.lootShare(key, l, q) }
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
Loot.LOOT_COLS = { "Looted", "A kill", "Each" }
-- What other players' windows of one thing held (Claims.lua's loot keys of it: a creature's corpses,
-- an object's or a container's windows, each gathering, skinning or opening spell's), a section a way
-- (base: what the thing's own windows are called, "Drops"): its corpses first (Loot.corpseRows), then each
-- item's values: its windows of those opened, what that is a kill (Loot.perKill) and how many a drop held
-- (Loot.each). A quest item of a |quest key (Loot.questItems) is under its quest's own section, by that
-- quest's counts, never the key's, which mix every quest's kills. Ways the words cannot tell apart (two
-- ranks of one spell) are one section, their windows added (and then no share a kill: each key's
-- corpses are its own). Each item row carries n, its windows; each label ends in suffix (whose: ""
-- where the page says it once, Loot.EG where How we know shows each record apart). Returns the sections.
function Loot.claimLootSections(side, id, base, suffix)
	local by, order = {}, {}
	local function way(label)
		local w = by[label]
		if not w then
			w = { windows = 0, drops = {}, units = {}, counted = {}, keys = 0, corpses = {}, flagged = {} }
			by[label], order[#order + 1] = w, label
		end
		return w
	end
	local function add(w, windows, items, skip)
		w.windows = w.windows + windows
		for _, it in ipairs(items) do
			if not (skip and skip[it.item]) then
				w.drops[it.item] = (w.drops[it.item] or 0) + it.drops
				w.units[it.item] = (w.units[it.item] or 0) + it.quantity
				w.counted[it.item] = (w.counted[it.item] or 0) + it.drops - it.shared
			end
		end
	end
	for _, key in ipairs(C.Claims.LootOf(side, id)) do
		local l = C.Claims.Loot(key)
		if l and l.windows > 0 then
			local label = (l.spell and verb(R.SpellName(l.spell) or "Gathered") or base) .. Loot.lootWay(l)
			local asked = Loot.questItems(key, l)
			local w = way(label)
			w.keys = w.keys + 1
			w.share, w.corpses = Loot.lootShare(key, l), Loot.corpseRows(key, l)
			add(w, l.windows, l.items, asked)
			-- an item EG Link flagged a quest item and no quest's own counts here hold: no share a kill
			for _, it in ipairs(l.items) do if it.quest and not asked[it.item] then w.flagged[it.item] = true end end
			-- each quest's items by its own counts
			local qs = C.Claims.LootQuests(key) or {}
			local quests = {}
			for _, list in pairs(asked) do for _, q in ipairs(list) do quests[q] = true end end
			for q in pairs(quests) do
				local lq = qs[q]
				local only = {}
				for _, it in ipairs(lq.items) do
					local wanted = false
					for _, aq in ipairs(asked[it.item] or {}) do if aq == q then wanted = true end end
					if wanted then only[#only + 1] = it end
				end
				local qw = way(("%s, for %s"):format(label, Loot.questLabel(q)))
				qw.keys = qw.keys + 1
				qw.share = Loot.lootShare(key, l, q)
				add(qw, lq.windows, only)
			end
		end
	end
	table.sort(order)
	local out = {}
	for _, label in ipairs(order) do
		local w, items = by[label], {}
		local share = w.keys == 1 and w.share or nil
		for item in pairs(w.drops) do items[#items + 1] = item end
		table.sort(items, function(a, b) return w.drops[a] > w.drops[b] or (w.drops[a] == w.drops[b] and a < b) end)
		local rows = {}
		if w.keys == 1 then for _, r in ipairs(w.corpses) do rows[#rows + 1] = r end end
		for _, item in ipairs(items) do
			rows[#rows + 1] = itemRow(item, "", { dim = true, n = w.drops[item], cols = { ("%d of %d"):format(w.drops[item], w.windows),
				Loot.perKill(not w.flagged[item] and share or nil, w.drops[item], w.windows),
				Loot.each(w.counted[item], w.units[item]) } })
		end
		if #rows > 0 then out[#out + 1] = { label = label .. (suffix or ""), right = "", cols = P.columns(Loot.LOOT_COLS, rows), rows = rows } end
	end
	return out
end

-- The Credits page: every source the Compendium reads besides Harvest, its licence, the line it asks
-- to be credited with, and its link
function Loot.creditSections()
	local out = {}
	for i, cr in ipairs(C.Claims.CREDITS()) do
		out[#out + 1] = { label = cr.name, right = cr.licence, kind = "facts", rows = {
			{ key = "credit:" .. i .. ":line", kind = "fact", name = cr.line, right = "" },
			{ key = "credit:" .. i .. ":link", kind = "fact", name = cr.link, right = "", dim = true } } }
	end
	out[#out + 1] = { label = "Harvest", right = "yours", kind = "facts", rows = {
		{ key = "credit:harvest", kind = "fact", name = "What your own play recorded (Harvest's journal): CC BY-SA 4.0 as this companion publishes it", right = "" } } }
	return out
end

-- a way of loot by the words of its spell (Book's verbs: the game's names, in English)
local VERB_WAY = { { "^Skinned", "skin" }, { "^Mined", "mine" }, { "^Herbs gathered", "herb" }, { "^Pickpocketed", "pick" },
	{ "^Opened", "open" }, { "^Fished", "fish" } }
function Loot.wayOfVerb(words, default)
	for _, v in ipairs(VERB_WAY) do
		if (words or ""):find(v[1]) then return v[2] end
	end
	return default
end
-- the gathering spells' ranks by ID, for a spell the game has not named (its names are the
-- client's language's): Herb Gathering, Mining, Skinning, Pick Pocket
local SPELL_WAY = { [2366] = "herb", [2368] = "herb", [3570] = "herb", [11993] = "herb", [2575] = "mine", [2576] = "mine",
	[3564] = "mine", [10248] = "mine", [8613] = "skin", [8617] = "skin", [8618] = "skin", [10768] = "skin", [921] = "pick" }
-- a loot key's way (Claims.Loot's): a corpse a drop, an object's plain loot found in it, a container's
-- inside, fishing, a spell's by its verb
function Loot.lootKind(l)
	if l.side == "item" then return "inside" end
	if l.side == "fishing" then return "fish" end
	local plain = l.side == "npc" and "drop" or "open"
	if l.spell then return Loot.wayOfVerb(verb(R.SpellName(l.spell) or ""), SPELL_WAY[l.spell] or plain) end
	return plain
end
-- shows): the player's own loot (Loot's tallies, a node's, an object's windows), other players' (EG
-- Link's, Loot.claimLootSections), Forever Drop Tables' corpses. Each item row carries n, how many times
-- it came. Labels name whose: " (your loot)", " (EG Link)", " (Drop Tables)"
Loot.OURS, Loot.EG = " (your loot)", " (EG Link)"
function Loot.lootCountSections(e)
	local out = {}
	if e.npc then
		for _, ms in ipairs(Loot.mobSections(e.npc)) do out[#out + 1] = { label = ms.label .. Loot.OURS, right = ms.right, rows = ms.rows } end
	elseif e.object and Src.Loot() and Src.Loot().Node and Src.Loot().Node(e.object) then
		local D = Src.Loot()
		local o = D.Node(e.object)
		out[#out + 1] = { label = (NODE_VERB[o.kind] or "Gave") .. Loot.OURS, right = ("of %d"):format(o.n),
			rows = mobRows({ times = o.n, coin = (o.c or 0) / o.n, drops = D.Drops(o.i, o.n) }) }
	elseif next(e.gave or {}) then
		local rows, gave = {}, {}
		for id in pairs(e.gave) do gave[#gave + 1] = id end
		table.sort(gave, function(a, b) return e.gave[a] > e.gave[b] or (e.gave[a] == e.gave[b] and a < b) end)
		for _, id in ipairs(gave) do rows[#rows + 1] = itemRow(id, ("%d in all"):format(e.gave[id]), { n = e.gave[id] }) end
		out[#out + 1] = { label = "Gave" .. Loot.OURS, right = e.opened == 1 and "opened once" or ("opened %d times"):format(e.opened), rows = rows }
	end
	if e.claims then
		for _, s in ipairs(Loot.claimLootSections(e.npc and "npc" or "object", e.npc or e.object, e.npc and "Drops" or "Gave", Loot.EG)) do out[#out + 1] = s end
		-- Drop Tables' counts of its corpses: each item's corpses of those opened, skinning's of those
		-- skinned; solo and in groups apart, a group's no share a kill (its corpses' share unknown)
		local dt = e.claims.drops
		if dt and (dt.opened > 0 or (dt.skinned or 0) > 0) then
			local function counts(label, items, of, title, share, top)
				local rows, list = top or {}, {}
				for i, item in ipairs(items) do list[i] = item end
				table.sort(list, function(a, b) return a.drops > b.drops or (a.drops == b.drops and a.item < b.item) end)
				for _, it in ipairs(list) do
					rows[#rows + 1] = itemRow(it.item, "", { dim = true, n = it.drops,
						cols = { ("%d of %d"):format(it.drops, of), Loot.perKill(share, it.drops, of), Loot.each(it.drops, it.qty) } })
				end
				if #rows > 0 then out[#out + 1] = { label = label .. DT, right = "", cols = P.columns({ title, "A kill", "Each" }, rows), rows = rows } end
			end
			if dt.solo.opened > 0 then counts("Drops", dt.solo.items, dt.solo.opened, "Opened", Loot.dropShare(dt), Loot.dropCorpseRows(dt)) end
			local g = Loot.dropGroups(dt)
			if g.opened > 0 then
				counts("Drops, in groups", g.items, g.opened, "Opened", nil, { { key = "cdt:groups", name = "Corpses", right = tostring(g.kills), dim = true } })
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
