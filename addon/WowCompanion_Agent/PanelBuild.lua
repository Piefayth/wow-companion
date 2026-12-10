-- Agent side panel view-model builder (WC.PanelBuild): turns a `panel` step spec (addresses
-- and component declarations) into a standard page description shared with WC.Pages, rendered
-- through Core's Style.List, WC.Lines, WC.MapView, WC.Chart, Style.TipBlock and WC.LiveValue.
-- Every control is 100% local and immediate; every game fact is read live from WoW APIs and
-- Companion capabilities, never invented from agent text.
local S = WC.Style

WC.PanelBuild = WC.PanelBuild or {}
local PB = WC.PanelBuild

local SPAN_SEC = { ["24h"] = 86400, ["7d"] = 7 * 86400, ["30d"] = 30 * 86400, ["all"] = nil }

local function shallow(source)
	local copy = {}
	for k, v in pairs(source) do copy[k] = v end
	return copy
end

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
	local targetKind, targetId = nil, nil
	if p.to and WC.Pages and WC.Pages.Parse then
		local parsed = WC.Pages.Parse(p.to)
		if parsed and parsed.domain == "compendium" and parsed.kind == "thing" then
			targetKind, targetId = parsed.sub, tonumber(parsed.arg)
		end
	elseif p.npc then
		targetKind, targetId = "npc", tonumber(p.npc)
	elseif p.object then
		targetKind, targetId = "object", tonumber(p.object)
	end
	if targetKind and targetId then
		local src = cap("itemSource")
		if targetKind == "npc" and src and src.npc then
			local info = src.npc(targetId)
			local sp = info and info.spawns and info.spawns[1]
			if sp then return { map = sp.map, x = sp.x, y = sp.y, name = p.name or info.name or ("NPC " .. targetId) } end
		elseif targetKind == "object" and src and src.object then
			local info = src.object(targetId)
			local sp = info and info.spawns and info.spawns[1]
			if sp then return { map = sp.map, x = sp.x, y = sp.y, name = p.name or info.name or ("Object " .. targetId) } end
		end
		local comp = cap("compendium")
		local info = comp and comp.thing and comp.thing(targetKind, targetId)
		local sp = info and info.spots and info.spots[1]
		if sp then return { map = sp.map, x = sp.x, y = sp.y, name = p.name or info.name or (targetKind .. " " .. targetId) } end
	end
	return nil
end

function PB.Pin(spot, label)
	local pins = WC.Use("pins")
	local set = pins and pins.set
	if not (spot and spot.map and spot.x and spot.y and set) then return end
	return { words = label or "Pin on map", fn = function()
		set("panel", { { map = spot.map, x = spot.x, y = spot.y, label = label or spot.name } })
	end }
end

-- Enrich a canonical Companion address into a Style.List door row using live game/Compendium/Market data.
local function addressDoor(addr, label, detail, keyPrefix)
	local parsed = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(addr)
	local name, right, icon, atlas, spot = label, nil, nil, false, nil
	local comp = cap("compendium")
	local mk = cap("market")
	local er = cap("errands")

	if parsed then
		if parsed.domain == "equip" then
			local link = GetInventoryItemLink and GetInventoryItemLink("player", parsed.arg)
			if issecretvalue and issecretvalue(link) then link = nil end
			local itemID = GetInventoryItemID and GetInventoryItemID("player", parsed.arg)
			if issecretvalue and issecretvalue(itemID) then itemID = nil end
			local preserved = link and (link:match("|H(item:[^|]+)|h") or link:match("^(item:%d+.*)$")) or (itemID and ("item:" .. itemID))
			if preserved then
				addr = preserved
				parsed = WC.Pages.Parse(addr)
			else
				name = name or ("Slot " .. tostring(parsed.arg))
				right = "Empty"
			end
		end
		if parsed and parsed.domain == "compendium" and parsed.kind == "thing" then
			local num = parsed.itemID or tonumber(parsed.arg)
			if parsed.sub == "item" and num then
				local linkName
				if parsed.link and C_Item and C_Item.GetItemInfo then
					local ok, n = pcall(C_Item.GetItemInfo, parsed.link)
					if ok and type(n) == "string" and not (issecretvalue and issecretvalue(n)) then linkName = n end
				end
				name = name or linkName or WC.ItemName(num) or ("Item " .. num)
				icon = itemIcon(num)
				local m = mk and mk.item and mk.item(num)
				local held = WC.LiveValue and WC.LiveValue.Held and WC.LiveValue.Held(num)
				local bags = held and held.bags or 0
				right = m and m.floor and S.Money(m.floor) or (bags > 0 and S.Count(bags) or "")
			elseif (parsed.sub == "npc" or parsed.sub == "object") and num then
				local info = comp and comp.thing and comp.thing(parsed.sub, num)
				name = name or (info and info.name) or (parsed.sub .. " " .. num)
				atlas, icon = true, parsed.sub == "object" and "vignetteloot" or "Waypoint-MapPin-Untracked"
				spot = info and info.spots and info.spots[1]
				local yd = spot and yardsTo(spot.map, spot.x, spot.y)
				right = yd and S.Yards(math.floor(yd + 0.5)) or ""
				detail = detail or (spot and spotLabel(spot)) or nil
			elseif parsed.sub == "quest" and num then
				local lv = WC.LiveValue.Read({ kind = "quest", id = num, label = name })
				name, right, atlas, icon = lv.label, lv.value, true, "questnormal"
				local info = comp and comp.thing and comp.thing("quest", num)
				spot = info and info.spots and info.spots[1]
			elseif parsed.sub == "recipe" and num then
				name = name or (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(num)) or ("Recipe " .. num)
				icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(num)
				local known = (IsSpellKnown and IsSpellKnown(num)) or (C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(num))
				right = known and "Known" or ""
			end
		elseif parsed.domain == "compendium" and parsed.kind == "zone" and tonumber(parsed.arg) then
			local z = comp and comp.zone and comp.zone(parsed.arg)
			name = name or (z and z.name) or (C_Map and C_Map.GetMapInfo and (C_Map.GetMapInfo(parsed.arg) or {}).name) or ("Zone " .. parsed.arg)
			right = z and z.walked and ("%d%%"):format(math.floor(z.walked * 100 + 0.5)) or ""
			atlas, icon = true, "poi-town"
		elseif parsed.domain == "compendium" then
			name = name or parsed.raw
			atlas, icon = true, "poi-town"
		elseif parsed.domain == "chart" then
			name = name or ((WC.ItemName(parsed.arg) or ("Item " .. parsed.arg)) .. " Prices")
			icon = itemIcon(parsed.arg)
			local m = mk and mk.item and mk.item(parsed.arg, parsed.sub)
			right = m and m.floor and S.Money(m.floor) or ""
		elseif parsed.domain == "errands" then
			if parsed.kind == "plan" then
				name = name or parsed.arg
				local steps = er and er.plan and er.plan(parsed.arg) or {}
				local done = 0
				for _, e in ipairs(steps) do if e.doneAt then done = done + 1 end end
				right = #steps > 0 and ("%d/%d"):format(done, #steps) or ""
				atlas, icon = true, "Waypoint-MapPin-Untracked"
			elseif parsed.kind == "errand" then
				local e = er and er.get and er.get(parsed.arg)
				local st = e and er.state and er.state(e)
				spot = e and er.where and er.where(e)
				name = name or (e and e.text) or ("Errand " .. parsed.arg)
				right = st and st.words or ""
				atlas, icon = true, "Waypoint-MapPin-Untracked"
			else
				name = name or "Errands"
				atlas, icon = true, "Waypoint-MapPin-Untracked"
			end
		elseif parsed.domain == "counter" then
			local titles = { front = "Counter", sell = "Sell", buy = "Buy", posts = "Posts", bids = "Bids", inbox = "Inbox", send = "Send" }
			if (parsed.kind == "sell" or parsed.kind == "buy") and tonumber(parsed.arg) then
				local id = tonumber(parsed.arg)
				name = name or ((parsed.kind == "sell" and "Sell " or "Buy ") .. (WC.ItemName(id) or ("Item " .. id)))
				icon = itemIcon(id)
			else
				name = name or titles[parsed.kind] or "Counter"
				atlas, icon = true, "Auctioneer"
			end
		elseif parsed.domain == "settings" then
			name = name or parsed.arg or "Settings"
		end
	end

	local row = {
		kind = "door",
		key = (keyPrefix or "link:") .. tostring(addr or name or ""),
		name = name or tostring(addr or ""),
		detail = detail,
		right = right,
		icon = icon,
		atlas = atlas,
		to = addr,
		spot = spot,
	}
	row.square = WC.Aim.Guide("Panel", spot)
	return row
end

-- Merge a resolved WC.Pages page description into the accumulator `out`.
local function mergePage(out, page, isPrimary)
	if not page then return end
	if isPrimary then
		out.title = out.title or page.title
		out.address = out.address or page.address
		out.tab = out.tab or page.tab
		if page.views and not out.views then
			out.views = page.views
			out.viewKey = page.viewKey
		end
	end
	if page.tip and not out.tip then out.tip = page.tip end
	if page.map and not out.map then out.map = page.map end
	if page.chart and not out.chart then out.chart = page.chart end
	if page.placeSpot and not out.placeSpot then out.placeSpot = page.placeSpot end
	if page.hasLive then out.hasLive = true end
	if page.waiting then out.waiting = true end
	for _, ln in ipairs(page.lines or {}) do out.lines[#out.lines + 1] = ln end
	for _, tbl in ipairs(page.tableLines or {}) do
		out.tableLines = out.tableLines or {}
		out.tableLines[#out.tableLines + 1] = tbl
	end
	for _, it in ipairs(page.items or {}) do out.items[#out.items + 1] = it end
end

local function addPage(out, sec, isPrimary, viewKey)
	local addr = sec.to
	if not addr or addr == "" then return end
	local page = WC.Pages and WC.Pages.Resolve and WC.Pages.Resolve(addr, { viewKey = isPrimary and viewKey or nil, part = sec.part, owner = sec })
	if page then
		mergePage(out, page, isPrimary)
	else
		if isPrimary and not out.title then out.title = addr end
		out.lines[#out.lines + 1] = { kind = "head", text = "PAGE" }
		out.lines[#out.lines + 1] = { text = addr, value = "Unavailable", kind = "dim" }
	end
end

local function addMap(out, sec)
	local mapID = sec.map
	local view = { map = mapID, stops = {}, marks = {}, areas = {} }
	for _, area in ipairs(sec.areas or {}) do view.areas[#view.areas + 1] = area end
	local comp = cap("compendium")
	for i, mark in ipairs(sec.marks or {}) do
		local key = "mapmark:" .. i
		local parsed = mark.to and WC.Pages.Parse(mark.to)
		local subject = not (mark.x and mark.y) and parsed and (parsed.sub == "npc" or parsed.sub == "object") and comp
			and comp.map and comp.map(parsed.sub, tonumber(parsed.arg), mapID)
		local name = mark.label or (subject and subject.name) or mark.to or ("Stop " .. i)
		local spot = (mark.x and mark.y) and { map = mapID, x = mark.x, y = mark.y, name = name }
		local atlas = parsed and parsed.sub == "object" and "vignetteloot" or "Waypoint-MapPin-Untracked"
		if not spot and subject then
			spot = subject.place
			view.loading = subject.loading or view.loading
			for _, area in ipairs(subject.areas or {}) do view.areas[#view.areas + 1] = area end
			if not sec.route then
				for _, pin in ipairs(subject.marks or {}) do
					pin = shallow(pin)
					pin.key, pin.label = key, name
					view.marks[#view.marks + 1] = pin
				end
			end
		elseif spot and not sec.route then
			view.marks[#view.marks + 1] = { x = spot.x, y = spot.y, atlas = atlas, key = key, label = name }
		end
		if sec.route and spot then
			view.stops[#view.stops + 1] = { n = i, x = spot.x, y = spot.y, key = key, label = name, chosen = i == 1 }
		end
		local yd = spot and yardsTo(mapID, spot.x, spot.y)
		local detail = spot and (mark.note or ("%.1f, %.1f"):format(spot.x, spot.y))
			or (subject and subject.loading and subject.loading.words) or "No recorded position on this map"
		out.items[#out.items + 1] = {
			kind = mark.to and "door" or "thing", key = key, to = mark.to,
			label = i == 1 and (sec.label or (sec.route and "ROUTE" or "MARKS")) or nil,
			name = sec.route and ("%d. %s"):format(i, name) or name, detail = detail,
			right = yd and S.Yards(math.floor(yd + 0.5)) or "", icon = atlas, atlas = true,
			spot = spot, mapMarkKey = key, square = WC.Aim.Guide("Panel", spot),
		}
		out.placeSpot = out.placeSpot or spot
	end
	out.map, out.hasLive = view, true
	if view.loading then out.waiting = true end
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
	out.address = out.address or (sec.house and ("chart:" .. itemID .. ":" .. sec.house) or ("chart:" .. itemID))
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
end

-- Gear comparison reader: preserves equipped and proposed item links/variants, reads live
-- client stats (C_Item.GetItemStats), observed tooltip rows (weapon damage/speed, Equip/Use/Proc
-- effects, enchants, sockets, unmet red requirements), client set membership/effects, and computes
-- exact deltas across single-slot or multi-piece swaps.
local gear = {
	slots = {
		[1] = "HEADSLOT", [2] = "NECKSLOT", [3] = "SHOULDERSLOT", [4] = "SHIRTSLOT",
		[5] = "CHESTSLOT", [6] = "WAISTSLOT", [7] = "LEGSSLOT", [8] = "FEETSLOT",
		[9] = "WRISTSLOT", [10] = "HANDSSLOT", [11] = "FINGER0SLOT", [12] = "FINGER1SLOT",
		[13] = "TRINKET0SLOT", [14] = "TRINKET1SLOT", [15] = "BACKSLOT",
		[16] = "MAINHANDSLOT", [17] = "SECONDARYHANDSLOT", [18] = "RANGEDSLOT", [19] = "TABARDSLOT",
	},
	statOrder = {
		"RESISTANCE0_NAME",
		"ITEM_MOD_DAMAGE_PER_SECOND_SHORT",
		"ITEM_MOD_STAMINA_SHORT",
		"ITEM_MOD_STRENGTH_SHORT",
		"ITEM_MOD_AGILITY_SHORT",
		"ITEM_MOD_INTELLECT_SHORT",
		"ITEM_MOD_SPIRIT_SHORT",
		"ITEM_MOD_DEFENSE_SKILL_RATING_SHORT",
		"ITEM_MOD_DODGE_RATING_SHORT",
		"ITEM_MOD_PARRY_RATING_SHORT",
		"ITEM_MOD_BLOCK_RATING_SHORT",
		"ITEM_MOD_BLOCK_VALUE_SHORT",
		"ITEM_MOD_HIT_RATING_SHORT",
		"ITEM_MOD_HIT_MELEE_RATING_SHORT",
		"ITEM_MOD_HIT_RANGED_RATING_SHORT",
		"ITEM_MOD_HIT_SPELL_RATING_SHORT",
		"ITEM_MOD_CRIT_RATING_SHORT",
		"ITEM_MOD_CRIT_MELEE_RATING_SHORT",
		"ITEM_MOD_CRIT_RANGED_RATING_SHORT",
		"ITEM_MOD_CRIT_SPELL_RATING_SHORT",
		"ITEM_MOD_HASTE_RATING_SHORT",
		"ITEM_MOD_ATTACK_POWER_SHORT",
		"ITEM_MOD_RANGED_ATTACK_POWER_SHORT",
		"ITEM_MOD_FERAL_ATTACK_POWER_SHORT",
		"ITEM_MOD_SPELL_POWER_SHORT",
		"ITEM_MOD_SPELL_DAMAGE_DONE_SHORT",
		"ITEM_MOD_SPELL_HEALING_DONE_SHORT",
		"ITEM_MOD_MANA_REGENERATION_SHORT",
		"ITEM_MOD_HEALTH_REGEN_SHORT",
		"RESISTANCE2_NAME",
		"RESISTANCE4_NAME",
		"RESISTANCE3_NAME",
		"RESISTANCE5_NAME",
		"RESISTANCE6_NAME",
		"RESISTANCE1_NAME",
		"ITEM_MOD_SPELL_RESISTANCE_ALL_SCHOOLS_SHORT",
	},
	resistKeys = {
		RESISTANCE1_NAME = true, RESISTANCE2_NAME = true, RESISTANCE3_NAME = true,
		RESISTANCE4_NAME = true, RESISTANCE5_NAME = true, RESISTANCE6_NAME = true,
		ITEM_MOD_SPELL_RESISTANCE_ALL_SCHOOLS_SHORT = true,
	},
	metrics = {
		armor = true, dps = true, speed = true, damage = true,
		resist = true, set = true, stats = true, delta = true,
	},
	good = { 0.55, 0.92, 0.55 },
	bad = { 1, 0.5, 0.42 },
}
gear.statRank = {}
for i, key in ipairs(gear.statOrder) do gear.statRank[key] = i end

local function shownVal(v)
	if issecretvalue and issecretvalue(v) then return nil end
	return v
end

local function shownStr(v)
	v = shownVal(v)
	return type(v) == "string" and v ~= "" and v or nil
end

local function isRedColor(c)
	c = shownVal(c)
	local red = _G.RED_FONT_COLOR
	if type(c) ~= "table" or not red then return false end
	local r, g, b = shownVal(c.r), shownVal(c.g), shownVal(c.b)
	return r == red.r and g == red.g and b == red.b
end

local function slotDisplayName(slot)
	local key = gear.slots[slot]
	local loc = key and shownStr(_G[key])
	return loc or ("Slot " .. tostring(slot))
end

local function statDisplayName(key)
	local loc = shownStr(_G[key])
	if loc then return loc end
	return tostring(key):gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""):gsub("_", " "):lower():gsub("^%l", string.upper)
end

local function formatStatNum(key, n)
	if key == "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" then return ("%.1f"):format(n) end
	if math.abs(n - math.floor(n + 0.5)) > 0.05 then return ("%.1f"):format(n) end
	return S.Count(math.floor(n + 0.5))
end

local function formatStatDelta(key, d)
	if math.abs(d) < 0.05 then return { "0", S.CAPTION } end
	local sign = d > 0 and "+" or "-"
	local mag = formatStatNum(key, math.abs(d))
	return { sign .. mag, d > 0 and gear.good or gear.bad }
end

local function parseTooltipDetails(data, classID, equipLoc, itemSubType, setID)
	local out = { effects = {}, enchants = {}, sockets = {}, unmet = {}, setBonuses = {} }
	local lines = type(data) == "table" and shownVal(data.lines)
	if type(lines) ~= "table" then return out end
	local lt = Enum and Enum.TooltipDataLineType or {}
	local skip = {}
	for _, k in ipairs({ "Blank", "Separator", "SellPrice", "ItemName", "FlavorText" }) do
		if lt[k] then skip[lt[k]] = true end
	end
	local headWords = {}
	for _, w in ipairs({ equipLoc and shownStr(_G[equipLoc]) or false, shownStr(itemSubType) or false }) do
		if w then headWords[w] = true end
	end
	local setName
	if setID and C_Item and C_Item.GetItemSetInfo then
		local ok, sn = pcall(C_Item.GetItemSetInfo, setID)
		setName = ok and shownStr(sn) or nil
	end
	out.setName = setName
	local inSet = false
	for i, line in ipairs(lines) do
		line = shownVal(line)
		local left = type(line) == "table" and shownStr(line.leftText)
		if left and i > 1 then
			local right = shownStr(line.rightText)
			local kind = shownVal(line.type)
			if inSet then
				if kind == lt.UsageRequirement or kind == lt.SellPrice or kind == lt.FlavorText then
					inSet = false
				elseif not skip[kind] and not left:match("^%s") then
					if left:find("%S") then out.setBonuses[#out.setBonuses + 1] = left end
				end
			end
			if not inSet and setName and left:sub(1, #setName) == setName then
				inSet = true
				local h, t = left:match("%((%d+)/(%d+)%)")
				out.setHave, out.setTotal = tonumber(h), tonumber(t)
			elseif kind and (kind == lt.ItemSpellTriggerOnEquip or kind == lt.ItemSpellTriggerOnUse
				or kind == lt.ItemSpellTriggerOnProc or kind == lt.ItemSpellTriggerLearn) then
				out.effects[#out.effects + 1] = left
			elseif kind and kind == lt.ItemEnchantmentPermanent then
				out.enchants[#out.enchants + 1] = left
			elseif kind and (kind == lt.GemSocket or kind == lt.GemSocketEnchantment) then
				out.sockets[#out.sockets + 1] = left
			elseif kind and (kind == lt.UsageRequirement or kind == lt.ErrorLine) and isRedColor(line.leftColor) then
				out.unmet[#out.unmet + 1] = left
			elseif classID == 2 and not out.speed and right and kind ~= lt.EquipSlot and not skip[kind]
				and not (headWords[left] and headWords[right]) then
				local lo, hi = left:match("(%d+)%s*%-%s*(%d+)")
				local sp = tonumber((right:gsub(",", ".")):match("(%d+%.?%d*)"))
				if lo and hi and sp then
					out.minDmg, out.maxDmg, out.speed = tonumber(lo), tonumber(hi), sp
					out.damageText, out.speedText = left, right
				end
			end
		end
	end
	return out
end

local function readGearItem(rawAddr)
	local p = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(rawAddr)
	if not p then return nil end
	local equipSlot, link, id, addr
	if p.domain == "equip" then
		equipSlot = p.arg
		link = shownStr(GetInventoryItemLink and GetInventoryItemLink("player", equipSlot))
		id = shownVal(GetInventoryItemID and GetInventoryItemID("player", equipSlot))
		addr = (link and (link:match("|H(item:[^|]+)|h") or link:match("^(item:%d+.*)$"))) or (id and ("item:" .. id)) or rawAddr
		if not link and not id then
			return { empty = true, equipSlot = equipSlot, addr = rawAddr, name = slotDisplayName(equipSlot), isGear = true }
		end
		id = id or (WC.Pages.ItemID and WC.Pages.ItemID(addr))
	elseif p.domain == "compendium" and p.kind == "thing" and p.sub == "item" then
		id = p.itemID or tonumber(p.arg)
		addr = p.raw
		link = p.link or (id and ("item:" .. id))
	else
		return nil
	end
	if not id then return nil end

	local ok, name, fullLink, quality, itemLevel, minLevel, _, itemSubType, _, equipLoc, icon, sell, classID, subclassID, _, _, setID =
		pcall(C_Item and C_Item.GetItemInfo or function() end, link or id)
	local absent = ok and not (issecretvalue and issecretvalue(name)) and name == nil
	name = ok and shownStr(name) or nil
	if not name then
		if absent then
			if WC.ItemAsk then WC.ItemAsk(link or ("item:" .. id))
			elseif C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
		end
		return {
			pending = true, id = id, link = link or ("item:" .. id), addr = addr, equipSlot = equipSlot,
			name = WC.ItemName(id) or ("Item " .. id), icon = itemIcon(id), isGear = true, stats = {},
		}
	end
	fullLink = shownStr(fullLink) or link or ("item:" .. id)
	icon = shownVal(icon) or itemIcon(id)
	sell = shownVal(sell)
	classID, subclassID, setID = shownVal(classID), shownVal(subclassID), shownVal(setID)
	equipLoc, itemSubType = shownStr(equipLoc), shownStr(itemSubType)
	minLevel = shownVal(minLevel)
	local detailed
	if C_Item and C_Item.GetDetailedItemLevelInfo then
		local dok, val = pcall(C_Item.GetDetailedItemLevelInfo, fullLink)
		detailed = dok and shownVal(val) or nil
	end
	local ilvl = type(detailed) == "number" and detailed or shownVal(itemLevel)

	local stats = {}
	if C_Item and C_Item.GetItemStats then
		local sok, rawStats = pcall(C_Item.GetItemStats, fullLink)
		rawStats = sok and shownVal(rawStats)
		if type(rawStats) == "table" then
			for k, v in pairs(rawStats) do
				k, v = shownStr(k), shownVal(v)
				if k and type(v) == "number" then stats[k] = v end
			end
		end
	end

	local tipData
	if equipSlot and C_TooltipInfo and C_TooltipInfo.GetInventoryItem then
		local tok, td = pcall(C_TooltipInfo.GetInventoryItem, "player", equipSlot)
		if tok then tipData = shownVal(td) end
	end
	if not tipData and C_TooltipInfo and C_TooltipInfo.GetHyperlink then
		local tok, td = pcall(C_TooltipInfo.GetHyperlink, fullLink, nil, nil, true)
		if tok then tipData = shownVal(td) end
	end
	local tip = parseTooltipDetails(tipData, classID, equipLoc, itemSubType, setID)
	local isGear = equipSlot ~= nil or classID == 2 or classID == 4
		or (equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_BAG") or next(stats) ~= nil
	return {
		id = id, link = fullLink, addr = addr, equipSlot = equipSlot, name = name, icon = icon,
		quality = shownVal(quality), ilvl = ilvl, minLevel = minLevel, vendor = sell,
		classID = classID, subclassID = subclassID, equipLoc = equipLoc, subType = itemSubType,
		setID = setID, setName = tip.setName, setHave = tip.setHave, setTotal = tip.setTotal,
		setBonuses = tip.setBonuses, stats = stats, minDmg = tip.minDmg, maxDmg = tip.maxDmg,
		speed = tip.speed, damageText = tip.damageText, speedText = tip.speedText,
		effects = tip.effects, enchants = tip.enchants, sockets = tip.sockets, unmet = tip.unmet,
		isGear = isGear,
	}
end

local function equippedSetCounts()
	local bySet, bySlot = {}, {}
	if not (GetInventoryItemLink and C_Item and C_Item.GetItemInfo) then return bySet, bySlot end
	for slot = 1, 19 do
		local link = shownStr(GetInventoryItemLink("player", slot))
		if link then
			local ok, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, setID = pcall(C_Item.GetItemInfo, link)
			setID = ok and shownVal(setID)
			if setID then
				bySet[setID] = (bySet[setID] or 0) + 1
				bySlot[slot] = setID
			end
		end
	end
	return bySet, bySlot
end

local function gearCell(g, met, mk)
	if g.empty then return met == "ilvl" and "Empty" or "—" end
	if g.pending then return met == "ilvl" and "Loading…" or "…" end
	if met == "ilvl" then return g.ilvl and tostring(g.ilvl) or "—"
	elseif met == "level" then return g.minLevel and tostring(g.minLevel) or "—"
	elseif met == "armor" then
		local a = g.stats and g.stats.RESISTANCE0_NAME
		return a and S.Count(math.floor(a + 0.5)) or "—"
	elseif met == "dps" then
		local d = g.stats and g.stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT
		return d and ("%.1f"):format(d) or "—"
	elseif met == "speed" then return g.speed and ("%.2fs"):format(g.speed) or "—"
	elseif met == "damage" then return (g.minDmg and g.maxDmg) and ("%d–%d"):format(g.minDmg, g.maxDmg) or "—"
	elseif met == "resist" then
		local total = 0
		for k, v in pairs(g.stats or {}) do if gear.resistKeys[k] then total = total + v end end
		return total > 0 and S.Count(math.floor(total + 0.5)) or "—"
	elseif met == "set" then return g.setName or "—"
	elseif met == "price" then
		local m = g.id and mk and mk.item and mk.item(g.id)
		return m and m.floor and S.Money(m.floor) or "—"
	elseif met == "vendor" then return (g.vendor and g.vendor > 0) and S.Money(g.vendor) or "—"
	elseif met == "bags" then
		local held = g.id and WC.LiveValue and WC.LiveValue.Held and WC.LiveValue.Held(g.id)
		return held and held.bags and S.Count(held.bags) or "—"
	end
	return "—"
end

local function orderedStatKeys(keySet)
	local keys = {}
	for k in pairs(keySet) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b)
		local ra, rb = gear.statRank[a] or 999, gear.statRank[b] or 999
		if ra ~= rb then return ra < rb end
		return a < b
	end)
	return keys
end

local function addGearCompare(out, sec, leftItems, rightItems, allItems)
	local mk = cap("market")
	local hasWeapon, hasArmor, hasSet, anyPending = false, false, false, false
	for _, g in ipairs(allItems) do
		if g.pending then anyPending = true end
		if g.classID == 2 or g.speed or (g.stats and g.stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT) then hasWeapon = true end
		if g.stats and g.stats.RESISTANCE0_NAME then hasArmor = true end
		if g.setID then hasSet = true end
	end

	local metrics = sec.metrics
	if not metrics or #metrics == 0 then
		metrics = { "ilvl" }
		if hasWeapon then metrics[#metrics + 1] = "damage"; metrics[#metrics + 1] = "speed" end
		if hasArmor then metrics[#metrics + 1] = "armor" end
		if hasSet then metrics[#metrics + 1] = "set" end
	end
	local colTitles = {
		price = "AH", vendor = "Vendor", bags = "Bags", level = "Lvl", ilvl = "iLvl",
		armor = "Armor", dps = "DPS", speed = "Spd", damage = "Dmg", resist = "Res", set = "Set",
	}
	local cols = {}
	for _, m in ipairs(metrics) do cols[#cols + 1] = { title = colTitles[m] or m } end
	out.tableLines = out.tableLines or {}
	local tbl = { cols = cols, striped = true }
	tbl[#tbl + 1] = { kind = "head", text = (sec.label or "COMPARE"):upper(), cols = true }

	local swapMode = rightItems ~= nil
	local startIdx = #out.items + 1
	local firstRow = true
	local function emitOverview(list, prefix)
		for idx, g in ipairs(list) do
			local cells = {}
			for j, met in ipairs(metrics) do cells[j] = gearCell(g, met, mk) end
			local rowName = prefix and (prefix .. g.name) or g.name
			tbl[#tbl + 1] = { text = rowName, icon = g.icon, cells = cells, kind = g.empty and "dim" or nil }
			local row = addressDoor(g.addr, g.name, nil, "cmp:" .. (prefix or "") .. idx .. ":")
			if firstRow then row.label, firstRow = (sec.label or "INSPECT"):upper(), false end
			out.items[#out.items + 1] = row
		end
	end
	if swapMode then
		local multi = #leftItems > 1 or #rightItems > 1
		emitOverview(leftItems, multi and "Worn · " or nil)
		emitOverview(rightItems, multi and "New · " or nil)
	else
		emitOverview(allItems, nil)
	end
	normalizeRunIcons(out.items, startIdx)
	out.tableLines[#out.tableLines + 1] = tbl

	if anyPending then
		out.waiting = true
		out.lines[#out.lines + 1] = { loading = { words = "Reading item data" } }
	end

	-- Stats & Deltas table
	local keySet = {}
	for _, g in ipairs(allItems) do
		for k in pairs(g.stats or {}) do keySet[k] = true end
	end
	local statKeys = orderedStatKeys(keySet)
	if swapMode then
		local leftSum, rightSum = {}, {}
		for _, g in ipairs(leftItems) do
			for k, v in pairs(g.stats or {}) do leftSum[k] = (leftSum[k] or 0) + v end
		end
		for _, g in ipairs(rightItems) do
			for k, v in pairs(g.stats or {}) do rightSum[k] = (rightSum[k] or 0) + v end
		end
		local singleWep = #leftItems == 1 and #rightItems == 1 and leftItems[1].speed and rightItems[1].speed
		if #statKeys > 0 or singleWep then
			local stbl = { cols = { { title = "Worn" }, { title = "New" }, { title = "Delta" } }, striped = true }
			stbl[#stbl + 1] = { kind = "head", text = "STATS & DELTA", cols = true }
			if singleWep then
				local l, r = leftItems[1], rightItems[1]
				local lAvg, rAvg = (l.minDmg + l.maxDmg) / 2, (r.minDmg + r.maxDmg) / 2
				stbl[#stbl + 1] = {
					text = shownStr(_G.DAMAGE) or "Damage",
					cells = { ("%d–%d"):format(l.minDmg, l.maxDmg), ("%d–%d"):format(r.minDmg, r.maxDmg), formatStatDelta("ITEM_MOD_DAMAGE_PER_SECOND_SHORT", rAvg - lAvg) },
				}
				local sd = r.speed - l.speed
				local sdCell = math.abs(sd) < 0.005 and { "0.00s", S.CAPTION }
					or { ("%+.2fs"):format(sd), S.PARCHMENT }
				stbl[#stbl + 1] = {
					text = shownStr(_G.SPEED) or "Speed",
					cells = { ("%.2fs"):format(l.speed), ("%.2fs"):format(r.speed), sdCell },
				}
			end
			for _, k in ipairs(statKeys) do
				local lv, rv = leftSum[k] or 0, rightSum[k] or 0
				stbl[#stbl + 1] = {
					text = statDisplayName(k),
					cells = { formatStatNum(k, lv), formatStatNum(k, rv), formatStatDelta(k, rv - lv) },
				}
			end
			out.tableLines[#out.tableLines + 1] = stbl
		end
	elseif #statKeys > 0 then
		local count = math.min(#allItems, 4)
		local scols = {}
		for i = 1, count do scols[i] = { title = allItems[i].name:sub(1, 10) } end
		local stbl = { cols = scols, striped = true }
		stbl[#stbl + 1] = { kind = "head", text = "STATS", cols = true }
		for _, k in ipairs(statKeys) do
			local cells = {}
			for i = 1, count do
				local v = allItems[i].stats and allItems[i].stats[k]
				cells[i] = v and formatStatNum(k, v) or "—"
			end
			stbl[#stbl + 1] = { text = statDisplayName(k), cells = cells }
		end
		out.tableLines[#out.tableLines + 1] = stbl
	end

	-- Client set membership & observed set bonuses
	local sets, setOrder = {}, {}
	for _, g in ipairs(allItems) do
		if g.setID and not sets[g.setID] then
			sets[g.setID] = { id = g.setID, name = g.setName or ("Set " .. g.setID), total = g.setTotal, bonuses = {} }
			setOrder[#setOrder + 1] = g.setID
		end
		if g.setID then
			local s = sets[g.setID]
			if not s.total and g.setTotal then s.total = g.setTotal end
			for _, b in ipairs(g.setBonuses or {}) do
				local dup = false
				for _, prev in ipairs(s.bonuses) do if prev == b then dup = true break end end
				if not dup then s.bonuses[#s.bonuses + 1] = b end
			end
		end
	end
	if #setOrder > 0 then
		local curEquipped, slotSet = equippedSetCounts()
		out.lines[#out.lines + 1] = { kind = "head", text = "SETS" }
		for _, sid in ipairs(setOrder) do
			local s = sets[sid]
			local before = curEquipped[sid] or 0
			local value, kind = s.total and ("%d/%d"):format(before, s.total) or tostring(before), nil
			if swapMode then
				local removed, added = 0, 0
				for _, g in ipairs(leftItems) do
					if g.equipSlot and slotSet[g.equipSlot] == sid then removed = removed + 1
					elseif not g.equipSlot and g.setID == sid then removed = removed + 1 end
				end
				local seenProposed = {}
				for _, g in ipairs(rightItems) do
					if g.setID == sid and not seenProposed[g.id] then
						seenProposed[g.id] = true
						added = added + 1
					end
				end
				local base = before > 0 and before or removed
				local after = math.max(0, base - removed) + added
				local fmt = function(n) return s.total and ("%d/%d"):format(n, s.total) or tostring(n) end
				value = fmt(base) .. " → " .. fmt(after)
				if after > base then kind = "good" elseif after < base then kind = "bad" end
			end
			out.lines[#out.lines + 1] = { text = s.name, value = value, kind = kind }
			for _, b in ipairs(s.bonuses) do
				out.lines[#out.lines + 1] = { text = b, kind = "dim" }
			end
		end
	end

	-- Observed tooltip effects, enchants, sockets and unmet requirements
	local noteRows = {}
	for _, g in ipairs(allItems) do
		for _, e in ipairs(g.enchants or {}) do noteRows[#noteRows + 1] = { text = g.name, value = e, kind = "good" } end
		for _, s in ipairs(g.sockets or {}) do noteRows[#noteRows + 1] = { text = g.name, value = s } end
		for _, e in ipairs(g.effects or {}) do noteRows[#noteRows + 1] = { text = g.name, value = e } end
		for _, u in ipairs(g.unmet or {}) do noteRows[#noteRows + 1] = { text = g.name, value = u, kind = "bad" } end
	end
	if #noteRows > 0 then
		out.lines[#out.lines + 1] = { kind = "head", text = "EFFECTS" }
		for _, r in ipairs(noteRows) do out.lines[#out.lines + 1] = r end
	end
	out.hasLive = true
end

local function addCompare(out, sec)
	if sec.proposed and #sec.proposed > 0 then
		local left, right, all = {}, {}, {}
		for _, raw in ipairs(sec.current or {}) do
			local g = readGearItem(raw)
			if g then left[#left + 1] = g; all[#all + 1] = g end
		end
		for _, raw in ipairs(sec.proposed) do
			local g = readGearItem(raw)
			if g then right[#right + 1] = g; all[#all + 1] = g end
		end
		if #all > 0 then return addGearCompare(out, sec, left, right, all) end
		return
	end

	local targets = sec.items or {}
	if #targets == 0 then return end
	local wantsGear = false
	for _, m in ipairs(sec.metrics or {}) do if gear.metrics[m] then wantsGear = true break end end
	local parsedGear, anyGear, allItemLike = {}, false, true
	for _, raw in ipairs(targets) do
		local g = readGearItem(raw)
		if g then
			parsedGear[#parsedGear + 1] = g
			if g.isGear then anyGear = true end
		else
			allItemLike = false
		end
	end
	if allItemLike and #parsedGear > 0 and (anyGear or wantsGear) then
		if #parsedGear == 2 then
			return addGearCompare(out, sec, { parsedGear[1] }, { parsedGear[2] }, parsedGear)
		end
		return addGearCompare(out, sec, nil, nil, parsedGear)
	end

	local mk = cap("market")
	local comp = cap("compendium")
	local firstParsed = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(targets[1])
	local isNpc = firstParsed and firstParsed.sub == "npc"
	local metrics = sec.metrics
	if not metrics or #metrics == 0 then
		metrics = isNpc and { "level", "distance" } or { "price", "vendor", "bags" }
	end
	local colTitles = { price = "AH", vendor = "Vendor", bags = "Bags", level = "Lvl", ilvl = "iLvl", distance = "Away" }
	local cols = {}
	for _, m in ipairs(metrics) do cols[#cols + 1] = { title = colTitles[m] or m } end
	out.tableLines = out.tableLines or {}
	local tbl = { cols = cols, striped = true }
	tbl[#tbl + 1] = { kind = "head", text = (sec.label or "COMPARE"):upper(), cols = true }

	local startIdx = #out.items + 1
	local firstRow = true
	for idx, rawAddr in ipairs(targets) do
		local p = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(rawAddr)
		local name, icon
		local cells = {}
		local targetAddr = rawAddr
		if p and (p.domain == "equip" or (p.domain == "compendium" and p.kind == "thing" and p.sub == "item")) then
			local iid = p.itemID or tonumber(p.arg)
			if p.domain == "equip" then iid = GetInventoryItemID and GetInventoryItemID("player", p.arg) end
			if iid then targetAddr = p.link or ("item:" .. iid) end
			name = iid and WC.ItemName(iid) or ("Slot " .. tostring(p.arg))
			icon = iid and itemIcon(iid) or nil
			local m = iid and mk and mk.item and mk.item(iid)
			local vendor = iid and C_Item and C_Item.GetItemInfo and select(11, C_Item.GetItemInfo(targetAddr))
			local ilvl = iid and C_Item and C_Item.GetDetailedItemLevelInfo and C_Item.GetDetailedItemLevelInfo(targetAddr)
			local held = iid and WC.LiveValue and WC.LiveValue.Held and WC.LiveValue.Held(iid)
			local bags = held and held.bags or nil
			for j, met in ipairs(metrics) do
				if met == "price" then cells[j] = m and m.floor and S.Money(m.floor) or "—"
				elseif met == "vendor" then cells[j] = (vendor and vendor > 0) and S.Money(vendor) or "—"
				elseif met == "bags" then cells[j] = bags and S.Count(bags) or "—"
				elseif met == "ilvl" then cells[j] = ilvl and tostring(ilvl) or "—"
				elseif met == "level" then
					local level = iid and C_Item and C_Item.GetItemInfo and select(5, C_Item.GetItemInfo(targetAddr))
					cells[j] = level and tostring(level) or "—"
				else cells[j] = "—" end
			end
		elseif p and p.domain == "compendium" and p.kind == "thing" and p.sub == "npc" and tonumber(p.arg) then
			local num = tonumber(p.arg)
			local info = comp and comp.thing and comp.thing("npc", num)
			name = info and info.name or ("NPC " .. num)
			local spot = info and info.spots and info.spots[1]
			local yd = spot and yardsTo(spot.map, spot.x, spot.y)
			for j, met in ipairs(metrics) do
				if met == "level" then
					cells[j] = info and info.level and (info.level.lo == info.level.hi and tostring(info.level.lo) or ("%d–%d"):format(info.level.lo, info.level.hi)) or "—"
				elseif met == "distance" then
					cells[j] = yd and S.Yards(math.floor(yd + 0.5)) or "—"
				else cells[j] = "—" end
			end
		end
		if name then
			tbl[#tbl + 1] = { text = name, icon = icon, cells = cells }
		end
		local row = addressDoor(targetAddr, name, nil, "cmp:" .. idx .. ":")
		if firstRow then row.label, firstRow = sec.label or "INSPECT", false end
		out.items[#out.items + 1] = row
	end
	normalizeRunIcons(out.items, startIdx)
	out.tableLines[#out.tableLines + 1] = tbl
	out.hasLive = true
end

local function addList(out, sec)
	local startIdx = #out.items + 1
	local first = true
	for idx, e in ipairs(sec.entries or {}) do
		local row
		if e.macro then
			row = {
				kind = "command",
				key = "list:" .. idx .. ":" .. (e.label or e.macro),
				name = e.label or "Run",
				detail = e.note or e.macro,
				press = { words = e.label or "Run", macro = e.macro, hold = e.cost and WC.HOLD or nil, cost = e.cost == true },
			}
		elseif type(e.page) == "table" then
			local subTitle = e.page.title or e.label or ("Option " .. idx)
			row = {
				kind = "door",
				key = "list:page:" .. idx .. ":" .. subTitle,
				name = e.label or subTitle,
				detail = e.note or e.detail,
				go = { id = "sub:" .. idx .. ":" .. subTitle, title = subTitle, spec = e.page },
			}
		elseif e.to then
			row = addressDoor(e.to, e.label, e.note or e.detail, "list:" .. idx .. ":")
		elseif e.map and e.x and e.y then
			local spot = { map = e.map, x = e.x, y = e.y, name = e.label or spotLabel(e) }
			local yd = yardsTo(e.map, e.x, e.y)
			row = {
				kind = "thing",
				key = ("list:%d:spot:%d:%.1f:%.1f"):format(idx, e.map, e.x, e.y),
				name = e.label or spot.name,
				detail = e.note or spotLabel(spot),
				right = yd and S.Yards(math.floor(yd + 0.5)) or "",
				icon = "Waypoint-MapPin-Untracked", atlas = true,
				spot = spot,
				square = WC.Aim.Guide("Panel", spot),
			}
		end
		if row then
			if first and sec.label then row.label, first = sec.label:upper(), false end
			out.items[#out.items + 1] = row
		end
	end
	normalizeRunIcons(out.items, startIdx)
	out.hasLive = true
end

local function addPlan(out, sec)
	local steps = sec.steps or {}
	local comp = cap("compendium")
	local stops, mapID = {}, nil
	for i, st in ipairs(steps) do
		local done, statusWords, tone, countText = false, nil, "normal", nil
		local name = st.label
		local targetAddr = st.to
		local p = targetAddr and WC.Pages and WC.Pages.Parse and WC.Pages.Parse(targetAddr)
		local spot = (st.map and st.x and st.y) and { map = st.map, x = st.x, y = st.y, name = name } or nil

		if p and p.domain == "compendium" and p.kind == "thing" and p.sub == "quest" and tonumber(p.arg) then
			local qid = tonumber(p.arg)
			local lv = WC.LiveValue.Read({ kind = "quest", id = qid, label = name })
			name, done, statusWords, tone = lv.label, lv.done == true, lv.value, lv.tone or "normal"
			local qinfo = comp and comp.thing and comp.thing("quest", qid)
			if not spot and qinfo and qinfo.spots and qinfo.spots[1] then spot = qinfo.spots[1] end
		elseif p and p.domain == "compendium" and p.kind == "thing" and p.sub == "item" and tonumber(p.arg) then
			local lv = WC.LiveValue.Read({ kind = "bag_count", id = tonumber(p.arg), need = st.need or 1, label = name })
			name, done, countText, statusWords = lv.label, lv.done == true, lv.value, lv.done and "Done" or "Collect"
			tone = lv.done and "normal" or "gold"
		elseif p and p.domain == "compendium" and p.kind == "thing" and p.sub == "recipe" and tonumber(p.arg) then
			local sid = tonumber(p.arg)
			name = name or (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(sid)) or ("Spell " .. sid)
			done = (IsSpellKnown and IsSpellKnown(sid)) or (C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(sid)) or false
			statusWords = done and "Done" or "Learn"
		elseif p and p.domain == "errands" and p.kind == "errand" then
			local lv = WC.LiveValue.Read({ kind = "errand", id = p.arg, label = name })
			name, done, statusWords, tone = lv.label, lv.done == true, lv.value, lv.tone or "normal"
		elseif p and p.domain == "compendium" and p.kind == "thing" and (p.sub == "npc" or p.sub == "object") and tonumber(p.arg) then
			local info = comp and comp.thing and comp.thing(p.sub, tonumber(p.arg))
			name = name or (info and info.name) or targetAddr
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
			kind = st.macro and "command" or (targetAddr and "door" or "thing"),
			key = "planstep:" .. i,
			name = name, detail = st.note,
			icon = done and "common-icon-checkmark" or "talents-node-circle-gray", atlas = true, iconSize = 14,
			tint = done and S.BRONZE_LIT or { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.6 },
			state = { words = statusWords or (done and "Done" or st.note or ""), tone = tone, count = countText, away = yd and S.Yards(math.floor(yd + 0.5)) or "" },
			to = not st.macro and targetAddr or nil,
			spot = spot, mapMarkKey = spot and ("planstep:" .. i) or nil,
		}
		if st.macro then
			row.press = { words = name, macro = st.macro, hold = st.cost and WC.HOLD or nil, cost = st.cost == true }
		end
		row.square = WC.Aim.Guide("Panel", spot)
		if i == 1 then row.label = (sec.label or "PLAN"):upper() end
		out.items[#out.items + 1] = row
	end
	if mapID and #stops > 0 and not out.map then out.map = { map = mapID, stops = stops } end
	out.hasLive = true
end

local function addInventory(out, sec)
	local people = WC.LiveValue.Inventory(sec.item)
	out.lines[#out.lines + 1] = { kind = "head", text = sec.label or WC.ItemName(sec.item) or ("Item " .. sec.item) }
	local function line(label, n, at)
		local value = n ~= nil and S.Count(n) or "Not recorded"
		if n ~= nil and at then value = value .. " · " .. S.Ago(at) end
		out.lines[#out.lines + 1] = { text = label, value = value }
	end
	if #people == 0 then
		local held = WC.LiveValue.Held(sec.item)
		line("Bags", held and held.bags)
		out.lines[#out.lines + 1] = { text = "Account inventory", value = "No character records" }
	end
	for _, who in ipairs(people) do
		out.lines[#out.lines + 1] = { kind = "head", text = who.name }
		line("Bags", who.bags, who.bagsAt)
		line("Bank", who.bank, who.bankAt)
		line("Inbox", who.inbox, who.mailAt)
		if not who.parcels or #who.parcels == 0 then
			out.lines[#out.lines + 1] = { text = "In transit", value = "No recorded parcels" }
		else
			for _, parcel in ipairs(who.parcels) do line("Sent from " .. parcel.from, parcel.quantity, parcel.at) end
		end
	end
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

local function addActions(out, sec, openInTab)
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
			row.press = WC.Aim.Guide("Panel", spot, label)
			if not row.press then row.cant = spot and "Unavailable" or "Unknown" end
		elseif b.pin then
			local spot = resolvePlace(b.pin)
			row.spot = spot
			row.detail = b.detail or (spot and spotLabel(spot)) or nil
			row.press = PB.Pin(spot, label)
			if not row.press then row.cant = spot and "Unavailable" or "Unknown" end
		elseif b.to then
			local addr = b.to
			row.kind = "door"
			if b.open_tab then
				row.press = { words = label, fn = function() if openInTab then openInTab(addr) end end }
				if not (WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(addr)) then row.cant = "Unavailable" end
			else
				row.to = addr
				if not (WC.Pages and WC.Pages.CanResolve and WC.Pages.CanResolve(addr)) then row.cant = "Unavailable" end
			end
		end
		if first then row.label, first = (sec.label or "ACTIONS"):upper(), false end
		out.items[#out.items + 1] = row
	end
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

-- The reload the player is asked for, a protected press (ReloadUI): an actions button as an agent
-- would write it, at the top of the panel's root while opts.reload
local RELOAD = { buttons = { { label = "Reload UI", macro = "/reload" } } }

function PB.Build(spec, viewKey, opts)
	opts = opts or {}
	local out = {
		title = spec and spec.title or nil,
		lines = {},
		items = {},
		hasLive = false,
	}
	if opts.reload then addActions(out, RELOAD) end
	if not spec then return out end

	if spec.to and (not spec.views or #spec.views == 0) and (not spec.sections or #spec.sections == 0) then
		addPage(out, spec, true, viewKey)
	else
		local sections = spec.sections or {}
		if spec.views and #spec.views > 0 then
			local vi = tonumber(viewKey) or 1
			vi = math.max(1, math.min(vi, #spec.views))
			out.views = {}
			for i, v in ipairs(spec.views) do
				out.views[i] = { key = i, name = v.label or ("View " .. i) }
			end
			out.viewKey = vi
			local v = spec.views[vi]
			if v.to then
				addPage(out, v, true, nil)
				sections = v.sections or {}
			else
				sections = v.sections or {}
			end
		end

		for i, sec in ipairs(sections) do
			local first, previousMap = #out.items + 1, out.map
			local ty = sec.kind
			if ty == "page" then addPage(out, sec, i == 1, nil)
			elseif ty == "map" then addMap(out, sec)
			elseif ty == "chart" then addChart(out, sec)
			elseif ty == "list" then addList(out, sec)
			elseif ty == "compare" then addCompare(out, sec)
			elseif ty == "plan" then addPlan(out, sec)
			elseif ty == "inventory" then addInventory(out, sec)
			elseif ty == "live" then addLive(out, sec)
			elseif ty == "actions" then addActions(out, sec, opts.openInTab)
			elseif ty == "facts" then addFacts(out, sec) end
			local prefix = i .. "/"
			for j = first, #out.items do
				local row = shallow(out.items[j])
				if row.key then row.key = prefix .. row.key end
				if row.mapMarkKey then row.mapMarkKey = prefix .. row.mapMarkKey end
				out.items[j] = row
			end
			if out.map and out.map ~= previousMap then
				local map = shallow(out.map)
				for _, field in ipairs({ "marks", "stops" }) do
					local points = {}
					for j, point in ipairs(map[field] or {}) do
						points[j] = shallow(point)
						if point.key then points[j].key = prefix .. point.key end
					end
					map[field] = points
				end
				out.map = map
			end
		end
	end

	out.title = out.title or "Panel"
	return out
end

function PB.HistoryPlace(history, activeIdx, onSelect)
	local items = {}
	for i = #history, 1, -1 do
		local h = history[i]
		local title = h.title or (h.spec and (h.spec.title or h.spec.to)) or "Panel"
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
