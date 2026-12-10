-- Agent side panel view-model builder (WC.PanelBuild): turns a `panel` step spec (IDs and
-- component declarations) into a single structured place ready for Core's Style.List, WC.Lines,
-- WC.MapView, WC.Chart, Style.TipBlock and WC.LiveValue. Every game fact (names, tooltips, bag
-- counts, prices, distances, quests, errands, Harvest vs Claims provenance) is read live from
-- WoW APIs and Core capabilities, never invented from agent text.
local S = WC.Style

WC.PanelBuild = WC.PanelBuild or {}
local PB = WC.PanelBuild

local SPAN_SEC = { ["24h"] = 86400, ["7d"] = 7 * 86400, ["30d"] = 30 * 86400, ["all"] = nil }
local CLASS_WORD = { elite = "Elite", rare = "Rare", rareelite = "Rare Elite", worldboss = "Boss" }
local GATHER_NAME = { [182] = "Herbalism", [186] = "Mining" }

local function itemIcon(id)
	return id and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id) or nil
end

local function formatRate(n)
	return n >= 10 and S.Count(math.floor(n + 0.5)) or ("%.1f"):format(n)
end

-- Style.IconKind rule: one Style.List run never mixes rimmed art icons and bare glyphs.
local function normalizeRunIcons(items, startIdx)
	local hasArt, hasGlyph = false, false
	for i = startIdx, #items do
		local k = S.IconKind and S.IconKind(items[i].icon, items[i].atlas)
		if k == "art" then hasArt = true elseif k == "glyph" then hasGlyph = true end
	end
	if hasArt and hasGlyph then
		for i = startIdx, #items do
			items[i].icon, items[i].atlas = nil, nil
		end
	end
end

local function cap(name, method)
	if not WC.Use then return nil end
	if method and WC.Has and not WC.Has(name, method) then return nil end
	return WC.Use(name)
end

local function yardsTo(map, x, y)
	local nav = cap("nav", "world")
	if not (nav and map and x and y) then return nil end
	local hc, ha, hb = nav.here()
	if not hc then return nil end
	local c, a, b = nav.world(map, x, y)
	if not (c and c == hc) then return nil end
	return math.sqrt((a - ha) ^ 2 + (b - hb) ^ 2)
end

local function spotLabel(s)
	if not s then return nil end
	local z = s.zone
	if not z and s.map then
		local comp = cap("compendium")
		z = comp and comp.zoneName and comp.zoneName(s.map)
		if not z and C_Map and C_Map.GetMapInfo then
			local info = C_Map.GetMapInfo(s.map)
			z = info and info.name
		end
	end
	if s.x and s.y then
		return ("%s (%.1f, %.1f)"):format(z or ("Map " .. tostring(s.map or "")), s.x, s.y)
	end
	return z or ""
end

local function resolvePlace(p)
	if type(p) ~= "table" then return nil end
	if p.map and p.x and p.y then
		return { map = p.map, x = p.x, y = p.y, name = p.name or spotLabel(p) }
	end
	local src = cap("itemSource")
	if p.npc and src and src.npc then
		local info = src.npc(p.npc)
		local sp = info and info.spawns and info.spawns[1]
		if sp then return { map = sp.map, x = sp.x, y = sp.y, name = p.name or info.name or ("NPC " .. p.npc) } end
	end
	if p.object and src and src.object then
		local info = src.object(p.object)
		local sp = info and info.spawns and info.spawns[1]
		if sp then return { map = sp.map, x = sp.x, y = sp.y, name = p.name or info.name or ("Object " .. p.object) } end
	end
	return nil
end

local function aimAt(spot)
	if not (spot and spot.map and spot.x and spot.y) then return end
	local nav = cap("nav")
	if nav and nav.to then
		nav.to(spot.map, spot.x, spot.y, spot.name or "")
	elseif WC.Aim and WC.Aim.To then
		WC.Aim.To(spot.map, spot.x, spot.y, spot.name or "")
	end
end
PB.AimAt = aimAt

local function pinAt(spot, label)
	if not (spot and spot.map and spot.x and spot.y) then return end
	local pins = cap("pins")
	if pins and pins.add then
		pins.add(spot.map, spot.x, spot.y, label or spot.name or "")
	end
end
PB.PinAt = pinAt

local function thingDoor(kind, id, label, detail, right, icon, atlas, spot, extraMenu)
	local goPlace
	if kind == "item" or kind == "npc" or kind == "object" or kind == "quest" or kind == "recipe" or kind == "zone" or kind == "equip" or kind == "errand" or kind == "plan" then
		goPlace = { id = ("thing:%s:%s"):format(kind, tostring(id)), title = label,
			spec = { title = label, sections = { { type = "thing", kind = kind, id = id } } } }
	end
	local row = {
		kind = goPlace and "door" or "thing",
		key = ("entry:%s:%s:%s"):format(kind or "x", tostring(id or label or ""), tostring(spot and spot.x or "")),
		name = label or tostring(id or ""),
		detail = detail,
		right = right,
		icon = icon,
		atlas = atlas,
		go = goPlace,
		spot = spot,
		openKey = (kind == "item" or kind == "npc" or kind == "object" or kind == "quest") and (kind .. ":" .. tostring(id)) or nil,
		menu = extraMenu,
	}
	if spot and spot.map and spot.x and spot.y then
		row.square = { words = "Guide me", fn = function() aimAt(spot) end }
	end
	return row
end

-- Build a Compendium/game entity into the target place accumulator `out`.
local function addThing(out, sec, isPrimary)
	local kind, id = sec.kind, sec.id
	local num = tonumber(id)
	local part = sec.part
	local comp = cap("compendium")
	local mk = cap("market")
	local er = cap("errands")

	if kind == "item" and num then
		local name = WC.ItemName(num) or ("Item " .. num)
		if isPrimary and not out.title then out.title = name end
		local icon = itemIcon(num)
		local link = C_Item and C_Item.GetItemInfo and select(2, C_Item.GetItemInfo(num)) or ("item:" .. num)
		if not part or part == "summary" then
			local tipLines = S.ItemTip and S.ItemTip(link)
			if tipLines and #tipLines > 0 then
				out.tip = { link = link, lines = tipLines }
			end
		end
		local bags = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(num, false) or 0
		local total = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(num, true) or bags
		local vendor = C_Item and C_Item.GetItemInfo and select(11, C_Item.GetItemInfo(num))
		local m = mk and mk.item and mk.item(num)
		if not part or part == "summary" or part == "prices" then
			out.lines[#out.lines + 1] = { kind = "head", text = "ITEM", value = m and m.taken and S.Ago(m.taken) or nil }
			out.lines[#out.lines + 1] = { text = "In bags", value = total > bags and ("%s (%s bank)"):format(S.Count(bags), S.Count(total - bags)) or S.Count(bags), icon = not out.tip and icon or nil }
			if vendor and vendor > 0 and not out.tip then out.lines[#out.lines + 1] = { text = "Vendor", value = S.Money(vendor) } end
			if m and m.floor then out.lines[#out.lines + 1] = { text = "Auction floor", value = S.Money(m.floor) } end
			if m and m.normal then out.lines[#out.lines + 1] = { text = "Usual", value = S.Money(m.normal) } end
			if m and m.listed and m.listed > 0 then out.lines[#out.lines + 1] = { text = "Listed", value = S.Count(m.listed) } end
			if m and m.perDay and m.perDay > 0 then out.lines[#out.lines + 1] = { text = "Sold / day", value = formatRate(m.perDay) } end
			out.hasLive = true
		end
		if part == "prices" and mk and mk.history then
			local reads = mk.history(num)
			out.chart = { reads = reads, line = m and m.normal or nil, span = SPAN_SEC["7d"], words = "none" }
		end
		if not part or part == "summary" or part == "sources" then
			local info = comp and comp.thing and comp.thing("item", num)
			local firstSrc = true
			for idx, s in ipairs(info and info.sources or {}) do
				if idx > 8 then break end
				local npcInfo = comp and comp.thing and comp.thing("npc", s.npc)
				local npcName = npcInfo and npcInfo.name or (cap("itemSource", "npcName") and cap("itemSource", "npcName").npcName(s.npc)) or ("NPC " .. s.npc)
				local sp = npcInfo and npcInfo.spots and npcInfo.spots[1]
				local right = s.type == "vendor" and "Vendor"
					or (s.drops and s.of and s.of > 0) and ("%d%% (%d/%d)"):format(math.floor(s.drops / s.of * 100 + 0.5), s.drops, s.of)
					or s.type
				local row = thingDoor("npc", s.npc, npcName, sp and spotLabel(sp) or nil, right,
					s.type == "vendor" and "crosshair_buy_32" or "vignettekill", true, sp)
				if firstSrc then row.label, firstSrc = "SOURCES", false end
				out.items[#out.items + 1] = row
			end
		end
		if WC.Companion and WC.Companion.CanOpen and WC.Companion.CanOpen("thing", "item:" .. num) then
			out.openKey = out.openKey or ("item:" .. num)
		end
		return
	end

	if kind == "equip" and num then
		local link = GetInventoryItemLink and GetInventoryItemLink("player", num)
		local itemID = GetInventoryItemID and GetInventoryItemID("player", num)
		if itemID then
			addThing(out, { type = "thing", kind = "item", id = itemID, part = part }, isPrimary)
		else
			if isPrimary and not out.title then out.title = "Slot " .. num end
			out.lines[#out.lines + 1] = { kind = "head", text = "EQUIPPED" }
			out.lines[#out.lines + 1] = { text = "Slot " .. num, value = link or "Empty", kind = "dim" }
		end
		return
	end

	if kind == "npc" and num then
		local info = comp and comp.thing and comp.thing("npc", num)
		local name = info and info.name or (cap("itemSource") and cap("itemSource").npcName and cap("itemSource").npcName(num)) or ("NPC " .. num)
		if isPrimary and not out.title then out.title = name end
		local firstSpot = info and info.spots and info.spots[1]
		if firstSpot then
			out.placeSpot = out.placeSpot or { map = firstSpot.map, x = firstSpot.x, y = firstSpot.y, name = name }
			if not out.map then
				local marks = {}
				for i, sp in ipairs(info.spots) do
					if sp.map == firstSpot.map then
						marks[#marks + 1] = { x = sp.x, y = sp.y, atlas = "Waypoint-MapPin-Untracked", lit = i == 1, label = name, key = "npcspot:" .. i }
					end
				end
				out.map = { map = firstSpot.map, marks = marks }
			end
		end
		if info then
			out.lines[#out.lines + 1] = { kind = "head", text = (info.word or "CREATURE"):upper(), value = info.unseen and "Others only" or nil }
			if info.title and info.title ~= "" then out.lines[#out.lines + 1] = { text = info.title, kind = "dim" } end
			if info.level then
				local lv = info.level.lo == info.level.hi and tostring(info.level.lo) or ("%d–%d"):format(info.level.lo, info.level.hi)
				if info.class and CLASS_WORD[info.class] then lv = lv .. " " .. CLASS_WORD[info.class] end
				out.lines[#out.lines + 1] = { text = "Level", value = lv }
			end
			if info.services and #info.services > 0 then
				out.lines[#out.lines + 1] = { text = "Services", value = table.concat(info.services, ", ") }
			end
			if firstSpot then
				local yd = yardsTo(firstSpot.map, firstSpot.x, firstSpot.y)
				out.lines[#out.lines + 1] = { text = "Where", value = spotLabel(firstSpot) }
				if yd then
					out.lines[#out.lines + 1] = { text = "Away", value = S.Yards(math.floor(yd + 0.5)) }
					out.hasLive = true
				end
			end
			if (info.kills or 0) > 0 then
				out.lines[#out.lines + 1] = { text = "Your kills", value = S.Count(info.kills) }
			end
			-- Wares
			if (not part or part == "wares" or part == "summary") and info.wares and #info.wares > 0 then
				for i, w in ipairs(info.wares) do
					if i > 6 then break end
					local wname = WC.ItemName(w.item) or ("Item " .. w.item)
					local right = w.price and S.Money(w.price) or ""
					local row = thingDoor("item", w.item, wname, w.claimed and "Others" or nil, right, itemIcon(w.item), false)
					if i == 1 then row.label = "WARES" end
					out.items[#out.items + 1] = row
				end
			end
			-- Quests
			if (not part or part == "quests" or part == "summary") and info.quests and #info.quests > 0 then
				for i, q in ipairs(info.quests) do
					if i > 6 then break end
					local lv = WC.LiveValue.Read({ kind = "quest", id = q.id, label = q.title })
					local row = thingDoor("quest", q.id, lv.label, q.claimed and "Others" or nil, lv.value, "questnormal", true)
					if i == 1 then row.label = "QUESTS" end
					out.items[#out.items + 1] = row
				end
			end
			-- Drops
			if (not part or part == "drops" or part == "summary") and info.drops and #info.drops > 0 then
				for i, d in ipairs(info.drops) do
					if i > 6 then break end
					local dname = WC.ItemName(d.item) or ("Item " .. d.item)
					local pct = (d.of and d.of > 0) and ("%d%%"):format(math.floor(d.drops / d.of * 100 + 0.5)) or ""
					local row = thingDoor("item", d.item, dname, d.claimed and "Others" or nil, pct, itemIcon(d.item), false)
					if i == 1 then row.label = "DROPS" end
					out.items[#out.items + 1] = row
				end
			end
		end
		out.openKey = out.openKey or ("npc:" .. num)
		return
	end

	if kind == "object" and num then
		local info = comp and comp.thing and comp.thing("object", num)
		local name = info and info.name or ("Object " .. num)
		if isPrimary and not out.title then out.title = name end
		local firstSpot = info and info.spots and info.spots[1]
		if firstSpot then
			out.placeSpot = out.placeSpot or { map = firstSpot.map, x = firstSpot.x, y = firstSpot.y, name = name }
			if not out.map then
				local marks = {}
				for i, sp in ipairs(info.spots) do
					if sp.map == firstSpot.map then
						marks[#marks + 1] = { x = sp.x, y = sp.y, atlas = "vignetteloot", lit = i == 1, label = name, key = "objspot:" .. i }
					end
				end
				out.map = { map = firstSpot.map, marks = marks }
			end
		end
		if info then
			out.lines[#out.lines + 1] = { kind = "head", text = "OBJECT", value = info.unseen and "Others only" or nil }
			if info.gather and GATHER_NAME[info.gather] then
				out.lines[#out.lines + 1] = { text = "Skill", value = GATHER_NAME[info.gather] }
			end
			if (info.opened or 0) > 0 then
				out.lines[#out.lines + 1] = { text = "Opened", value = S.Count(info.opened) }
			end
			if firstSpot then out.lines[#out.lines + 1] = { text = "Where", value = spotLabel(firstSpot) } end
			for i, g in ipairs(info.gave or {}) do
				if i > 6 then break end
				local gname = WC.ItemName(g.item) or ("Item " .. g.item)
				local row = thingDoor("item", g.item, gname, nil, S.Count(g.count), itemIcon(g.item), false)
				if i == 1 then row.label = "GAVE" end
				out.items[#out.items + 1] = row
			end
		end
		out.openKey = out.openKey or ("object:" .. num)
		return
	end

	if kind == "quest" and num then
		local info = comp and comp.thing and comp.thing("quest", num)
		local lv = WC.LiveValue.Read({ kind = "quest", id = num, label = info and info.name })
		if isPrimary and not out.title then out.title = lv.label end
		out.hasLive = true
		out.lines[#out.lines + 1] = { kind = "head", text = "QUEST" }
		out.lines[#out.lines + 1] = { text = "Status", value = lv.value, kind = lv.tone == "good" and "good" or lv.tone == "gold" and "title" or nil, progress = lv.progress }
		if C_QuestLog and C_QuestLog.GetQuestObjectives then
			for _, o in ipairs(C_QuestLog.GetQuestObjectives(num) or {}) do
				if o.text and o.text ~= "" then
					out.lines[#out.lines + 1] = { text = o.text, kind = o.finished and "good" or nil }
				end
			end
		end
		if info and info.spots and #info.spots > 0 then
			local first = info.spots[1]
			out.placeSpot = out.placeSpot or { map = first.map, x = first.x, y = first.y, name = first.name }
			if not out.map then
				local marks = {}
				for i, sp in ipairs(info.spots) do
					if sp.map == first.map then
						marks[#marks + 1] = { x = sp.x, y = sp.y, atlas = sp.role == "Ends" and "questturnin" or "questnormal", lit = i == 1, label = sp.name, key = "qspot:" .. i }
					end
				end
				out.map = { map = first.map, marks = marks }
			end
			for i, sp in ipairs(info.spots) do
				local yd = yardsTo(sp.map, sp.x, sp.y)
				local row = thingDoor(sp.kind, sp.id, sp.name or ("NPC " .. tostring(sp.id)), sp.role, yd and S.Yards(math.floor(yd + 0.5)) or nil,
					sp.role == "Ends" and "questturnin" or "questnormal", true, sp)
				if i == 1 then row.label = "GIVERS" end
				out.items[#out.items + 1] = row
			end
		end
		out.openKey = out.openKey or ("quest:" .. num)
		return
	end

	if kind == "recipe" and num then
		local name = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(num)) or ("Recipe " .. num)
		local icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(num)
		if isPrimary and not out.title then out.title = name end
		local known = (IsSpellKnown and IsSpellKnown(num)) or (C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(num))
		local cd = WC.LiveValue.Read({ kind = "spell_cd", id = num, label = "Cooldown" })
		out.lines[#out.lines + 1] = { kind = "head", text = "RECIPE" }
		out.lines[#out.lines + 1] = { text = name, value = known and "Known" or "Not learned", kind = known and "good" or "dim", icon = icon }
		if cd.value and cd.value ~= "Ready" and cd.value ~= "…" then
			out.lines[#out.lines + 1] = { text = "Cooldown", value = cd.value, progress = cd.progress }
		end
		out.hasLive = true
		return
	end

	if kind == "zone" and num then
		local z = comp and comp.zone and comp.zone(num)
		local name = z and z.name or (C_Map and C_Map.GetMapInfo and (C_Map.GetMapInfo(num) or {}).name) or ("Zone " .. num)
		if isPrimary and not out.title then out.title = name end
		if not out.map then out.map = { map = num, marks = {} } end
		out.lines[#out.lines + 1] = { kind = "head", text = "ZONE" }
		if z and z.walked then
			out.lines[#out.lines + 1] = { text = "Walked", value = ("%d%%"):format(math.floor(z.walked * 100 + 0.5)), progress = z.walked }
		end
		if z then
			out.lines[#out.lines + 1] = { text = "Known", value = S.Count(z.known or 0) }
			out.lines[#out.lines + 1] = { text = "Seen by you", value = S.Count(z.seen or 0) }
		end
		return
	end

	if kind == "errand" and num and er and er.get then
		local e = er.get(num)
		if not e then return end
		if isPrimary and not out.title then out.title = e.text or ("Errand " .. num) end
		local st = er.state and er.state(e)
		local w = er.where and er.where(e)
		if w and w.map then
			out.placeSpot = out.placeSpot or w
			if not out.map then
				out.map = { map = w.map, stops = { { n = 1, x = w.x, y = w.y, done = e.doneAt ~= nil, chosen = true } } }
			end
		end
		out.lines[#out.lines + 1] = { kind = "head", text = "ERRAND" }
		if st then
			out.lines[#out.lines + 1] = { text = S.StateRow.Coloured(st.words, st.tone), wrap = false }
			if st.count then out.lines[#out.lines + 1] = { text = "Progress", value = st.count } end
		end
		if w then out.lines[#out.lines + 1] = { text = "Where", value = w.name or spotLabel(w) } end
		if e.note then out.lines[#out.lines + 1] = { text = e.note, kind = "dim" } end
		out.hasLive = true
		return
	end

	if kind == "plan" and er and er.plan then
		local planName = tostring(id or "")
		if isPrimary and not out.title then out.title = planName end
		local steps = er.plan(planName) or {}
		local stops, mapID = {}, nil
		for i, e in ipairs(steps) do
			local st = er.state and er.state(e)
			local w = er.where and er.where(e)
			if w and w.map and not mapID then mapID = w.map end
			if w and w.map == mapID then
				stops[#stops + 1] = { n = i, x = w.x, y = w.y, done = e.doneAt ~= nil, chosen = (not e.doneAt and #stops == 0), key = "er:" .. e.id }
			end
			local m = er.measured and er.measured(e.id)
			local dist = m and m.yards and S.Yards(m.yards) or ""
			local row = {
				kind = "thing", key = "er:" .. e.id, name = e.text or ("Step " .. i),
				icon = e.doneAt and "common-icon-checkmark" or "talents-node-circle-gray", atlas = true, iconSize = 14,
				tint = e.doneAt and S.BRONZE_LIT or { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.6 },
				state = st and { words = st.words, tone = st.tone, count = st.count, away = dist } or nil,
				press = st and st.press or nil, cant = st and st.cant or nil, wait = st and st.wait or nil,
				spot = w,
			}
			if i == 1 then row.label = planName:upper() end
			if not e.doneAt and w then row.square = { words = "Guide me", fn = function() er.aim(e) end } end
			out.items[#out.items + 1] = row
		end
		if mapID and not out.map then out.map = { map = mapID, stops = stops } end
		out.hasLive = true
		return
	end
end

local function addMap(out, sec)
	local mapID = tonumber(sec.map)
	if not mapID then return end
	local isRoute = sec.route == true
	local stops, marks = {}, {}
	local comp = cap("compendium")
	local firstRow = true
	for i, k in ipairs(sec.marks or {}) do
		local x, y, name, spot = k.x, k.y, k.label, nil
		if (not x or not y) and k.id and (k.kind == "npc" or k.kind == "object") then
			local info = comp and comp.thing and comp.thing(k.kind, k.id)
			name = name or (info and info.name)
			for _, sp in ipairs(info and info.spots or {}) do
				if sp.map == mapID then x, y = sp.x, sp.y break end
			end
			if not x and info and info.spots and info.spots[1] then
				x, y = info.spots[1].x, info.spots[1].y
			end
		end
		name = name or (k.id and ((k.kind or "Spot") .. " " .. k.id)) or ("Stop " .. i)
		if x and y then
			spot = { map = mapID, x = x, y = y, name = name }
			out.placeSpot = out.placeSpot or spot
			local key = "mapmark:" .. i
			if isRoute then
				stops[#stops + 1] = { n = i, x = x, y = y, chosen = i == 1, key = key, label = name }
			else
				marks[#marks + 1] = { x = x, y = y, atlas = k.kind == "object" and "vignetteloot" or "Waypoint-MapPin-Untracked",
					lit = i == 1, key = key, label = name }
			end
			local yd = yardsTo(mapID, x, y)
			local row = {
				kind = (k.kind == "npc" or k.kind == "object") and k.id and "door" or "thing",
				key = key, name = isRoute and ("%d. %s"):format(i, name) or name,
				detail = k.note or ("%.1f, %.1f"):format(x, y),
				right = yd and S.Yards(math.floor(yd + 0.5)) or "",
				icon = k.kind == "object" and "vignetteloot" or "Waypoint-MapPin-Untracked", atlas = true,
				spot = spot, mapMarkKey = key,
				square = { words = "Guide me", fn = function() aimAt(spot) end },
			}
			if (k.kind == "npc" or k.kind == "object") and k.id then
				row.go = { id = ("thing:%s:%d"):format(k.kind, k.id), title = name,
					spec = { title = name, sections = { { type = "thing", kind = k.kind, id = k.id } } } }
				row.openKey = k.kind .. ":" .. k.id
			end
			if firstRow then row.label, firstRow = sec.label or (isRoute and "ROUTE" or "MARKS"), false end
			out.items[#out.items + 1] = row
		end
	end
	out.map = { map = mapID, stops = stops, marks = marks, areas = sec.areas or {} }
	out.hasLive = true
end

local function addChart(out, sec)
	local itemID = tonumber(sec.item)
	if not itemID then return end
	local mk = cap("market")
	local reads = mk and mk.history and mk.history(itemID, sec.house) or {}
	local m = mk and mk.item and mk.item(itemID, sec.house)
	local span = SPAN_SEC[sec.span or "7d"]
	local refLine = sec.line or (m and m.normal) or nil
	out.chart = { reads = reads, line = refLine, span = span, words = "none" }
	if not out.title then out.title = WC.ItemName(itemID) or ("Item " .. itemID) end
	out.lines[#out.lines + 1] = { kind = "head", text = (m and m.house and (m.house .. " MARKET") or "MARKET"):upper(),
		value = m and m.taken and S.Ago(m.taken) or nil }
	if m and m.floor then out.lines[#out.lines + 1] = { text = "Floor", value = S.Money(m.floor) } end
	if m and m.normal then out.lines[#out.lines + 1] = { text = "Usual", value = S.Money(m.normal) } end
	if m and m.sold then out.lines[#out.lines + 1] = { text = "Median sold", value = S.Money(m.sold) } end
	if m and m.listed and m.listed > 0 then out.lines[#out.lines + 1] = { text = "Listed", value = ("%s (%d)"):format(S.Count(m.listed), m.auctions or 0) } end
	if m and m.perDay and m.perDay > 0 then out.lines[#out.lines + 1] = { text = "Sold / day", value = formatRate(m.perDay) } end
	if m and m.ladder and #m.ladder > 0 then
		out.lines[#out.lines + 1] = { kind = "head", text = "LADDER" }
		local maxC = 1
		for _, r in ipairs(m.ladder) do maxC = math.max(maxC, r.count) end
		for i, r in ipairs(m.ladder) do
			if i > 5 then break end
			out.lines[#out.lines + 1] = { text = S.Money(r.each), count = S.Count(r.count), bar = r.count / maxC }
		end
	end
	out.openKey = out.openKey or ("item:" .. itemID)
end

local function addCompare(out, sec)
	local kind = sec.kind or "item"
	local ids = sec.ids or {}
	if #ids == 0 then return end
	local mk = cap("market")
	local comp = cap("compendium")
	local metrics = sec.metrics
	if not metrics or #metrics == 0 then
		metrics = kind == "npc" and { "level", "distance" } or { "price", "vendor", "bags" }
	end
	local colTitles = { price = "AH", vendor = "Vendor", bags = "Bags", level = "Lvl", ilvl = "iLvl", distance = "Away" }
	local cols = {}
	for _, m in ipairs(metrics) do cols[#cols + 1] = { title = colTitles[m] or m } end
	out.tableLines = out.tableLines or {}
	local tbl = { cols = cols, striped = true }
	tbl[#tbl + 1] = { kind = "head", text = (sec.label or "COMPARE"):upper(), cols = true }

	local firstRow = true
	for _, rawId in ipairs(ids) do
		local num = tonumber(rawId)
		local name, icon, atlas, spot
		local cells = {}
		if (kind == "item" or kind == "equip") and num then
			local iid = kind == "equip" and (GetInventoryItemID and GetInventoryItemID("player", num)) or num
			name = iid and WC.ItemName(iid) or ("Item " .. tostring(num))
			icon = iid and itemIcon(iid) or nil
			local m = iid and mk and mk.item and mk.item(iid)
			local vendor = iid and C_Item and C_Item.GetItemInfo and select(11, C_Item.GetItemInfo(iid))
			local ilvl = iid and C_Item and C_Item.GetDetailedItemLevelInfo and C_Item.GetDetailedItemLevelInfo(iid)
			local bags = iid and C_Item and C_Item.GetItemCount and C_Item.GetItemCount(iid, true) or 0
			for j, met in ipairs(metrics) do
				if met == "price" then cells[j] = m and m.floor and S.Money(m.floor) or "—"
				elseif met == "vendor" then cells[j] = (vendor and vendor > 0) and S.Money(vendor) or "—"
				elseif met == "bags" then cells[j] = S.Count(bags)
				elseif met == "ilvl" or met == "level" then cells[j] = ilvl and tostring(ilvl) or "—"
				else cells[j] = "—" end
			end
			local row = thingDoor("item", iid or num, name, nil, m and m.floor and S.Money(m.floor) or nil, icon, false)
			if firstRow then row.label, firstRow = "INSPECT", false end
			out.items[#out.items + 1] = row
		elseif kind == "npc" and num then
			local info = comp and comp.thing and comp.thing("npc", num)
			name = info and info.name or ("NPC " .. num)
			atlas = "vignettekill"
			spot = info and info.spots and info.spots[1]
			local yd = spot and yardsTo(spot.map, spot.x, spot.y)
			for j, met in ipairs(metrics) do
				if met == "level" then
					cells[j] = info and info.level and (info.level.lo == info.level.hi and tostring(info.level.lo) or ("%d–%d"):format(info.level.lo, info.level.hi)) or "—"
				elseif met == "distance" then
					cells[j] = yd and S.Yards(math.floor(yd + 0.5)) or "—"
				else cells[j] = "—" end
			end
			local row = thingDoor("npc", num, name, spot and spotLabel(spot) or nil, yd and S.Yards(math.floor(yd + 0.5)) or nil, atlas, true, spot)
			if firstRow then row.label, firstRow = "INSPECT", false end
			out.items[#out.items + 1] = row
		end
		if name then
			tbl[#tbl + 1] = { text = name, icon = not atlas and icon or nil, cells = cells }
		end
	end
	out.tableLines[#out.tableLines + 1] = tbl
	out.hasLive = true
end

local function addList(out, sec, sendReply)
	local comp = cap("compendium")
	local mk = cap("market")
	local startIdx = #out.items + 1
	local first = true
	for idx, e in ipairs(sec.entries or {}) do
		local kind, id = e.kind, e.id
		local num = tonumber(id)
		local name, detail, right, icon, atlas, spot = e.label, e.note, nil, nil, false, nil
		if kind == "item" and num then
			name = name or WC.ItemName(num) or ("Item " .. num)
			icon = itemIcon(num)
			local m = mk and mk.item and mk.item(num)
			local bags = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(num, false) or 0
			right = m and m.floor and S.Money(m.floor) or (bags > 0 and S.Count(bags) or "")
		elseif (kind == "npc" or kind == "object") and num then
			local info = comp and comp.thing and comp.thing(kind, num)
			name = name or (info and info.name) or (kind .. " " .. num)
			atlas, icon = true, kind == "object" and "vignetteloot" or "Waypoint-MapPin-Untracked"
			spot = info and info.spots and info.spots[1]
			local yd = spot and yardsTo(spot.map, spot.x, spot.y)
			right = yd and S.Yards(math.floor(yd + 0.5)) or ""
		elseif kind == "quest" and num then
			local lv = WC.LiveValue.Read({ kind = "quest", id = num, label = name })
			name, right, atlas, icon = lv.label, lv.value, true, "questnormal"
		elseif kind == "spot" and e.map and e.x and e.y then
			spot = { map = e.map, x = e.x, y = e.y, name = name or spotLabel(e) }
			name = name or spot.name
			local yd = yardsTo(e.map, e.x, e.y)
			right = yd and S.Yards(math.floor(yd + 0.5)) or ""
			atlas, icon = true, "Waypoint-MapPin-Untracked"
		end
		local row
		if e.macro then
			row = {
				kind = "command", key = "list:" .. idx .. ":" .. (name or ""),
				name = name or "Run", detail = e.note or e.macro, right = right, icon = icon, atlas = atlas,
				press = { words = name or "Run", macro = e.macro, hold = e.cost and WC.HOLD or nil, cost = e.cost == true },
			}
		elseif e.reply then
			local replyText = e.reply
			row = {
				kind = "command", key = "list:" .. idx .. ":" .. replyText,
				name = name or replyText, detail = detail, right = right, icon = icon, atlas = atlas,
				press = { words = name or "Reply", fn = function() sendReply(replyText) end },
				cant = WC.Link and WC.Link.Unheard and WC.Link.Unheard() and "Offline" or nil,
			}
		else
			row = thingDoor(kind, id, name or ("Entry " .. idx), detail, right, icon, atlas, spot)
			row.key = "list:" .. idx .. ":" .. row.key
		end
		if first and sec.label then row.label, first = sec.label:upper(), false end
		out.items[#out.items + 1] = row
	end
	normalizeRunIcons(out.items, startIdx)
	out.hasLive = true
end

local function addPlan(out, sec)
	if sec.plan and sec.plan ~= "" then
		addThing(out, { type = "thing", kind = "plan", id = sec.plan }, false)
		return
	end
	local steps = sec.steps or {}
	local comp = cap("compendium")
	local stops, mapID = {}, nil
	for i, st in ipairs(steps) do
		local done, statusWords, tone, countText = false, nil, "normal", nil
		local name = st.label
		local spot = (st.map and st.x and st.y) and { map = st.map, x = st.x, y = st.y, name = name } or nil
		if st.kind == "quest" and tonumber(st.id) then
			local lv = WC.LiveValue.Read({ kind = "quest", id = tonumber(st.id), label = name })
			name, done, statusWords, tone = lv.label, lv.done == true, lv.value, lv.tone or "normal"
			local qinfo = comp and comp.thing and comp.thing("quest", tonumber(st.id))
			if not spot and qinfo and qinfo.spots and qinfo.spots[1] then spot = qinfo.spots[1] end
		elseif st.kind == "item" and tonumber(st.id) then
			local lv = WC.LiveValue.Read({ kind = "bag_count", id = tonumber(st.id), need = st.need or 1, label = name })
			name, done, countText, statusWords = lv.label, lv.done == true, lv.value, lv.done and "Done" or "Collect"
			tone = lv.done and "normal" or "gold"
		elseif st.kind == "spell" and tonumber(st.id) then
			local sid = tonumber(st.id)
			name = name or (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(sid)) or ("Spell " .. sid)
			done = (IsSpellKnown and IsSpellKnown(sid)) or (C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(sid)) or false
			statusWords = done and "Done" or "Learn"
		elseif st.kind == "errand" and tonumber(st.id) then
			local lv = WC.LiveValue.Read({ kind = "errand", id = tonumber(st.id), label = name })
			name, done, statusWords, tone = lv.label, lv.done == true, lv.value, lv.tone or "normal"
		elseif (st.kind == "npc" or st.kind == "object") and tonumber(st.id) then
			local info = comp and comp.thing and comp.thing(st.kind, tonumber(st.id))
			name = name or (info and info.name) or (st.kind .. " " .. st.id)
			if not spot and info and info.spots and info.spots[1] then spot = info.spots[1] end
		end
		name = name or ("Step " .. i)
		local yd = spot and yardsTo(spot.map, spot.x, spot.y)
		if spot and spot.map then
			mapID = mapID or spot.map
			out.placeSpot = out.placeSpot or spot
			if spot.map == mapID then
				stops[#stops + 1] = { n = i, x = spot.x, y = spot.y, done = done, chosen = (not done and #stops == 0), key = "planstep:" .. i, label = name }
			end
		end
		local row = {
			kind = st.macro and "command" or ((st.kind == "quest" or st.kind == "item" or st.kind == "npc" or st.kind == "object") and st.id and "door" or "thing"),
			key = "planstep:" .. i,
			name = name, detail = st.note,
			icon = done and "common-icon-checkmark" or "talents-node-circle-gray", atlas = true, iconSize = 14,
			tint = done and S.BRONZE_LIT or { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.6 },
			state = { words = statusWords or (done and "Done" or st.note or ""), tone = tone, count = countText, away = yd and S.Yards(math.floor(yd + 0.5)) or "" },
			spot = spot, mapMarkKey = spot and ("planstep:" .. i) or nil,
		}
		if st.macro then
			row.press = { words = name, macro = st.macro, hold = st.cost and WC.HOLD or nil, cost = st.cost == true }
		elseif row.kind == "door" then
			row.go = { id = ("thing:%s:%s"):format(st.kind, tostring(st.id)), title = name,
				spec = { title = name, sections = { { type = "thing", kind = st.kind, id = st.id } } } }
			row.openKey = st.kind .. ":" .. tostring(st.id)
		end
		if spot then row.square = { words = "Guide me", fn = function() aimAt(spot) end } end
		if i == 1 then row.label = (sec.label or "PLAN"):upper() end
		out.items[#out.items + 1] = row
	end
	if mapID and #stops > 0 and not out.map then out.map = { map = mapID, stops = stops } end
	out.hasLive = true
end

local function addLive(out, sec)
	if sec.label then out.lines[#out.lines + 1] = { kind = "head", text = sec.label:upper() } end
	for _, v in ipairs(sec.values or {}) do
		local r = WC.LiveValue.Read(v)
		out.lines[#out.lines + 1] = {
			text = r.label or "",
			value = r.value or "",
			icon = r.icon,
			progress = r.progress,
			kind = r.tone == "good" and "good" or r.tone == "bad" and "bad" or r.tone == "gold" and "title" or r.tone == "dim" and "dim" or nil,
		}
	end
	out.hasLive = true
end

local function addActions(out, sec, sendReply)
	local first = true
	for i, b in ipairs(sec.buttons or {}) do
		local label = b.label or ("Action " .. i)
		local row = { kind = "command", key = "act:" .. i .. ":" .. label, name = label, detail = b.detail }
		if b.macro then
			row.detail = b.detail or b.macro
			row.press = { words = label, macro = b.macro, hold = b.cost and WC.HOLD or nil, cost = b.cost == true, times = b.times }
		elseif b.guide then
			local spot = resolvePlace(b.guide)
			row.spot = spot
			row.detail = b.detail or (spot and spotLabel(spot)) or nil
			row.press = { words = label, fn = function() aimAt(spot) end }
			if not spot then row.cant = "Unknown" end
		elseif b.pin then
			local spot = resolvePlace(b.pin)
			row.spot = spot
			row.detail = b.detail or (spot and spotLabel(spot)) or nil
			row.press = { words = label, fn = function() pinAt(spot, label) end }
			if not spot then row.cant = "Unknown" end
		elseif b.open_kind and b.open_id then
			local key = b.open_kind .. ":" .. tostring(b.open_id)
			row.kind = "door"
			row.openKey = key
			row.press = { words = label, fn = function()
				if WC.Companion and WC.Companion.Open then WC.Companion.Open("thing", key) end
			end }
			if not (WC.Companion and WC.Companion.CanOpen and WC.Companion.CanOpen("thing", key)) then row.cant = "Unavailable" end
		elseif b.send then
			local text = b.send
			row.detail = b.detail or text
			row.press = { words = label, fn = function() WC.Link.Run({ kind = "send", text = text, label = label }) end }
		elseif b.reply then
			local replyText = b.reply
			row.press = { words = label, fn = function() sendReply(replyText) end }
			if WC.Link and WC.Link.Unheard and WC.Link.Unheard() then row.cant = "Offline" end
		end
		if first then row.label, first = (sec.label or "ACTIONS"):upper(), false end
		out.items[#out.items + 1] = row
	end
end

local function addChoices(out, sec, sendReply, sentReply)
	local unheard = WC.Link and WC.Link.Unheard and WC.Link.Unheard()
	local comp = cap("compendium")
	local startIdx = #out.items + 1
	local first = true
	for i, o in ipairs(sec.options or {}) do
		local label = o.label or o.reply or ("Option " .. i)
		local replyText = o.reply or label
		local icon, atlas, spot, extraMenu
		if o.kind == "item" and tonumber(o.id) then
			icon = itemIcon(tonumber(o.id))
		elseif (o.kind == "npc" or o.kind == "object") and tonumber(o.id) then
			local info = comp and comp.thing and comp.thing(o.kind, tonumber(o.id))
			spot = info and info.spots and info.spots[1]
			icon, atlas = o.kind == "object" and "vignetteloot" or "Waypoint-MapPin-Untracked", true
		end
		if o.kind and o.id then
			extraMenu = { { "Inspect", function(it)
				if it.inspectPlace then it.inspectPlace() end
			end } }
		end
		local isSent = sentReply == replyText
		local row = {
			kind = "command",
			key = "choice:" .. i .. ":" .. replyText,
			name = label,
			detail = o.detail,
			right = isSent and "Sent" or nil,
			icon = icon, atlas = atlas, spot = spot,
			wait = isSent or nil,
			press = { words = label, fn = function() sendReply(replyText) end },
			cant = unheard and "Offline" or nil,
			inspectKind = o.kind, inspectId = o.id,
			menu = extraMenu,
		}
		if spot then row.square = { words = "Guide me", fn = function() aimAt(spot) end } end
		if first then row.label, first = (sec.label or "CHOOSE"):upper(), false end
		out.items[#out.items + 1] = row
	end
	normalizeRunIcons(out.items, startIdx)
end

local function addFacts(out, sec)
	if sec.label then out.lines[#out.lines + 1] = { kind = "head", text = sec.label:upper() } end
	for _, r in ipairs(sec.rows or {}) do
		out.lines[#out.lines + 1] = {
			text = r.key or "",
			value = r.value or "",
			kind = r.tone == "good" and "good" or r.tone == "bad" and "bad" or r.tone == "gold" and "title" or r.tone == "dim" and "dim" or nil,
		}
	end
end

function PB.Build(spec, viewIndex, opts)
	opts = opts or {}
	local sendReply = opts.sendReply or function() end
	local sentReply = opts.sentReply
	local out = {
		title = spec and spec.title or nil,
		lines = {},
		items = {},
		hasLive = false,
	}
	if not spec then return out end

	local sections = spec.sections or {}
	if spec.views and #spec.views > 0 then
		local vi = math.max(1, math.min(viewIndex or 1, #spec.views))
		out.views = {}
		for i, v in ipairs(spec.views) do
			out.views[i] = { key = i, name = v.label or ("View " .. i) }
		end
		out.viewKey = vi
		sections = spec.views[vi].sections or {}
	end

	for i, sec in ipairs(sections) do
		local ty = sec.type
		if ty == "thing" then addThing(out, sec, i == 1)
		elseif ty == "map" then addMap(out, sec)
		elseif ty == "chart" then addChart(out, sec)
		elseif ty == "list" then addList(out, sec, sendReply)
		elseif ty == "compare" then addCompare(out, sec)
		elseif ty == "plan" then addPlan(out, sec)
		elseif ty == "live" then addLive(out, sec)
		elseif ty == "actions" then addActions(out, sec, sendReply)
		elseif ty == "choices" then addChoices(out, sec, sendReply, sentReply)
		elseif ty == "facts" then addFacts(out, sec) end
	end

	-- Waiting Chat Offer (press / reload) also appears inside the panel so Cross on Chat stays
	-- unambiguous ("enter panel") while offers stay one press away through WC.Offer.BUTTON.
	if opts.includeOffer and WC.Offer and WC.Offer.Waiting then
		local waiting = WC.Offer.Waiting()
		if waiting then
			out.items[#out.items + 1] = {
				kind = "command",
				key = "chat:offer",
				label = "OFFERED",
				name = waiting,
				press = { words = waiting, offerButton = WC.Offer.BUTTON },
			}
		end
	end

	out.title = out.title or "Panel"
	return out
end

function PB.HistoryPlace(history, activeIdx, onSelect)
	local items = {}
	for i = #history, 1, -1 do
		local h = history[i]
		local title = (h.spec and h.spec.title) or "Panel"
		items[#items + 1] = {
			kind = "door",
			key = "hist:" .. i,
			name = title,
			detail = i == activeIdx and "Current" or nil,
			right = h.at and S.Ago(h.at) or "",
			press = { words = title, fn = function() onSelect(i) end },
		}
	end
	return { id = "panel:history", title = "Panels", items = items, lines = {} }
end
