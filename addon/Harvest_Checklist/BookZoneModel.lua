-- Zone, travel, quest, encounter and reputation records.
local C = HarvestChecklist
local B, T, R, Fmt = C.Book, C.Places, C.Game, C.BookFormat
local FX, Store, P, Loot = C.BookIndex, C.BookStore, C.BookPlaces, C.BookLootModel
local keyOf, itemName, questTitle, me, best = Fmt.keyOf, Fmt.itemName, Fmt.questTitle, Fmt.me, Fmt.best
local zoneName, player, money, join, plural = Fmt.zoneName, Fmt.player, Fmt.money, Fmt.join, Fmt.plural
local ART, NO_ICON, COIN_ICON, NOTE_ICON, ATLAS = Fmt.ART, Fmt.NO_ICON, Fmt.COIN_ICON, Fmt.NOTE_ICON, Fmt.ATLAS
local questName, dayWords, egWords = Fmt.questName, Fmt.dayWords, Fmt.egWords
local itemRow, byDistance = P.itemRow, P.byDistance
local verb = Loot.verb
local Zone = WC.Kept("HarvestChecklist/BookZoneModel")
C.BookZoneModel = Zone

Zone.FREQUENCY = { [1] = "daily", [2] = "weekly" }
local function personal(Q)
	local who = Q and (Q.handin[me()] or Q.turnin[me()]) and me()
	if Q and not who then
		local best
		for c, h in pairs(Q.handin) do if not best or (h.t or 0) > best then who, best = c, h.t or 0 end end
		if not who then for c, tn in pairs(Q.turnin) do if not best or (tn.t or 0) > best then who, best = c, tn.t or 0 end end end
	end
	local h, tn = who and Q.handin[who], who and Q.turnin[who]
	if h and tn and h.t and tn.t and tn.t < h.t then tn = nil end -- a turn-in before the window: another time's
	local whose = who and who ~= me() and "another character" or ""
	return h, tn, whose
end

local function rewardFacts(c, ti)
	local level, off = R.PlayerLevel(), R.PlayerXPDisabled()
	local capped = level and level >= 60
	local function observed(field, format)
		if not level or level <= 0 then return end
		local lo, hi
		for _, o in ipairs(ti and ti.obs or {}) do
			local n = o[field]
			if not o.legacy and o.level == level and n and n >= 0
				and (capped or off ~= nil and off == o.xpDisabled)
				and (field ~= "xp" or off == false and not o.maxLevel) then
				lo, hi = math.min(lo or n, n), math.max(hi or n, n)
			end
		end
		if lo then return lo == hi and format(lo) or format(lo) .. " to " .. format(hi) end
	end
	local rows = {}
	local function xp(n) return WC.Style.Count(n) .. " XP" end
	local function coin(n) return money(n, true) end
	if not capped and not off then
		local seen = observed("xp", xp)
		if seen or c and (c.xp or 0) > 0 then
			rows[1] = WC.Row.Fact{ key="reward:xp", name=seen and "XP seen at " .. level or "Base experience", right=seen or xp(c.xp) }
		end
	end
	local listed = c and c.money
	local seen = listed == nil and observed("money", coin)
	if seen or listed and listed > 0 then
		rows[#rows+1] = WC.Row.Fact{ key="reward:coin", name=seen and "Coin seen at " .. level or "Coin", icon=COIN_ICON, right=seen or coin(listed) }
	end
	return rows
end

function Zone.myQuests()
	local log = R.QuestLog()
	if not log then return { { key = "log", note = "Quest log unavailable." } } end
	local groups = { ready = {}, here = {}, active = {}, failed = {} }
	for _, q in ipairs(log) do
		local group = q.failed and "failed" or q.ready and "ready" or q.here and "here" or "active"
		local key = "quest:" .. q.id
		local rows = groups[group]
		rows[#rows+1] = WC.Row.Thing { key = key, name = q.title or questName(q.id), quest = q.id,
			atlas = ART.quest, dest = WC.Row.Place(P.thing(key)) }
	end
	local out = {}
	for _, g in ipairs({ {"ready","Ready to turn in"}, {"here","Active here"}, {"active","Active"}, {"failed","Failed"} }) do
		local rows = groups[g[1]]
		if #rows > 0 then
			out[#out+1] = { key = "head:" .. g[1], heading = g[2], right = tostring(#rows) }
			for _, r in ipairs(rows) do out[#out+1] = r end
		end
	end
	if #out == 0 then out[1] = { key = "log", note = "No active quests. Nearby lists known quest givers." } end
	return out
end

-- Live log text has the character's locale and resolved amounts.
function Zone.questText(q)
	local instructions, description = R.QuestText(q)
	if not instructions or not description then
		local text = C.Claims.QuestText(q)
		if text then
			instructions = instructions or text.instructions
			description = description or text.description
		end
	end
	return instructions, description
end

-- Reviewed leads only, never filed as hand-ins. No automatic name matching:
-- a quest can name the target and the recipient in the same instruction.
Zone.possibleRecipients = {
	[8320] = { 15270 }, -- "return to Huum Wildmane"; also seen offering the quest
	[7926] = { 14828 }, -- "Gelvas Grimgate"; Gelvas Grimegate handles Faire ticket redemption
}

-- Evidence belongs to a particular role and entity. An offer says
-- nothing about the recipient, even when both names match.
function Zone.parties(q,field)
	local list,seen = {},{}
	local function add(t,source)
		local key = keyOf(t)
		if not seen[key] then
			seen[key] = true
			list[#list+1] = {entity=t,source=source}
		end
	end
	local observed = field=="givers" and B.Gives or B.Takes
	for _,e in ipairs(FX.byQuest[q] or {}) do
		if observed(e,q) then add(e,"personal") end
	end
	local c = C.Claims.Quest(q)
	for _,t in ipairs(c and c[field] or {}) do
		if t.npc or t.object then add(t,"players") end
	end
	return list,seen
end
function Zone.reference(q)
	local b = C.Claims.BaselineQuest(q)
	if not b then return end
	local c, qo = C.Claims.Quest(q) or {}, C.Claims.QuestObjectives(q) or {}
	local Q = B.Quest(Store.book, q)
	local ref = {}
	if not c.title and not R.QuestTitle(q) then ref.title = b.title end
	if not c.level then ref.level = b.level end
	if not c.minLevel then ref.minLevel = b.minLevel end
	if not c.zone and b.zone ~= "" then ref.zone = b.zone end
	for _,field in ipairs({"givers","enders"}) do
		local _,seen = Zone.parties(q,field)
		for _,t in ipairs(b[field]) do
			if t.item and not qo.startItem or not t.item and not seen[keyOf(t)] then
				ref[field] = ref[field] or {}
				ref[field][#ref[field]+1] = t
			end
		end
	end
	if not next(c.prev or {}) then
		if #b.pre > 0 then ref.pre = b.pre end
		if #b.group > 0 then ref.group = b.group end
	end
	if not c.next then ref.next = b.next end
	local known = {}
	for _, o in ipairs(c.objectives or {}) do
		if o.id and o.id > 0 then known[o.kind] = true end
	end
	if Q then
		if next(Q.creatures) then known.monster = true end
		for _, h in pairs(Q.handin) do if next(h.took or {}) then known.item = true end end
	end
	for _, t in ipairs(b.objectives) do
		if t.npc and not (known.monster or known.talkTo) or t.item and not known.item
			or t.object and not (known.object or known.gameobject or known.gameObject) then
			ref.objectives = ref.objectives or {}
			ref.objectives[#ref.objectives+1] = t
		end
	end
	for map, pts in pairs(b.points) do
		local found = Q and (Q.areas[map] or Q.lines[map]) or qo.completed and qo.completed.points[map]
		for _, use in ipairs(qo.itemUses or {}) do found = found or use.points[map] end
		for _, tick in pairs(qo.ticks or {}) do found = found or tick.points[map] end
		for _, maps in pairs(Q and Q.done or {}) do found = found or maps[map] end
		if not found then
			ref.points = ref.points or {}
			ref.points[map] = pts
		end
	end
	if next(ref) then ref.source = C.Claims.BaselineSource(); return ref end
end

local function referenceTargets(list, role)
	local rows = {}
	for _, t in ipairs(list or {}) do
		local kind = t.item and "item" or t.npc and "npc" or "object"
		rows[#rows+1] = P.referenceRow(kind, t[kind], t.credit and "Kill credit" or role)
	end
	return rows
end

-- Order entire parties before listing any one party’s alternate locations.
function Zone.byParty(a,b)
	if a.relation~=b.relation then return a.relation=="personal" end
	local x,y = a.dist or a.yards or math.huge,b.dist or b.yards or math.huge
	if x~=y then return x<y end
	return a.partyID<b.partyID or a.partyID==b.partyID and a.key<b.key
end
local function questParties(q, ref, hidden, section, pmap, px, py)
	local function people(role,field)
		local rows = {}
		for _,edge in ipairs(Zone.parties(q,field)) do
			local t = edge.entity
			local row = P.claimThingRow(t,nil,pmap,px,py)
			row.key,row.relation,row.partyID = role..":"..keyOf(t),edge.source,t.npc or t.object
			rows[#rows+1] = row
		end
		table.sort(rows,Zone.byParty)
		return rows
	end
	local function inside(role, visits, unknown)
		local rows = {}
		for _, h in ipairs(visits or {}) do
			local inst = C.Claims.Instance(h.instance)
			local key = "instance:" .. h.instance
			rows[#rows+1] = WC.Row.Door{ key = role .. ":" .. key,
				name = inst and inst.name or ("Instance " .. h.instance), right = unknown,
				atlas = "poi-town", dest = WC.Row.Place(P.thing(key)) }
		end
		return rows
	end
	local gives = people("giver","givers")
	local speaker = #gives > 0
	for _,row in ipairs(referenceTargets(ref and ref.givers,"From")) do gives[#gives+1] = row end
	section("given-by", "Given by", gives, "")
	section("offered-inside", "Offered inside", inside("giver", hidden and hidden.offers, speaker and "" or "Giver not recorded"), "")
	local takes = people("recipient","enders")
	local places = inside("recipient", hidden and hidden.takes, #takes == 0 and "Recipient unknown" or "")
	for _,row in ipairs(referenceTargets(ref and ref.enders,"To")) do takes[#takes+1] = row end
	section("handed-in-at", "Turn in to", takes, "")
	section(#takes > 0 and "turned-in-inside" or "handed-in-at", "Turn in inside", places, "")
	if #takes > 0 or #places > 0 then return end

	local ready, possible = C.Ready(), {}
	if ready then
		for _, id in ipairs(Zone.possibleRecipients[q] or {}) do
			local row = P.claimThingRow({ npc = id }, nil, pmap, px, py)
			if row.dest then
				row.key = "possible:" .. row.key
				possible[#possible+1] = row
			end
		end
	end
	if #possible > 0 then
		section("handed-in-at", #possible == 1 and "Possible recipient" or "Possible recipients", possible, "Not confirmed")
	else
		local name = ready and "Recipient unknown" or "Checking records…"
		section("handed-in-at", "Turn in to", { WC.Row.Fact{ key = "q:recipient", name = name } }, "")
	end
end

function Zone.questSections(q,block)
	local out = {}
	local pmap, px, py = player()
	local Q = B.Quest(Store.book, q)
	local function section(part, label, rows, right) if #rows > 0 then out[#out + 1] = { part = part, label = label, right = right or tostring(#rows), rows = rows } end end
	local function prose(part, label, text)
		if not text then return end
		local lines = {}
		for line in text:gmatch("[^\r\n]+") do
			lines[#lines+1] = WC.Row.Fact{ key = "q:" .. part .. ":" .. (#lines+1), name = line, quiet = true }
		end
		section(part, label, lines, "")
	end
	local instructions, description = Zone.questText(q)
	prose("instructions", "Instructions", instructions)
	local rows = {}
	if Q then
		local kind = join(", ", Zone.FREQUENCY[Q.frequency], Q.repeatable and "repeatable" or nil, Q.trivial[me()] and "grey to you" or nil)
		if kind ~= "" then rows[#rows + 1] = { key = "q:kind", kind = "fact", name = "Kind", right = kind } end
		local line = Q.line and R.QuestLineName(q, Q.lineMap) -- never a bare ID: a line the game names
		if line then rows[#rows + 1] = { key = "q:line", kind = "fact", name = "Quest line", right = line } end
	end
	section("quest", "Quest", rows, "")
	local h, _, whose = personal(Q)
	local c, ti = block and block.quest or C.Claims.Quest(q), C.Claims.TurnIn(q)
	local hidden = block and block.hidden or C.Claims.HiddenQuest(q)
	local ref = Zone.reference(q)
	questParties(q, ref, hidden, section, pmap, px, py)
	rows = rewardFacts(c, ti)
	local function items(mine, cached, prefix)
		local ids = {}
		for id in pairs(mine or {}) do ids[#ids + 1] = id end
		table.sort(ids)
		local function add(id, n)
			rows[#rows+1] = itemRow(id, n and n > 1 and ("x%d"):format(n) or "", {key=prefix .. id})
		end
		for _, id in ipairs(ids) do add(id, mine[id]) end
		for _, it in ipairs(cached or {}) do
			if not (mine and mine[it.item]) then add(it.item, it.count) end
		end
	end
	items(h and h.rewards, c and c.items, "reward:item:")
	if h then
		local cs = {}
		for id in pairs(h.currencies or {}) do cs[#cs + 1] = id end
		table.sort(cs)
		for _, id in ipairs(cs) do
			rows[#rows + 1] = { key = "q:currency:" .. id, name = R.CurrencyName(id) or "A currency", icon = R.CurrencyIcon(id) or NO_ICON,
				right = ("x%d"):format(h.currencies[id]) }
		end
		for spell in tostring(h.spells or ""):gmatch("%d+") do
			spell = tonumber(spell)
			rows[#rows + 1] = { key = "q:spell:" .. spell, name = R.SpellName(spell) or "A spell the game has not sent yet",
				icon = R.SpellIcon(spell) or NO_ICON, right = "", link = { spell = spell }, dest = WC.Row.Place(P.spell(spell)) }
		end
		if (h.skill or 0) > 0 then rows[#rows + 1] = { key = "q:skill", name = "Skill points", right = tostring(h.skill) } end
	end
	section("rewards", "Rewards", rows, whose)
	rows = {}
	items(h and h.choices, c and c.choices, "reward:choice:")
	section("choose-one", "Choose one", rows, whose)
	rows = {}
	for i, rep in ipairs(ti and ti.rewards or {}) do
		rows[#rows+1] = WC.Row.Door{ key="reward:rep:" .. rep.faction .. ":" .. i,
			name=R.FactionName(rep.faction) or ("Faction " .. rep.faction),
			right=rep.amount and ("%+d rep"):format(rep.amount) or WC.Style.UNKNOWN,
			atlas="poi-town", dest = WC.Row.Place(P.thing("faction:" .. rep.faction)) }
	end
	section("reputation", "Reputation", rows, "")
	rows = {}
	items(h and h.took, nil, "q:took:")
	section("asks", "Asks", rows, whose ~= "" and whose or nil)
	-- the creatures whose tooltips named it
	rows = {}
	for npc in pairs(Q and Q.creatures or {}) do
		local e = Store.entry("npc",npc)
		if e then
			local here = pmap and e.maps[pmap]
			rows[#rows + 1] = P.thingRow(e, here and pmap or nil, here and true or false, px, py)
		end
	end
	table.sort(rows, byDistance)
	section("for-it", "For it", rows)
	-- where each objective was done (any character's ticks), by the game's words of it, with this
	-- character's newest count; where the map put the quest and its offer
	rows = {}
	local objectives = {}
	for i in pairs(Q and Q.done or {}) do objectives[#objectives + 1] = i end
	table.sort(objectives)
	local mine = Q and Q.ticks[me()] or {}
	for _, i in ipairs(objectives) do
		local tick = mine[i]
		local count = tick and tick.have and tick.need and ("%d/%d"):format(tick.have, tick.need) or nil
		local name = join("  ", R.QuestObjective(q, i) or ("Objective %d"):format(i), count)
		for _, r in ipairs(P.placeRows("q:tick:" .. i .. ":", Q.done[i], name, ART.log)) do rows[#rows + 1] = r end
		if not next(Q.done[i]) then rows[#rows + 1] = { key = "q:tick:" .. i, name = name, right = "" } end
	end
	for _, r in ipairs(P.placeRows("q:area:", Q and Q.areas or {}, "Quest area", ART.log)) do rows[#rows + 1] = r end
	for _, r in ipairs(P.placeRows("q:offer:", Q and Q.lines or {}, "Offered", ART.quest)) do rows[#rows + 1] = r end
	section("where", "Where", rows)
	-- other players' records, each in the page's section of its name (an item ours lists already
	-- once), the page's order kept; where they came from is How we know's
	local at = {}
	for i, s2 in ipairs(out) do at[s2.part] = i end
	local theirs = Zone.claimQuestSections(q, c)
	for _, s2 in ipairs(theirs) do
		local ours = at[s2.part] and out[at[s2.part]]
		if ours then
			local have = {}
			for _, r in ipairs(ours.rows) do if r.link and r.link.item then have[r.link.item] = true end end
			for _, r in ipairs(s2.rows) do
				if not (r.link and r.link.item and have[r.link.item]) then ours.rows[#ours.rows + 1] = r end
			end
			if tonumber(ours.right) then ours.right = tostring(#ours.rows) end
		else
			out[#out + 1] = s2
		end
	end
	if ref then
		local more = {}
		local function fact(key, name)
			if name then more[#more+1] = { key="ref:" .. key, name=name, right=C.Claims.REFERENCE } end
		end
		fact("level", ref.level and "Level " .. ref.level)
		fact("min", ref.minLevel and "Minimum level " .. ref.minLevel)
		fact("zone", Fmt.referenceZone(ref.zone))
		for _, group in ipairs({ {ref.pre,"Requires one of"}, {ref.group,"Requires"}, {{ref.next},"Next"} }) do
			for _, id in ipairs(group[1] or {}) do
				more[#more+1] = P.referenceRow("quest", math.abs(id), id < 0 and "Related quest" or group[2])
			end
		end
		for _, row in ipairs(referenceTargets(ref.objectives, "Objective")) do more[#more+1] = row end
		for map, pts in pairs(ref.points or {}) do
			more[#more+1] = P.referencePlace(map, pts, "Event ends in ")
		end
		section("reference", C.Claims.REFERENCE, more, "")
	end
	if description ~= instructions then prose("description", "Description", description) end
	local ORDER = { instructions = 0, quest = 1, ["given-by"] = 2, ["offered-inside"] = 2, ["handed-in-at"] = 3, ["turned-in-inside"] = 3,
		rewards = 4, ["choose-one"] = 5, reputation = 6, asks = 7, actions = 8, ["for-it"] = 9, where = 10 }
	for i, s2 in ipairs(out) do s2.at = i end
	table.sort(out, function(a, b)
		local x, y = ORDER[a.part] or 11, ORDER[b.part] or 11
		if x ~= y then return x < y end
		return a.at < b.at
	end)
	local external = c or ti or hidden or #theirs > 0
	if Q or external or ref then
		local words = join(" and ", Q and "your play" or nil, external and "other players' records" or nil, ref and C.Claims.REFERENCE)
		out[#out + 1] = { part = "how-we-know", label = "How we know", right = "", how = true, rows = { { key = "how", kind = "door", name = "From " .. words, right = "", icon = NOTE_ICON,
			dest = WC.Row.Place(P.thing("questknown:" .. q)) } } }
	end
	return out
end
-- The How we know level of quest q: where its facts came from, in plain sentences, and the credits
function Zone.questHowSections(q)
	local rows = {}
	P.referenceSource(rows, Zone.reference(q))
	local Q = B.Quest(Store.book, q)
	local h, tn, whose = personal(Q)
	local xp, coin = tn and tn.xp or h and h.xp, tn and tn.coin or h and h.coin
	if xp or coin and coin >= 0 then
		rows[#rows+1] = WC.Row.Fact{ key="qhow:personal",
			name=whose ~= "" and (tn and "Other character's turn-in" or "Other character's offer")
				or (tn and "Your last turn-in" or "Your reward window"),
			right=join("  ", xp and WC.Style.Count(xp) .. " XP", coin and coin >= 0 and money(coin,true) or nil) }
	end
	if Q then rows[#rows + 1] = { key = "qhow:yours", note = "What your characters took, did and handed in comes from your play." } end
	local c = C.Claims.Quest(q)
	local s = c and C.Claims.Source(c.build, "quests.enUS")
	if s then
		rows[#rows + 1] = { key = "qhow:theirs", name = "Other players' records", right = egWords(c.build, c.sources, "quests.enUS") }
	end
	local qo = C.Claims.QuestObjectives(q)
	if qo then
		local src, kindN = 0, 0
		for _, t in pairs(qo.ticks or {}) do src, kindN = math.max(src, t.sources or 0), kindN + 1 end
		if qo.completed then src, kindN = math.max(src, qo.completed.sources or 0), kindN + 1 end
		if qo.failed then src, kindN = math.max(src, qo.failed.sources or 0), kindN + 1 end
		for _, g in ipairs(qo.gossip or {}) do src, kindN = math.max(src, g.sources or 0), kindN + 1 end
		for _, u in ipairs(qo.itemUses or {}) do src, kindN = math.max(src, u.sources or 0), kindN + 1 end
		local qs = C.Claims.Source(qo.build, "objectives")
		if qs and (kindN > 0 or qo.startItem or #(qo.itemDrops or {}) > 0) then
			rows[#rows + 1] = { key = "qhow:obj", note = ("Objective and item-use records come from %s."):format(egWords(qo.build, src > 0 and src or nil, "objectives")) }
		end
	end
	local ti = C.Claims.TurnIn(q)
	if ti and (#ti.obs > 0 or #ti.rewards > 0) then
		for _, r in ipairs(ti.rewards) do
			if r.tier or r.override then
				rows[#rows + 1] = { key = "qhow:rep:" .. r.faction, name = R.FactionName(r.faction) or ("Faction " .. r.faction),
					right = join(", ", r.tier and "Tier " .. r.tier, r.override and "Override " .. r.override) }
			end
		end
		for _, o in ipairs(ti.obs) do
			local cond = join(", ", o.level and ("lvl " .. o.level) or nil,
				o.race,
				Fmt.SIDE[o.side or ""],
				o.legacy and "Legacy" or nil,
				o.diplomat and ("Diplomat " .. o.diplomat) or nil,
				o.maxLevel and "max level" or nil,
				o.xpDisabled and "XP off" or nil)
			local pay = join("  ", o.xp and o.xp >= 0 and ("%d XP"):format(o.xp) or nil,
				o.money and o.money >= 0 and money(o.money, true) or nil,
				o.repFrom and ("rep via " .. o.repFrom) or nil,
				o.sources and o.sources > 0 and ("%d+ players"):format(o.sources) or nil)
			rows[#rows + 1] = { key = "cq:ti:" .. o.idx, name = cond ~= "" and cond or "Turn-in", right = pay }
			for ri, r in ipairs(o.rep) do
				local fname = R.FactionName(r.faction) or ("Faction " .. r.faction)
				local rwords = join(", ", r.change and ("%s%d rep"):format(r.change >= 0 and "+" or "", r.change) or nil,
					r.bonus and ("%+d bonus"):format(r.bonus) or nil,
					r.to and ("to %d"):format(r.to) or nil)
				rows[#rows + 1] = { key = "cq:tirep:" .. o.idx .. ":" .. ri .. ":" .. r.faction,
					name = "  " .. fname, right = rwords, atlas = "poi-town", dest = WC.Row.Place(P.thing("faction:" .. r.faction)) }
			end
		end
		local src = 0
		for _, o in ipairs(ti.obs) do src = math.max(src, o.sources or 0) end
		rows[#rows + 1] = { key = "qhow:turnin", note = ("Turn-in payout and faction reward records come from %s."):format(
			egWords(ti.build, src > 0 and src or nil, "turn_ins")) }
	end
	return { { part = "records", label = "Records", right = "", rows = rows },
		{ part = "credits", label = "Credits", right = "", rows = { { key = "qhow:credits", kind = "door", name = "Credits", right = "", dest = WC.Row.Place(P.thing("credits:1")), icon = NOTE_ICON } } } }
end

-- a flight node's name: the client's own (WowCompanion_Travel's table, Sources' S.Travel), else the game's
-- list of a map our reads put it on; nil when neither names it
function Zone.nodeName(node)
	local T = C.Sources.Travel()
	local n = T and T.Data and T.Data.nodes and T.Data.nodes[node]
	if n and n.name then return n.name end
	for map in C.Checkpoint.Keys(Store.book.taxis or {}) do
		local live = R.TaxiNodes(map)[node]
		if live and live.name then return live.name end
	end
end
-- a flight node as a row: the master our reads put there (its page), else the one others' records do,
-- else the point by its name (Zone.nodeName)
function Zone.nodeRow(node)
	local mine = Store.book.nodes and Store.book.nodes[node]
	local e = mine and Store.entryOf("npc:" .. mine.npc)
	local it
	if e then it = P.thingRow(e, nil, false)
	elseif C.Claims.Master(node) then it = P.claimThingRow({ npc = C.Claims.Master(node) })
	else it = { name = Zone.nodeName(node) or "A flight point not named", right = "", quiet = true } end
	it.key = "fl:" .. node
	return it
end
-- A flight master's flight map (this character's newest read, else another
-- character's, the section saying so): each node it reaches (Zone.nodeRow) with its cost and the stops
-- the game's route makes on the way, by name; the nodes it cannot reach counted. Returns the rows,
-- their columns and whether the read is another character's
function Zone.flightRows(e)
	if not e.chart then return {}, nil, false end
	local key,charts = e.npc or -e.object,Store.book.flights
	local mine = charts[me()]
	local f = mine and mine[key]
	local other = not f
	if other then f = charts[e.chart.who][key] end
	local reachable, unreachable = R.FlightState("Reachable"), R.FlightState("Unreachable")
	local rows, cannot = {}, 0
	for _, r in ipairs(f.rows) do
		if reachable and r.reach == reachable and r.node ~= f.node then
			local hops = 0
			for _ in tostring(r.hops or ""):gmatch("%d+") do hops = hops + 1 end
			rows[#rows + 1] = P.valuesRow(Zone.nodeRow(r.node), { r.cost and money(r.cost) or "", r.hops and tostring(hops - 1) or "" })
		elseif unreachable and r.reach == unreachable then
			cannot = cannot + 1
		end
	end
	table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	local cols = P.columns({ "Cost", "Stops", P.WHERE }, rows)
	if cannot > 0 then rows[#rows + 1] = { key = "fl:cannot", kind = "fact", name = "Can't reach", right = tostring(cannot), quiet = true } end
	return rows, cols, other
end
-- The dungeon entrances on a map, from the client's own table (WowCompanion_Travel's entrances: its
-- continent and world place, its name): the map's parents walked up to its continent (a city under a
-- zone, a zone under a continent), each entrance's world place on that continent, then down the chain
-- the map the game puts at the point at each level (C_Map.GetMapInfoAtPosition) and its rectangle on
-- the level above (C_Map.GetMapRectOnMap), so only one the game puts on this map is on it, placed as its
-- thousandths; {} when that table is not there or the map has no continent. Kept a map (the table is
-- the client's: it never changes while the game runs)
Zone.entranceMemo = {}
function Zone.entrancesOn(map)
	if Zone.entranceMemo[map] then return Zone.entranceMemo[map] end
	local out = {}
	local T = C.Sources.Travel()
	local doors = T and T.Data and T.Data.entrances
	if not doors then return out end
	-- the chain from the map up to its continent
	local chain, at = { map }, map
	for _ = 1, 8 do
		local info = R.MapInfo(at)
		if not info or info.mapType == Enum.UIMapType.Continent then break end
		at = info.parentMapID
		if not at or at <= 0 then return out end
		chain[#chain + 1] = at
	end
	local cont = chain[#chain]
	local info = R.MapInfo(cont)
	if not (info and info.mapType == Enum.UIMapType.Continent) or cont == map then return out end
	local inst, ox, oy = R.MapOrigin(cont)
	local w, h = R.MapSize(cont)
	if not (inst and w and h and w > 0 and h > 0) then return out end
	for id, d in pairs(doors) do
		if d.c == inst then
			-- the continent's x runs west to east (world y falling), its y north to south (world x falling)
			local x, y = (oy - d.y) / w, (ox - d.x) / h
			local on = x >= 0 and x <= 1 and y >= 0 and y <= 1
			for i = #chain - 1, 1, -1 do
				if not on then break end
				local child, above = chain[i], chain[i + 1]
				local here = R.MapAt(above, x, y)
				local x0, x1, y0, y1 = R.MapRect(child, above)
				on = here ~= nil and here.mapID == child and x0 ~= nil and x1 > x0 and y1 > y0
				if on then x, y = (x - x0) / (x1 - x0), (y - y0) / (y1 - y0) end
			end
			if on then out[#out + 1] = { id = id, name = d.name, x = x * 1000, y = y * 1000 } end
		end
	end
	Zone.entranceMemo[map] = out
	return out
end
-- Endpoints are map thousandths or world yards (inst, wx, wy). A taxi chart answers a
-- particular origin; a node's discovery is a separate character-specific map observation.
function Zone.travelOn(map)
	local T = C.Sources.Travel()
	local data = T and T.Data or {}
	local b, who = Store.book, me()
	local mine = b.travel and b.travel[who] or {}
	local result = { legs = {}, bound = mine.bound, build = data.build, nodes = {} }
	local inst, top, left = R.MapOrigin(map)
	local w, h = R.MapSize(map)
	local function on(p)
		if not p then return end
		if p.map == map then return p end
		if inst and w and h and w > 0 and h > 0 and p.inst == inst and p.wx and p.wy then
			local x, y = (left - p.wy) / w, (top - p.wx) / h
			if x >= 0 and x <= 1 and y >= 0 and y <= 1 then return { map = map, x = x * 1000, y = y * 1000 } end
		end
	end
	local nodes, chartsByNode = {}, {}
	for _,chart in pairs(b.flights[who] or {}) do
		local old = chart and chartsByNode[chart.node]
		if chart and chart.node and (not old or (chart.t or 0) > (old.t or 0)) then chartsByNode[chart.node] = chart end
	end
	for id, r in pairs(data.nodes or {}) do
		nodes[id] = { node = id, name = r.name, side = r.side, inst = r.c, wx = r.x, wy = r.y }
	end
	for m, charts in C.Checkpoint.Each(b.taxis or {}) do
		local chart = charts[who]
		for _, r in ipairs(chart and chart.rows or {}) do
			local n = nodes[r.node] or { node = r.node }
			nodes[r.node] = n
			if m == map then n.faction = r.faction end
			if r.known ~= nil and (not n.at or chart.t and chart.t >= n.at) then n.known, n.at = r.known, chart.t end
			if m == map and r.x and r.y then n.map, n.x, n.y = map, r.x, r.y end
		end
	end
	local live = R.TaxiNodes(map)
	for id, n in pairs(nodes) do
		if live[id] and live[id].known ~= nil then n.known, n.at, n.live = live[id].known, nil, true end
		if on(n) then result.nodes[id] = n end
	end
	local function leg(kind, a, z, evidence)
		local start, finish = on(a), on(z)
		if not (start or finish) then return end
		local row = { kind = kind, from = a, to = z, start = start, finish = finish, evidence = evidence }
		result.legs[#result.legs + 1] = row
		return row
	end
	for id, n in pairs(result.nodes) do
		local claim = {}
		for _, r in ipairs(C.Claims.Routes(id) or {}) do claim[r.to] = r end
		local chart = chartsByNode[id]
		local destinations = {}
		for to in pairs((data.flights or {})[id] or {}) do destinations[to] = true end
		for to in pairs(claim) do destinations[to] = true end
		if chart and chart.node == id then
			for _, r in ipairs(chart.rows) do if r.node ~= id then destinations[r.node] = r end end
		end
		for to, seen in pairs(destinations) do
			local dest = nodes[to] or { node = to }
			local row = leg("flight", n, dest)
			row.chart, row.chartAt = type(seen) == "table" and seen or nil, type(seen) == "table" and chart.t or nil
			local track = data.flights and data.flights[id] and data.flights[id][to]
			if row.chart and row.chart.reach ~= nil then
				if row.chart.reach == R.FlightState("Reachable") then row.usable = true
				elseif row.chart.reach == R.FlightState("Unreachable") then row.usable = false end
			end
			row.yards, row.trackSeconds = track and track.yards, track and track.seconds
			row.claim = claim[to]
			if row.claim then row.source = C.Claims.Source(row.claim.build, "flights") end
		end
	end
	local function endpoint(d) return { name = d.name, inst = d.c, wx = d.x, wy = d.y, wait = d.wait } end
	local faction = R.PlayerFaction()
	for id, tr in pairs(data.transports or {}) do
		local stops = tr.docks or tr.stops or {}
		for i, stop in ipairs(stops) do
			local dest = stops[i % #stops + 1]
			local row = leg(tr.vessel or "transport", endpoint(stop), endpoint(dest))
			if row then
				row.transport, row.side, row.shore = id, tr.side, tr.docks ~= nil
				if tr.side and faction then row.sideAllows = tr.side == "Both" or tr.side == faction end
			end
		end
	end
	for i=0,math.ceil((mine.count or 0)/B.TRAVEL_PAGE)-1 do
		C.Checkpoint.Pace()
		for _,r in ipairs(b.travel[who..":"..i]) do
			leg(r.kind, r.from.node and nodes[r.from.node] or r.from, r.to, r)
		end
	end
	if mine.bound then leg("bound", nil, mine.bound, mine.bound) end
	return result
end
-- What the map showed of itself (Book's b.taxis, b.pois, b.graveyards) and the client's own table its
-- dungeon entrances, each a section of places on it: its flight points (the client's name; its side;
-- whether this character knows it, the game's answer, else this character's read, else another's, the
-- section saying so; the master there its door), points of interest (the game's name; the map it leads
-- into, its door; the faction it belongs to), graveyards (whether one can be chosen) and dungeon
-- entrances (Zone.entrancesOn), values in columns
local function locate(it) it.placed = P.pointsPlace(it.map, it.points) end
function Zone.mapSections(map)
	local out = {}
	-- each a place on the map, its spot made when its row is first painted (a zone's list holds dozens;
	-- the preview reads it then)
	local function place(key, name, r, values, go, atlas)
		local show = not go and r.x and r.y and C.Map(map) and "map" or nil
		return { key = key, name = name, right = "", cols = #values > 0 and values or nil, map = map, dest = WC.Row.Place(go), atlas = atlas,
			kind = show and "command", action = show and { command = show, words = "Show on map" },
			points = (r.x and r.y) and { r } or nil, resolve = locate }
	end
	local function section(part, label, rows, titles)
		if #rows == 0 then return end
		table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
		out[#out + 1] = { part = part, label = label, right = tostring(#rows), rows = rows, cols = #titles > 0 and P.columns(titles, rows) or nil }
	end
	local rows, theirs = {}, false
	local taxis, other = Fmt.mineElseNewest(Store.book.taxis and Store.book.taxis[map])
	local live = R.TaxiNodes(map)
	for _, r in ipairs(taxis and taxis.rows or {}) do
		-- a point the list places on this map (a continent's list holds every zone's, unplaced)
		if r.x and r.y then
			local master = (Store.book.nodes and Store.book.nodes[r.node] and Store.book.nodes[r.node].npc) or C.Claims.Master(r.node)
			local known = live[r.node] and live[r.node].known
			if known == nil then
				known = r.known
				theirs = theirs or (other and known ~= nil)
			end
			rows[#rows + 1] = place("map:fl:" .. r.node, Zone.nodeName(r.node) or "A flight point not named", r,
				{ R.FlightFactionName(r.faction) or "", known == true and "Yes" or known == false and "No" or "" },
				master and Store.entryOf("npc:" .. master) and P.thing("npc:" .. master) or nil, "FlightMaster")
		end
	end
	section("flight-points", "Flight points" .. (theirs and Fmt.ANOTHER or ""), rows, { "Side", "Known" })
	rows = {}
	local pois = Store.book.pois and Store.book.pois[map]
	for _, r in ipairs(pois and pois.rows or {}) do
		rows[#rows + 1] = place("map:poi:" .. r.poi, R.AreaPoiName(map, r.poi) or "A place the game has not named", r,
			{ r.link and zoneName(r.link) or "", r.faction and R.FactionName(r.faction) or "" },
			r.link and P.list("zone", r.link, zoneName(r.link)) or nil)
	end
	section("points-of-interest", "Points of interest", rows, { "Leads to", "Faction" })
	rows = {}
	local graves = Store.book.graveyards and Store.book.graveyards[map]
	for _, r in ipairs(graves and graves.rows or {}) do
		rows[#rows + 1] = place("map:gy:" .. r.graveyard, r.poi and R.AreaPoiName(map, r.poi) or "Graveyard", r,
			{ r.selectable == true and "Yes" or r.selectable == false and "No" or "" })
	end
	section("graveyards", "Graveyards", rows, { "Choosable" })
	rows = {}
	for _, d in ipairs(Zone.entrancesOn(map)) do
		local go = C.Claims.Instance(d.id) and P.thing("instance:" .. d.id) or nil
		rows[#rows + 1] = place("map:door:" .. d.id, d.name or "A dungeon not named", d, {}, go)
	end
	section("dungeon-entrances", "Dungeon entrances", rows, {})
	rows = {}
	local travel = Zone.travelOn(map)
	local function endpointName(p)
		if p then return p.name or p.node or (p.map and zoneName(p.map)) end
	end
	for i, leg in ipairs(travel.legs) do
		local a, z = leg.from, leg.to
		local origin, dest = endpointName(a), endpointName(z)
		local name = origin and dest and (origin .. " to " .. dest) or origin or dest or leg.transport
		local r = leg.evidence
		local seconds = r and r.seconds or leg.claim and leg.claim.seconds or leg.trackSeconds
		local status
		if leg.usable ~= nil then status = leg.usable and "Reachable" or "Unreachable" end
		if not status and z.known ~= nil then status = z.known and "Discovered" or "Undiscovered" end
		local row = place("travel:" .. i, name and (leg.kind .. " " .. name) or leg.kind, leg.start or leg.finish,
			{ status or leg.side or "", seconds and ("%g s"):format(seconds) or "" }, nil, "poi-town")
		row.travel = true
		if row.points and leg.start and leg.finish and leg.finish.x and leg.finish.y then row.points[2] = leg.finish end
		rows[#rows + 1] = row
	end
	section("travel", "Travel", rows, { "Access", "Measured" })
	return out
end
-- the quests whose log zone other players' records put on map (Claims' QuestsOn; a quest's log zone,
-- not where it is done), a row each by level then name, one of an area within the map (a subzone, a
-- dungeon) saying the area; its title the game's once the row is painted (fill: never every row's
-- asked of the server at once), till then theirs
function Zone.zoneQuestRows(map)
	local out = {}
	for _, z in ipairs(C.Claims.QuestsOn(map, Store.book.quests)) do
		local q, c = z.quest, C.Claims.Quest(z.quest)
		out[#out + 1] = { key = "quest:" .. q, quest = q, name = c and c.title or "A quest the game has not sent yet", atlas = ART.quest,
			right = join("  ", c and c.level and c.level > 0 and ("level %d"):format(c.level) or nil, z.area and (R.AreaName(z.area) or ("area %d"):format(z.area)) or nil,
				Fmt.otherSide(c and c.side)),
			level = c and c.level or 0, link = { quest = q }, dest = WC.Row.Place(P.thing("quest:" .. q)), quiet = true, resolve = Zone.questName }
	end
	table.sort(out, function(a, b) return a.level < b.level or (a.level == b.level and (a.name < b.name or (a.name == b.name and a.key < b.key))) end)
	return out
end
function Zone.questName(it) it.name = questTitle(it.quest) or it.name end
-- Objective verbs for the quest's Asks section.
Zone.OBJ = { monster = "Kill", item = "Bring", object = "Use", gameobject = "Use", gameObject = "Use",
	talkTo = "Talk to", areaTrigger = "Reach", areaTriggerEnter = "Enter", event = "Do", reputation = "Reach", money = "Pay" }
-- Objective progress, item uses, gossip steps and observed spots for quest q (EG Link's objectives,
-- item_uses.quests and quest cache's startItemId/itemDrops), showing "used here", "counter advanced
-- here" and "event ended here" separately.
local function claimQuestObjectiveRows(q, c, qo, questFacts, questLinks, askRows, out)
	if not qo then return end
	if qo.failed and qo.failed.times > 0 then
		questFacts[#questFacts + 1] = { key = "cq:failed", kind = "fact", name = "Can fail", right = plural(qo.failed.times, "time recorded", "times recorded") }
	end
	if qo.startItem then
		questLinks[#questLinks + 1] = itemRow(qo.startItem, "starts this quest", { key = "cq:start:" .. qo.startItem })
	end
	local objItems = {}
	for _, o in ipairs(c and c.objectives or {}) do
		if o.kind == "item" and o.id then objItems[o.id] = true end
	end
	for _, d in ipairs(qo.itemDrops or {}) do
		local n = d.count and d.count > 1 and (" x%d"):format(d.count) or ""
		if not objItems[d.item] then
			askRows[#askRows + 1] = itemRow(d.item, "Drops for quest" .. n, { key = "cq:drop:" .. d.item })
		end
	end
	local actionRows, whereRows = {}, {}
	for _, g in ipairs(qo.gossip or {}) do
		local words = join(", ", g.option and ("option #" .. g.option) or "talk",
			g.soon > 0 and ("%dx right before progress"):format(g.soon) or nil,
			g.before > 0 and ("%dx before end"):format(g.before) or nil)
		local r = P.claimThingRow(g.npc and { npc = g.npc } or { object = g.object }, words)
		r.key = "cq:gossip:" .. (g.npc and ("n" .. g.npc) or ("o" .. (g.object or 0))) .. ":" .. (g.option or 0)
		actionRows[#actionRows + 1] = r
	end
	for _, u in ipairs(qo.itemUses or {}) do
		local iname = itemName(u.item) or C.Claims.ItemName(u.item) or ("Item " .. u.item)
		local objParts = {}
		for _, ob in ipairs(u.objectives or {}) do
			objParts[#objParts + 1] = ("obj %d (%dx)"):format(ob.idx, ob.count)
		end
		local genericTargets = {}
		for _, tg in ipairs(u.targets or {}) do
			if tg.kind then genericTargets[#genericTargets + 1] = ("%s (%dx)"):format(tg.kind, tg.count) end
		end
		local right = join("  ", u.spell and R.SpellName(u.spell) or nil,
			u.progressed > 0 and ("%d/%d advanced"):format(u.progressed, u.uses) or plural(u.uses, "use", "uses"),
			#objParts > 0 and table.concat(objParts, ", ") or nil,
			#genericTargets > 0 and ("on " .. table.concat(genericTargets, ", ")) or nil)
		actionRows[#actionRows + 1] = itemRow(u.item, right, { key = "cq:use:" .. u.item, spell = u.spell })
		for ti, tg in ipairs(u.targets or {}) do
			if tg.npc or tg.object then
				local r = P.claimThingRow(tg.npc and { npc = tg.npc } or { object = tg.object },
					("use %s (%dx)"):format(iname, tg.count))
				r.key = "cq:usetg:" .. u.item .. ":" .. ti
				actionRows[#actionRows + 1] = r
			end
		end
		for _, r in ipairs(P.placeRows("cq:usept:" .. u.item .. ":", u.points or {}, iname .. " — used here", ART.log)) do
			whereRows[#whereRows + 1] = r
		end
	end
	local tickIds = {}
	for idx in pairs(qo.ticks or {}) do tickIds[#tickIds + 1] = idx end
	table.sort(tickIds)
	for _, idx in ipairs(tickIds) do
		local t = qo.ticks[idx]
		local label = R.QuestObjective(q, idx)
			or (t.kind and ("%s %d"):format(Zone.OBJ[t.kind] or t.kind, t.idx))
			or ("Objective %d"):format(t.idx)
		local detail = join(", ", t.required and t.required > 0 and ("need " .. t.required) or nil,
			t.gains > 0 and ("%dx"):format(t.gains) or nil)
		local name = label .. " — counter advanced here"
		local pts = P.placeRows("cq:tick:" .. idx .. ":", t.points or {}, name, ART.log)
		if #pts > 0 then
			for _, r in ipairs(pts) do
				if detail ~= "" then r.right = join("  ", r.right, detail) end
				whereRows[#whereRows + 1] = r
			end
		elseif t.gains > 0 then
			whereRows[#whereRows + 1] = { key = "cq:tick:" .. idx .. ":none", name = name, right = join("  ", "no map spot", detail) }
		end
	end
	if qo.completed and qo.completed.times > 0 then
		local name = ("Event ended here (%s)"):format(plural(qo.completed.times, "time", "times"))
		local pts = P.placeRows("cq:end:", qo.completed.points or {}, name, ART.ready)
		if #pts > 0 then
			for _, r in ipairs(pts) do whereRows[#whereRows + 1] = r end
		else
			whereRows[#whereRows + 1] = { key = "cq:end:none", name = "Event ended here", right = plural(qo.completed.times, "time", "times") }
		end
	end
	if #actionRows > 0 then out[#out + 1] = { part = "actions", label = "Actions", right = tostring(#actionRows), rows = actionRows } end
	if #whereRows > 0 then out[#out + 1] = { part = "where", label = "Where", right = tostring(#whereRows), rows = whereRows } end
end
-- This character's standing with factionId (live C_Reputation, else Harvest/Character.lua's latest
-- recorded standing), formatted as words ("Friendly 3500"); nil when unknown.
function Zone.standingWords(factionId)
	local live = R.FactionStanding(factionId)
	if live then
		local label = live.reaction and R.StandingName(live.reaction) or nil
		return join(" ", label, live.standing and tostring(live.standing) or nil)
	end
	local rec = Store.book.reps and Store.book.reps[me()] and Store.book.reps[me()][factionId]
	if rec then
		local label = rec.reaction and R.StandingName(rec.reaction) or nil
		return join(" ", label, rec.standing and tostring(rec.standing) or nil)
	end
	return nil
end

function Zone.claimQuestSections(q, c)
	local out = {}
	local also = C.Claims.AlsoDone(q)
	if also then
		-- whose records, plainly: "EG Link, 2+ players" (R16 brd-1: "2 characters, 2 members, build
		-- 1.60.1.71139")
		local rows = { { key = "also:sample", note = egWords(nil, also.members) } }
		for _, id in ipairs(also.before) do
			rows[#rows + 1] = { key = "also:" .. id, name = questName(id), link = { quest = id }, dest = WC.Row.Place(P.thing("quest:" .. id)) }
		end
		out[#out + 1] = { part = "these-characters-had-also-done", label = "These characters had also done", right = tostring(#also.before), rows = rows }
	end
	local qo = C.Claims.QuestObjectives(q)
	local ti = C.Claims.TurnIn(q)
	if not (c or qo or ti) then return out end
	local questFacts, questLinks = {}, {}
	if c then
		if c.level then questFacts[#questFacts + 1] = { key = "cq:level", kind = "fact", name = "Level", right = c.minLevel and c.minLevel ~= c.level and ("%d, taken from %d"):format(c.level, c.minLevel) or tostring(c.level) } end
		-- its log zone (the game's name of the area), whether it is for this character's race (when it is for
		-- some races only)
		if c.zone then questFacts[#questFacts + 1] = { key = "cq:zone", kind = "fact", name = "Log zone", right = R.AreaName(c.zone) or ("Area %d"):format(c.zone) } end
		if c.races and c.races ~= "*" then
			local ours = C.Claims.ForRace(c.races, R.PlayerRace())
			questFacts[#questFacts + 1] = { key = "cq:race", kind = "fact", name = "Race", right = ours and "yours" or ours == false and "not yours" or "some races" }
		end
		if Fmt.SIDE[c.side or ""] then questFacts[#questFacts + 1] = { key = "cq:side", kind = "fact", name = "Side", right = Fmt.SIDE[c.side] } end
		for _, pq in ipairs(c.prev) do
			if FX.questSeen(pq) or C.Claims.BaselineName("quest", pq) then
				questLinks[#questLinks + 1] = { key = "cq:prev:" .. pq, name = questTitle(pq) or "A quest the game has not sent yet", right = "before it",
				atlas = ART.quest, link = { quest = pq }, dest = WC.Row.Place(P.thing("quest:" .. pq)) }
			end
		end
		if c.next and (FX.questSeen(c.next) or C.Claims.BaselineName("quest", c.next)) then
			questLinks[#questLinks + 1] = { key = "cq:next", name = questTitle(c.next) or "A quest the game has not sent yet", right = "after it",
				atlas = ART.quest, link = { quest = c.next }, dest = WC.Row.Place(P.thing("quest:" .. c.next)) }
		end
	end
	local askRows = {}
	for i, o in ipairs(c and c.objectives or {}) do
		local verb = Zone.OBJ[o.kind] or "Do"
		local n = o.amount and o.amount > 1 and (" x%d"):format(o.amount) or ""
		local key = "cq:obj:" .. i .. (o.objectiveId and (":" .. o.objectiveId) or "")
		if o.kind == "item" and o.id then
			askRows[#askRows + 1] = itemRow(o.id, verb .. n, { key = key, objectiveId = o.objectiveId })
		elseif (o.kind == "monster" or o.kind == "talkTo" or o.kind == "object" or o.kind == "gameobject" or o.kind == "gameObject") and o.id then
			local r = P.claimThingRow((o.kind == "monster" or o.kind == "talkTo") and { npc = o.id } or { object = o.id }, verb .. n)
			r.key, r.objectiveId = key, o.objectiveId
			askRows[#askRows + 1] = r
		else
			askRows[#askRows + 1] = { key = key, kind = "fact", name = ("%s %s"):format(verb, o.kind ~= "" and o.kind or "something"), right = n, objectiveId = o.objectiveId }
		end
	end
	claimQuestObjectiveRows(q, c, qo, questFacts, questLinks, askRows, out)
	local questRows = {}
	for _, r in ipairs(questFacts) do questRows[#questRows + 1] = r end
	for _, r in ipairs(questLinks) do questRows[#questRows + 1] = r end
	if #questRows > 0 then out[#out + 1] = { part = "quest", label = "Quest", right = "", rows = questRows } end
	if #askRows > 0 then out[#out + 1] = { part = "asks", label = "Asks", right = tostring(#askRows), rows = askRows } end
	return out
end

-- Connected components of an instance's encounters under EG Link's sameRun co-occurrence graph:
-- encounters fought in the same instance copy share a wing (e.g. Dire Maul, Scarlet Monastery).
local function instanceWings(encIds)
	local has, adj = {}, {}
	for _, eid in ipairs(encIds) do has[eid], adj[eid] = true, {} end
	for _, eid in ipairs(encIds) do
		local enc = C.Claims.Encounter(eid)
		for _, sr in ipairs(enc and enc.sameRun or {}) do
			if has[sr.encounter] and sr.runs > 0 then
				adj[eid][sr.encounter] = true
				adj[sr.encounter][eid] = true
			end
		end
	end
	local seen, wings = {}, {}
	for _, eid in ipairs(encIds) do
		if not seen[eid] then
			local comp, q, h = {}, { eid }, 1
			seen[eid] = true
			while h <= #q do
				local cur = q[h]
				h = h + 1
				comp[#comp + 1] = cur
				for nxt in pairs(adj[cur]) do
					if not seen[nxt] then
						seen[nxt] = true
						q[#q + 1] = nxt
					end
				end
			end
			table.sort(comp)
			wings[#wings + 1] = comp
		end
	end
	return wings
end

-- An instance's page (instance:<mapId>): outside entrance (WowCompanion_Travel), bosses grouped into
-- wings by sameRun co-occurrence, quests offered/turned in inside with NPC identity hidden, and provenance.
function Zone.instanceSections(mapId)
	local out = {}
	local inst = C.Claims.Instance(mapId)
	if not inst then return out end
	local T = C.Sources.Travel()
	local door = T and T.Data and T.Data.entrances and T.Data.entrances[mapId]
	if door then
		out[#out + 1] = { part = "entrance", label = "Entrance", right = "", kind = "facts", rows = {
			{ key = "inst:door", kind = "fact", name = door.name or inst.name or ("Instance " .. mapId),
				-- a place is words or a map door, never raw world yards on a page (the player, 2026-12-11)
				right = "", atlas = "poi-town" } } }
	end
	local wings = instanceWings(inst.encounters)
	for wi, comp in ipairs(wings) do
		local rows = {}
		for _, eid in ipairs(comp) do
			local enc = C.Claims.Encounter(eid)
			local ename = Fmt.encounterName(eid)
			local right = enc and ("%d/%d kills, %s"):format(enc.kills, enc.pulls, plural(enc.runs, "run", "runs")) or ""
			rows[#rows + 1] = { key = "inst:enc:" .. eid, name = ename, right = right, atlas = ATLAS.creature,
				dest = WC.Row.Place(P.thing("encounter:" .. eid)) }
		end
		local label = #wings > 1 and ("Wing %d bosses"):format(wi) or "Bosses"
		out[#out + 1] = { part = "bosses", label = label, right = tostring(#rows), rows = rows }
	end
	local qrows = {}
	for _, h in ipairs(inst.offers) do
		qrows[#qrows + 1] = { key = "inst:off:" .. h.quest, name = questName(h.quest),
			right = ("offered inside (%s)"):format(plural(h.visits, "visit", "visits")),
			atlas = ART.quest, link = { quest = h.quest }, dest = WC.Row.Place(P.thing("quest:" .. h.quest)) }
	end
	for _, h in ipairs(inst.takes) do
		qrows[#qrows + 1] = { key = "inst:take:" .. h.quest, name = questName(h.quest),
			right = ("turned in inside (%s)"):format(plural(h.visits, "visit", "visits")),
			atlas = ART.ready, link = { quest = h.quest }, dest = WC.Row.Place(P.thing("quest:" .. h.quest)) }
	end
	if #qrows > 0 then out[#out + 1] = { label = "Quests inside (NPC hidden)", right = tostring(#qrows), rows = qrows } end
	local hrows = { { key = "inst:src", kind = "fact", name = "Bosses and quests inside", right = egWords(inst.build, inst.sources, "encounters") },
		{ key = "inst:credits", kind = "door", name = "Credits", right = "", dest = WC.Row.Place(P.thing("credits:1")), icon = NOTE_ICON } }
	out[#out + 1] = { part = "how-we-know", label = "How we know", right = "", rows = hrows }
	return out
end

-- A boss encounter's page (encounter:<encId>): instance link, pulls/kills/runs, difficulties, pull
-- positions, boss creatures, co-occurring encounters (sameRun wing), rolled loot by quality threshold,
-- and provenance.
function Zone.encounterSections(encId)
	local out = {}
	local enc = C.Claims.Encounter(encId)
	local rollKeys = C.Claims.EncounterRolls(encId)
	if not (enc or #rollKeys > 0) then return out end
	if enc then
		if enc.map then
			local inst = C.Claims.Instance(enc.map)
			out[#out + 1] = { part = "instance", label = "Instance", right = "", rows = {
				{ key = "enc:inst", name = (inst and inst.name) or ("Instance " .. enc.map),
					right = "", atlas = "poi-town", dest = WC.Row.Place(P.thing("instance:" .. enc.map)) } } }
		end
		local rows = {}
		rows[#rows + 1] = { key = "enc:counts", kind = "fact", name = "Combat log runs",
			right = ("%d pulls, %d kills, %s"):format(enc.pulls, enc.kills, plural(enc.runs, "run", "runs")) }
		if #enc.difficulties > 0 then
			local ds = {}
			for _, d in ipairs(enc.difficulties) do
				local dname = R.DifficultyName(d.id) or ("Difficulty " .. d.id)
				ds[#ds + 1] = ("%s (%d)"):format(dname, d.pulls)
			end
			rows[#rows + 1] = { key = "enc:diff", kind = "fact", name = "Difficulties", right = table.concat(ds, ", ") }
		end
		if #enc.positions > 0 then
			-- where it was pulled (Fmt.placeWords: an instance's name where no zone map of the client's
			-- holds its ground; its world yards say nothing a player can find)
			rows[#rows + 1] = { key = "enc:pos", kind = "fact", name = "Pulled", right = Fmt.placeWords(Fmt.pullSpots(enc)) or plural(#enc.positions, "spot", "spots") }
		end
		out[#out + 1] = { part = "encounter", label = "Encounter", right = "", kind = "facts", rows = rows }
		if #enc.bosses > 0 then
			local brows = {}
			for _, npc in ipairs(enc.bosses) do brows[#brows + 1] = P.claimThingRow({ npc = npc }) end
			out[#out + 1] = { part = "bosses", label = "Bosses", right = tostring(#brows), rows = brows }
		end
		if #enc.sameRun > 0 then
			local sorted = {}
			for _, sr in ipairs(enc.sameRun) do sorted[#sorted + 1] = sr end
			table.sort(sorted, function(a, b) return a.runs > b.runs or (a.runs == b.runs and a.encounter < b.encounter) end)
			local srows = {}
			for _, sr in ipairs(sorted) do
				local oname = Fmt.encounterName(sr.encounter)
				srows[#srows + 1] = { key = "enc:same:" .. sr.encounter, name = oname,
					right = ("%d of %d runs"):format(sr.runs, enc.runs), atlas = ATLAS.creature,
					dest = WC.Row.Place(P.thing("encounter:" .. sr.encounter)) }
			end
			out[#out + 1] = { label = "Same run (wing)", right = tostring(#srows), rows = srows }
		end
	end
	local rollSrcs = {}
	for _, rkey in ipairs(rollKeys) do
		local rl = C.Claims.Roll(rkey)
		if rl then
			local total = rl.kills + rl.unconfirmed
			local label = ("Rolled loot (%s)"):format(Loot.thresholdName(rl.threshold))
			local sub = rl.unconfirmed > 0
				and ("%d confirmed, %d unconfirmed"):format(rl.kills, rl.unconfirmed)
				or plural(rl.kills, "kill", "kills")
			local rrows = {}
			local items = {}
			for _, it in ipairs(rl.items) do items[#items + 1] = it end
			table.sort(items, function(a, b) return a.drops > b.drops or (a.drops == b.drops and a.item < b.item) end)
			for _, it in ipairs(items) do
				rrows[#rrows + 1] = itemRow(it.item, "", { quiet = true, key = "eroll:" .. rl.threshold .. ":" .. it.item,
					cols = { total > 0 and ("%d of %d"):format(it.drops, total) or tostring(it.drops), Loot.each(it.drops, it.quantity) } })
			end
			if #rrows > 0 then
				out[#out + 1] = { part = "rolls", label = label, right = sub, cols = P.columns({ "Rolled", "Each" }, rrows), rows = rrows }
			end
			rollSrcs[#rollSrcs + 1] = egWords(rl.build, rl.sources, "loot")
		end
	end
	local hrows = {}
	if enc then hrows[#hrows + 1] = { key = "enc:how", kind = "fact", name = "Kills and pulls", right = egWords(enc.build, enc.sources, "encounters") } end
	for i, rs in ipairs(rollSrcs) do hrows[#hrows + 1] = { key = "enc:rhow:" .. i, kind = "fact", name = "Loot rolls", right = rs } end
	hrows[#hrows + 1] = { key = "enc:credits", kind = "door", name = "Credits", right = "", dest = WC.Row.Place(P.thing("credits:1")), icon = NOTE_ICON }
	out[#out + 1] = { part = "how-we-know", label = "How we know", right = "", rows = hrows }
	return out
end

-- A faction's page (faction:<id>): this character's live and Harvest-recorded standing, quests
-- paying reputation (measured turn-ins and cache rewards), and creatures paying reputation on kill.
function Zone.factionSections(factionId)
	local out = {}
	local srows = {}
	local live = R.FactionStanding(factionId)
	if live then
		local label = live.reaction and R.StandingName(live.reaction) or "Standing"
		local range = live.min and live.max and (" (%d / %d)"):format((live.standing or 0) - live.min, live.max - live.min) or ""
		srows[#srows + 1] = { key = "fac:live", kind = "fact", name = "Live standing",
			right = ("%s %s%s"):format(label, live.standing and tostring(live.standing) or "", range) }
	end
	local mine = Store.book.reps and Store.book.reps[me()] and Store.book.reps[me()][factionId]
	if mine then
		local label = mine.reaction and R.StandingName(mine.reaction) or "Standing"
		srows[#srows + 1] = { key = "fac:mine", kind = "fact", name = "Recorded standing",
			right = join("  ", label, mine.standing and tostring(mine.standing) or nil, mine.t and dayWords(mine.t) or nil) }
	end
	if #srows > 0 then out[#out + 1] = { part = "your-standing", label = "Your standing", right = "", kind = "facts", rows = srows } end
	local fr = C.Claims.FactionRep(factionId)
	if fr then
		if #fr.quests > 0 then
			local qrows = {}
			for _, qid in ipairs(fr.quests) do
				local ti = C.Claims.TurnIn(qid)
				local obsVal, listVal
				for _, o in ipairs(ti and ti.obs or {}) do
					for _, r in ipairs(o.rep) do
						if r.faction == factionId and r.change then obsVal = r.change break end
					end
					if obsVal then break end
				end
				for _, r in ipairs(ti and ti.rewards or {}) do
					if r.faction == factionId and r.amount then listVal = r.amount break end
				end
				local right = obsVal and ("%s%d rep (observed)"):format(obsVal >= 0 and "+" or "", obsVal)
					or listVal and ("%s%d rep (listed)"):format(listVal >= 0 and "+" or "", listVal) or ""
				qrows[#qrows + 1] = { key = "fac:q:" .. qid, name = questName(qid), right = right,
					atlas = ART.quest, link = { quest = qid }, dest = WC.Row.Place(P.thing("quest:" .. qid)) }
			end
			out[#out + 1] = { part = "quests", label = "Quests" .. Loot.EG, right = tostring(#qrows), rows = qrows }
		end
		if #fr.creatures > 0 then
			local crows = {}
			for _, nid in ipairs(fr.creatures) do
				local cp = C.Claims.CreaturePay(nid)
				local chg
				for _, r in ipairs(cp and cp.rep or {}) do
					if r.faction == factionId then chg = r.change break end
				end
				local right = chg and ("%s%d rep"):format(chg >= 0 and "+" or "", chg) or ""
				local row = P.claimThingRow({ npc = nid }, right)
				row.key = "fac:npc:" .. nid
				crows[#crows + 1] = row
			end
			out[#out + 1] = { part = "creatures", label = "Creatures" .. Loot.EG, right = tostring(#crows), rows = crows }
		end
	end
	return out
end
