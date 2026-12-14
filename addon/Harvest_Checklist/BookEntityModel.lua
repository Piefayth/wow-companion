-- Creature and object summaries, services and provenance.
local C = HarvestChecklist
local B, T, R, S = C.Book, C.Places, C.Game, WC.Style
local Fmt, Store, P, Loot = C.BookFormat, C.BookStore, C.BookPlaces, C.BookLootModel
local Zone = C.BookZoneModel
local questTitle, me, questsOf, zoneName, isWide = Fmt.questTitle, Fmt.me, Fmt.questsOf, Fmt.zoneName, Fmt.isWide
local player, yards, day, money, pct = Fmt.player, Fmt.yards, Fmt.day, Fmt.money, Fmt.pct
local join, plural, levels, whereWords, gapsOf = Fmt.join, Fmt.plural, Fmt.levels, Fmt.whereWords, Fmt.gapsOf
local questState, quests, ICONS, QUEST_WORDS, QUEST_ORDER = Fmt.questState, Fmt.quests, Fmt.ICONS, Fmt.QUEST_WORDS, Fmt.QUEST_ORDER
local ART, SERVICE, TRAINER, CLASS, NO_ICON = Fmt.ART, Fmt.SERVICE, Fmt.TRAINER, Fmt.CLASS, Fmt.NO_ICON
local COIN_ICON, NOTE_ICON, ATLAS, price, REPAIR_ATLAS = Fmt.COIN_ICON, Fmt.NOTE_ICON, Fmt.ATLAS, Fmt.price, Fmt.REPAIR_ATLAS
local names, dayWords, egWords = Fmt.names, Fmt.dayWords, Fmt.egWords
local itemRow, levelKey = P.itemRow, P.levelKey
local unseenUnder = Loot.unseenUnder
local Entity = WC.Kept("HarvestChecklist/BookEntityModel")
C.BookEntityModel = Entity

Entity.REACTION = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }

-- Facts under the map on a creature's or object's own page, as entries for Style.Summary:
-- omits what the left column already shows (level, type, class, zone) and omits third-party
-- spot counts when the player already placed the thing (provenance lives behind How we know).
-- Importance roles ("lead", "secondary", "detail") are declared explicitly from domain structure
-- (never inferred from wording):
--   - Farmed hostile (non-rare combat creature with kill worth): Kill worth leads (with gathering/
--     coin as its subordinate breakdown); distance is secondary; kills and reaction are details.
--   - Rare (rare / rareelite, observed or claimed): distance leads (finding it comes first);
--     kill worth (when known) is secondary; kills, reaction, caveats, and heat are details.
--   - Utility NPC (vendor, trainer, quest giver, service): distance leads; hostile/unfriendly
--     reaction or seasonal holiday elevates to secondary; friendly reaction and caveats are details.
--   - Object: distance leads; opened count and caveats follow as details.
function Entity.heatRow(e, map, placed, opts)
	if opts and opts.coverage then
		return { "Here", opts.coverage, role="detail", sub=opts.detail, hasSubSlot=true }
	end
	if not (opts and opts.heat and not opts.fused and e.npc and map) then return end
	local a,fresh = C.Places.OccupancyKept(C.Facts(),map,e.npc)
	local ground = placed and placed.drawn
	if ground == nil then ground = opts.drawn or false end
	local view = a and a.views and a.views[ground]
	if view == nil then view = Store.heatView(e.npc..":"..map,placed) end
	local most = view and view.most
	local settled = C.Ready() and ((fresh and not a) or (view ~= nil and placed and placed.drawn ~= nil))
	local value = most and ("%d of %d looks"):format(most[1], most[2])
		or settled and "no looks" or Fmt.PENDING
	local sub = view and view.empty and view.empty > 0 and ("%d empty (%d+ looks)"):format(view.empty, Fmt.OCC_EMPTY) or nil
	local row = { "Heat", value, role = "detail", sub = sub, hasSubSlot = true }
	-- Reserve both widths before the occupancy job finishes. Each path point can
	-- count once per square. Looks extend one nameplate reach past each map edge.
	local path, m, grid = C.Facts().paths[map], C.Map(map), C.Grid
	if path and m then
		local function span(size)
			return math.floor((size + grid.REACH) / grid.SHAPE) - math.floor(-grid.REACH / grid.SHAPE) + 1
		end
		row.sample = ("%d of %d looks"):format(path.n,path.n)
		row.subSample = ("%d empty (%d+ looks)"):format(span(m.w) * span(m.h), Fmt.OCC_EMPTY)
	end
	return row
end

function Entity.thingFactRows(it, placed, opts)
	local rows = {}
	local e = it and it.e
	if not e then return rows end
	local pmap, px, py = player()
	local away, awaySub, whereText
	if it.map and it.map == pmap then
		whereText = not it.pending and whereWords(placed, px, py, true, true) or nil
		if it.pending then
			away = "…"
		else
			local k, near, far = B.Place(placed, px, py)
			if k == "spot" then
				away = near and yards(near) or "Known"
				awaySub = placed.reference and C.Claims.REFERENCE or placed.rank==3 and "Estimated spot" or nil
			elseif k == "roams" then
				if near then away, awaySub = yards(near), "Roams" else away = "Roams" end
			elseif k == "area" then
				if near then
					local n, f = math.floor(near + 0.5), far and math.floor(far + 0.5) or nil
					if n == 0 then
						away = yards(0)
						awaySub = (f and f > 0) and ("within " .. yards(f)) or nil
					else
						away = yards(n)
						awaySub = (f and f > n) and ("to " .. yards(f)) or nil
					end
				else
					away = "In zone"
				end
			else
				away = "Unknown"
			end
		end
	end
	local when, on = Fmt.during(e)
	local holiday = when and ("%s, %s"):format(when, on and "on now" or "off") or nil
	local holidayTone = (when and not on) and "bad" or nil
	local function add(label, value, role, extra)
		local r = { label, value, role = role }
		if extra then
			for k, v in pairs(extra) do r[k] = v end
		end
		rows[#rows + 1] = r
	end
	local function addAway(role)
		add("Away", away, role, { sample = S.YARD_SAMPLE, hasSubSlot = true,
			sub = awaySub, subSample = "within " .. S.YARD_SAMPLE })
	end
	if e.npc then
		local word = B.Word(e)
		local cls = e.class or (e.claims and e.claims.class)
		local isRare = cls == "rare" or cls == "rareelite"
		local isUtility = word ~= "creature"
		local worth, included, coin, times, missing = Loot.killWorth(e.npc)
		local reaction = Entity.REACTION[e.reaction or 0]
		local function fact(label, value, extra)
			add(label, value, #rows == 0 and "lead" or "secondary", extra)
		end
		if away and (isUtility or isRare) then addAway("lead") end
		if worth then
			local sub = missing > 0 and ("%d unpriced"):format(missing) or ("%d resolved"):format(times)
			fact("Est. kill worth", money(worth, true), { sub = sub })
		elseif missing and missing > 0 then
			fact("Kill worth", ("%d unpriced"):format(missing))
		end
		if away and not (isUtility or isRare) then addAway(#rows == 0 and "lead" or "secondary") end
		if holiday then fact("Holiday", holiday, { tone = holidayTone }) end
		if e.kills > 0 then add("Killed", S.Count(e.kills), #rows == 0 and "lead" or away and "detail" or "secondary") end
		if not it.map then fact("Place", Fmt.context(e) or "not recorded") end
		if reaction then
			local hostile = isUtility and e.reaction <= 3
			add("Reaction", reaction, #rows == 0 and "lead" or hostile and "secondary" or "detail", { tone = hostile and "bad" or nil })
		end
		for _, s in ipairs(included or {}) do
			add("Incl. " .. s.label, s.worth and money(s.worth, true) or "Unpriced", "detail",
				{ sub = s.missing > 0 and ("%d unpriced"):format(s.missing) or ("%d gathers"):format(s.times) })
		end
		if coin and coin > 0 then add("Mean coin", money(coin, true), "detail") end
	else
		local openedShown = false
		if away then
			addAway("lead")
			if holiday then add("Holiday", holiday, "secondary", { tone = holidayTone }) end
		elseif holiday then
			add("Holiday", holiday, "lead", { tone = holidayTone })
			if not it.map then add("Place", Fmt.context(e) or "not recorded", "secondary") end
		elseif not it.map then
			add("Place", Fmt.context(e) or "not recorded", "lead")
		elseif (e.opened or 0) > 0 then
			add("Opened", S.Count(e.opened), "secondary")
			openedShown = true
		end
		if (e.opened or 0) > 0 and not openedShown then add("Opened", S.Count(e.opened), "detail") end
	end
	if e.unseen and C.Ready() then
		add("", "Others only", "detail")
	elseif placed and placed.claimed then
		add("Place", "others'", "detail")
	end
	rows[#rows + 1] = Entity.heatRow(e, it.map, placed, opts)
	return rows, whereText
end

-- an entry's sections: { { label, right, rows } }
-- what a creature is, as our records read it: its levels (the range of every one read), and its
-- classification, creature type, unit class and PvP flag as last read; a type or class the game
-- does not name, no row (never its bare number)
function Entity.creatureRows(e)
	local rows = {}
	local lv = levels(e)
	if lv then rows[#rows + 1] = { key = "cr:level", kind = "fact", name = "Level", right = lv:gsub("^level ", "") } end
	if CLASS[e.class or ""] then rows[#rows + 1] = { key = "cr:class", kind = "fact", name = "Kind", right = CLASS[e.class] } end
	local ctype, uclass = Entity.typeName(e), e.uclass and R.ClassName(e.uclass)
	if ctype then rows[#rows + 1] = { key = "cr:type", kind = "fact", name = "Type", right = ctype } end
	if uclass then rows[#rows + 1] = { key = "cr:uclass", kind = "fact", name = "Class", right = uclass } end
	if e.pvp then rows[#rows + 1] = { key = "cr:pvp", kind = "fact", name = "PvP", right = "flagged" } end
	return rows
end
-- The press that targets a creature and marks it (the player's ask: "target and mark the NPC from the
-- compendium"): the game takes a target and a raid mark only from the player's press, so it is a macro on
-- a secure button. Its target is the creature's name as the game's client gave it (its
-- tooltip, C.NpcGameName: never a player's record of it nor a stand-in), and the game's /targetexact
-- finds the nearest unit of that name, whichever one that is. The current target is cleared first, so a
-- name not in reach marks nothing (never the target held before); the mark is the skull (/tm 8), kept if
-- it is there already ("!"). The commands are the client's own words for them (R.SlashWord). nil when
-- the client has not named it, or a name a macro line cannot hold
function Entity.targetMacro(npc)
	local name = C.NpcGameName(npc)
	if not name then return nil end
	local clear, exact, mark = R.SlashWord("CLEARTARGET"), R.SlashWord("TARGET_EXACT"), R.SlashWord("TARGET_MARKER")
	if not (clear and exact and mark) or name:find("[\n;%[%]]") then return nil end
	return ("%s\n%s %s\n%s [@target,exists] !8"):format(clear, exact, name, mark)
end
-- our creature type's name as its row says it: the game's, never type 10 (the client's "Not
-- specified": a row that says nothing); nil when there is no row
Entity.NO_TYPE = 10
function Entity.typeName(e)
	return e.ctype and e.ctype ~= Entity.NO_TYPE and R.CreatureTypeName(e.ctype) or nil
end

-- Reverse links must also respect evidence on the linked quest.
function Entity.reference(e, loot)
	local b = (e.npc and C.Claims.BaselineNpc or C.Claims.BaselineObject)(e.npc or e.object)
	if not b then return end
	local ref, c = {}, e.claims or {}
	if not (c.name or e.npc and C.NpcGameName(e.npc)) then ref.name = b.name end
	if e.npc then
		if not Fmt.titleOf(e) then ref.title = b.title end
		local side, fallback = Fmt.npcSide(e)
		if fallback then ref.side = side end
		local services = C.BookIndex.serviceHints(e,b)
		if next(services) then ref.services = services end
	end
	if not (e.level or c.lo or c.drops and c.drops.lo) then ref.lo, ref.hi = b.lo, b.hi end
	if not (e.class or c.class) then ref.rank = b.rank end
	if #b.drops > 0 and not next(loot or Entity.lootWays(e)) then ref.drops = b.drops end
	local points = P.referencePoints(e)
	if next(points) then ref.points = points end
	if not next(e.maps) and not next(points) and #b.instances == 0 and b.zone ~= "" then ref.zone = b.zone end
	if #b.instances > 0 then ref.instances = b.instances end
	local offers, takes = next(c.offers or {}), next(c.takes or {}) or next(e.handins)
	for q in pairs(e.offers) do
		offers, takes = offers or B.Gives(e,q), takes or B.Takes(e,q)
	end
	for _, role in ipairs({ {"starts","givers",offers}, {"ends","enders",takes} }) do
		local key = role[1]
		if not role[3] then
			for _, q in ipairs(b[key]) do
				local gap = Zone.reference(q)
				if gap and gap[role[2]] then
					ref[key] = ref[key] or {}
					ref[key][#ref[key]+1] = q
				end
			end
		end
	end
	if next(ref) then ref.source = C.Claims.BaselineSource(); return ref end
end
local function referenceRows(ref)
	local rows = {}
	local function fact(key, name)
		if name then rows[#rows+1] = { key="ref:" .. key, name=name, right=C.Claims.REFERENCE } end
	end
	fact("name", ref.name)
	fact("title", ref.title)
	fact("side", Fmt.SIDE[ref.side])
	if ref.services then
		local labels = {}
		for _,label in pairs(ref.services) do labels[#labels+1] = label end
		table.sort(labels)
		fact("services", table.concat(labels,", "))
	end
	if ref.lo then fact("level", "Level " .. ref.lo .. (ref.hi and ref.hi ~= ref.lo and "-" .. ref.hi or "")) end
	fact("rank", CLASS[ref.rank])
	fact("zone", Fmt.referenceZone(ref.zone))
	for _, area in ipairs(ref.instances or {}) do
		fact("instance:" .. area, "Inside " .. Fmt.instanceName(area))
	end
	for _, q in ipairs(ref.starts or {}) do rows[#rows+1] = P.referenceRow("quest", q, "Starts") end
	for _, q in ipairs(ref.ends or {}) do rows[#rows+1] = P.referenceRow("quest", q, "Ends") end
	for _, id in ipairs(ref.drops or {}) do rows[#rows+1] = P.referenceRow("item", id, "Drops") end
	return rows
end
function Entity.sections(e)
	local out = {}
	local function section(part, label, right, rows, cols, kind) if #rows > 0 then out[#out + 1] = { part = part, label = label, right = right or "", rows = rows, cols = cols, kind = kind } end end
	section("where", "Where", nil, Entity.whereRows(e))
	local target = e.npc and Entity.targetMacro(e.npc)
	if target then
		section("actions", "Actions", nil, { { key = "target", kind = "command", name = "Target and mark", icon = [[Interface\TargetingFrame\UI-RaidTargetingIcon_8]], action = { words = "Target and mark", macro = target } } })
	end
	local rows, cols, n = Entity.sellRows(e)
	section("sells", "Sells", n and tostring(n) or nil, rows)
	rows, cols, n = Entity.teachRows(e)
	section("teaches", "Teaches", n and tostring(n) or nil, rows, cols)
	if e.npc then section("spells", "Spells", nil, C.BookSpellModel.ofCreature(e.npc)) end
	section("services", "Services", nil, Entity.serviceRows(e), nil, "facts")
	local flies, flyCols, other = Zone.flightRows(e)
	if #flies == 0 then flies, flyCols, other = Entity.claimFlightRows(e), nil, false end
	section("flies-to", "Flies to" .. (other and Fmt.ANOTHER or ""), tostring(#flies), flies, flyCols)
	section("quests", "Quests", nil, Entity.questRowsOf(e))
	local ways = Entity.lootWays(e)
	local loot = Entity.lootSection(e, ways)
	if loot then out[#out + 1] = loot end
	local ref = Entity.reference(e, ways)
	if ref then section("reference", C.Claims.REFERENCE, "", referenceRows(ref)) end
	-- what it is: read-only facts from our read, and theirs where ours says nothing
	rows = e.npc and Entity.creatureRows(e) or {}
	for _, r in ipairs(Entity.claimCreatureRows(e)) do rows[#rows + 1] = r end
	section("creature", "Creature", nil, rows, nil, "facts")
	-- the boss encounters it was in (Harvest's encounter lines): each one's fights, those won, its
	-- difficulties by the game's names and the group's size last
	-- (each by the client's name of the encounter, Encounters.lua; a difficulty the game does not name, none)
	for id, f in pairs(e.encounters or {}) do
		rows = { { key = "enc:fought", kind = "fact", name = "Fought", right = tostring(f.n) }, { key = "enc:won", kind = "fact", name = "Won", right = tostring(f.won) } }
		local ds = {}
		for d, k in pairs(f.difficulty) do
			local name = R.DifficultyName(d)
			if name then ds[#ds + 1] = name .. (k > 1 and (" x%d"):format(k) or "") end
		end
		table.sort(ds)
		if #ds > 0 then rows[#rows + 1] = { key = "enc:difficulty", kind = "fact", name = "Difficulty", right = table.concat(ds, ", ") } end
		if f.size then rows[#rows + 1] = { key = "enc:size", kind = "fact", name = "Group", right = tostring(f.size) } end
		section("fight:" .. id, Fmt.encounterName(id), nil, rows, nil, "facts")
	end
	if e.npc then
		local encRows = {}
		for _, eid in ipairs(C.Claims.BossEncounters(e.npc)) do
			local enc = C.Claims.Encounter(eid)
			if enc then
				local inst = enc.map and C.Claims.Instance(enc.map)
				local ename = Fmt.encounterName(eid)
				local right = join("  ", inst and inst.name or nil, ("%d/%d kills"):format(enc.kills, enc.pulls))
				encRows[#encRows + 1] = { key = "cenc:" .. eid, name = ename, right = right, atlas = ATLAS.creature,
					dest = WC.Row.Place(P.thing("encounter:" .. eid)) }
			end
		end
		section("boss-encounters", "Boss encounters" .. Loot.EG, nil, encRows)
		local cp = C.Claims.CreaturePay(e.npc)
		if cp then
			local repRows = {}
			for i, r in ipairs(cp.rep) do
				local fname = Fmt.factionName(r.faction) or "Unknown faction"
				local sign = r.change >= 0 and "+" or ""
				local cond = join(", ", r.race, r.diplomat and ("Diplomat " .. r.diplomat) or nil, plural(r.count, "kill", "kills"))
				repRows[#repRows + 1] = { key = "crep:" .. i .. ":" .. r.faction, name = fname,
					right = ("%s%d rep  %s"):format(sign, r.change, cond), atlas = "poi-town",
					dest = WC.Row.Place(P.thing("faction:" .. r.faction)) }
			end
			section("reputation-on-kill", "Reputation on kill" .. Loot.EG, nil, repRows)
			local xpRows = {}
			for i, x in ipairs(cp.xp) do
				xpRows[#xpRows + 1] = { key = "cxp:" .. i, kind = "fact",
					name = ("Level %d vs level %d"):format(x.charLevel, x.mobLevel),
					right = ("%d XP (%s)"):format(x.xp, plural(x.count, "kill", "kills")) }
			end
			section("xp-on-kill", "XP on kill" .. Loot.EG, nil, xpRows, nil, "facts")
		end
	end
	rows = {}
	for _, g in ipairs(gapsOf(e)) do rows[#rows + 1] = { key = "gap:" .. g.words, kind = "fact", name = g.words, right = "", aimHere = true } end
	local looted = e.npc and select(4, Loot.killWorth(e.npc))
	if looted and looted > 0 then
		rows[#rows + 1] = { key = "gap:rare", kind = "fact", name = ("Unseen under %s"):format(pct(unseenUnder(looted))), right = plural(looted, "corpse", "corpses"), aimHere = true }
	end
	section("to-fill-in", "To fill in", nil, rows, nil, "facts")
	out[#out + 1] = Entity.thingHowDoor(e, ref)
	return out
end

function Entity.whereRows(e)
	local rows = {}
	for _,z in ipairs(Store.locations(e)) do
		if not z.wide then
			local name = zoneName(z.map)
			rows[#rows+1] = {key="zone:" .. z.map, name=name, right=z.placed and z.placed.reference and C.Claims.REFERENCE or "",
				dest=WC.Row.Place(P.list("zone",z.map,name)), atlas="poi-town", map=z.map, e=e}
		end
	end
	return rows
end

-- Sells: the wares of the player's own read of its shop (each its price, stock, a holiday it alone was
-- seen on sale in, whether it could be bought then, whether it starts a quest), then other players'
-- wares that read lacks: with no whole read of the player's, as theirs (their price at this character's
-- standing, their stock); after a whole read of the player's, last and in the unseen slate, "Not on
-- sale when you looked". What went unread is said at the foot. Returns the rows, nil, and how many
-- wares; nothing when neither read it
function Entity.sellRows(e)
	local mine = e.vendor
	local v = e.npc and C.Claims.Vendor(e.npc)
	if not (mine or v) then return {}, nil, nil end
	local rows, ours, n = {}, {}, 0
	if mine then
		-- a ware only ever seen on sale during a holiday says so (the vendor's own times aside)
		local facts, holiday = C.Facts(), e.npc and T.When(C.Facts(), "npc:" .. e.npc)
		for _, w in ipairs(mine.rows) do
			local stock = (w.stock and w.stock >= 0) and ("%d left"):format(w.stock) or nil
			local only = e.npc and w.item and not holiday and T.When(facts, ("ware:%s:%s"):format(e.npc, w.item))
			local when
			if only then
				local hols = {}
				for id in pairs(only) do hols[#hols + 1] = R.HolidayName(id) or "a holiday" end
				table.sort(hols)
				when = "during " .. table.concat(hols, " or ")
			end
			if w.item then ours[w.item] = true end
			-- whether it could be bought then (the reading character's), and whether it starts a quest
			rows[#rows + 1] = itemRow(w.item, join("  ", price(w), stock, when, w.purchasable == false and "not buyable then" or nil,
				w.queststart and "starts a quest" or nil))
			n = n + 1
		end
	end
	if v then
		local own, gone = Store.standingWith(e.npc), {}
		for _, w in ipairs(v.rows) do
			if w.item and not ours[w.item] then
				ours[w.item] = true
				if mine and mine.whole then
					gone[#gone + 1] = itemRow(w.item, "Not on sale when you looked", { unseen = true })
				else
					rows[#rows + 1] = itemRow(w.item, join("  ", Fmt.wareCost(w, own), Fmt.wareStock(w)))
					n = n + 1
				end
			end
		end
		for _, r in ipairs(gone) do rows[#rows + 1] = r end
	end
	if mine and not mine.whole then
		rows[#rows + 1] = { key = "vendor:unread", note = n > 0 and "Some of its wares went unread when you looked." or "Its wares went unread when you looked." }
	elseif #rows == 0 then
		rows[#rows + 1] = { key = "vendor:none", note = "It had nothing on sale when you looked." }
	end
	return rows, nil, n
end

-- Teaches: the player's own read of its lessons (each what it needs, its cost, and whether the
-- character playing knows its spell: the game's answer; no column where the game says nothing), else
-- other players' (their needs, their price at this character's standing). A read with a filter on says
-- so at the foot. Returns the rows, their columns and how many lessons; nothing when neither read them
function Entity.teachRows(e)
	local rows = {}
	if e.trainer then
		-- A profession's recipe says nothing of being known: measured 2026-12-05 through the strip on a
		-- character with no profession, C_SpellBook.IsSpellKnown, IsPlayerSpell and C_TradeSkillUI.
		-- GetRecipeInfo's learned were all false for ten recipe spells (true there: it knows none) and
		-- both true for a spell of its spellbook; which answers truly for a recipe a character knows is
		-- not measured yet, so no recipe gets a value
		for _, w in ipairs(e.trainer.rows) do
			local need = (w.rank and w.rank > 0 and ("rank %d"):format(w.rank)) or (w.level and w.level > 0 and ("level %d"):format(w.level)) or ""
			local cost = (w.cost or 0) > 0 and (B.Fact(e, "trainerType") == TRAINER.pet and plural(w.cost, "point", "points") or money(w.cost)) or ""
			local known
			if w.spell and not (C.ProfessionSpells or {})[w.spell] then known = R.SpellKnown(w.spell) end
			known = known == true and "Yes" or known == false and "No" or ""
			if w.item then
				rows[#rows + 1] = itemRow(w.item, "", { cols = { need, cost, "" } })
			elseif w.spell then
				rows[#rows + 1] = WC.Row.Door{ key = "spell:" .. w.spell, name = P.spellName(w.spell),
					icon = R.SpellIcon(w.spell) or NO_ICON, right = "", cols = { need, cost, known }, link = { spell = w.spell }, dest = WC.Row.Place(P.spell(w.spell)) }
			end
		end
		local cols = P.columns({ "Needs", "Cost", "Known" }, rows)
		if not e.trainer.whole then
			local why = (e.trainer.filtered and "A filter hid some lessons when you looked.") or (e.trainer.hid and "Some lessons were hidden when you looked.")
				or "Whether a filter hid some lessons when you looked is not known."
			rows[#rows + 1] = { key = "trainer:partial", note = why }
		end
		return rows, cols, #e.trainer.rows
	end
	local t = e.npc and C.Claims.Trainer(e.npc)
	if not t then return rows, nil, nil end
	local own = Store.standingWith(e.npc)
	for _, w in ipairs(t.rows) do
		-- its needs: a level and a skill's rank, each it has ("level 34  Poisons 1"); a skill the
		-- game does not name, its rank alone ("rank 1")
		local need = join("  ", w.level and w.level > 0 and ("level %d"):format(w.level) or nil,
			w.rank and w.rank > 0 and ("%s %d"):format(w.skill and R.SkillLineName(w.skill) or "rank", w.rank) or nil)
		rows[#rows + 1] = { key = "cspell:" .. (w.spell or 0), name = w.spell and P.spellName(w.spell) or "Unknown spell",
			icon = R.SpellIcon(w.spell) or NO_ICON, right = join("  ", need, Fmt.prices(w.cost, own)), link = { spell = w.spell }, dest = WC.Row.Place(w.spell and P.spell(w.spell)) }
	end
	return rows, nil, #t.rows
end

-- Services: what it offers (its windows and gossip, the player's and other players'), and repairs.
-- No "used" dates: those are How we know's
function Entity.serviceRows(e)
	local rows = {}
	for _, what in ipairs(B.Services(e)) do
		if SERVICE[what] then rows[#rows + 1] = { key = "svc:" .. what, kind = "fact", name = SERVICE[what], right = "", atlas = "chatballon" } end
	end
	local repairs = B.Fact(e, "repair")
	if repairs or (repairs == nil and e.claims and e.claims.repairs) then
		rows[#rows + 1] = { key = "svc:repair", kind = "fact", name = "Repairs your gear", right = "", atlas = REPAIR_ATLAS }
	end
	return rows
end

-- Flies to, by other players' records (a flight master whose map none of the player's characters
-- read): each route's far end (its master named), its price at this character's standing, time, stops
function Entity.claimFlightRows(e)
	local rows = {}
	local CL = C.Claims
	local node = e.npc and CL.Flight(e.npc)
	if not node then return rows end
	local own = Store.standingWith(e.npc)
	for _, r in ipairs(CL.Routes(node) or {}) do
		local master = CL.Master(r.to)
		local time = r.seconds and ("%d:%02d"):format(math.floor(r.seconds / 60), r.seconds % 60) or nil
		local words = join("  ", Fmt.prices(r.cost, own), time, #r.hops > 2 and plural(#r.hops - 2, "stop", "stops") or nil)
		local row = master and P.claimThingRow({ npc = master }, words)
			or { key = "cflight:" .. r.to, name = Zone.nodeName(r.to) or "A flight point not named", right = words, quiet = true, unseen = true }
		row.key = "cflight:" .. r.to
		rows[#rows + 1] = row
	end
	table.sort(rows, function(a, b) return (a.name or "") < (b.name or "") or (a.name == b.name and a.key < b.key) end)
	return rows
end

-- Quests: what to hand in and take there first (the player's own lists of it), then the quests other
-- players' records say it gives or takes that the player's lists lack. A quest is one row whatever its
-- roles here (R16 brd: Theodora's page listed The Rise of the Machines once as offered to the player and
-- again as handed in there, by other players' records): the roles other players' records add join the
-- row's words ("offered to you, hand-in here"). Two quests that share a title (a chain's parts) are two
-- quests, two rows.
local STARTS, ENDS = "starts here", "hand-in here"
function Entity.questRowsOf(e)
	local qs, state = questsOf(e), {}
	for _, q in ipairs(qs) do state[q] = questState(e, q) end
	table.sort(qs, function(a, b)
		local sa, sb = QUEST_ORDER[state[a]], QUEST_ORDER[state[b]]
		if sa ~= sb then return sa < sb end
		return a < b
	end)
	local c = e.claims or {}
	local gives, takes = c.offers or {}, c.takes or {}
	-- what other players' records say of quest q here that the player's own words (s) do not
	local function claimed(q, s)
		return gives[q] and not e.offers[q] and STARTS or nil,
			takes[q] and not e.handins[q] and s ~= "takes" and s ~= "ready" and ENDS or nil
	end
	local rows, mine = {}, {}
	for _, q in ipairs(qs) do
		local s = state[q]
		mine[q] = true
		local by = e.handins[q]
		local done = s == "done" and by and by[me()]
		local starts, ends = claimed(q, s)
		rows[#rows + 1] = { key = "quest:" .. q, name = questTitle(q) or "A quest the game has not sent yet", atlas = ICONS[s] or ART.quest,
			right = join(", ", done and ("turned in %s"):format(day(done)) or QUEST_WORDS[s], starts, ends),
			link = { quest = q }, dest = WC.Row.Place(P.thing("quest:" .. q)) }
	end
	local theirs = {}
	for _, set in ipairs({ gives, takes }) do
		for q in pairs(set) do
			if not mine[q] then mine[q], theirs[#theirs + 1] = true, q end
		end
	end
	table.sort(theirs)
	for _, q in ipairs(theirs) do
		local starts, ends = claimed(q)
		rows[#rows + 1] = { key = "cquest:" .. q, name = questTitle(q) or Loot.questLabel(q),
			atlas = starts and ART.quest or ART.ready, right = join(", ", starts, ends),
			link = { quest = q }, dest = WC.Row.Place(P.thing("quest:" .. q)) }
	end
	return rows
end

-- What it is, as other players' records say where the player's read says nothing: its levels,
-- classification and creature type, the side it is for (EG Link's); Drop Tables' levels where no
-- other read has any
function Entity.claimCreatureRows(e)
	local rows = {}
	local c = e.claims
	if not (c and e.npc) then return rows end
	if c.lo and not e.level then
		rows[#rows + 1] = { key = "ccr:level", kind = "fact", name = "Level", right = c.hi and c.hi ~= c.lo and ("%d-%d"):format(c.lo, c.hi) or tostring(c.lo) }
	elseif not e.level and c.drops and c.drops.lo then
		local dt = c.drops
		rows[#rows + 1] = { key = "ccr:level", kind = "fact", name = "Level", right = dt.hi and dt.hi ~= dt.lo and ("%d-%d"):format(dt.lo, dt.hi) or tostring(dt.lo) }
	end
	-- each where our row shows nothing of it (its type the client's name of it, the pack's)
	if CLASS[c.class or ""] and not CLASS[e.class or ""] then rows[#rows + 1] = { key = "ccr:class", kind = "fact", name = "Kind", right = CLASS[c.class] } end
	if c.ctype and not Entity.typeName(e) then rows[#rows + 1] = { key = "ccr:type", kind = "fact", name = "Type", right = c.ctype } end
	if Fmt.SIDE[c.side or ""] then rows[#rows + 1] = { key = "ccr:side", kind = "fact", name = "Side", right = Fmt.SIDE[c.side] } end
	return rows
end

-- The same samples answer both directions: what gave an item and what came from a creature.
function Entity.lootSamples(item, npc, ci, object)
	local D = C.Sources.Loot()
	local out = not object and D and D.LootSamples and D.LootSamples(item, npc) or {}
	local keys = npc and C.Claims.LootOf("npc", npc) or object and C.Claims.LootOf("object", object) or ci.loot
	for _, key in ipairs(keys or {}) do
		local l = C.Claims.Loot(key)
		local eligible = l and Loot.questItems(key, l)
		for _, it in ipairs(l and l.items or {}) do
			if not item or it.item == item then
				for _, k in ipairs(Loot.itemWindowCounts(key, l, it, eligible)) do
					local row = { item = it.item, claimed = true, type = C.Claims.LootKind(l), key = key, group = l.group, questLoot = l.quest or it.quest, quest = k.quest,
						spell = l.spell, harvest = l.harvest, luremaster = l.luremaster, drops = k.got.drops,
						of = k.windows, denominator = "windows", quantity = k.got.quantity, shared = k.got.shared,
						source = C.Claims.Source(l.build, "loot") }
					local side = l.side == "fishing" and "map" or l.side == "item" and "container" or l.side
					row[side] = l.id
					row.windowMaps = l.maps
					out[#out + 1] = row
				end
			end
		end
	end
	if object then return out end
	local function counted(id, items, of, denominator, method, group, maps)
		for _, it in ipairs(items) do
			if it.drops > 0 and of > 0 and (not item or it.item == item) then
				out[#out + 1] = { type = method, npc = id, item = it.item, drops = it.drops, quantity = it.qty,
					of = of, denominator = denominator, group = group, sourceMaps = maps, claimed = true, source = C.Claims.DropSource() }
			end
		end
	end
	local one = npc and { npc }
	for _, id in ipairs(one or ci.dropped or {}) do
		local dt = C.Claims.Drops(id)
		if dt then
			counted(id, dt.solo.items, dt.solo.opened, "opened", "drop", false)
			local groups = Loot.dropGroups(dt)
			counted(id, groups.items, groups.opened, "opened", "drop", true, dt.maps)
		end
	end
	for _, id in ipairs(one or ci.skinned or {}) do
		local dt = C.Claims.Drops(id)
		if dt then counted(id, dt.skins, dt.skinned, "skinned", "skin", nil, dt.maps) end
	end
	return out
end

-- Deduplicate addresses, keeping each sample's denominator and conditions intact.
local LOOT_LIST = { drop = "Drops", skin = "Skinned", pick = "Pickpocketed", mine = "Mined", herb = "Herbs gathered", open = "Opened", fish = "Fished", inside = "Contains" }
Entity.LOOT_LIST = LOOT_LIST
function Entity.lootWays(e)
	local by, at = {}, {}
	local function add(way, id, n, words, quest)
		if not (id and n and n > 0) then return end
		by[way], at[way] = by[way] or {}, at[way] or {}
		local t = at[way][id]
		if not t then
			t = { id = id, name = Fmt.itemName(id) or C.Claims.ItemName(id), samples = {}, quests = {} }
			at[way][id], by[way][#by[way]+1] = t, t
		end
		t.samples[#t.samples+1] = words
		if quest then t.quests[quest] = true else t.plain = true end
	end
	for _, r in ipairs(Entity.lootSamples(nil, e.npc, {}, e.object)) do
		if (r.of and r.of > 0 or r.questLoot) and not r.map and not r.harvest then
			local sample = Loot.sampleWords(r.drops, r.of) .. (r.of and " " .. r.denominator or "")
			local label = join(" ", r.group and "Group", r.quest and Loot.questLabel(r.quest), sample)
			add(r.type, r.item, r.drops, label, r.quest or r.questLoot or r.needed)
		end
	end
	for id, n in pairs(e.gave or {}) do
		add(e.npc and "drop" or e.fish and "fish" or e.gather == 182 and "herb" or e.gather == 186 and "mine" or "open", id, n, ("%d in all"):format(n))
	end
	for _, list in pairs(by) do table.sort(list, function(a,b) return a.id < b.id end) end
	return by
end
local function lootRow(t)
	local q = next(t.quests)
	local only = not t.plain and (type(q) == "number" and not next(t.quests, q) and ("only on " .. Loot.questLabel(q)) or "only on a quest")
	local sample = #t.samples == 1 and t.samples[1] or ("%d samples"):format(#t.samples)
	return itemRow(t.id, join("  ", sample, only), { whyLines = t.samples })
end
-- the page's Drops (a creature's; an object's Gives): its corpse's items by name while few, else one
-- door row to their list; each other way (skinning, pickpockets, mining, herbs) one door row to the same
-- list, named as an item's page names the way. nil when nothing is known to come from it
Entity.FEW = 3
local LOOT_SKILL = { skin = 393, mine = 186, herb = 182, fish = 356 }
local LOOT_ICON = { drop = [[Interface\Icons\INV_Misc_Bag_08]], open = [[Interface\Icons\INV_Misc_Bag_08]],
	inside = [[Interface\Icons\INV_Misc_Bag_08]], pick = COIN_ICON }
local function lootIcon(way)
	local skill = LOOT_SKILL[way]
	if skill and C.ProfessionIcons and C.ProfessionIcons[skill] then return C.ProfessionIcons[skill] end
	return LOOT_ICON[way] or [[Interface\Icons\INV_Misc_Bag_08]]
end
function Entity.lootSection(e, by)
	if not next(by) then return nil end
	local go = P.thing(levelKey(e, "loot"))
	local first = e.npc and "drop" or nil
	if not first then
		for _, w in ipairs({ "open", "mine", "herb", "fish", "inside", "skin", "pick", "drop" }) do if by[w] then first = w break end end
	end
	local rows = {}
	local list = by[first] or {}
	if #list > 0 and #list <= Entity.FEW then
		for _, t in ipairs(list) do rows[#rows + 1] = lootRow(t) end
	elseif #list > Entity.FEW then
		rows[#rows + 1] = { key = "loot:" .. first, name = ("%d items"):format(#list), right = names(list, 2), icon = lootIcon(first), dest = WC.Row.Place(go) }
	end
	for _, g in ipairs(P.GET) do
		local l = g.way ~= first and by[g.way]
		if l then
			rows[#rows + 1] = { key = "loot:" .. g.way, name = ("%s (%d)"):format(LOOT_LIST[g.way] or g.list, #l), right = names(l, 2), icon = lootIcon(g.way), dest = WC.Row.Place(go) }
		end
	end
	if #rows == 0 then return nil end
	return { part = "drops", label = e.npc and "Drops" or "Gives", right = "", rows = rows }
end
-- Each item opens its own evidence, with separate samples in the preview.
function Entity.lootLevelSections(e)
	local out, by = {}, Entity.lootWays(e)
	for _, w in ipairs({ "drop", "open", "skin", "pick", "mine", "herb", "fish", "inside" }) do
		if by[w] then
			local rows = {}
			for _, t in ipairs(by[w]) do rows[#rows + 1] = lootRow(t) end
			out[#out + 1] = { label = LOOT_LIST[w], right = tostring(#rows), rows = rows }
		end
	end
	return out
end

-- How we know: the thing's page's last row, a door to where its facts came from
function Entity.thingHowDoor(e, ref)
	local from = {}
	if not e.unseen then from[#from + 1] = "Your play" end
	local c = e.claims
	if c and (c.build or (e.npc and (C.Claims.Vendor(e.npc) or C.Claims.Trainer(e.npc))) or #C.Claims.LootOf(e.npc and "npc" or "object", e.npc or e.object) > 0) then
		from[#from + 1] = #from == 0 and "Other players" or "other players"
	end
	if c and c.drops then from[#from + 1] = "Drop Tables" end
	if ref then from[#from+1] = C.Claims.REFERENCE end
	local words = #from > 0 and table.concat(from, ", ") or "Sources"
	return { part = "how-we-know", label = "How we know", right = "", how = true, rows = { { key = "how", kind = "door", name = words, right = "", icon = NOTE_ICON, dest = WC.Row.Place(P.thing(levelKey(e, "known"))) } } }
end
-- A missing message can be read from an unformatted game string, never by
-- guessing which blanks to fill with a number found anywhere in the text.
local function errorWords(k, f)
	local message = type(k) == "number" and C.Sources.ErrorText(k)
	if message then return message end
	local words = R.GameText(f.error)
	if words and words ~= "" and not words:find("%", 1, true) then return words end
	if f.error == "ERR_SPELL_FAILED_S" then return "Spell failed (reason not recorded)" end
	if f.error == "ERR_USE_LOCKED_WITH_SPELL_S" or f.error == "ERR_USE_LOCKED_WITH_SPELL_KNOWN_SI" then
		return "Locked (requirement not recorded)"
	end
	return "Error (message not recorded)"
end

-- The How we know level of a thing: plain sentences of where its facts came from (when the player
-- last saw it and where, what they read of it and when, what other players' records hold of it and
-- from which game build and how many players' files, what Drop Tables counted), then the counts its
-- windows gave each record (Loot.lootCountSections) and the credits
function Entity.thingHowSections(e)
	local rows = {}
	local function say(key, words) rows[#rows + 1] = { key = "nhow:" .. key, note = words } end
	local CL, c = C.Claims, e.claims
	P.referenceSource(rows, Entity.reference(e))
	if e.unseen then
		if C.Ready() then say("place", "You have not visited it.") end
	else
		local newest, at
		for m, t in pairs(e.maps) do if not isWide(m) and (t or 0) > 0 and (not at or t > at) then newest, at = m, t end end
		if newest then say("place", ("You last saw it in %s on %s."):format(zoneName(newest), dayWords(at)))
		else say("place", "Where you saw it was not recorded.") end
	end
	local used = {}
	for what, t in pairs(e.windows or {}) do
		if SERVICE[what] and (t or 0) > 0 then used[#used + 1] = { what = what, t = t } end
	end
	table.sort(used, function(a, b) return a.what < b.what end)
	for _, u in ipairs(used) do say("used:" .. u.what, ("You first used it as %s on %s."):format(SERVICE[u.what]:lower(), dayWords(u.t))) end
	if e.vendor then
		say("shop", ("You read its shop on %s%s."):format(dayWords(e.vendor.time) or "a day not recorded", e.vendor.whole and ", every ware" or ", in part"))
	end
	local v = e.npc and CL.Vendor(e.npc)
	if v then
		say("theirshop", ("Other players read its shop (%s)."):format(egWords(v.build, v.sources)))
		if e.vendor and e.vendor.whole then
			local ours, gone = {}, 0
			for _, w in ipairs(e.vendor.rows) do if w.item then ours[w.item] = true end end
			for _, w in ipairs(v.rows) do if w.item and not ours[w.item] then gone = gone + 1 end end
			if gone > 0 then
				say("gone", ("%s other players saw on sale here %s not on sale when you looked; why is not known."):format(
					plural(gone, "ware", "wares"), gone == 1 and "was" or "were"))
			end
		end
	end
	if e.trainer then
		say("lessons", ("You read its lessons on %s%s."):format(dayWords(e.trainer.time) or "a day not recorded", e.trainer.whole and "" or ", in part"))
	end
	local lessons = e.npc and CL.Trainer(e.npc)
	if lessons then say("theirlessons", ("Other players read its lessons (%s)."):format(egWords(lessons.build, lessons.sources))) end
	local looted = e.npc and select(4, Loot.killWorth(e.npc))
	if looted and looted > 0 then say("looted", ("You looted %s of its corpses."):format(looted == 1 and "one" or tostring(looted))) end
	local said = {}
	for _, key in ipairs(CL.LootOf(e.npc and "npc" or "object", e.npc or e.object)) do
		local l = CL.Loot(key)
		if l then
			local words = egWords(l.build, l.sources)
			if not said[words] then
				said[words] = true
				say("theirloot:" .. key, ("Other players looted it (%s)."):format(words))
			end
		end
	end
	local dt = c and c.drops
	if dt and (dt.corpses or 0) > 0 then
		local levels = dt.lo and (dt.hi and dt.hi ~= dt.lo and (", levels %d-%d"):format(dt.lo, dt.hi) or (", level %d"):format(dt.lo)) or ""
		say("dt", ("%s counted %s%s%s."):format((C.Claims.DropSource() or {}).name or "Drop Tables", plural(dt.corpses, "corpse", "corpses"),
			levels, dt.beta > 0 and (", %d of them on the beta"):format(dt.beta) or ""))
		for _, r in ipairs(dt.betaReports or {}) do
			say("dtbeta:" .. r.map, ("On the beta, %s killed on map %d, with no place recorded."):format(
				r.kills == 1 and "one was" or (r.kills .. " were"), r.map))
		end
	end
	local node = e.npc and CL.Flight(e.npc)
	if node then
		local seen = {}
		for _, r in ipairs(CL.Routes(node) or {}) do
			local words = egWords(r.build, r.sources)
			if not seen[words] then
				seen[words] = true
				say("routes:" .. r.to, ("Other players flew its routes (%s)."):format(words))
			end
		end
	end
	if c and c.build then say("record", ("Other players recorded it (%s)."):format(egWords(c.build, c.sources))) end
	local cp = e.npc and CL.CreaturePay(e.npc)
	if cp then say("pay", ("Kill reputation and XP come from %s."):format(egWords(cp.build, cp.sources, "creatures"))) end
	local out = { { part = "records", label = "Records", right = "", rows = rows } }
	if e.balks then
		local messages = {}
		for k, f in pairs(e.balks) do
			local words = errorWords(k, f)
			if f.number then words = words .. " · Recorded number: " .. f.number end
			if f.n > 1 then words = words .. " ×" .. f.n end
			messages[#messages + 1] = { key = "balk:" .. k, note = words }
		end
		table.sort(messages, function(a, b) return a.key < b.key end)
		say("target", "WoW reported errors while this was your interaction target. They may be unrelated.")
		out[#out + 1] = { part = "target-errors", label = "Errors while targeted", right = "", rows = messages }
	end
	for _, s in ipairs(Loot.lootCountSections(e)) do out[#out + 1] = C.BookItemModel.observations(s) end
	out[#out + 1] = { part = "credits", label = "Credits", right = "", rows = { { key = "nhow:credits", kind = "door", name = "Credits", right = "", dest = WC.Row.Place(P.thing("credits:1")), icon = NOTE_ICON } } }
	return out
end
