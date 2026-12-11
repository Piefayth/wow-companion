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
				atlas, icon = true, (info and info.atlas) or (parsed.sub == "object" and "vignetteloot" or "vignettekill")
				spot = info and info.spots and info.spots[1]
				local yd = spot and yardsTo(spot.map, spot.x, spot.y)
				right = yd and S.Yards(math.floor(yd + 0.5)) or ""
				detail = detail or (spot and spotLabel(spot)) or (info and (info.place or (info.claimed and info.claimed.place))) or nil
			elseif parsed.sub == "encounter" and num then
				local info = comp and comp.thing and comp.thing("encounter", num)
				name = name or (info and info.name) or ("Encounter " .. num)
				atlas, icon = true, "vignettekill"
				right = info and info.kills and info.kills > 0 and (S.Count(info.kills) .. " kills") or ""
				detail = detail or (info and info.place) or nil
			elseif parsed.sub == "instance" and num then
				local info = comp and comp.thing and comp.thing("instance", num)
				name = name or (info and info.name) or ("Instance " .. num)
				atlas, icon = true, "poi-town"
			elseif parsed.sub == "faction" and num then
				local info = comp and comp.thing and comp.thing("faction", num)
				name = name or (info and info.name) or ("Faction " .. num)
				atlas, icon = true, "poi-town"
			elseif parsed.sub == "quest" and num then
				local lv = WC.LiveValue.Read({ kind = "quest", id = num, label = name })
				name, right, atlas, icon = lv.label, lv.value, true, lv.mark or S.QUEST.offered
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

local function addChart(out, sec, owned)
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
	local house = (mk and mk.house and mk.house(sec.house)) or sec.house or ""
	local key = itemID .. ":" .. house
	if owned and owned.chartShown[key] then return end
	if owned then owned.chartShown[key] = true end
	for _, l in ipairs(mk and mk.lines and mk.lines(itemID, sec.house) or {}) do out.lines[#out.lines + 1] = l end
end

-- Gear compared as the game compares it: each piece its own item tooltip (Style.ItemTip of its own
-- link, so an enchant, a suffix, its set, damage and speed and an unmet requirement are the
-- tooltip's own lines), what is worn beside what would replace it, and under each pair the game's
-- own stat changes (C_TooltipComparison.GetItemComparisonDelta, the lines Blizzard's comparison
-- tooltip adds, in its own words and colours). Never a table of strings: the player, of round 19's
-- table, "LMFAO omg that's awful" (2026-12-10).
local secret = issecretvalue or function() return false end
local function shown(v)
	if secret(v) then return nil end
	return v
end

-- the inventory slot's own name and empty picture (the paper doll's), for a slot holding nothing
local function emptySlotTip(slot)
	local info = C_PaperDollInfo and C_PaperDollInfo.GetInventorySlotInfoForInvSlot
	local ok, _, texture, _, slotName = false, nil, nil, nil, nil
	if info then ok, _, texture, _, slotName = pcall(info, slot) end
	local name = ok and type(shown(slotName)) == "string" and shown(_G[slotName]) or nil
	local lines = { { left = type(name) == "string" and name or ("Slot " .. slot) } }
	lines.icon, lines.kind = ok and shown(texture) or nil, EMPTY
	return lines
end

-- one piece of a comparison: { link, addr (its door), tip (Style.ItemTip's lines), state }
-- state: nil (drawn), "pending" (the game is still sending it), "unserved" (it said it cannot,
-- or left it unanswered: WC.ItemAsk's false), "empty" (a slot holding nothing)
local function gearPiece(raw)
	local p = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(raw)
	if not p then return nil end
	local link
	if p.domain == "equip" then
		link = shown(GetInventoryItemLink("player", p.arg))
		link = type(link) == "string" and link or nil
		if not link then return { addr = raw, tip = emptySlotTip(p.arg), state = "empty" } end
	elseif p.domain == "compendium" and p.kind == "thing" and p.sub == "item" and (p.itemID or tonumber(p.arg)) then
		link = p.link or ("item:" .. (p.itemID or p.arg))
	else
		return nil
	end
	local addr = link:match("|H(item:[^|]+)|h") or link
	local tip = S.ItemTip(link)
	if #tip > 0 then return { link = link, addr = addr, tip = tip } end
	local id = WC.Pages.ItemID and WC.Pages.ItemID(addr) or tonumber(addr:match("item:(%d+)"))
	local coming = WC.ItemAsk(link)
	tip = { { left = id and WC.Item(id) or ("Item " .. tostring(id)) } }
	tip.icon, tip.kind = id and itemIcon(id) or nil, coming and WC.ITEM_WAIT or "Not served"
	return { link = link, addr = addr, tip = tip, state = coming and "pending" or "unserved" }
end

-- whether a compare's things are gear: a swap, a worn slot, or items the client's own table names a
-- slot for (GetItemInfoInstant: no wait on the server)
local function isGear(sec)
	if sec.current then return true end
	for _, raw in ipairs(sec.items) do
		local p = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(raw)
		if not p then return false end
		if p.domain ~= "equip" then
			local id = p.domain == "compendium" and p.sub == "item" and (p.itemID or tonumber(p.arg))
			local ok, _, _, _, slot = false
			if id then ok, _, _, _, slot = pcall(C_Item.GetItemInfoInstant, id) end
			if not (ok and type(shown(slot)) == "string" and slot ~= "") then return false end
		end
	end
	return true
end

-- the game's own stat changes from worn to new, its own lines; none when it gives none
local function deltaOf(new, worn)
	if not (new.link and worn.link and C_TooltipComparison and C_TooltipComparison.GetItemComparisonDelta) then return {} end
	local ok, lines = pcall(C_TooltipComparison.GetItemComparisonDelta, { hyperlink = new.link }, { hyperlink = worn.link })
	lines = ok and shown(lines)
	local out = {}
	for _, l in ipairs(type(lines) == "table" and lines or {}) do
		l = shown(l)
		if type(l) == "string" and l ~= "" then out[#out + 1] = l end
	end
	return out
end

-- a piece's score under weights the agent gave ({ source, addon, stats = { { stat, weight } } }, each
-- stat a key of C_Item.GetItemStats): the sum of its stats times their weights, nil while the game has
-- not sent the piece, false when it will not. Shown with the weights and where they came from, never a score alone.
local function scoreOf(piece, weights)
	if piece.state == "empty" then return 0 end
	if piece.state == "unserved" then return false end
	if piece.state then return nil end
	local ok, stats = pcall(C_Item.GetItemStats, piece.link)
	stats = ok and shown(stats)
	if type(stats) ~= "table" then return nil end
	local sum = 0
	for _, w in ipairs(weights.stats) do
		local v = shown(stats[w.stat])
		if type(v) == "number" then sum = sum + v * w.weight end
	end
	return sum
end
local function scoreText(n)
	if n == false then return "Not served" end
	return n and ("%.1f"):format(n) or WC.ITEM_WAIT
end
local WEIGHTS_FROM = { profile = "your profile", reasoning = "the agent's reasoning" }
local function addWeights(out, weights, rows)
	local name = "Weighted score"
	for _, r in ipairs(rows) do
		local a, b = r[1] and scoreOf(r[1], weights), r[2] and scoreOf(r[2], weights)
		local value, kind
		if r[1] and r[2] and r.swap then
			value = scoreText(a) .. " to " .. scoreText(b)
			if a and b then
				value = value .. (" (%+.1f)"):format(b - a)
				kind = b > a and "good" or b < a and "bad" or nil
			end
			out.lines[#out.lines + 1] = { text = name, value = value, kind = kind }
		else
			for c = 1, 2 do
				local piece = r[c]
				if piece then out.lines[#out.lines + 1] = { text = piece.tip[1].left, value = scoreText(c == 1 and a or b) } end
			end
		end
	end
	local said = {}
	for _, w in ipairs(weights.stats) do
		local stat = shown(_G[w.stat])
		said[#said + 1] = ("%s %s"):format(type(stat) == "string" and stat or w.stat, ("%g"):format(w.weight))
	end
	local from = weights.source == "addon" and (weights.addon or "an addon") or WEIGHTS_FROM[weights.source]
	out.lines[#out.lines + 1] = { text = "Weights, from " .. from .. ": " .. table.concat(said, ", "), kind = "dim" }
end

local function addGearCompare(out, sec)
	local pieces, worn, new = {}, {}, {}
	for _, raw in ipairs(sec.current or {}) do worn[#worn + 1] = gearPiece(raw) end
	for _, raw in ipairs(sec.items) do new[#new + 1] = gearPiece(raw) end
	local rows = {}
	if sec.current then
		-- worn beside new, pair by pair (a slot's piece beside what replaces it)
		for i = 1, math.max(#worn, #new) do
			local a, b = worn[i], new[i]
			rows[#rows + 1] = { a and a.tip or {}, b and b.tip or {}, deltas = a and b and deltaOf(b, a) or nil,
				heads = { EQUIPPED or "Equipped", "" } }
		end
	else
		for i = 1, #new, 2 do
			rows[#rows + 1] = { new[i].tip, new[i + 1] and new[i + 1].tip or {} }
		end
	end
	if sec.label then out.lines[#out.lines + 1] = { kind = "head", text = sec.label:upper() } end
	local waiting = false
	for _, set in ipairs({ worn, new }) do
		for _, g in ipairs(set) do
			pieces[#pieces + 1] = g
			if g.state == "pending" then waiting = true end
		end
	end
	for _, pair in ipairs(rows) do
		out.lines[#out.lines + 1] = { tips = { pair[1], pair[2] }, heads = pair.heads, deltas = pair.deltas,
			deltaHead = pair.deltas and #pair.deltas > 0 and ITEM_DELTA_DESCRIPTION or nil }
	end
	if sec.weights then
		local scored = {}
		if sec.current then
			for i = 1, math.max(#worn, #new) do scored[#scored + 1] = { worn[i], new[i], swap = true } end
		else
			for i = 1, #new do scored[#scored + 1] = { new[i] } end
		end
		addWeights(out, sec.weights, scored)
	end
	if waiting then
		out.waiting = true
		out.lines[#out.lines + 1] = { loading = { words = WC.ITEM_WAIT } }
	end
	-- each piece's own page, a door the cursor lands on
	local startIdx = #out.items + 1
	for i, g in ipairs(pieces) do
		if g.state ~= "empty" then
			local row = addressDoor(g.addr, g.tip[1].left, nil, "cmp:" .. i .. ":")
			if #out.items + 1 == startIdx then row.label = "INSPECT" end
			out.items[#out.items + 1] = row
		end
	end
	out.hasLive = true
end

local function toneKind(tone)
	return tone == "good" and "good" or tone == "bad" and "bad" or tone == "gold" and "title" or tone == "dim" and "dim" or nil
end

local COMPARE_COL = {
	price = "AH", vendor = "Vendor", bags = "Bags", level = "Lvl", ilvl = "iLvl",
	kills = "Kills", windows = "Looted", place = "Place", distance = "Away",
}
local function compareData(rawAddr, idx, comp, mk)
	local door = addressDoor(rawAddr, nil, nil, "cmp:" .. idx .. ":")
	local addr = door.to or rawAddr
	local p = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(addr)
	local metrics = {}
	if p and (p.domain == "equip" or (p.domain == "compendium" and p.kind == "thing" and p.sub == "item")) then
		local iid = p.itemID or tonumber(p.arg)
		if p.domain == "equip" then iid = GetInventoryItemID and shown(GetInventoryItemID("player", p.arg)) end
		if iid then
			local m = mk and mk.item and mk.item(iid)
			local level, vendor = nil, nil
			if C_Item and C_Item.GetItemInfo then
				local _, _, _, _, reqLevel, _, _, _, _, _, sellPrice = C_Item.GetItemInfo(addr)
				level, vendor = shown(reqLevel), shown(sellPrice)
			end
			local ilvl = C_Item and C_Item.GetDetailedItemLevelInfo and shown(C_Item.GetDetailedItemLevelInfo(addr))
			local held = WC.LiveValue and WC.LiveValue.Held and WC.LiveValue.Held(iid)
			local bags = held and held.bags or nil
			metrics.price = m and m.floor and S.Money(m.floor) or nil
			metrics.vendor = (type(vendor) == "number" and vendor > 0) and S.Money(vendor) or nil
			metrics.bags = bags ~= nil and S.Count(bags) or nil
			metrics.ilvl = ilvl and tostring(ilvl) or nil
			metrics.level = level and tostring(level) or nil
		end
	elseif p and p.domain == "compendium" and p.kind == "thing" and p.sub == "npc" and tonumber(p.arg) then
		local info = comp and comp.thing and comp.thing("npc", tonumber(p.arg))
		if info then
			local lv = info.level or (info.claimed and info.claimed.level)
			if lv and lv.lo then
				local hi = lv.hi or lv.lo
				metrics.level = lv.lo == hi and tostring(lv.lo) or ("%d–%d"):format(lv.lo, hi)
			end
			local kills = (info.kills and info.kills > 0 and info.kills)
				or (info.claimed and info.claimed.kills and info.claimed.kills > 0 and info.claimed.kills) or nil
			metrics.kills = kills and S.Count(kills) or nil
			local wins = (info.corpses and info.corpses > 0 and info.corpses)
				or (info.claimed and info.claimed.windows and info.claimed.windows > 0 and info.claimed.windows) or nil
			metrics.windows = wins and S.Count(wins) or nil
			local spot = info.spots and info.spots[1]
			metrics.place = (spot and (spot.zone or (spot.map and comp.zoneName and comp.zoneName(spot.map))))
				or info.place or (info.claimed and info.claimed.place) or nil
			local yd = spot and yardsTo(spot.map, spot.x, spot.y)
			metrics.distance = yd and S.Yards(math.floor(yd + 0.5)) or nil
		end
	elseif p and p.domain == "compendium" and p.kind == "thing" and p.sub == "encounter" and tonumber(p.arg) then
		local info = comp and comp.thing and comp.thing("encounter", tonumber(p.arg))
		if info then
			metrics.kills = info.kills and info.kills > 0 and S.Count(info.kills) or nil
			metrics.place = info.place or nil
		end
	end
	return { door = door, name = door.name, icon = door.icon, atlas = door.atlas, metrics = metrics }
end

local function addCompare(out, sec)
	local targets = sec.items or {}
	if #targets == 0 then return end
	if isGear(sec) then return addGearCompare(out, sec) end
	local mk = cap("market")
	local comp = cap("compendium")
	local items = {}
	for idx, rawAddr in ipairs(targets) do items[idx] = compareData(rawAddr, idx, comp, mk) end
	local firstParsed = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(targets[1])
	local isNpc = firstParsed and (firstParsed.sub == "npc" or firstParsed.sub == "encounter")
	local metrics = sec.metrics
	if not metrics or #metrics == 0 then
		metrics = isNpc and { "level", "kills", "windows", "place" } or { "price", "vendor", "bags" }
	end
	-- a column the data fills for none of the things is left out
	local kept = {}
	for _, met in ipairs(metrics) do
		for _, it in ipairs(items) do
			if it.metrics[met] ~= nil then
				kept[#kept + 1] = met
				break
			end
		end
	end
	local addedTable = #kept > 0
	if addedTable then
		local cols = {}
		for _, met in ipairs(kept) do cols[#cols + 1] = { title = COMPARE_COL[met] or met } end
		local tbl = { cols = cols, striped = true }
		tbl[#tbl + 1] = { kind = "head", text = (sec.label or "COMPARE"):upper(), cols = true }
		for _, it in ipairs(items) do
			local cells = {}
			for j, met in ipairs(kept) do cells[j] = it.metrics[met] or "—" end
			-- a thing's name wraps under its columns, never cut ("General A…", R3 hoj)
			tbl[#tbl + 1] = { text = it.name, icon = it.icon, atlas = it.atlas, cells = cells, wrap = true }
		end
		out.tableLines = out.tableLines or {}
		out.tableLines[#out.tableLines + 1] = tbl
	end
	local startIdx = #out.items + 1
	for i, it in ipairs(items) do
		local row = it.door
		if i == 1 then row.label = addedTable and "INSPECT" or (sec.label or "INSPECT"):upper() end
		out.items[#out.items + 1] = row
	end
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
	out.hasLive = true
end

local function addPlan(out, sec)
	local steps = sec.steps or {}
	local comp = cap("compendium")
	local stops, mapID = {}, nil
	for i, st in ipairs(steps) do
		local done, statusWords, tone, countText, mark = false, nil, "normal", nil, nil
		local name = st.label
		local targetAddr = st.to
		local p = targetAddr and WC.Pages and WC.Pages.Parse and WC.Pages.Parse(targetAddr)
		local spot = (st.map and st.x and st.y) and { map = st.map, x = st.x, y = st.y, name = name } or nil

		if p and p.domain == "compendium" and p.kind == "thing" and p.sub == "quest" and tonumber(p.arg) then
			local qid = tonumber(p.arg)
			local lv = WC.LiveValue.Read({ kind = "quest", id = qid, label = name })
			name, done, statusWords, tone, mark = lv.label, lv.done == true, lv.value, lv.tone or "normal", lv.mark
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
			-- a quest's step its quest's mark, as the Compendium draws it; another step the errands' ring
			icon = mark or (done and "common-icon-checkmark" or "talents-node-circle-gray"), atlas = true, iconSize = 14,
			tint = not mark and (done and S.BRONZE_LIT or { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.6 }) or nil,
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

-- what of an item the account holds: each holder's non-zero places as its own fact row
-- (count on the right, read time on its own row when recorded); unread places named separately.
local function addInventory(out, sec)
	local entries, unread = {}, {}
	local function place(who, words, n, at, verb)
		local name = (who and (who .. " ") or "") .. words
		if n == nil then unread[#unread + 1] = name return end
		if n > 0 then entries[#entries + 1] = { label = name, count = S.Count(n), at = at, verb = verb or "read" } end
	end
	local people = WC.LiveValue.Inventory(sec.item)
	if #people == 0 then
		local held = WC.LiveValue.Held(sec.item)
		place(nil, "Bags", held and held.bags)
	end
	for _, who in ipairs(people) do
		place(who.name, "bags", who.bags, who.bagsAt)
		place(who.name, "bank", who.bank, who.bankAt)
		place(who.name, "inbox", who.inbox, who.mailAt)
		for _, parcel in ipairs(who.parcels or {}) do place(who.name, "mail from " .. parcel.from, parcel.quantity, parcel.at, "sent") end
	end
	local icon = itemIcon(sec.item)
	local itemName = WC.ItemName(sec.item)
	if sec.label then
		out.lines[#out.lines + 1] = { kind = "head", text = sec.label:upper() }
	elseif #entries > 0 and itemName then
		out.lines[#out.lines + 1] = { kind = "head", text = itemName:upper() }
	end
	if #entries == 0 then
		out.lines[#out.lines + 1] = { text = itemName or "Holdings", value = "None held", icon = icon }
	else
		for i, e in ipairs(entries) do
			out.lines[#out.lines + 1] = { text = e.label, value = e.count, icon = i == 1 and icon or nil }
			if e.at then
				out.lines[#out.lines + 1] = { text = e.label .. " " .. e.verb, value = S.Ago(e.at), kind = "dim" }
			end
		end
	end
	if #unread > 0 then
		out.lines[#out.lines + 1] = { text = "Never read", value = table.concat(unread, ", "), kind = "dim" }
	end
	out.hasLive = true
end

local function marketKey(itemID, houseArg, mk)
	local house = (mk and mk.house and mk.house(houseArg)) or houseArg or ""
	local id = tonumber(itemID)
	return id and (id .. ":" .. house) or nil, house
end

local function isFloorLabel(label)
	local low = type(label) == "string" and label:lower() or ""
	if low:find("vendor", 1, true) then return false end
	return low:find("floor", 1, true) ~= nil
		or low:find("lowest", 1, true) ~= nil
		or low:find("cheapest", 1, true) ~= nil
		or low:find("buyout", 1, true) ~= nil
		or low:find("ah ", 1, true) ~= nil
		or low:find(" ah", 1, true) ~= nil
		or low == "price"
end

local function isScanLabel(label)
	local low = type(label) == "string" and label:lower() or ""
	return low:find("scan", 1, true) ~= nil
		or low:find("market", 1, true) ~= nil
		or low:find("ah ", 1, true) ~= nil
		or low:find(" ah", 1, true) ~= nil
end

-- Market sections (`chart` section or `chart:` page) own price and scan age for their item/house;
-- live `price` readings own them when no market section covers that item/house.
local function collectMarketOwned(sections, viewTo)
	local mk = cap("market")
	local owned = {
		marketItems = {},
		marketHouses = {},
		livePrices = {},
		liveHouses = {},
		seenScanAge = {},
		chartShown = {},
		floors = {},
		takens = {},
	}
	local function record(itemID, houseArg, fromMarket)
		local key, house = marketKey(itemID, houseArg, mk)
		if not key then return end
		if fromMarket then
			owned.marketItems[key] = true
			owned.marketHouses[house] = true
		end
		local m = mk and mk.item and mk.item(tonumber(itemID), houseArg)
		if m then
			if m.floor then owned.floors[m.floor] = true end
			if m.taken then owned.takens[m.taken] = true end
		end
	end
	local function checkAddr(addr)
		local p = addr and WC.Pages and WC.Pages.Parse and WC.Pages.Parse(addr)
		if p and p.domain == "chart" then record(p.arg, p.sub, true) end
	end
	checkAddr(viewTo)
	for _, sec in ipairs(sections or {}) do
		if sec.kind == "chart" then record(sec.item, sec.house, true)
		elseif sec.kind == "page" then checkAddr(sec.to) end
	end
	for _, sec in ipairs(sections or {}) do
		if sec.kind == "live" then
			for _, v in ipairs(sec.values or {}) do
				if v.kind == "price" then
					local key, house = marketKey(v.id, v.house, mk)
					if key and not owned.marketItems[key] then
						record(v.id, v.house, false)
						owned.liveHouses[house] = true
					end
				end
			end
		end
	end
	return owned
end

local function isDuplicateFact(r, owned)
	if not owned then return false end
	if r.kind == "money" and r.copper and owned.floors[r.copper] and isFloorLabel(r.label) then
		return true
	end
	if r.kind == "date" and r.at then
		if owned.takens[r.at] then return true end
		if isScanLabel(r.label) then
			for t in pairs(owned.takens) do
				if math.abs(r.at - t) <= 60 then return true end
			end
		end
	end
	return false
end

local function addLive(out, sec, owned)
	local mk = cap("market")
	local said = false
	local function addRow(text, value, icon, progress, tone)
		if not said and sec.label then out.lines[#out.lines + 1] = { kind = "head", text = sec.label:upper() } end
		said = true
		out.lines[#out.lines + 1] = {
			text = text or "",
			value = value or "",
			icon = icon,
			progress = progress,
			kind = toneKind(tone),
		}
	end
	for _, v in ipairs(sec.values or {}) do
		local skip, skipRead = false, false
		if v.kind == "price" and owned then
			local key, house = marketKey(v.id, v.house, mk)
			if key and (owned.marketItems[key] or owned.livePrices[key]) then
				skip = true
			else
				if key then owned.livePrices[key] = true end
				if owned.marketHouses[house] or owned.seenScanAge[house] then
					skipRead = true
				else
					owned.seenScanAge[house] = true
				end
			end
		elseif v.kind == "scan_age" and owned then
			local _, house = marketKey(nil, v.house, mk)
			if owned.marketHouses[house] or owned.liveHouses[house] or owned.seenScanAge[house] then
				skip = true
			else
				owned.seenScanAge[house] = true
			end
		end
		if not skip then
			local r = WC.LiveValue.Read(v)
			if r.rows then
				for _, row in ipairs(r.rows) do
					if not (skipRead and row.label == "Read") then
						addRow(row.label, row.value, row.icon, row.progress, row.tone)
					end
				end
			else
				addRow(r.label, r.value, r.icon, r.progress, r.tone)
			end
		end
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

-- a typed fact's value as the panel says it: the agent gives the number, never the words
local function numberWords(n)
	return n == math.floor(n) and S.Count(n) or ("%.1f"):format(n)
end
local FACT = {
	count = function(r) return numberWords(r.n) end,
	percent = function(r) return (r.n >= 10 and "%.0f%%" or "%.1f%%"):format(r.n) end,
	money = function(r) return S.Money(r.copper) end,
	date = function(r) return r.at <= time() and S.Ago(r.at) or date("%b %d %H:%M", r.at) end,
	none = function() return "None known", "dim" end,
	change = function(r)
		local say = r.money and S.Money or numberWords
		local d = r.after - r.before
		local words = say(r.before) .. " to " .. say(r.after)
		if d ~= 0 then words = words .. " (" .. (d > 0 and "+" or "-") .. say(math.abs(d)) .. ")" end
		return words, d > 0 and "good" or d < 0 and "bad" or nil
	end,
}
-- facts: things as doors with their icons (a run under the section's heading), typed values as lines;
-- values of things (a value's `of`, an address) a table of those things, a row each with its door's
-- name and icon, a column each label, as a compare's (ui-style 13: which boss's kills is never a guess)
local function addFacts(out, sec, owned)
	local heading = (sec.label or "FACTS"):upper()
	local said, doors = false, #out.items
	local subjects, labels, cells = {}, {}, {}
	for i, r in ipairs(sec.rows or {}) do
		if r.kind == "thing" then
			local row = addressDoor(r.to, nil, nil, "fact:" .. i .. ":")
			if #out.items == doors then row.label = heading end
			out.items[#out.items + 1] = row
		elseif r.of then
			if not cells[r.of] then
				cells[r.of] = {}
				subjects[#subjects + 1] = r.of
			end
			if not labels[r.label] then
				labels[r.label] = #labels + 1
				labels[#labels + 1] = r.label
			end
			cells[r.of][r.label] = { FACT[r.kind](r) }
		elseif not isDuplicateFact(r, owned) then
			if not said and sec.label then out.lines[#out.lines + 1] = { kind = "head", text = heading } end
			said = true
			local value, kind = FACT[r.kind](r)
			out.lines[#out.lines + 1] = { text = r.label, value = value, kind = kind }
		end
	end
	if #subjects == 0 then return end
	local cols = {}
	for j, label in ipairs(labels) do cols[j] = { title = label } end
	local tbl = { cols = cols, striped = true }
	tbl[1] = { kind = "head", text = heading, cols = true }
	for k, addr in ipairs(subjects) do
		local door = addressDoor(addr, nil, nil, "factof:" .. k .. ":")
		local row = { text = door.name, icon = door.icon, atlas = door.atlas, cells = {}, wrap = true }
		for j, label in ipairs(labels) do
			local c = cells[addr][label]
			-- a value in its tone (a change green or red, none known dim), as its line would be
			local tone = c and (c[2] == "dim" and S.CAPTION or S.TONE[c[2]])
			row.cells[j] = not c and "—" or tone and { c[1], tone } or c[1]
		end
		tbl[#tbl + 1] = row
	end
	out.tableLines = out.tableLines or {}
	out.tableLines[#out.tableLines + 1] = tbl
end

-- The reload the player is asked for, a protected press (ReloadUI): an actions button as an agent
-- would write it, at the top of the panel's root while opts.reload
local RELOAD = { buttons = { { label = "Reload UI", macro = "/reload" } } }

-- What a section added, in the answer's order (out.flow, Panel's layContent): its lines, its tables,
-- then its rows, each a part { lines = list } or { items = first, last } of out's
local function flowOf(out, fn)
	local l0, t0, i0 = #out.lines, #(out.tableLines or {}), #out.items
	fn()
	local flow = out.flow
	if #out.lines > l0 then
		local lines = {}
		for k = l0 + 1, #out.lines do lines[#lines + 1] = out.lines[k] end
		flow[#flow + 1] = { lines = lines }
	end
	for k = t0 + 1, #(out.tableLines or {}) do flow[#flow + 1] = { lines = out.tableLines[k] } end
	if #out.items > i0 then flow[#flow + 1] = { items = { i0 + 1, #out.items } } end
end

function PB.Build(spec, viewKey, opts)
	opts = opts or {}
	local out = {
		title = spec and spec.title or nil,
		lines = {},
		items = {},
		flow = {},
		hasLive = false,
	}
	if opts.reload then flowOf(out, function() addActions(out, RELOAD) end) end
	if not spec then return out end

	if spec.to and (not spec.views or #spec.views == 0) and (not spec.sections or #spec.sections == 0) then
		flowOf(out, function() addPage(out, spec, true, viewKey) end)
	else
		local sections = spec.sections or {}
		local viewTo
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
				viewTo = v.to
				flowOf(out, function() addPage(out, v, true, nil) end)
				sections = v.sections or {}
			else
				sections = v.sections or {}
			end
		end

		local owned = collectMarketOwned(sections, viewTo)
		if viewTo then
			local p = WC.Pages and WC.Pages.Parse and WC.Pages.Parse(viewTo)
			if p and p.domain == "chart" then
				local key = marketKey(p.arg, p.sub, cap("market"))
				if key then owned.chartShown[key] = true end
			end
		end
		for i, sec in ipairs(sections) do
			local first, previousMap = #out.items + 1, out.map
			local ty = sec.kind
			flowOf(out, function()
				if ty == "page" then
					local p = sec.to and WC.Pages and WC.Pages.Parse and WC.Pages.Parse(sec.to)
					if p and p.domain == "chart" then
						local key = marketKey(p.arg, p.sub, cap("market"))
						if key then owned.chartShown[key] = true end
					end
					addPage(out, sec, i == 1, nil)
				elseif ty == "map" then addMap(out, sec)
				elseif ty == "chart" then addChart(out, sec, owned)
				elseif ty == "list" then addList(out, sec)
				elseif ty == "compare" then addCompare(out, sec)
				elseif ty == "plan" then addPlan(out, sec)
				elseif ty == "inventory" then addInventory(out, sec)
				elseif ty == "live" then addLive(out, sec, owned)
				elseif ty == "actions" then addActions(out, sec, opts.openInTab)
				elseif ty == "facts" then addFacts(out, sec, owned) end
			end)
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
